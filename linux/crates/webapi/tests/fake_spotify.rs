//! Integration tests driving `needle-webapi` against `linux/fakes/fake-spotify.py`.
//!
//! No real Spotify servers, credentials, tokens, or network access are used.

use std::io::{BufRead, BufReader};
use std::path::PathBuf;
use std::process::{Child, Command as ProcessCommand, Stdio};
use std::sync::Arc;
use std::time::{Duration, SystemTime, UNIX_EPOCH};

use needle_model::{Command, RepeatMode};
use needle_webapi::{
    parse_callback_request, validate_redirect_uri, ApiError, ClientConfig, FileTokenStore,
    LoopbackListener, MemoryTokenStore, SpotifyClient, TokenStore, Tokens, SCOPES,
};
use serde_json::{json, Value};
use tokio::io::{AsyncReadExt, AsyncWriteExt};
use tokio::net::TcpStream;

struct FakeServer {
    child: Child,
    base_url: String,
    http: reqwest::Client,
}

impl FakeServer {
    fn start() -> Self {
        let script = PathBuf::from(env!("CARGO_MANIFEST_DIR"))
            .join("..")
            .join("..")
            .join("fakes")
            .join("fake-spotify.py");
        assert!(
            script.exists(),
            "missing fake server at {}",
            script.display()
        );

        let python = if cfg!(windows) { "python" } else { "python3" };
        let mut child = ProcessCommand::new(python)
            .arg(&script)
            .arg("--port")
            .arg("0")
            .stdout(Stdio::piped())
            .stderr(Stdio::inherit())
            .spawn()
            .expect("failed to spawn fake-spotify.py");

        let stdout = child.stdout.take().expect("missing stdout");
        let mut line = String::new();
        BufReader::new(stdout)
            .read_line(&mut line)
            .expect("failed to read port from fake-spotify.py");
        let port: u16 = line.trim().parse().expect("invalid port");

        Self {
            child,
            base_url: format!("http://127.0.0.1:{port}"),
            http: reqwest::Client::builder()
                .redirect(reqwest::redirect::Policy::none())
                .timeout(Duration::from_secs(5))
                .build()
                .unwrap(),
        }
    }

    async fn configure(&self, patch: Value) {
        let resp = self
            .http
            .post(format!("{}/_fake/config", self.base_url))
            .json(&patch)
            .send()
            .await
            .expect("config request failed");
        assert!(resp.status().is_success());
    }

    async fn requests(&self) -> (Vec<Value>, u64) {
        let val: Value = self
            .http
            .get(format!("{}/_fake/requests", self.base_url))
            .send()
            .await
            .expect("requests log failed")
            .json()
            .await
            .expect("bad requests json");
        let list = val["requests"].as_array().cloned().unwrap_or_default();
        let max_c = val["max_playlist_concurrency"].as_u64().unwrap_or(0);
        (list, max_c)
    }

    fn client(&self, store: Arc<dyn TokenStore>) -> SpotifyClient {
        let cfg = ClientConfig {
            client_id: "test-user-client-id".into(),
            auth_base_url: self.base_url.clone(),
            api_base_url: format!("{}/v1", self.base_url),
            request_timeout: Duration::from_secs(5),
            max_retry_after: Duration::from_secs(3),
            get_cache_ttl: Duration::from_secs(1),
            get_cache_max_entries: 32,
            quota_cooldown: Duration::from_secs(60),
        };
        SpotifyClient::new(cfg, store).expect("client build failed")
    }
}

impl Drop for FakeServer {
    fn drop(&mut self) {
        let _ = self.child.kill();
        let _ = self.child.wait();
    }
}

fn future_ms(secs: u64) -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap()
        .as_millis() as u64
        + secs * 1000
}

fn seeded_store(
    access: &str,
    refresh: Option<&str>,
    expires_at_unix_ms: u64,
) -> Arc<MemoryTokenStore> {
    Arc::new(MemoryTokenStore::new(Some(Tokens {
        access_token: access.to_string(),
        refresh_token: refresh.map(ToOwned::to_owned),
        expires_at_unix_ms,
        scope: Some(SCOPES.join(" ")),
    })))
}

#[test]
fn rejects_missing_client_id_and_localhost_redirect() {
    let store = Arc::new(MemoryTokenStore::default());
    let err = SpotifyClient::new(ClientConfig::new("   "), store)
        .err()
        .unwrap();
    assert!(matches!(err, ApiError::InvalidConfig(_)));

    assert!(validate_redirect_uri("http://localhost:8989/callback").is_err());
    assert!(validate_redirect_uri("https://127.0.0.1:8989/callback").is_err());
    assert!(validate_redirect_uri("http://127.0.0.1/callback").is_err());
    assert!(validate_redirect_uri("http://127.0.0.1:8989/callback").is_ok());
    assert!(validate_redirect_uri("http://[::1]:8989/callback").is_ok());
}

#[test]
fn callback_rejects_state_mismatch_and_denial() {
    let bad_state = "GET /callback?code=abc&state=wrong HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\n";
    assert!(matches!(
        parse_callback_request(bad_state, "expected"),
        Err(ApiError::PkceError(_))
    ));

    let denied =
        "GET /callback?error=access_denied&state=expected HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\n";
    assert!(matches!(
        parse_callback_request(denied, "expected"),
        Err(ApiError::PkceError(_))
    ));
}

#[test]
fn scopes_match_brief_without_streaming_or_remote_control() {
    assert_eq!(SCOPES.len(), 7);
    assert!(!SCOPES.contains(&"streaming"));
    assert!(!SCOPES.contains(&"app-remote-control"));
    assert!(SCOPES.contains(&"user-read-playback-state"));
    assert!(SCOPES.contains(&"user-modify-playback-state"));
    assert!(SCOPES.contains(&"user-library-read"));
    assert!(SCOPES.contains(&"user-read-recently-played"));
    assert!(SCOPES.contains(&"playlist-read-private"));
    assert!(SCOPES.contains(&"playlist-read-collaborative"));
    assert!(SCOPES.contains(&"user-read-currently-playing"));
}

#[tokio::test]
async fn pkce_sign_in_end_to_end() {
    let server = FakeServer::start();
    let store = Arc::new(MemoryTokenStore::default());
    let client = server.client(store.clone());

    let listener = LoopbackListener::bind(0, "/callback").await.unwrap();
    let challenge = client.prepare_sign_in(listener.redirect_uri()).unwrap();

    // Simulate user approving in browser: GET /authorize -> 302 Location: http://127.0.0.1:<port>/callback?code=...&state=...
    let auth_resp = server
        .http
        .get(&challenge.authorize_url)
        .send()
        .await
        .unwrap();
    assert_eq!(auth_resp.status(), 302);
    let location = auth_resp
        .headers()
        .get("location")
        .unwrap()
        .to_str()
        .unwrap()
        .to_string();

    let parsed = url::Url::parse(&location).unwrap();
    let path_and_query = format!("{}?{}", parsed.path(), parsed.query().unwrap_or(""));
    let port = listener.port();
    let expected_state = challenge.state.clone();

    let wait_task = tokio::spawn(async move {
        listener
            .wait_for_callback(&expected_state, Duration::from_secs(5))
            .await
    });

    let mut stream = TcpStream::connect(("127.0.0.1", port)).await.unwrap();
    let req = format!(
        "GET {path_and_query} HTTP/1.1\r\nHost: 127.0.0.1:{port}\r\nConnection: close\r\n\r\n"
    );
    stream.write_all(req.as_bytes()).await.unwrap();
    let mut reply = String::new();
    stream.read_to_string(&mut reply).await.unwrap();
    assert!(reply.starts_with("HTTP/1.1 200 OK"));

    let cb = wait_task.await.unwrap().unwrap();
    let tokens = client.exchange_code(&challenge, &cb.code).await.unwrap();
    assert!(tokens.access_token.starts_with("access-"));
    assert!(tokens.refresh_token.is_some());
    assert_eq!(store.load().unwrap().unwrap(), tokens);

    // Exchanged token works against the API.
    let results = client.search("light").await.unwrap();
    assert!(!results.is_empty());

    // Sign out clears stored tokens.
    client.sign_out().unwrap();
    assert!(store.load().unwrap().is_none());
}

#[tokio::test]
async fn single_flight_refresh_on_concurrent_401s() {
    let server = FakeServer::start();
    // Revoke the seed token so all 5 concurrent calls receive 401 simultaneously.
    server
        .configure(json!({ "revoke_tokens": ["seed-access-token"] }))
        .await;

    let store = seeded_store("seed-access-token", Some("seed-refresh"), future_ms(3600));
    let client = server.client(store.clone());

    let mut tasks = Vec::new();
    for _ in 0..5 {
        let c = client.clone();
        tasks.push(tokio::spawn(async move { c.search("train").await }));
    }

    for task in tasks {
        let songs = task.await.unwrap().unwrap();
        assert_eq!(songs.len(), 3);
    }

    let (reqs, _) = server.requests().await;
    let refresh_count = reqs
        .iter()
        .filter(|r| r["method"] == "POST" && r["path"] == "/api/token")
        .count();
    assert_eq!(
        refresh_count, 1,
        "expected exactly 1 refresh request, got {refresh_count}"
    );
    assert_ne!(
        store.load().unwrap().unwrap().access_token,
        "seed-access-token"
    );
}

#[tokio::test]
async fn refresh_keeps_old_refresh_token_when_omitted() {
    let server = FakeServer::start();
    server
        .configure(json!({
            "revoke_tokens": ["seed-access-token"],
            "refresh_returns_new_token": false
        }))
        .await;

    let store = seeded_store(
        "seed-access-token",
        Some("keep-me-refresh"),
        future_ms(3600),
    );
    let client = server.client(store.clone());

    let songs = client.search("ok").await.unwrap();
    assert!(!songs.is_empty());

    let saved = store.load().unwrap().unwrap();
    assert_eq!(saved.refresh_token.as_deref(), Some("keep-me-refresh"));
    assert_ne!(saved.access_token, "seed-access-token");
}

#[tokio::test]
async fn refresh_invalid_grant_discards_tokens() {
    let server = FakeServer::start();
    server
        .configure(json!({
            "revoke_tokens": ["seed-access-token"],
            "refresh_invalid_grant": true
        }))
        .await;

    let store = seeded_store(
        "seed-access-token",
        Some("revoked-refresh"),
        future_ms(3600),
    );
    let client = server.client(store.clone());

    let err = client.search("ok").await.unwrap_err();
    assert!(matches!(err, ApiError::AuthRequired(_)));
    assert!(
        store.load().unwrap().is_none(),
        "tokens must be cleared on invalid_grant"
    );
}

#[tokio::test]
async fn unauthorized_retries_at_most_once() {
    let server = FakeServer::start();
    server
        .configure(json!({
            "rules": [
                { "path": "/v1/search", "status": 401, "body": { "error": { "status": 401, "message": "still bad" } }, "remaining": 5 }
            ]
        }))
        .await;

    let store = seeded_store("seed-access-token", Some("seed-refresh"), future_ms(3600));
    let client = server.client(store);

    let err = client.search("loop").await.unwrap_err();
    assert!(matches!(err, ApiError::AuthRequired(_)));

    let (reqs, _) = server.requests().await;
    let search_calls = reqs.iter().filter(|r| r["path"] == "/v1/search").count();
    assert_eq!(search_calls, 2, "must retry 401 exactly once");
}

#[tokio::test]
async fn rate_limit_retry_after_and_quota_exceeded() {
    let server = FakeServer::start();
    server
        .configure(json!({
            "rules": [
                {
                    "path": "/v1/search",
                    "status": 429,
                    "headers": { "Retry-After": "1" },
                    "body": { "error": { "status": 429, "message": "slow down" } },
                    "remaining": 1
                }
            ]
        }))
        .await;

    let store = seeded_store("seed-access-token", Some("seed-refresh"), future_ms(3600));
    let client = server.client(store);

    let start = tokio::time::Instant::now();
    let songs = client.search("retry").await.unwrap();
    assert!(!songs.is_empty());
    assert!(start.elapsed() >= Duration::from_millis(900));

    // Retry-After exceeding max_retry_after (3s) returns RateLimited without sleeping 60s.
    let server2 = FakeServer::start();
    server2
        .configure(json!({
            "rules": [
                {
                    "path": "/v1/search",
                    "status": 429,
                    "headers": { "Retry-After": "60" },
                    "body": { "error": { "status": 429, "message": "too long" } },
                    "remaining": 1
                }
            ]
        }))
        .await;
    let client2 = server2.client(seeded_store(
        "seed-access-token",
        Some("r"),
        future_ms(3600),
    ));
    let err = client2.search("long").await.unwrap_err();
    assert!(
        matches!(err, ApiError::RateLimited { retry_after, .. } if retry_after == Duration::from_secs(60))
    );

    // QUOTA_EXCEEDED must NOT retry and must return a clear message.
    let server3 = FakeServer::start();
    server3
        .configure(json!({
            "rules": [
                {
                    "path": "/v1/search",
                    "status": 429,
                    "headers": { "Retry-After": "1" },
                    "body": { "error": { "status": 429, "message": "Quota exceeded", "reason": "QUOTA_EXCEEDED" } },
                    "remaining": 3
                }
            ]
        }))
        .await;
    let client3 = server3.client(seeded_store(
        "seed-access-token",
        Some("r"),
        future_ms(3600),
    ));
    let err = client3.search("quota").await.unwrap_err();
    match err {
        ApiError::QuotaExceeded(msg) => assert!(msg.contains("QUOTA_EXCEEDED")),
        other => panic!("expected QuotaExceeded, got {other:?}"),
    }
    let (reqs, _) = server3.requests().await;
    let search_calls = reqs.iter().filter(|r| r["path"] == "/v1/search").count();
    assert_eq!(search_calls, 1, "QUOTA_EXCEEDED must not retry");
}

#[tokio::test]
async fn data_endpoints_and_parallel_playlist_paging() {
    let server = FakeServer::start();
    server
        .configure(json!({
            "playlist_count": 250,
            "playlist_delay_ms": 40
        }))
        .await;
    let client = server.client(seeded_store(
        "seed-access-token",
        Some("r"),
        future_ms(3600),
    ));

    // Empty search skips network.
    assert!(client.search("   ").await.unwrap().is_empty());

    // Search returns unicode track and uses smallest cover (last image).
    let found = client.search("東京").await.unwrap();
    assert_eq!(found.len(), 3);
    assert_eq!(found[1].title, "東京・ソウル・أغنية 🎵");
    assert_eq!(found[1].artist, "Artist A, Artist B");
    assert_eq!(found[1].seconds, 240);
    assert_eq!(
        found[1].cover.as_deref(),
        Some("https://i.scdn.co/image/small")
    );

    // Recent de-duplicates by title, keeping first occurrence.
    let recent = client.recent().await.unwrap();
    assert_eq!(recent.len(), 3);
    assert_eq!(recent[0].id, "r1");
    assert_eq!(recent[0].title, "Repeat Name");
    assert_eq!(recent[2].id, "r4");

    // Liked paginates and handles both `item` and `track` while skipping null.
    let p1 = client.liked(0).await.unwrap();
    assert!(p1.more);
    assert_eq!(p1.items.len(), 49);
    let p2 = client.liked(50).await.unwrap();
    assert!(!p2.more);
    assert_eq!(p2.items.len(), 15);

    // Playlists fetches all 250 in order with concurrency capped at 4.
    let lists = client.playlists().await.unwrap();
    assert_eq!(lists.len(), 250);
    assert_eq!(lists[0].id, "pl0");
    assert_eq!(lists[0].artist, "Owner 0");
    assert_eq!(lists[249].id, "pl249");
    let (_, max_c) = server.requests().await;
    assert!(max_c <= 4, "playlist concurrency exceeded 4: {max_c}");

    // Playlist items uses /items, skips null and episode.
    let items_p1 = client.playlist_items("pl1", 0).await.unwrap();
    assert!(items_p1.more);
    assert_eq!(items_p1.items.len(), 48);
    let items_p2 = client.playlist_items("pl1", 50).await.unwrap();
    assert!(!items_p2.more);
    assert_eq!(items_p2.items.len(), 5);

    // Restricted/missing playlist returns 404 API error.
    let err = client.playlist_items("restricted", 0).await.unwrap_err();
    assert!(matches!(err, ApiError::Api { status: 404, .. }));

    // Devices preserves restricted flag.
    let devices = client.devices().await.unwrap();
    assert_eq!(devices.len(), 3);
    assert!(devices[0].is_active);
    assert!(!devices[0].is_restricted);
    assert!(devices[2].is_restricted);

    // Queue and playback state.
    let q = client.queue().await.unwrap();
    assert_eq!(q.len(), 2);
    let ps = client.playback_state().await.unwrap().unwrap();
    assert!(ps.state.playing);
    assert_eq!(ps.state.repeat, RepeatMode::Context);
    assert_eq!(ps.state.volume, 65);
    assert_eq!(ps.device.unwrap().id, "dev-local");

    // 204 playback state returns None.
    server.configure(json!({ "playback_state": null })).await;
    assert!(client.playback_state().await.unwrap().is_none());
}

#[tokio::test]
async fn multi_track_start_and_remote_commands() {
    let server = FakeServer::start();
    let client = server.client(seeded_store(
        "seed-access-token",
        Some("r"),
        future_ms(3600),
    ));

    client.select_device("dev-local").await.unwrap();
    client
        .play_tracks(Some("dev-local"), &["a".into(), "spotify:track:b".into()])
        .await
        .unwrap();
    client
        .send_command(&Command::PlayPlaylist("pl9".into()), Some("dev-local"))
        .await
        .unwrap();
    client
        .send_command(
            &Command::Seek {
                position_ms: 90_000,
            },
            Some("dev-local"),
        )
        .await
        .unwrap();
    client
        .send_command(&Command::SetVolume(42), Some("dev-local"))
        .await
        .unwrap();
    client
        .send_command(&Command::SetShuffle(true), Some("dev-local"))
        .await
        .unwrap();
    client
        .send_command(&Command::SetRepeat(RepeatMode::Track), Some("dev-local"))
        .await
        .unwrap();
    client
        .send_command(&Command::AddToQueue("q9".into()), Some("dev-local"))
        .await
        .unwrap();
    client.send_command(&Command::Pause, None).await.unwrap();
    client.send_command(&Command::Play, None).await.unwrap();
    client.send_command(&Command::Next, None).await.unwrap();
    client.send_command(&Command::Previous, None).await.unwrap();

    let (reqs, _) = server.requests().await;
    let play_req = reqs
        .iter()
        .find(|r| {
            r["method"] == "PUT"
                && r["path"] == "/v1/me/player/play"
                && r["body"].as_str().unwrap_or("").contains("uris")
        })
        .expect("missing multi-track play request");
    assert_eq!(play_req["query"], "device_id=dev-local");
    let body: Value = serde_json::from_str(play_req["body"].as_str().unwrap()).unwrap();
    assert_eq!(body["uris"], json!(["spotify:track:a", "spotify:track:b"]));
}

#[tokio::test]
async fn slow_failing_and_never_answering_replies() {
    let server = FakeServer::start();
    let cfg = ClientConfig {
        client_id: "test-user-client-id".into(),
        auth_base_url: server.base_url.clone(),
        api_base_url: format!("{}/v1", server.base_url),
        request_timeout: Duration::from_millis(350),
        max_retry_after: Duration::from_secs(1),
        get_cache_ttl: Duration::ZERO,
        get_cache_max_entries: 0,
        quota_cooldown: Duration::from_secs(60),
    };
    let client = SpotifyClient::new(
        cfg,
        seeded_store("seed-access-token", Some("r"), future_ms(3600)),
    )
    .unwrap();

    // Slow reply within timeout succeeds.
    server
        .configure(json!({
            "rules": [{ "path": "/v1/search", "delay_ms": 120, "status": 200, "body": { "tracks": { "items": [] } }, "remaining": 1 }]
        }))
        .await;
    assert!(client.search("slow").await.unwrap().is_empty());

    // Failing 500 reply returns ApiError::Api.
    server
        .configure(json!({
            "rules": [{ "path": "/v1/search", "status": 500, "body": { "error": { "status": 500, "message": "boom" } }, "remaining": 1 }]
        }))
        .await;
    assert!(matches!(
        client.search("boom").await.unwrap_err(),
        ApiError::Api { status: 500, .. }
    ));

    // Malformed JSON reply returns ApiError::Decode.
    server
        .configure(json!({
            "rules": [{ "path": "/v1/search", "status": 200, "raw_body": "{not json", "headers": { "Content-Type": "application/json" }, "remaining": 1 }]
        }))
        .await;
    assert!(matches!(
        client.search("badjson").await.unwrap_err(),
        ApiError::Decode(_)
    ));

    // Never-answering reply times out cleanly.
    server
        .configure(json!({ "hang_paths": ["/v1/me/player/devices"] }))
        .await;
    let err = client.devices().await.unwrap_err();
    assert!(
        matches!(err, ApiError::Timeout),
        "expected Timeout, got {err:?}"
    );
}

#[test]
fn file_token_store_roundtrip_and_unix_permissions() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("nested").join("tokens.json");
    let store = FileTokenStore::new(&path);
    assert!(store.load().unwrap().is_none());

    let tokens = Tokens {
        access_token: "acc".into(),
        refresh_token: Some("ref".into()),
        expires_at_unix_ms: 123_456,
        scope: Some(SCOPES.join(" ")),
    };
    store.save(&tokens).unwrap();
    assert_eq!(store.load().unwrap(), Some(tokens));

    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        let mode = std::fs::metadata(&path).unwrap().permissions().mode() & 0o777;
        assert_eq!(mode, 0o600, "token file must be mode 0600, got {mode:o}");
    }

    store.clear().unwrap();
    assert!(store.load().unwrap().is_none());
}

#[tokio::test]
async fn loopback_ignores_favicon_before_callback() {
    let listener = LoopbackListener::bind(0, "/callback").await.unwrap();
    let port = listener.port();
    let wait_task = tokio::spawn(async move {
        listener
            .wait_for_callback("expected-state", Duration::from_secs(5))
            .await
    });

    // Browser sends /favicon.ico first; listener must return 404 and keep waiting.
    let mut fav = TcpStream::connect(("127.0.0.1", port)).await.unwrap();
    fav.write_all(b"GET /favicon.ico HTTP/1.1\r\nHost: 127.0.0.1\r\nConnection: close\r\n\r\n")
        .await
        .unwrap();
    let mut fav_reply = String::new();
    fav.read_to_string(&mut fav_reply).await.unwrap();
    assert!(fav_reply.starts_with("HTTP/1.1 404 Not Found"));

    let mut cb_stream = TcpStream::connect(("127.0.0.1", port)).await.unwrap();
    let req = format!(
        "GET /callback?code=good&state=expected-state HTTP/1.1\r\nHost: 127.0.0.1:{port}\r\nConnection: close\r\n\r\n"
    );
    cb_stream.write_all(req.as_bytes()).await.unwrap();
    let mut cb_reply = String::new();
    cb_stream.read_to_string(&mut cb_reply).await.unwrap();
    assert!(cb_reply.starts_with("HTTP/1.1 200 OK"));

    let cb = wait_task.await.unwrap().unwrap();
    assert_eq!(cb.code, "good");
    assert_eq!(cb.state, "expected-state");
}

#[tokio::test]
async fn proactive_single_flight_refresh_on_expired_token() {
    let server = FakeServer::start();
    let store = seeded_store("expired-token", Some("seed-refresh"), 0);
    let client = server.client(store.clone());

    let mut tasks = Vec::new();
    for _ in 0..5 {
        let c = client.clone();
        tasks.push(tokio::spawn(async move { c.search("warm").await }));
    }
    for task in tasks {
        assert_eq!(task.await.unwrap().unwrap().len(), 3);
    }

    let (reqs, _) = server.requests().await;
    let refresh_count = reqs
        .iter()
        .filter(|r| r["method"] == "POST" && r["path"] == "/api/token")
        .count();
    assert_eq!(refresh_count, 1);
    assert_ne!(store.load().unwrap().unwrap().access_token, "expired-token");
}

#[tokio::test]
async fn shared_backoff_blocks_followup_call_without_hitting_server() {
    let server = FakeServer::start();
    server
        .configure(json!({
            "rules": [
                {
                    "path": "/v1/search",
                    "status": 429,
                    "headers": { "Retry-After": "60" },
                    "body": { "error": { "status": 429, "message": "limit" } },
                    "remaining": 1
                }
            ]
        }))
        .await;

    let client = server.client(seeded_store(
        "seed-access-token",
        Some("r"),
        future_ms(3600),
    ));
    let first = client.search("one").await.unwrap_err();
    assert!(matches!(first, ApiError::RateLimited { .. }));

    // Second request must fail fast from shared backoff without contacting server.
    let second = client.devices().await.unwrap_err();
    assert!(matches!(second, ApiError::RateLimited { .. }));

    let (reqs, _) = server.requests().await;
    assert_eq!(reqs.iter().filter(|r| r["path"] == "/v1/search").count(), 1);
    assert_eq!(
        reqs.iter()
            .filter(|r| r["path"] == "/v1/me/player/devices")
            .count(),
        0
    );
}

#[tokio::test]
async fn token_refresh_reports_quota_exceeded() {
    let server = FakeServer::start();
    server
        .configure(json!({
            "rules": [
                {
                    "method": "POST",
                    "path": "/api/token",
                    "status": 429,
                    "body": { "error": { "status": 429, "message": "Quota exceeded", "reason": "QUOTA_EXCEEDED" } },
                    "remaining": 2
                }
            ]
        }))
        .await;

    let client = server.client(seeded_store("expired-token", Some("r"), 0));
    let err = client.search("test").await.unwrap_err();
    assert!(matches!(err, ApiError::QuotaExceeded(_)));
}

#[test]
fn wrapped_track_falls_back_when_item_is_null_and_httpdate_retry_after() {
    let entry = json!({
        "item": null,
        "track": {
            "id": "spotify:track:legacy1",
            "type": "track",
            "name": "Legacy",
            "artists": [{ "name": "A" }],
            "duration_ms": 120_000
        }
    });
    let song = needle_webapi::parse::parse_wrapped_track(&entry).unwrap();
    assert_eq!(song.id, "legacy1");
    assert_eq!(song.title, "Legacy");
    assert_eq!(song.seconds, 120);

    let future_date = httpdate::fmt_http_date(SystemTime::now() + Duration::from_secs(30));
    let parsed = needle_webapi::parse::parse_retry_after(Some(&future_date));
    assert!(parsed >= Duration::from_secs(25) && parsed <= Duration::from_secs(31));

    assert_eq!(
        needle_webapi::parse::track_uri("  abc  "),
        "spotify:track:abc"
    );
    assert_eq!(
        needle_webapi::parse::playlist_uri("  spotify:playlist:p1  "),
        "spotify:playlist:p1"
    );
}

#[tokio::test]
async fn concurrent_identical_gets_are_coalesced() {
    let server = FakeServer::start();
    server.configure(json!({ "delay_ms": 60 })).await;
    let client = server.client(seeded_store(
        "seed-access-token",
        Some("r"),
        future_ms(3600),
    ));

    let mut tasks = Vec::new();
    for _ in 0..8 {
        let c = client.clone();
        tasks.push(tokio::spawn(async move { c.search("coal").await }));
    }
    for task in tasks {
        assert_eq!(task.await.unwrap().unwrap().len(), 3);
    }

    let (reqs, _) = server.requests().await;
    let search_hits = reqs.iter().filter(|r| r["path"] == "/v1/search").count();
    assert_eq!(
        search_hits, 1,
        "expected 1 coalesced GET, got {search_hits}"
    );
}

#[tokio::test]
async fn ttl_cache_deduplicates_and_clears_on_sign_out_and_mutation() {
    let server = FakeServer::start();
    let client = server.client(seeded_store(
        "seed-access-token",
        Some("r"),
        future_ms(3600),
    ));

    assert_eq!(client.search("cached").await.unwrap().len(), 3);
    assert_eq!(client.search("cached").await.unwrap().len(), 3);
    assert_eq!(client.queue().await.unwrap().len(), 2);
    assert_eq!(client.queue().await.unwrap().len(), 2);
    assert_eq!(client.devices().await.unwrap().len(), 3);
    assert_eq!(client.devices().await.unwrap().len(), 3);

    // Playback mutation invalidates queue & devices cache, not search cache.
    client.pause(None).await.unwrap();
    assert_eq!(client.queue().await.unwrap().len(), 2);
    assert_eq!(client.devices().await.unwrap().len(), 3);
    assert_eq!(client.search("cached").await.unwrap().len(), 3);

    let (reqs, _) = server.requests().await;
    assert_eq!(reqs.iter().filter(|r| r["path"] == "/v1/search").count(), 1);
    assert_eq!(
        reqs.iter()
            .filter(|r| r["path"] == "/v1/me/player/queue")
            .count(),
        2
    );
    assert_eq!(
        reqs.iter()
            .filter(|r| r["path"] == "/v1/me/player/devices")
            .count(),
        2
    );

    // clear_cache forces a fresh fetch.
    client.clear_cache();
    assert_eq!(client.search("cached").await.unwrap().len(), 3);
    let (reqs2, _) = server.requests().await;
    assert_eq!(
        reqs2.iter().filter(|r| r["path"] == "/v1/search").count(),
        2
    );

    // sign_out clears both tokens and cache.
    client.sign_out().unwrap();
    assert!(matches!(
        client.search("cached").await.unwrap_err(),
        ApiError::AuthRequired(_)
    ));
}

#[tokio::test]
async fn inflight_leader_cancellation_does_not_deadlock_waiters() {
    let server = FakeServer::start();
    server.configure(json!({ "delay_ms": 200 })).await;
    let client = server.client(seeded_store(
        "seed-access-token",
        Some("r"),
        future_ms(3600),
    ));

    let leader_client = client.clone();
    let leader = tokio::spawn(async move { leader_client.search("abort-me").await });
    tokio::time::sleep(Duration::from_millis(20)).await;

    let follower_client = client.clone();
    let follower = tokio::spawn(async move { follower_client.search("abort-me").await });
    tokio::time::sleep(Duration::from_millis(20)).await;

    leader.abort();
    let follower_res = tokio::time::timeout(Duration::from_secs(2), follower)
        .await
        .expect("follower must not deadlock when leader is aborted")
        .unwrap();
    // Follower seamlessly takes over as the new leader and succeeds.
    assert_eq!(follower_res.unwrap().len(), 3);

    // Subsequent call also succeeds.
    server.configure(json!({ "delay_ms": 0 })).await;
    assert_eq!(client.search("abort-me").await.unwrap().len(), 3);
}

#[tokio::test]
async fn token_store_loaded_once_on_fast_path() {
    struct CountingStore {
        inner: MemoryTokenStore,
        loads: std::sync::atomic::AtomicUsize,
    }
    impl TokenStore for CountingStore {
        fn load(&self) -> Result<Option<Tokens>, ApiError> {
            self.loads
                .fetch_add(1, std::sync::atomic::Ordering::Relaxed);
            self.inner.load()
        }
        fn save(&self, tokens: &Tokens) -> Result<(), ApiError> {
            self.inner.save(tokens)
        }
        fn clear(&self) -> Result<(), ApiError> {
            self.inner.clear()
        }
    }

    let server = FakeServer::start();
    let store = Arc::new(CountingStore {
        inner: MemoryTokenStore::new(Some(Tokens {
            access_token: "seed-access-token".into(),
            refresh_token: Some("r".into()),
            expires_at_unix_ms: future_ms(3600),
            scope: Some(SCOPES.join(" ")),
        })),
        loads: std::sync::atomic::AtomicUsize::new(0),
    });
    let client = server.client(store.clone());

    for i in 0..10 {
        assert_eq!(client.search(&format!("q{i}")).await.unwrap().len(), 3);
    }
    assert_eq!(
        store.loads.load(std::sync::atomic::Ordering::Relaxed),
        1,
        "token store must be read once on fast path"
    );

    client.reload_tokens().unwrap();
    assert_eq!(store.loads.load(std::sync::atomic::Ordering::Relaxed), 2);
}

#[tokio::test]
async fn bloated_available_markets_skipped_cleanly_over_keep_alive() {
    let server = FakeServer::start();
    server
        .configure(json!({ "bloated_markets": true, "keep_alive": true }))
        .await;
    let client = server.client(seeded_store(
        "seed-access-token",
        Some("r"),
        future_ms(3600),
    ));

    let p1 = client.liked(0).await.unwrap();
    assert!(p1.more);
    assert_eq!(p1.items.len(), 49);
    assert_eq!(p1.items[0].id, "lk0");
    assert_eq!(
        p1.items[0].cover.as_deref(),
        Some("https://i.scdn.co/image/small")
    );
    let p2 = client.liked(50).await.unwrap();
    assert!(!p2.more);
    assert_eq!(p2.items.len(), 15);
}

#[test]
fn streaming_decode_handles_escaped_strings_with_cow() {
    let raw = br#"{
        "tracks": {
            "items": [{
                "id": "esc1",
                "type": "track",
                "name": "Caf\u00e9 \"Noir\"",
                "artists": [{"name": "Zo\u00eb"}, {"name": "Plain"}],
                "album": {
                    "name": "L\u00e9gend",
                    "images": [
                        {"url": "https://i.scdn.co/big"},
                        {"url": "https://i.scdn.co/small"}
                    ]
                },
                "duration_ms": 180000
            }]
        }
    }"#;
    let songs = needle_webapi::parse::decode_search_tracks(raw).unwrap();
    assert_eq!(songs.len(), 1);
    assert_eq!(songs[0].title, "Café \"Noir\"");
    assert_eq!(songs[0].artist, "Zoë, Plain");
    assert_eq!(songs[0].album, "Légend");
    assert_eq!(songs[0].cover.as_deref(), Some("https://i.scdn.co/small"));
}
