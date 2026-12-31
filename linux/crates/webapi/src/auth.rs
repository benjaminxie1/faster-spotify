//! PKCE sign-in, loopback redirect handling, and token storage.
//!
//! Each user supplies their own Spotify Developer client ID. No shared client ID
//! is embedded anywhere in this crate.

use std::net::{IpAddr, SocketAddr};
use std::path::PathBuf;
use std::sync::Mutex;
use std::time::{Duration, SystemTime, UNIX_EPOCH};

use base64::engine::general_purpose::URL_SAFE_NO_PAD;
use base64::Engine as _;
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};
use tokio::io::{AsyncReadExt, AsyncWriteExt};
use tokio::net::TcpListener;
use url::Url;

use crate::error::ApiError;
use crate::platform;

/// Exact 7 scopes.
/// Does not request `app-remote-control`, `streaming`, or any write-library scopes.
pub const SCOPES: &[&str] = &[
    "user-read-playback-state",
    "user-modify-playback-state",
    "user-read-currently-playing",
    "playlist-read-private",
    "playlist-read-collaborative",
    "user-read-recently-played",
    "user-library-read",
];

/// Saved OAuth tokens.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct Tokens {
    pub access_token: String,
    pub refresh_token: Option<String>,
    /// Unix timestamp in milliseconds when `access_token` expires.
    pub expires_at_unix_ms: u64,
    pub scope: Option<String>,
}

impl Tokens {
    /// Return true when the access token is expired or within `skew` of expiring.
    pub fn is_expired_within(&self, skew: Duration) -> bool {
        let now = now_unix_ms();
        let threshold = now.saturating_add(skew.as_millis() as u64);
        self.expires_at_unix_ms <= threshold
    }
}

pub(crate) fn now_unix_ms() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_millis() as u64)
        .unwrap_or(0)
}

/// Pluggable token storage (Secret Service / DPAPI / Keychain can implement this later).
pub trait TokenStore: Send + Sync {
    fn load(&self) -> Result<Option<Tokens>, ApiError>;
    fn save(&self, tokens: &Tokens) -> Result<(), ApiError>;
    fn clear(&self) -> Result<(), ApiError>;
}

/// In-memory token store for tests or ephemeral sessions.
#[derive(Debug, Default)]
pub struct MemoryTokenStore {
    inner: Mutex<Option<Tokens>>,
}

impl MemoryTokenStore {
    pub fn new(initial: Option<Tokens>) -> Self {
        Self {
            inner: Mutex::new(initial),
        }
    }
}

impl TokenStore for MemoryTokenStore {
    fn load(&self) -> Result<Option<Tokens>, ApiError> {
        let guard = self
            .inner
            .lock()
            .map_err(|_| ApiError::Store("token mutex poisoned".into()))?;
        Ok(guard.clone())
    }

    fn save(&self, tokens: &Tokens) -> Result<(), ApiError> {
        let mut guard = self
            .inner
            .lock()
            .map_err(|_| ApiError::Store("token mutex poisoned".into()))?;
        *guard = Some(tokens.clone());
        Ok(())
    }

    fn clear(&self) -> Result<(), ApiError> {
        let mut guard = self
            .inner
            .lock()
            .map_err(|_| ApiError::Store("token mutex poisoned".into()))?;
        *guard = None;
        Ok(())
    }
}

/// File-backed JSON token store using atomic `0o600` writes on Unix.
#[derive(Debug, Clone)]
pub struct FileTokenStore {
    path: PathBuf,
}

impl FileTokenStore {
    pub fn new(path: impl Into<PathBuf>) -> Self {
        Self { path: path.into() }
    }

    pub fn path(&self) -> &std::path::Path {
        &self.path
    }
}

impl TokenStore for FileTokenStore {
    fn load(&self) -> Result<Option<Tokens>, ApiError> {
        match std::fs::read(&self.path) {
            Ok(bytes) => {
                let tokens: Tokens = serde_json::from_slice(&bytes)
                    .map_err(|e| ApiError::Store(format!("corrupt token file: {e}")))?;
                Ok(Some(tokens))
            }
            Err(err) if err.kind() == std::io::ErrorKind::NotFound => Ok(None),
            Err(err) => Err(ApiError::Store(format!("failed to read token file: {err}"))),
        }
    }

    fn save(&self, tokens: &Tokens) -> Result<(), ApiError> {
        let bytes = serde_json::to_vec(tokens)
            .map_err(|e| ApiError::Store(format!("failed to serialize tokens: {e}")))?;
        platform::write_secret_file(&self.path, &bytes)
            .map_err(|e| ApiError::Store(format!("failed to write token file: {e}")))
    }

    fn clear(&self) -> Result<(), ApiError> {
        match std::fs::remove_file(&self.path) {
            Ok(()) => Ok(()),
            Err(err) if err.kind() == std::io::ErrorKind::NotFound => Ok(()),
            Err(err) => Err(ApiError::Store(format!(
                "failed to remove token file: {err}"
            ))),
        }
    }
}

/// PKCE authorization request state kept while the user completes sign-in.
#[derive(Debug, Clone)]
pub struct AuthChallenge {
    pub authorize_url: String,
    pub state: String,
    pub code_verifier: String,
    pub redirect_uri: String,
}

/// Authorization code and state extracted from the loopback redirect callback.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct LoopbackCallback {
    pub code: String,
    pub state: String,
}

/// Generate a cryptographically random PKCE verifier (43–128 URL-safe characters).
pub fn generate_code_verifier() -> Result<String, ApiError> {
    let mut bytes = [0u8; 48];
    getrandom::getrandom(&mut bytes)
        .map_err(|e| ApiError::PkceError(format!("RNG failed: {e}")))?;
    Ok(URL_SAFE_NO_PAD.encode(bytes))
}

/// Compute the S256 PKCE code challenge for `verifier`.
pub fn code_challenge_s256(verifier: &str) -> String {
    let digest = Sha256::digest(verifier.as_bytes());
    URL_SAFE_NO_PAD.encode(digest)
}

/// Generate a cryptographically random OAuth `state` parameter.
pub fn generate_state() -> Result<String, ApiError> {
    let mut bytes = [0u8; 24];
    getrandom::getrandom(&mut bytes)
        .map_err(|e| ApiError::PkceError(format!("RNG failed: {e}")))?;
    Ok(URL_SAFE_NO_PAD.encode(bytes))
}

/// Constant-time string comparison for OAuth `state` checks.
pub fn constant_time_eq(a: &str, b: &str) -> bool {
    let ab = a.as_bytes();
    let bb = b.as_bytes();
    if ab.len() != bb.len() {
        return false;
    }
    let mut diff = 0u8;
    for (&x, &y) in ab.iter().zip(bb.iter()) {
        diff |= x ^ y;
    }
    diff == 0
}

/// Validate that a redirect URI uses HTTP loopback IP (`127.0.0.1` or `[::1]`) with an explicit port.
/// Spotify rejects `localhost` for loopback HTTP redirects.
pub fn validate_redirect_uri(redirect_uri: &str) -> Result<Url, ApiError> {
    let url = Url::parse(redirect_uri)
        .map_err(|e| ApiError::InvalidConfig(format!("bad redirect URI: {e}")))?;
    if url.scheme() != "http" {
        return Err(ApiError::InvalidConfig(
            "redirect URI must use http scheme on loopback IP".into(),
        ));
    }
    let host = url
        .host_str()
        .ok_or_else(|| ApiError::InvalidConfig("redirect URI missing host".into()))?;
    let is_loopback_ip = host
        .trim_matches(['[', ']'])
        .parse::<IpAddr>()
        .map(|ip| ip.is_loopback())
        .unwrap_or(false);
    if !is_loopback_ip {
        return Err(ApiError::InvalidConfig(
            "redirect URI must use 127.0.0.1 or [::1], not localhost or a hostname".into(),
        ));
    }
    if url.port().is_none() {
        return Err(ApiError::InvalidConfig(
            "redirect URI must include an explicit port".into(),
        ));
    }
    Ok(url)
}

/// Build a PKCE `S256` authorization URL and challenge state.
pub fn build_auth_challenge(
    auth_base_url: &str,
    client_id: &str,
    redirect_uri: &str,
    scopes: &[&str],
) -> Result<AuthChallenge, ApiError> {
    let client_id = client_id.trim();
    if client_id.is_empty() {
        return Err(ApiError::InvalidConfig(
            "client_id is required; supply your own Spotify Developer app client ID".into(),
        ));
    }
    validate_redirect_uri(redirect_uri)?;

    let verifier = generate_code_verifier()?;
    let challenge = code_challenge_s256(&verifier);
    let state = generate_state()?;
    let scope_str = scopes.join(" ");

    let mut url = Url::parse(auth_base_url)
        .map_err(|e| ApiError::InvalidConfig(format!("bad auth_base_url: {e}")))?;
    {
        let mut segs = url
            .path_segments_mut()
            .map_err(|_| ApiError::InvalidConfig("auth_base_url cannot be a base".into()))?;
        segs.pop_if_empty();
        segs.push("authorize");
    }
    url.query_pairs_mut()
        .append_pair("response_type", "code")
        .append_pair("client_id", client_id)
        .append_pair("scope", &scope_str)
        .append_pair("redirect_uri", redirect_uri)
        .append_pair("code_challenge_method", "S256")
        .append_pair("code_challenge", &challenge)
        .append_pair("state", &state);

    Ok(AuthChallenge {
        authorize_url: url.into(),
        state,
        code_verifier: verifier,
        redirect_uri: redirect_uri.to_string(),
    })
}

/// Loopback TCP listener bound to `127.0.0.1:<port>` for catching the OAuth redirect.
pub struct LoopbackListener {
    listener: TcpListener,
    port: u16,
    path: String,
    redirect_uri: String,
}

impl LoopbackListener {
    /// Bind on `127.0.0.1:<port>` (pass `0` for an ephemeral free port).
    pub async fn bind(port: u16, path: &str) -> Result<Self, ApiError> {
        let addr = SocketAddr::from(([127, 0, 0, 1], port));
        let listener = TcpListener::bind(addr).await?;
        let bound_port = listener.local_addr()?.port();
        let normalized_path = if path.starts_with('/') {
            path.to_string()
        } else {
            format!("/{path}")
        };
        let redirect_uri = format!("http://127.0.0.1:{bound_port}{normalized_path}");
        Ok(Self {
            listener,
            port: bound_port,
            path: normalized_path,
            redirect_uri,
        })
    }

    pub fn port(&self) -> u16 {
        self.port
    }

    pub fn redirect_uri(&self) -> &str {
        &self.redirect_uri
    }

    /// Wait for the OAuth callback on this listener's path within `timeout`.
    /// Each accepted connection runs in its own task with a 2 s limit so an idle
    /// browser preconnect socket never blocks the real callback. Unrelated paths
    /// (for example `/favicon.ico`) receive `404` and are skipped.
    pub async fn wait_for_callback(
        self,
        expected_state: &str,
        timeout: Duration,
    ) -> Result<LoopbackCallback, ApiError> {
        const PER_CONN_TIMEOUT: Duration = Duration::from_secs(2);

        let deadline = tokio::time::Instant::now() + timeout;
        let expected_state: std::sync::Arc<str> = std::sync::Arc::from(expected_state);
        let expected_path: std::sync::Arc<str> = std::sync::Arc::from(self.path.as_str());
        let (done_tx, mut done_rx) =
            tokio::sync::mpsc::channel::<Result<LoopbackCallback, ApiError>>(1);

        loop {
            let remaining = deadline.saturating_duration_since(tokio::time::Instant::now());
            if remaining.is_zero() {
                return Err(ApiError::Timeout);
            }

            tokio::select! {
                res = done_rx.recv() => {
                    match res {
                        Some(outcome) => return outcome,
                        None => return Err(ApiError::Timeout),
                    }
                }
                accept_res = tokio::time::timeout(remaining, self.listener.accept()) => {
                    let (mut stream, _) = accept_res.map_err(|_| ApiError::Timeout)??;
                    let state_ref = expected_state.clone();
                    let path_ref = expected_path.clone();
                    let tx = done_tx.clone();
                    let conn_limit = PER_CONN_TIMEOUT.min(
                        deadline.saturating_duration_since(tokio::time::Instant::now()),
                    );

                    tokio::spawn(async move {
                        let conn_deadline = tokio::time::Instant::now() + conn_limit;
                        let mut buf = Vec::with_capacity(1024);
                        let mut chunk = [0u8; 1024];
                        loop {
                            let left =
                                conn_deadline.saturating_duration_since(tokio::time::Instant::now());
                            if left.is_zero() {
                                return;
                            }
                            match tokio::time::timeout(left, stream.read(&mut chunk)).await {
                                Ok(Ok(0)) => break,
                                Ok(Ok(n)) => {
                                    buf.extend_from_slice(&chunk[..n]);
                                    if buf.windows(4).any(|w| w == b"\r\n\r\n")
                                        || buf.len() >= 16_384
                                    {
                                        break;
                                    }
                                }
                                Ok(Err(_)) | Err(_) => return,
                            }
                        }
                        if buf.is_empty() {
                            return;
                        }

                        let Ok(request) = std::str::from_utf8(&buf) else {
                            send_html(
                                &mut stream,
                                "400 Bad Request",
                                "<!doctype html><html><body><h1>Invalid request</h1></body></html>",
                            )
                            .await;
                            return;
                        };

                        // Ignore unrelated requests such as `/favicon.ico`.
                        if !callback_path_matches(request, &path_ref) {
                            send_html(
                                &mut stream,
                                "404 Not Found",
                                "<!doctype html><html><body>Not found</body></html>",
                            )
                            .await;
                            return;
                        }

                        let parsed = parse_callback_request(request, &state_ref);
                        let (status_line, body) = match &parsed {
                            Ok(_) => (
                                "200 OK",
                                "<!doctype html><html><body><h1>Sign-in complete</h1><p>You can close this tab and return to the app.</p></body></html>",
                            ),
                            Err(_) => (
                                "400 Bad Request",
                                "<!doctype html><html><body><h1>Sign-in failed</h1><p>Please return to the app and try again.</p></body></html>",
                            ),
                        };
                        send_html(&mut stream, status_line, body).await;
                        let _ = tx.send(parsed).await;
                    });
                }
            }
        }
    }
}

async fn send_html(stream: &mut tokio::net::TcpStream, status_line: &str, body: &str) {
    let response = format!(
        "HTTP/1.1 {status_line}\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{body}",
        body.len()
    );
    let _ = stream.write_all(response.as_bytes()).await;
    let _ = stream.shutdown().await;
}

fn callback_path_matches(request: &str, expected_path: &str) -> bool {
    let Some(target) = request
        .lines()
        .next()
        .and_then(|l| l.split_whitespace().nth(1))
    else {
        return false;
    };
    Url::parse(&format!("http://127.0.0.1{target}"))
        .map(|u| u.path() == expected_path)
        .unwrap_or(false)
}

/// Parse the first line of an HTTP GET callback request and validate OAuth `state`.
pub fn parse_callback_request(
    request: &str,
    expected_state: &str,
) -> Result<LoopbackCallback, ApiError> {
    let first_line = request
        .lines()
        .next()
        .ok_or_else(|| ApiError::PkceError("empty callback request".into()))?;
    let mut parts = first_line.split_whitespace();
    let method = parts
        .next()
        .ok_or_else(|| ApiError::PkceError("missing HTTP method".into()))?;
    let target = parts
        .next()
        .ok_or_else(|| ApiError::PkceError("missing request target".into()))?;
    if method != "GET" {
        return Err(ApiError::PkceError(format!(
            "expected GET callback, got {method}"
        )));
    }

    let url = Url::parse(&format!("http://127.0.0.1{target}"))
        .map_err(|e| ApiError::PkceError(format!("invalid callback URL: {e}")))?;
    let mut code = None;
    let mut state = None;
    let mut error = None;
    for (k, v) in url.query_pairs() {
        match k.as_ref() {
            "code" => code = Some(v.into_owned()),
            "state" => state = Some(v.into_owned()),
            "error" => error = Some(v.into_owned()),
            _ => {}
        }
    }

    if let Some(err) = error {
        return Err(ApiError::PkceError(format!("authorization denied: {err}")));
    }
    let state = state.ok_or_else(|| ApiError::PkceError("missing state in callback".into()))?;
    if !constant_time_eq(&state, expected_state) {
        return Err(ApiError::PkceError("OAuth state mismatch".into()));
    }
    let code = code.ok_or_else(|| ApiError::PkceError("missing code in callback".into()))?;
    if code.is_empty() {
        return Err(ApiError::PkceError("empty authorization code".into()));
    }

    Ok(LoopbackCallback { code, state })
}
