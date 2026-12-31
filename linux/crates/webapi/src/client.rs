//! Async Spotify Web API client with:
//! - In-memory token + sensitive `HeaderValue` cache (zero disk reads, zero header formatting)
//! - Pre-built endpoint URLs and tuned HTTP/1.1 connection pool with `gzip` compression
//! - Single-flight token refresh (one refresh at a time across concurrent callers)
//! - In-flight GET coalescing (with transparent follower failover on leader cancellation)
//! - Bounded short-TTL GET cache (invalidated in O(1) on mutations)
//! - `401` retry once, overflow-safe `429` `Retry-After` shared backoff, and `QUOTA_EXCEEDED` circuit breaker

use std::collections::HashMap;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex as StdMutex};
use std::time::{Duration, Instant};

use bytes::Bytes;
use needle_model::{Command, Device, PlayerState, RepeatMode, Song};
use reqwest::header::{HeaderValue, AUTHORIZATION, CONTENT_TYPE, RETRY_AFTER};
use reqwest::{Method, Response, StatusCode};
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use tokio::sync::{watch, Mutex, Semaphore};
use tokio::task::JoinSet;
use url::Url;

use crate::auth::{build_auth_challenge, now_unix_ms, AuthChallenge, TokenStore, Tokens, SCOPES};
use crate::error::ApiError;
use crate::parse;

pub const DEFAULT_AUTH_BASE_URL: &str = "https://accounts.spotify.com";
pub const DEFAULT_API_BASE_URL: &str = "https://api.spotify.com/v1";

const TOKEN_EXPIRY_SKEW: Duration = Duration::from_secs(30);
const PLAYLIST_PAGE_SIZE: u32 = 50;
const PLAYLIST_MAX_PARALLEL: usize = 4;
const DEFAULT_GET_CACHE_TTL: Duration = Duration::from_secs(1);
const DEFAULT_GET_CACHE_MAX_ENTRIES: usize = 32;
const DEFAULT_QUOTA_COOLDOWN: Duration = Duration::from_secs(60);
const POOL_IDLE_TIMEOUT: Duration = Duration::from_secs(60);
const DEFAULT_CONNECT_TIMEOUT: Duration = Duration::from_secs(5);
const QUOTA_EXCEEDED_MSG: &str = "Spotify API quota exceeded (QUOTA_EXCEEDED). Automatic retries are paused; wait before making more requests.";

/// Configuration for [`SpotifyClient`].
#[derive(Debug, Clone)]
pub struct ClientConfig {
    /// User-supplied Spotify Developer app client ID (never hardcoded).
    pub client_id: String,
    pub auth_base_url: String,
    pub api_base_url: String,
    pub request_timeout: Duration,
    /// Maximum `Retry-After` duration the client will automatically sleep for before retrying once.
    pub max_retry_after: Duration,
    /// TTL for the bounded in-memory GET cache (`Duration::ZERO` disables caching).
    pub get_cache_ttl: Duration,
    /// Maximum number of cached GET responses kept in memory.
    pub get_cache_max_entries: usize,
    /// Local circuit-breaker cooldown after receiving `QUOTA_EXCEEDED`.
    pub quota_cooldown: Duration,
}

impl ClientConfig {
    /// Create a default configuration targeting Spotify's public endpoints with a user-supplied client ID.
    pub fn new(client_id: impl Into<String>) -> Self {
        Self {
            client_id: client_id.into(),
            auth_base_url: DEFAULT_AUTH_BASE_URL.to_string(),
            api_base_url: DEFAULT_API_BASE_URL.to_string(),
            request_timeout: Duration::from_secs(15),
            max_retry_after: Duration::from_secs(10),
            get_cache_ttl: DEFAULT_GET_CACHE_TTL,
            get_cache_max_entries: DEFAULT_GET_CACHE_MAX_ENTRIES,
            quota_cooldown: DEFAULT_QUOTA_COOLDOWN,
        }
    }

    pub fn with_cache_ttl(mut self, ttl: Duration) -> Self {
        self.get_cache_ttl = ttl;
        self
    }

    pub fn with_quota_cooldown(mut self, cooldown: Duration) -> Self {
        self.quota_cooldown = cooldown;
        self
    }
}

/// Paginated API response.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct Page<T> {
    pub items: Vec<T>,
    pub more: bool,
}

/// Playback state combined with the active Connect device (if reported).
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct RemotePlaybackState {
    pub state: PlayerState,
    pub device: Option<Device>,
}

/// Lightweight cloneable copy of an error for sharing across coalesced GET waiters.
#[derive(Debug, Clone)]
enum SharedError {
    InvalidConfig(String),
    InvalidInput(String),
    AuthRequired(String),
    PkceError(String),
    QuotaExceeded(String),
    RateLimited {
        retry_after: Duration,
        message: String,
    },
    Timeout,
    Http(String),
    Api {
        status: u16,
        message: String,
    },
    Decode(String),
    Store(String),
    Io(String),
}

impl SharedError {
    fn from_api(err: &ApiError) -> Self {
        match err {
            ApiError::InvalidConfig(m) => Self::InvalidConfig(m.clone()),
            ApiError::InvalidInput(m) => Self::InvalidInput(m.clone()),
            ApiError::AuthRequired(m) => Self::AuthRequired(m.clone()),
            ApiError::PkceError(m) => Self::PkceError(m.clone()),
            ApiError::QuotaExceeded(m) => Self::QuotaExceeded(m.clone()),
            ApiError::RateLimited {
                retry_after,
                message,
            } => Self::RateLimited {
                retry_after: *retry_after,
                message: message.clone(),
            },
            ApiError::Timeout => Self::Timeout,
            ApiError::Http(m) => Self::Http(m.clone()),
            ApiError::Api { status, message } => Self::Api {
                status: *status,
                message: message.clone(),
            },
            ApiError::Decode(m) => Self::Decode(m.clone()),
            ApiError::Store(m) => Self::Store(m.clone()),
            ApiError::Io(e) => Self::Io(e.to_string()),
        }
    }

    fn into_api(self) -> ApiError {
        match self {
            Self::InvalidConfig(m) => ApiError::InvalidConfig(m),
            Self::InvalidInput(m) => ApiError::InvalidInput(m),
            Self::AuthRequired(m) => ApiError::AuthRequired(m),
            Self::PkceError(m) => ApiError::PkceError(m),
            Self::QuotaExceeded(m) => ApiError::QuotaExceeded(m),
            Self::RateLimited {
                retry_after,
                message,
            } => ApiError::RateLimited {
                retry_after,
                message,
            },
            Self::Timeout => ApiError::Timeout,
            Self::Http(m) => ApiError::Http(m),
            Self::Api { status, message } => ApiError::Api { status, message },
            Self::Decode(m) => ApiError::Decode(m),
            Self::Store(m) => ApiError::Store(m),
            Self::Io(m) => ApiError::Http(m),
        }
    }
}

#[derive(Debug, Clone)]
struct CachedBody {
    status: u16,
    body: Bytes,
}

#[derive(Debug, Clone)]
enum InflightOutcome {
    Done(Result<CachedBody, SharedError>),
    Cancelled,
}

struct CacheEntry {
    expires_at: Instant,
    inserted_at: Instant,
    response: CachedBody,
}

type InflightRx = watch::Receiver<Option<InflightOutcome>>;
type InflightTx = watch::Sender<Option<InflightOutcome>>;

/// Ensures an in-flight GET entry is always removed and waiters notified, even if
/// the leader future is dropped/cancelled mid-request.
struct InflightGuard {
    map: Arc<StdMutex<HashMap<String, InflightRx>>>,
    key: String,
    tx: InflightTx,
    completed: bool,
}

impl InflightGuard {
    fn finish(mut self, result: Result<CachedBody, SharedError>) {
        self.completed = true;
        if let Ok(mut map) = self.map.lock() {
            map.remove(&self.key);
        }
        let _ = self.tx.send(Some(InflightOutcome::Done(result)));
    }
}

impl Drop for InflightGuard {
    fn drop(&mut self) {
        if !self.completed {
            if let Ok(mut map) = self.map.lock() {
                map.remove(&self.key);
            }
            let _ = self.tx.send(Some(InflightOutcome::Cancelled));
        }
    }
}

/// Immutable endpoint URLs pre-built once at client construction to eliminate
/// repeated `Url::clone()` and path-segment mutations on every request.
struct PrebuiltUrls {
    token: String,
    recent: String,
    devices: String,
    queue: String,
    playback_state: String,
    me_player: String,
    play: String,
    pause: String,
    next: String,
    previous: String,
    liked_prefix: String,
    playlists_prefix: String,
    seek_prefix: String,
    volume_prefix: String,
}

impl PrebuiltUrls {
    fn build(auth_base: &Url, api_base: &Url) -> Result<Self, ApiError> {
        let token: String = join_url(auth_base, &["api", "token"])?.into();
        let recent: String = {
            let mut u = join_url(api_base, &["me", "player", "recently-played"])?;
            u.query_pairs_mut().append_pair("limit", "50");
            u.into()
        };
        let devices: String = join_url(api_base, &["me", "player", "devices"])?.into();
        let queue: String = join_url(api_base, &["me", "player", "queue"])?.into();
        let playback_state: String = {
            let mut u = join_url(api_base, &["me", "player"])?;
            u.query_pairs_mut()
                .append_pair("additional_types", "track,episode");
            u.into()
        };
        let me_player: String = join_url(api_base, &["me", "player"])?.into();
        let play: String = join_url(api_base, &["me", "player", "play"])?.into();
        let pause: String = join_url(api_base, &["me", "player", "pause"])?.into();
        let next: String = join_url(api_base, &["me", "player", "next"])?.into();
        let previous: String = join_url(api_base, &["me", "player", "previous"])?.into();
        let liked_prefix = format!(
            "{}?limit=50&offset=",
            join_url(api_base, &["me", "tracks"])?
        );
        let playlists_prefix = format!(
            "{}?limit={PLAYLIST_PAGE_SIZE}&offset=",
            join_url(api_base, &["me", "playlists"])?
        );
        let seek_prefix = format!(
            "{}?position_ms=",
            join_url(api_base, &["me", "player", "seek"])?
        );
        let volume_prefix = format!(
            "{}?volume_percent=",
            join_url(api_base, &["me", "player", "volume"])?
        );

        Ok(Self {
            token,
            recent,
            devices,
            queue,
            playback_state,
            me_player,
            play,
            pause,
            next,
            previous,
            liked_prefix,
            playlists_prefix,
            seek_prefix,
            volume_prefix,
        })
    }
}

#[derive(Clone)]
struct AuthCredential {
    token: Arc<str>,
    header: HeaderValue,
}

impl AuthCredential {
    fn from_access_token(access_token: &str) -> Result<Self, ApiError> {
        let mut header = HeaderValue::from_str(&format!("Bearer {access_token}"))
            .map_err(|_| ApiError::Decode("access token contains invalid header bytes".into()))?;
        header.set_sensitive(true);
        Ok(Self {
            token: Arc::from(access_token),
            header,
        })
    }
}

struct CachedTokens {
    credential: AuthCredential,
    tokens: Tokens,
}

impl CachedTokens {
    fn from_tokens(tokens: Tokens) -> Result<Self, ApiError> {
        let credential = AuthCredential::from_access_token(&tokens.access_token)?;
        Ok(Self { credential, tokens })
    }
}

struct TokenState {
    tokens: Option<CachedTokens>,
    loaded: bool,
    /// Incremented on every sign-out/clear so in-flight refreshes or exchanges
    /// never write stale tokens back after signing out.
    sign_out_count: u64,
}

impl TokenState {
    fn new() -> Self {
        Self {
            tokens: None,
            loaded: false,
            sign_out_count: 0,
        }
    }
}

/// Spotify Web API and PKCE sign-in client.
///
/// Cloneable (`Arc` internals), so concurrent tasks automatically share the
/// in-memory token/header cache, single-flight refresh lock, `Retry-After` backoff,
/// `QUOTA_EXCEEDED` circuit breaker, in-flight GET coalescing, and short-TTL cache.
#[derive(Clone)]
pub struct SpotifyClient {
    inner: Arc<ClientInner>,
}

struct ClientInner {
    http: reqwest::Client,
    config: ClientConfig,
    api_base: Url,
    urls: PrebuiltUrls,
    store: Arc<dyn TokenStore>,
    token_state: StdMutex<TokenState>,
    refresh_lock: Mutex<()>,
    retry_after_until: Mutex<Option<Instant>>,
    quota_exceeded_until: StdMutex<Option<Instant>>,
    inflight_gets: Arc<StdMutex<HashMap<String, InflightRx>>>,
    get_cache: StdMutex<HashMap<String, CacheEntry>>,
}

#[derive(Debug, Deserialize)]
struct TokenResponse {
    access_token: String,
    expires_in: u64,
    refresh_token: Option<String>,
    scope: Option<String>,
}

impl SpotifyClient {
    /// Build a new client backed by `store`. Fails if `config.client_id` is empty.
    pub fn new(config: ClientConfig, store: Arc<dyn TokenStore>) -> Result<Self, ApiError> {
        let client_id = config.client_id.trim().to_string();
        if client_id.is_empty() {
            return Err(ApiError::InvalidConfig(
                "client_id is required; supply your own Spotify Developer app client ID".into(),
            ));
        }
        let auth_base = Url::parse(&config.auth_base_url)
            .map_err(|e| ApiError::InvalidConfig(format!("invalid auth_base_url: {e}")))?;
        let api_base = Url::parse(&config.api_base_url)
            .map_err(|e| ApiError::InvalidConfig(format!("invalid api_base_url: {e}")))?;
        let urls = PrebuiltUrls::build(&auth_base, &api_base)?;

        let connect_timeout = DEFAULT_CONNECT_TIMEOUT.min(config.request_timeout);
        let http = reqwest::Client::builder()
            .timeout(config.request_timeout)
            .connect_timeout(connect_timeout)
            .pool_idle_timeout(POOL_IDLE_TIMEOUT)
            .pool_max_idle_per_host(PLAYLIST_MAX_PARALLEL)
            .tcp_nodelay(true)
            .build()
            .map_err(|e| ApiError::InvalidConfig(format!("failed to build HTTP client: {e}")))?;

        let mut normalized = config;
        normalized.client_id = client_id;

        Ok(Self {
            inner: Arc::new(ClientInner {
                http,
                config: normalized,
                api_base,
                urls,
                store,
                token_state: StdMutex::new(TokenState::new()),
                refresh_lock: Mutex::new(()),
                retry_after_until: Mutex::new(None),
                quota_exceeded_until: StdMutex::new(None),
                inflight_gets: Arc::new(StdMutex::new(HashMap::new())),
                get_cache: StdMutex::new(HashMap::new()),
            }),
        })
    }

    pub fn config(&self) -> &ClientConfig {
        &self.inner.config
    }

    /// Clear all cached GET responses.
    pub fn clear_cache(&self) {
        if let Ok(mut cache) = self.inner.get_cache.lock() {
            cache.clear();
        }
    }

    /// Reset the local `QUOTA_EXCEEDED` circuit breaker.
    pub fn clear_quota_pause(&self) {
        if let Ok(mut slot) = self.inner.quota_exceeded_until.lock() {
            *slot = None;
        }
    }

    fn check_quota_breaker(&self) -> Result<(), ApiError> {
        let now = Instant::now();
        if let Ok(mut slot) = self.inner.quota_exceeded_until.lock() {
            if let Some(until) = *slot {
                if until > now {
                    return Err(ApiError::QuotaExceeded(QUOTA_EXCEEDED_MSG.into()));
                }
                *slot = None;
            }
        }
        Ok(())
    }

    fn trip_quota_breaker(&self) {
        let cooldown = self.inner.config.quota_cooldown;
        if cooldown.is_zero() {
            return;
        }
        if let Some(until) = Instant::now().checked_add(cooldown) {
            if let Ok(mut slot) = self.inner.quota_exceeded_until.lock() {
                if slot.is_none_or(|prev| until > prev) {
                    *slot = Some(until);
                }
            }
        }
    }

    /// Force the next token access to re-read from the backing [`TokenStore`].
    pub fn reload_tokens(&self) -> Result<Option<Tokens>, ApiError> {
        let mut state = self
            .inner
            .token_state
            .lock()
            .map_err(|_| ApiError::Store("token cache mutex poisoned".into()))?;
        let loaded = self.inner.store.load()?;
        state.tokens = match loaded.clone() {
            Some(tokens) => Some(CachedTokens::from_tokens(tokens)?),
            None => None,
        };
        state.loaded = true;
        Ok(loaded)
    }

    /// Zero-alloc fast path returning a pre-validated sensitive `HeaderValue`.
    fn read_valid_credential(&self) -> Result<Option<AuthCredential>, ApiError> {
        let mut state = self
            .inner
            .token_state
            .lock()
            .map_err(|_| ApiError::Store("token cache mutex poisoned".into()))?;
        if !state.loaded {
            let loaded = self.inner.store.load()?;
            state.tokens = match loaded {
                Some(tokens) => Some(CachedTokens::from_tokens(tokens)?),
                None => None,
            };
            state.loaded = true;
        }
        Ok(state.tokens.as_ref().and_then(|c| {
            (!c.tokens.is_expired_within(TOKEN_EXPIRY_SKEW)).then(|| c.credential.clone())
        }))
    }

    /// Read cached tokens together with the current sign-out epoch under one lock.
    fn read_cached_tokens_with_epoch(&self) -> Result<(Option<Tokens>, u64), ApiError> {
        let mut state = self
            .inner
            .token_state
            .lock()
            .map_err(|_| ApiError::Store("token cache mutex poisoned".into()))?;
        if !state.loaded {
            let loaded = self.inner.store.load()?;
            state.tokens = match loaded {
                Some(tokens) => Some(CachedTokens::from_tokens(tokens)?),
                None => None,
            };
            state.loaded = true;
        }
        Ok((
            state.tokens.as_ref().map(|c| c.tokens.clone()),
            state.sign_out_count,
        ))
    }

    fn current_sign_out_epoch(&self) -> Result<u64, ApiError> {
        let state = self
            .inner
            .token_state
            .lock()
            .map_err(|_| ApiError::Store("token cache mutex poisoned".into()))?;
        Ok(state.sign_out_count)
    }

    /// Persist tokens only if no sign-out happened since `expected_epoch`.
    /// The epoch check, store write, and cache update all run under the same lock.
    fn write_cached_tokens_if_epoch(
        &self,
        tokens: &Tokens,
        expected_epoch: u64,
    ) -> Result<AuthCredential, ApiError> {
        let cached = CachedTokens::from_tokens(tokens.clone())?;
        let cred = cached.credential.clone();
        let mut state = self
            .inner
            .token_state
            .lock()
            .map_err(|_| ApiError::Store("token cache mutex poisoned".into()))?;
        if state.sign_out_count != expected_epoch {
            return Err(ApiError::AuthRequired(
                "signed out before token update finished; please sign in again".into(),
            ));
        }
        self.inner.store.save(tokens)?;
        state.tokens = Some(cached);
        state.loaded = true;
        Ok(cred)
    }

    fn clear_cached_tokens(&self) -> Result<(), ApiError> {
        let mut state = self
            .inner
            .token_state
            .lock()
            .map_err(|_| ApiError::Store("token cache mutex poisoned".into()))?;
        state.sign_out_count = state.sign_out_count.saturating_add(1);
        state.tokens = None;
        state.loaded = true;
        self.inner.store.clear()
    }

    /// Create a PKCE S256 authorization challenge for the user's browser redirect.
    pub fn prepare_sign_in(&self, redirect_uri: &str) -> Result<AuthChallenge, ApiError> {
        build_auth_challenge(
            &self.inner.config.auth_base_url,
            &self.inner.config.client_id,
            redirect_uri,
            SCOPES,
        )
    }

    /// Exchange an authorization code for access and refresh tokens and store them.
    pub async fn exchange_code(
        &self,
        challenge: &AuthChallenge,
        code: &str,
    ) -> Result<Tokens, ApiError> {
        if code.trim().is_empty() {
            return Err(ApiError::InvalidInput("authorization code is empty".into()));
        }
        let start_epoch = self.current_sign_out_epoch()?;
        let body = url::form_urlencoded::Serializer::new(String::new())
            .append_pair("grant_type", "authorization_code")
            .append_pair("code", code)
            .append_pair("redirect_uri", &challenge.redirect_uri)
            .append_pair("client_id", &self.inner.config.client_id)
            .append_pair("code_verifier", &challenge.code_verifier)
            .finish();

        let resp = self
            .inner
            .http
            .post(&self.inner.urls.token)
            .header(CONTENT_TYPE, "application/x-www-form-urlencoded")
            .body(body)
            .send()
            .await?;

        let status = resp.status();
        let text = resp.text().await?;
        if !status.is_success() {
            return Err(ApiError::PkceError(format!(
                "token exchange failed ({status}): {}",
                parse::extract_error_message(&text)
            )));
        }

        let parsed: TokenResponse =
            serde_json::from_str(&text).map_err(|e| ApiError::Decode(e.to_string()))?;
        if parsed.access_token.trim().is_empty() {
            return Err(ApiError::Decode(
                "token exchange returned empty access_token".into(),
            ));
        }
        let tokens = Tokens {
            access_token: parsed.access_token,
            refresh_token: parsed.refresh_token,
            expires_at_unix_ms: now_unix_ms()
                .saturating_add(parsed.expires_in.saturating_mul(1000)),
            scope: parsed.scope,
        };
        let _ = self.write_cached_tokens_if_epoch(&tokens, start_epoch)?;
        Ok(tokens)
    }

    /// Remove stored tokens, clear cached responses, and reset quota pause.
    pub fn sign_out(&self) -> Result<(), ApiError> {
        self.clear_cache();
        self.clear_quota_pause();
        self.clear_cached_tokens()
    }

    /// Ensure a valid credential is available. Fast path returns a pre-validated
    /// sensitive `HeaderValue` with zero disk I/O and zero string allocations.
    async fn ensure_credential(
        &self,
        failed_token: Option<&str>,
    ) -> Result<AuthCredential, ApiError> {
        if failed_token.is_none() {
            if let Some(cred) = self.read_valid_credential()? {
                return Ok(cred);
            }
        }

        let _guard = self.inner.refresh_lock.lock().await;

        let (current, start_epoch) = self.read_cached_tokens_with_epoch()?;
        let current = current.ok_or_else(|| {
            ApiError::AuthRequired("no saved Spotify session; please sign in".into())
        })?;

        // Another waiter already refreshed the token while we waited for the lock.
        if let Some(bad) = failed_token {
            if current.access_token != bad && !current.is_expired_within(TOKEN_EXPIRY_SKEW) {
                return AuthCredential::from_access_token(&current.access_token);
            }
        } else if !current.is_expired_within(TOKEN_EXPIRY_SKEW) {
            return AuthCredential::from_access_token(&current.access_token);
        }

        let refresh_token = current.refresh_token.clone().ok_or_else(|| {
            let _ = self.clear_cached_tokens();
            ApiError::AuthRequired("session expired and no refresh token is available".into())
        })?;

        let body = url::form_urlencoded::Serializer::new(String::new())
            .append_pair("grant_type", "refresh_token")
            .append_pair("refresh_token", &refresh_token)
            .append_pair("client_id", &self.inner.config.client_id)
            .finish();

        let resp = self
            .inner
            .http
            .post(&self.inner.urls.token)
            .header(CONTENT_TYPE, "application/x-www-form-urlencoded")
            .body(body)
            .send()
            .await?;

        let status = resp.status();
        let retry_header = resp
            .headers()
            .get(RETRY_AFTER)
            .and_then(|v| v.to_str().ok())
            .map(ToOwned::to_owned);
        let text = resp.text().await?;
        if !status.is_success() {
            if status == StatusCode::TOO_MANY_REQUESTS {
                if parse::is_quota_exceeded(&text) {
                    self.trip_quota_breaker();
                    return Err(ApiError::QuotaExceeded(QUOTA_EXCEEDED_MSG.into()));
                }
                let retry_after = parse::parse_retry_after(retry_header.as_deref());
                self.record_retry_after(retry_after).await;
                return Err(ApiError::RateLimited {
                    retry_after,
                    message: parse::extract_error_message(&text),
                });
            }
            if parse::is_invalid_grant(&text) {
                let _ = self.clear_cached_tokens();
                return Err(ApiError::AuthRequired(
                    "Spotify session expired or was revoked; please sign in again".into(),
                ));
            }
            return Err(ApiError::Api {
                status: status.as_u16(),
                message: parse::extract_error_message(&text),
            });
        }

        let parsed: TokenResponse =
            serde_json::from_str(&text).map_err(|e| ApiError::Decode(e.to_string()))?;
        if parsed.access_token.trim().is_empty() {
            return Err(ApiError::Decode(
                "token refresh returned empty access_token".into(),
            ));
        }
        let updated = Tokens {
            access_token: parsed.access_token,
            // Preserve the existing refresh token when Spotify omits a new one.
            refresh_token: parsed.refresh_token.or(current.refresh_token),
            expires_at_unix_ms: now_unix_ms()
                .saturating_add(parsed.expires_in.saturating_mul(1000)),
            scope: parsed.scope.or(current.scope),
        };
        self.write_cached_tokens_if_epoch(&updated, start_epoch)
    }

    async fn record_retry_after(&self, retry_after: Duration) {
        if let Some(until) = Instant::now().checked_add(retry_after) {
            let mut slot = self.inner.retry_after_until.lock().await;
            if slot.is_none_or(|prev| until > prev) {
                *slot = Some(until);
            }
        }
    }

    fn api_url(&self, segments: &[&str]) -> Result<Url, ApiError> {
        join_url(&self.inner.api_base, segments)
    }

    fn cache_get(&self, key: &str) -> Option<CachedBody> {
        if self.inner.config.get_cache_ttl.is_zero() {
            return None;
        }
        let now = Instant::now();
        let mut cache = self.inner.get_cache.lock().ok()?;
        if let Some(entry) = cache.get(key) {
            if entry.expires_at > now {
                return Some(entry.response.clone());
            }
            cache.remove(key);
        }
        None
    }

    fn cache_put(&self, key: String, response: CachedBody) {
        let ttl = self.inner.config.get_cache_ttl;
        let max_entries = self.inner.config.get_cache_max_entries;
        if ttl.is_zero() || max_entries == 0 {
            return;
        }
        let now = Instant::now();
        let Some(expires_at) = now.checked_add(ttl) else {
            return;
        };
        if let Ok(mut cache) = self.inner.get_cache.lock() {
            if cache.len() >= max_entries && !cache.contains_key(&key) {
                cache.retain(|_, v| v.expires_at > now);
                if cache.len() >= max_entries {
                    if let Some(oldest_key) = cache
                        .iter()
                        .min_by_key(|(_, v)| v.inserted_at)
                        .map(|(k, _)| k.clone())
                    {
                        cache.remove(&oldest_key);
                    }
                }
            }
            cache.insert(
                key,
                CacheEntry {
                    expires_at,
                    inserted_at: now,
                    response,
                },
            );
        }
    }

    fn invalidate_playback_cache(&self) {
        if let Ok(mut cache) = self.inner.get_cache.lock() {
            cache.remove(&self.inner.urls.devices);
            cache.remove(&self.inner.urls.queue);
        }
    }

    async fn wait_for_shared_backoff(&self) -> Result<(), ApiError> {
        let maybe_wait = {
            let mut slot = self.inner.retry_after_until.lock().await;
            match *slot {
                Some(until) => {
                    let now = Instant::now();
                    if until > now {
                        Some(until.duration_since(now))
                    } else {
                        *slot = None;
                        None
                    }
                }
                None => None,
            }
        };

        if let Some(wait) = maybe_wait {
            if wait > self.inner.config.max_retry_after {
                return Err(ApiError::RateLimited {
                    retry_after: wait,
                    message: "Spotify rate limit backoff is still active".into(),
                });
            }
            tokio::time::sleep(wait).await;
        }
        Ok(())
    }

    async fn send_authed(
        &self,
        method: Method,
        url: &str,
        json_body: Option<&Value>,
    ) -> Result<Response, ApiError> {
        let mut retried_401 = false;
        let mut retried_429 = false;
        let mut failed_token: Option<Arc<str>> = None;

        loop {
            self.check_quota_breaker()?;
            self.wait_for_shared_backoff().await?;
            let cred = self.ensure_credential(failed_token.as_deref()).await?;

            let mut req = self
                .inner
                .http
                .request(method.clone(), url)
                .header(AUTHORIZATION, cred.header);
            if let Some(body) = json_body {
                req = req.json(body);
            }

            let resp = req.send().await?;
            let status = resp.status();

            if status == StatusCode::UNAUTHORIZED {
                if !retried_401 {
                    retried_401 = true;
                    failed_token = Some(cred.token);
                    continue;
                }
                let text = resp.text().await.unwrap_or_default();
                return Err(ApiError::AuthRequired(parse::extract_error_message(&text)));
            }

            if status == StatusCode::TOO_MANY_REQUESTS {
                let retry_header = resp
                    .headers()
                    .get(RETRY_AFTER)
                    .and_then(|v| v.to_str().ok())
                    .map(ToOwned::to_owned);
                let text = resp.text().await.unwrap_or_default();

                if parse::is_quota_exceeded(&text) {
                    self.trip_quota_breaker();
                    return Err(ApiError::QuotaExceeded(QUOTA_EXCEEDED_MSG.into()));
                }

                let retry_after = parse::parse_retry_after(retry_header.as_deref());
                self.record_retry_after(retry_after).await;

                if !retried_429 && retry_after <= self.inner.config.max_retry_after {
                    retried_429 = true;
                    tokio::time::sleep(retry_after).await;
                    failed_token = None;
                    continue;
                }

                return Err(ApiError::RateLimited {
                    retry_after,
                    message: parse::extract_error_message(&text),
                });
            }

            if !status.is_success() {
                let text = resp.text().await.unwrap_or_default();
                return Err(ApiError::Api {
                    status: status.as_u16(),
                    message: parse::extract_error_message(&text),
                });
            }

            return Ok(resp);
        }
    }

    /// Execute a GET with zero-alloc cache hit, in-flight coalescing, and
    /// transparent follower failover if the leader task is cancelled.
    async fn get_bytes(&self, key: &str, allow_ttl_cache: bool) -> Result<CachedBody, ApiError> {
        loop {
            if allow_ttl_cache {
                if let Some(hit) = self.cache_get(key) {
                    return Ok(hit);
                }
            }

            enum Role {
                Leader(InflightGuard),
                Follower(InflightRx),
            }

            let role = {
                let mut map = self
                    .inner
                    .inflight_gets
                    .lock()
                    .map_err(|_| ApiError::Store("inflight mutex poisoned".into()))?;
                if let Some(rx) = map.get(key) {
                    Role::Follower(rx.clone())
                } else {
                    let key_owned = key.to_string();
                    let (tx, rx) = watch::channel(None);
                    map.insert(key_owned.clone(), rx);
                    Role::Leader(InflightGuard {
                        map: self.inner.inflight_gets.clone(),
                        key: key_owned,
                        tx,
                        completed: false,
                    })
                }
            };

            match role {
                Role::Follower(mut rx) => {
                    let outcome = loop {
                        if let Some(val) = rx.borrow().clone() {
                            break val;
                        }
                        if rx.changed().await.is_err() {
                            break InflightOutcome::Cancelled;
                        }
                    };
                    match outcome {
                        InflightOutcome::Done(result) => {
                            return result.map_err(SharedError::into_api)
                        }
                        // Leader was aborted/cancelled; re-enter loop so this waiter can take over.
                        InflightOutcome::Cancelled => continue,
                    }
                }
                Role::Leader(guard) => {
                    let outcome = async {
                        let resp = self.send_authed(Method::GET, key, None).await?;
                        let status = resp.status().as_u16();
                        let body = if status == StatusCode::NO_CONTENT.as_u16() {
                            Bytes::new()
                        } else {
                            resp.bytes().await?
                        };
                        Ok::<CachedBody, ApiError>(CachedBody { status, body })
                    }
                    .await;

                    match outcome {
                        Ok(cached) => {
                            if allow_ttl_cache {
                                self.cache_put(guard.key.clone(), cached.clone());
                            }
                            guard.finish(Ok(cached.clone()));
                            return Ok(cached);
                        }
                        Err(err) => {
                            guard.finish(Err(SharedError::from_api(&err)));
                            return Err(err);
                        }
                    }
                }
            }
        }
    }

    async fn send_empty(
        &self,
        method: Method,
        url: &str,
        body: Option<Value>,
    ) -> Result<(), ApiError> {
        let _ = self.send_authed(method, url, body.as_ref()).await?;
        self.invalidate_playback_cache();
        Ok(())
    }

    /// `GET /search?q=<query>&type=track&limit=10`.
    pub async fn search(&self, query: &str) -> Result<Vec<Song>, ApiError> {
        let trimmed = query.trim();
        if trimmed.is_empty() {
            return Ok(Vec::new());
        }
        let mut url = self.api_url(&["search"])?;
        url.query_pairs_mut()
            .append_pair("q", trimmed)
            .append_pair("type", "track")
            .append_pair("limit", "10");
        let resp = self.get_bytes(url.as_str(), true).await?;
        parse::decode_search_tracks(&resp.body).map_err(|e| ApiError::Decode(e.to_string()))
    }

    /// `GET /me/player/recently-played?limit=50`, de-duplicated by track title.
    pub async fn recent(&self) -> Result<Vec<Song>, ApiError> {
        let resp = self.get_bytes(&self.inner.urls.recent, true).await?;
        parse::decode_recent_tracks(&resp.body).map_err(|e| ApiError::Decode(e.to_string()))
    }

    /// `GET /me/tracks?limit=50&offset=<offset>`.
    pub async fn liked(&self, offset: u32) -> Result<Page<Song>, ApiError> {
        let url = format!("{}{offset}", self.inner.urls.liked_prefix);
        let resp = self.get_bytes(&url, true).await?;
        let (items, more) =
            parse::decode_paged_tracks(&resp.body).map_err(|e| ApiError::Decode(e.to_string()))?;
        Ok(Page { items, more })
    }

    /// `GET /me/playlists?limit=50&offset=<offset>`, fetching remaining pages with up to 4 parallel requests.
    /// Aborts remaining queued pages immediately if any page fails, and places pages directly without sorting.
    pub async fn playlists(&self) -> Result<Vec<Song>, ApiError> {
        let first = self.fetch_playlist_page(0).await?;
        let total = first.total;
        if total <= PLAYLIST_PAGE_SIZE {
            return Ok(first.items);
        }

        let num_pages = (total as usize).div_ceil(PLAYLIST_PAGE_SIZE as usize);
        let mut slots: Vec<Option<Vec<Song>>> = vec![None; num_pages];
        slots[0] = Some(first.items);

        let sem = Arc::new(Semaphore::new(PLAYLIST_MAX_PARALLEL));
        let abort = Arc::new(AtomicBool::new(false));
        let mut join_set = JoinSet::new();
        let mut offset = PLAYLIST_PAGE_SIZE;
        while offset < total {
            let client = self.clone();
            let permit = sem.clone();
            let abort_flag = abort.clone();
            join_set.spawn(async move {
                let _acquired = permit
                    .acquire_owned()
                    .await
                    .map_err(|_| ApiError::Store("semaphore closed".into()))?;
                if abort_flag.load(Ordering::Acquire) {
                    return Err(ApiError::Http("playlist fetch aborted after error".into()));
                }
                let page = client.fetch_playlist_page(offset).await;
                if page.is_err() {
                    abort_flag.store(true, Ordering::Release);
                }
                let page = page?;
                Ok::<(usize, Vec<Song>), ApiError>((
                    (offset / PLAYLIST_PAGE_SIZE) as usize,
                    page.items,
                ))
            });
            offset = offset.saturating_add(PLAYLIST_PAGE_SIZE);
        }

        let mut first_err = None;
        while let Some(joined) = join_set.join_next().await {
            match joined {
                Ok(Ok((idx, items))) => {
                    if idx < slots.len() {
                        slots[idx] = Some(items);
                    }
                }
                Ok(Err(err)) => {
                    abort.store(true, Ordering::Release);
                    if first_err.is_none() {
                        first_err = Some(err);
                    }
                }
                Err(join_err) => {
                    abort.store(true, Ordering::Release);
                    if first_err.is_none() {
                        first_err = Some(ApiError::Http(format!("task failed: {join_err}")));
                    }
                }
            }
        }
        if let Some(err) = first_err {
            return Err(err);
        }

        let mut out = Vec::with_capacity(total as usize);
        for items in slots.into_iter().flatten() {
            out.extend(items);
        }
        Ok(out)
    }

    async fn fetch_playlist_page(&self, offset: u32) -> Result<PlaylistPage, ApiError> {
        let url = format!("{}{offset}", self.inner.urls.playlists_prefix);
        let resp = self.get_bytes(&url, true).await?;
        let (items, total) =
            parse::decode_playlist_page(&resp.body).map_err(|e| ApiError::Decode(e.to_string()))?;
        Ok(PlaylistPage { items, total })
    }

    /// `GET /playlists/{id}/items?limit=50&offset=<offset>` (uses `/items` per Feb 2026 API migration).
    pub async fn playlist_items(
        &self,
        playlist_id: &str,
        offset: u32,
    ) -> Result<Page<Song>, ApiError> {
        let id = Song::bare_id(playlist_id.trim());
        if id.is_empty() {
            return Err(ApiError::InvalidInput("playlist_id is empty".into()));
        }
        let mut url = self.api_url(&["playlists", id, "items"])?;
        url.query_pairs_mut()
            .append_pair("limit", "50")
            .append_pair("offset", &offset.to_string());
        let resp = self.get_bytes(url.as_str(), true).await?;
        let (items, more) =
            parse::decode_paged_tracks(&resp.body).map_err(|e| ApiError::Decode(e.to_string()))?;
        Ok(Page { items, more })
    }

    /// `GET /me/player/devices`.
    pub async fn devices(&self) -> Result<Vec<Device>, ApiError> {
        let resp = self.get_bytes(&self.inner.urls.devices, true).await?;
        parse::decode_devices(&resp.body).map_err(|e| ApiError::Decode(e.to_string()))
    }

    /// `GET /me/player?additional_types=track,episode`. Returns `Ok(None)` on `204 No Content`.
    /// Coalesces simultaneous in-flight requests but does not serve stale TTL-cached state.
    pub async fn playback_state(&self) -> Result<Option<RemotePlaybackState>, ApiError> {
        let resp = self
            .get_bytes(&self.inner.urls.playback_state, false)
            .await?;
        if resp.status == StatusCode::NO_CONTENT.as_u16()
            || resp.body.iter().all(u8::is_ascii_whitespace)
        {
            return Ok(None);
        }
        let (state, device) = parse::decode_playback_state(&resp.body)
            .map_err(|e| ApiError::Decode(e.to_string()))?;
        Ok(Some(RemotePlaybackState { state, device }))
    }

    /// `GET /me/player/queue`.
    pub async fn queue(&self) -> Result<Vec<Song>, ApiError> {
        let resp = self.get_bytes(&self.inner.urls.queue, true).await?;
        parse::decode_queue(&resp.body).map_err(|e| ApiError::Decode(e.to_string()))
    }

    /// `PUT /me/player` with `{"device_ids": [device_id], "play": false}`.
    pub async fn select_device(&self, device_id: &str) -> Result<(), ApiError> {
        let id = device_id.trim();
        if id.is_empty() {
            return Err(ApiError::InvalidInput("device_id is empty".into()));
        }
        let body = json!({ "device_ids": [id], "play": false });
        self.send_empty(Method::PUT, &self.inner.urls.me_player, Some(body))
            .await
    }

    /// Start multiple tracks on a target device via `PUT /me/player/play`.
    pub async fn play_tracks(
        &self,
        device_id: Option<&str>,
        track_ids_or_uris: &[String],
    ) -> Result<(), ApiError> {
        if track_ids_or_uris.is_empty() {
            return Err(ApiError::InvalidInput(
                "track list must not be empty".into(),
            ));
        }
        let uris: Vec<String> = track_ids_or_uris
            .iter()
            .map(|t| parse::track_uri(t))
            .collect();
        let url = with_device_id(&self.inner.urls.play, device_id)?;
        self.send_empty(Method::PUT, url.as_ref(), Some(json!({ "uris": uris })))
            .await
    }

    /// Start a playlist context on a target device via `PUT /me/player/play`.
    pub async fn play_playlist(
        &self,
        device_id: Option<&str>,
        playlist_id_or_uri: &str,
    ) -> Result<(), ApiError> {
        let url = with_device_id(&self.inner.urls.play, device_id)?;
        let uri = parse::playlist_uri(playlist_id_or_uri);
        self.send_empty(
            Method::PUT,
            url.as_ref(),
            Some(json!({ "context_uri": uri })),
        )
        .await
    }

    /// `PUT /me/player/play` (resume current playback).
    pub async fn resume(&self, device_id: Option<&str>) -> Result<(), ApiError> {
        let url = with_device_id(&self.inner.urls.play, device_id)?;
        self.send_empty(Method::PUT, url.as_ref(), None).await
    }

    /// `PUT /me/player/pause`.
    pub async fn pause(&self, device_id: Option<&str>) -> Result<(), ApiError> {
        let url = with_device_id(&self.inner.urls.pause, device_id)?;
        self.send_empty(Method::PUT, url.as_ref(), None).await
    }

    /// `POST /me/player/next`.
    pub async fn next(&self, device_id: Option<&str>) -> Result<(), ApiError> {
        let url = with_device_id(&self.inner.urls.next, device_id)?;
        self.send_empty(Method::POST, url.as_ref(), None).await
    }

    /// `POST /me/player/previous`.
    pub async fn previous(&self, device_id: Option<&str>) -> Result<(), ApiError> {
        let url = with_device_id(&self.inner.urls.previous, device_id)?;
        self.send_empty(Method::POST, url.as_ref(), None).await
    }

    /// `PUT /me/player/seek?position_ms=<ms>`.
    pub async fn seek(&self, position_ms: u64, device_id: Option<&str>) -> Result<(), ApiError> {
        let base = format!("{}{position_ms}", self.inner.urls.seek_prefix);
        let url = with_device_id(&base, device_id)?;
        self.send_empty(Method::PUT, url.as_ref(), None).await
    }

    /// `PUT /me/player/volume?volume_percent=<0..=100>`.
    pub async fn set_volume(&self, volume: u8, device_id: Option<&str>) -> Result<(), ApiError> {
        let clamped = volume.min(100);
        let base = format!("{}{clamped}", self.inner.urls.volume_prefix);
        let url = with_device_id(&base, device_id)?;
        self.send_empty(Method::PUT, url.as_ref(), None).await
    }

    /// `PUT /me/player/shuffle?state=<true|false>`.
    pub async fn set_shuffle(
        &self,
        enabled: bool,
        device_id: Option<&str>,
    ) -> Result<(), ApiError> {
        let mut url = self.api_url(&["me", "player", "shuffle"])?;
        url.query_pairs_mut()
            .append_pair("state", if enabled { "true" } else { "false" });
        append_device_id(&mut url, device_id);
        self.send_empty(Method::PUT, url.as_str(), None).await
    }

    /// `PUT /me/player/repeat?state=<off|context|track>`.
    pub async fn set_repeat(
        &self,
        mode: RepeatMode,
        device_id: Option<&str>,
    ) -> Result<(), ApiError> {
        let mut url = self.api_url(&["me", "player", "repeat"])?;
        url.query_pairs_mut().append_pair("state", mode.as_str());
        append_device_id(&mut url, device_id);
        self.send_empty(Method::PUT, url.as_str(), None).await
    }

    /// `POST /me/player/queue?uri=<spotify:track:...>`.
    pub async fn add_to_queue(
        &self,
        track_id_or_uri: &str,
        device_id: Option<&str>,
    ) -> Result<(), ApiError> {
        let mut url = self.api_url(&["me", "player", "queue"])?;
        url.query_pairs_mut()
            .append_pair("uri", &parse::track_uri(track_id_or_uri));
        append_device_id(&mut url, device_id);
        self.send_empty(Method::POST, url.as_str(), None).await
    }

    /// Dispatch a shared [`Command`] over the Spotify Web API.
    pub async fn send_command(
        &self,
        cmd: &Command,
        device_id: Option<&str>,
    ) -> Result<(), ApiError> {
        match cmd {
            Command::Play => self.resume(device_id).await,
            Command::Pause => self.pause(device_id).await,
            Command::Toggle => Err(ApiError::InvalidInput(
                "Toggle requires current playback state; send Play or Pause".into(),
            )),
            Command::Next => self.next(device_id).await,
            Command::Previous => self.previous(device_id).await,
            Command::PlayTrack(id) => self.play_tracks(device_id, std::slice::from_ref(id)).await,
            Command::PlayTracks(ids) => self.play_tracks(device_id, ids).await,
            Command::PlayPlaylist(id) => self.play_playlist(device_id, id).await,
            Command::Seek { position_ms } => self.seek(*position_ms, device_id).await,
            Command::SetVolume(vol) => self.set_volume(*vol, device_id).await,
            Command::SetShuffle(enabled) => self.set_shuffle(*enabled, device_id).await,
            Command::SetRepeat(mode) => self.set_repeat(*mode, device_id).await,
            Command::AddToQueue(id) => self.add_to_queue(id, device_id).await,
            Command::Activate => Err(ApiError::InvalidInput(
                "Activate applies only to the local Soloist player".into(),
            )),
            Command::SelectDevice(id) => self.select_device(id).await,
        }
    }
}

struct PlaylistPage {
    items: Vec<Song>,
    total: u32,
}

fn join_url(base: &Url, segments: &[&str]) -> Result<Url, ApiError> {
    let mut url = base.clone();
    {
        let mut path = url
            .path_segments_mut()
            .map_err(|_| ApiError::InvalidConfig(format!("URL {base} cannot be a base")))?;
        path.pop_if_empty();
        for seg in segments {
            path.push(seg);
        }
    }
    Ok(url)
}

fn with_device_id<'a>(
    base: &'a str,
    device_id: Option<&str>,
) -> Result<std::borrow::Cow<'a, str>, ApiError> {
    match device_id.map(str::trim).filter(|s| !s.is_empty()) {
        None => Ok(std::borrow::Cow::Borrowed(base)),
        Some(id) => {
            let mut url = Url::parse(base)
                .map_err(|e| ApiError::InvalidConfig(format!("invalid URL {base}: {e}")))?;
            url.query_pairs_mut().append_pair("device_id", id);
            Ok(std::borrow::Cow::Owned(url.into()))
        }
    }
}

fn append_device_id(url: &mut Url, device_id: Option<&str>) {
    if let Some(id) = device_id.map(str::trim).filter(|s| !s.is_empty()) {
        url.query_pairs_mut().append_pair("device_id", id);
    }
}
