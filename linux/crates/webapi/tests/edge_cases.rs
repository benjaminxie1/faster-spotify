//! Edge-case, resilience, compression, and circuit-breaker tests for `needle-webapi`.

use std::io::{BufRead, BufReader};
use std::path::PathBuf;
use std::process::{Child, Command as ProcessCommand, Stdio};
use std::sync::Arc;
use std::time::{Duration, SystemTime, UNIX_EPOCH};

use needle_webapi::parse::{
    decode_devices, decode_paged_tracks, decode_playback_state, decode_playlist_page,
    decode_search_tracks, parse_retry_after, parse_track,
};
use needle_webapi::{
    ApiError, ClientConfig, LoopbackListener, MemoryTokenStore, SpotifyClient, TokenStore, Tokens,
    SCOPES,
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
        let python = if cfg!(windows) { "python" } else { "python3" };
        let mut child = ProcessCommand::new(python)
            .arg(&script)
            .arg("--port")
            .arg("0")
            .stdout(Stdio::piped())
            .stderr(Stdio::inherit())
            .spawn()
            .expect("spawn fake-spotify.py");
        let stdout = child.stdout.take().unwrap();
        let mut line = String::new();
        BufReader::new(stdout).read_line(&mut line).unwrap();
        let port: u16 = line.trim().parse().unwrap();
        Self {
            child,
            base_url: format!("http://127.0.0.1:{port}"),
            http: reqwest::Client::builder()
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
            .unwrap();
        assert!(resp.status().is_success());
    }

    async fn reset(&self) {
        let resp = self
            .http
            .post(format!("{}/_fake/reset", self.base_url))
            .send()
            .await
            .unwrap();
        assert!(resp.status().is_success());
    }

    async fn state(&self) -> Value {
        self.http
            .get(format!("{}/_fake/requests", self.base_url))
            .send()
            .await
            .unwrap()
            .json()
            .await
            .unwrap()
    }

    fn client(&self, store: Arc<dyn TokenStore>, cache_ttl: Duration) -> SpotifyClient {
        let cfg = ClientConfig {
            client_id: "edge-test-client-id".into(),
            auth_base_url: self.base_url.clone(),
            api_base_url: format!("{}/v1", self.base_url),
            request_timeout: Duration::from_secs(5),
            max_retry_after: Duration::from_secs(2),
            get_cache_ttl: cache_ttl,
            get_cache_max_entries: 32,
            quota_cooldown: Duration::from_secs(30),
        };
        SpotifyClient::new(cfg, store).unwrap()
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

fn seeded_store(access: &str, refresh: Option<&str>, expires_ms: u64) -> Arc<MemoryTokenStore> {
    Arc::new(MemoryTokenStore::new(Some(Tokens {
        access_token: access.into(),
        refresh_token: refresh.map(ToOwned::to_owned),
        expires_at_unix_ms: expires_ms,
        scope: Some(SCOPES.join(" ")),
    })))
}

#[tokio::test]
async fn gzip_response_decoded_and_smaller_on_wire() {
    let server = FakeServer::start();
    let client = server.client(
        seeded_store("seed-access-token", Some("r"), future_ms(3600)),
        Duration::ZERO,
    );

    server
        .configure(json!({ "bloated_markets": true, "gzip": false }))
        .await;
    let plain = client.liked(0).await.unwrap();
    assert_eq!(plain.items.len(), 49);
    let plain_bytes = server.state().await["bytes_sent"].as_u64().unwrap();

    server.reset().await;
    server
        .configure(json!({ "bloated_markets": true, "gzip": true }))
        .await;
    let gz = client.liked(0).await.unwrap();
    assert_eq!(gz.items, plain.items);
    let gz_bytes = server.state().await["bytes_sent"].as_u64().unwrap();

    assert!(
        gz_bytes < plain_bytes / 5,
        "expected gzip wire bytes ({gz_bytes}) << plain bytes ({plain_bytes})"
    );
}

#[tokio::test]
async fn quota_exceeded_circuit_breaker_stops_followup_and_resets() {
    let server = FakeServer::start();
    server
        .configure(json!({
            "rules": [{
                "path": "/v1/search",
                "status": 429,
                "body": { "error": { "status": 429, "message": "Quota", "reason": "QUOTA_EXCEEDED" } },
                "remaining": 1
            }]
        }))
        .await;
    let client = server.client(
        seeded_store("seed-access-token", Some("r"), future_ms(3600)),
        Duration::ZERO,
    );

    let err1 = client.search("hit").await.unwrap_err();
    assert!(matches!(err1, ApiError::QuotaExceeded(_)));

    // Follow-up calls fail locally without contacting server.
    let err2 = client.devices().await.unwrap_err();
    assert!(matches!(err2, ApiError::QuotaExceeded(_)));
    let reqs = server.state().await["requests"]
        .as_array()
        .cloned()
        .unwrap();
    assert_eq!(reqs.iter().filter(|r| r["path"] == "/v1/search").count(), 1);
    assert_eq!(
        reqs.iter()
            .filter(|r| r["path"] == "/v1/me/player/devices")
            .count(),
        0
    );

    // Manual reset resumes normal operation.
    client.clear_quota_pause();
    assert_eq!(client.devices().await.unwrap().len(), 3);
}

#[tokio::test]
async fn playlists_parallel_early_abort_on_page_failure() {
    let server = FakeServer::start();
    server
        .configure(json!({
            "playlist_count": 500,
            "playlist_delay_ms": 20,
            "rules": [{
                "path": "/v1/me/playlists",
                "status": 500,
                "body": { "error": { "status": 500, "message": "boom" } },
                "remaining": 1
            }]
        }))
        .await;
    let client = server.client(
        seeded_store("seed-access-token", Some("r"), future_ms(3600)),
        Duration::ZERO,
    );

    // Page 0 fails immediately; no follow-up pages fetched.
    assert!(matches!(
        client.playlists().await.unwrap_err(),
        ApiError::Api { status: 500, .. }
    ));
    let reqs = server.state().await["requests"]
        .as_array()
        .cloned()
        .unwrap();
    assert_eq!(
        reqs.iter()
            .filter(|r| r["path"] == "/v1/me/playlists")
            .count(),
        1
    );
}

#[tokio::test]
async fn retry_after_huge_value_never_panics() {
    let server = FakeServer::start();
    server
        .configure(json!({
            "rules": [{
                "path": "/v1/search",
                "status": 429,
                "headers": { "Retry-After": "99999999999999999999" },
                "body": { "error": { "status": 429, "message": "huge" } },
                "remaining": 1
            }]
        }))
        .await;
    let client = server.client(
        seeded_store("seed-access-token", Some("r"), future_ms(3600)),
        Duration::ZERO,
    );
    assert!(matches!(
        client.search("huge").await.unwrap_err(),
        ApiError::RateLimited { .. }
    ));

    // Past HTTP-date returns zero duration.
    let past = parse_retry_after(Some("Wed, 21 Oct 2015 07:28:00 GMT"));
    assert_eq!(past, Duration::ZERO);
    assert_eq!(
        parse_retry_after(Some("not-a-date")),
        Duration::from_secs(1)
    );
}

#[tokio::test]
async fn empty_access_token_rejected_on_refresh() {
    let server = FakeServer::start();
    server
        .configure(json!({
            "rules": [{
                "method": "POST",
                "path": "/api/token",
                "status": 200,
                "body": { "access_token": "   ", "expires_in": 3600 },
                "remaining": 1
            }]
        }))
        .await;
    let store = seeded_store("expired", Some("r"), 0);
    let client = server.client(store.clone(), Duration::ZERO);
    assert!(matches!(
        client.search("x").await.unwrap_err(),
        ApiError::Decode(_)
    ));
    assert_eq!(store.load().unwrap().unwrap().access_token, "expired");
}

#[tokio::test]
async fn volume_clamped_and_special_chars_encoded() {
    let server = FakeServer::start();
    let client = server.client(
        seeded_store("seed-access-token", Some("r"), future_ms(3600)),
        Duration::ZERO,
    );

    client.set_volume(255, Some("dev 1&x=2")).await.unwrap();
    client.seek(12_345, Some("dev+1")).await.unwrap();
    let _ = client.search("rock & roll=best").await.unwrap();
    let _ = client.playlist_items("pl/1?a=2#frag", 0).await;

    let reqs = server.state().await["requests"]
        .as_array()
        .cloned()
        .unwrap();
    let vol_req = reqs
        .iter()
        .find(|r| r["path"] == "/v1/me/player/volume")
        .unwrap();
    let q = vol_req["query"].as_str().unwrap();
    assert!(q.contains("volume_percent=100"), "unexpected query: {q}");
    assert!(q.contains("device_id=dev+1%26x%3D2") || q.contains("device_id=dev%201%26x%3D2"));

    let search_req = reqs.iter().find(|r| r["path"] == "/v1/search").unwrap();
    let sq = search_req["query"].as_str().unwrap();
    assert!(sq.contains("limit=10"));
    assert!(sq.contains("%26") && sq.contains("%3D"));
}

#[test]
fn parse_handles_overflow_nulls_truncated_and_non_utf8() {
    let huge = json!({
        "id": "t1",
        "name": "Long",
        "duration_ms": u64::MAX,
        "artists": [{ "name": "" }, { "name": "Real" }],
        "album": { "name": null, "images": [{ "url": null }] }
    });
    let song = parse_track(&huge).unwrap();
    assert_eq!(song.seconds, u32::MAX);
    assert_eq!(song.artist, "Real");
    assert_eq!(song.album, "");
    assert_eq!(song.cover, None);

    assert!(decode_search_tracks(b"{truncated").is_err());
    assert!(decode_paged_tracks(&[0xff, 0xfe]).is_err());
    assert_eq!(decode_playlist_page(br#"{}"#).unwrap(), (vec![], 0));
    assert_eq!(decode_devices(br#"{"devices":[null,{}]}"#).unwrap(), vec![]);
    let (ps, dev) = decode_playback_state(br#"{}"#).unwrap();
    assert!(!ps.playing);
    assert!(dev.is_none());
}

#[test]
fn streaming_visitors_handle_artists_and_images_edge_cases() {
    let raw = br#"{
        "items": [
            null,
            {
                "item": {
                    "id": "v1",
                    "name": "Multi",
                    "artists": [null, {"name": ""}, {"name": "A"}, {"name": "B \"X\""}, {"name": "C"}],
                    "album": {
                        "name": "Alb",
                        "images": [
                            {"url": "https://i.scdn.co/640"},
                            {"url": "https://i.scdn.co/300"},
                            {"url": "https://i.scdn.co/64"}
                        ]
                    },
                    "duration_ms": 90000
                }
            },
            {
                "item": {
                    "id": "v2",
                    "name": "NoArt",
                    "artists": [],
                    "album": { "images": [{"url": "https://i.scdn.co/640"}, {"url": null}] }
                }
            }
        ],
        "next": null
    }"#;
    let (songs, more) = decode_paged_tracks(raw).unwrap();
    assert!(!more);
    assert_eq!(songs.len(), 2);
    assert_eq!(songs[0].artist, "A, B \"X\", C");
    assert_eq!(songs[0].cover.as_deref(), Some("https://i.scdn.co/64"));
    assert_eq!(songs[1].artist, "");
    assert_eq!(songs[1].cover, None);
}

#[tokio::test]
async fn sign_out_during_refresh_stays_signed_out() {
    let server = FakeServer::start();
    server
        .configure(json!({
            "add_valid_tokens": ["zombie-access-token"],
            "rules": [{
                "method": "POST",
                "path": "/api/token",
                "delay_ms": 400,
                "status": 200,
                "body": {
                    "access_token": "zombie-access-token",
                    "refresh_token": "zombie-refresh-token",
                    "expires_in": 3600
                },
                "remaining": 1
            }]
        }))
        .await;

    let store = seeded_store("expired-token", Some("seed-refresh"), 0);
    let client = server.client(store.clone(), Duration::ZERO);

    let c = client.clone();
    let refresh_task = tokio::spawn(async move { c.search("after-signout").await });

    // Wait until the delayed POST /api/token is definitely in flight.
    tokio::time::sleep(Duration::from_millis(80)).await;
    client.sign_out().unwrap();
    assert!(store.load().unwrap().is_none());

    let res = refresh_task.await.unwrap();
    assert!(
        matches!(res, Err(ApiError::AuthRequired(_))),
        "refresh finishing after sign_out must return AuthRequired error, got {res:?}"
    );
    assert!(
        store.load().unwrap().is_none(),
        "sign_out during refresh must leave token store empty"
    );

    tokio::time::sleep(Duration::from_millis(100)).await;
    assert!(
        store.load().unwrap().is_none(),
        "token store must stay empty after sign_out during refresh"
    );
}

#[tokio::test]
async fn idle_connection_does_not_block_callback() {
    let listener = LoopbackListener::bind(0, "/callback").await.unwrap();
    let port = listener.port();
    let wait_task = tokio::spawn(async move {
        listener
            .wait_for_callback("expected-state", Duration::from_secs(5))
            .await
    });

    // Connection 1: open and stay completely silent (like a browser preconnect).
    let _idle = TcpStream::connect(("127.0.0.1", port)).await.unwrap();
    tokio::time::sleep(Duration::from_millis(50)).await;

    // Connection 2: send the real OAuth callback; must finish well within 1 s.
    let t0 = tokio::time::Instant::now();
    let mut cb_stream = TcpStream::connect(("127.0.0.1", port)).await.unwrap();
    let req = format!(
        "GET /callback?code=good&state=expected-state HTTP/1.1\r\nHost: 127.0.0.1:{port}\r\nConnection: close\r\n\r\n"
    );
    cb_stream.write_all(req.as_bytes()).await.unwrap();
    let mut reply = String::new();
    let read_res =
        tokio::time::timeout(Duration::from_secs(1), cb_stream.read_to_string(&mut reply)).await;
    assert!(read_res.is_ok(), "callback reply took over 1 s");
    assert!(reply.starts_with("HTTP/1.1 200 OK"));

    let cb = tokio::time::timeout(Duration::from_secs(1), wait_task)
        .await
        .expect("wait_for_callback must finish within 1 s despite idle connection")
        .unwrap()
        .unwrap();
    assert_eq!(cb.code, "good");
    assert_eq!(cb.state, "expected-state");
    assert!(t0.elapsed() < Duration::from_secs(1));
}
