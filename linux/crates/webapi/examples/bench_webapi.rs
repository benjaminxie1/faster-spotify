//! Reproducible release-mode benchmark for `needle-webapi` optimizations,
//! including exact heap allocation counts and bytes via a counting `GlobalAlloc`.
//!
//! Run in CI on `ubuntu-latest`:
//!   cargo run --release --example bench_webapi

use std::alloc::{GlobalAlloc, Layout, System};
use std::io::{BufRead, BufReader};
use std::path::PathBuf;
use std::process::{Child, Command, Stdio};
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::Arc;
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

use needle_webapi::parse::{decode_paged_tracks, parse_wrapped_track};
use needle_webapi::{ClientConfig, MemoryTokenStore, SpotifyClient, TokenStore, Tokens, SCOPES};
use serde_json::{json, Value};

struct CountingAlloc;

static ALLOC_COUNT: AtomicUsize = AtomicUsize::new(0);
static ALLOC_BYTES: AtomicUsize = AtomicUsize::new(0);

#[global_allocator]
static GLOBAL: CountingAlloc = CountingAlloc;

unsafe impl GlobalAlloc for CountingAlloc {
    unsafe fn alloc(&self, layout: Layout) -> *mut u8 {
        ALLOC_COUNT.fetch_add(1, Ordering::Relaxed);
        ALLOC_BYTES.fetch_add(layout.size(), Ordering::Relaxed);
        System.alloc(layout)
    }

    unsafe fn dealloc(&self, ptr: *mut u8, layout: Layout) {
        System.dealloc(ptr, layout)
    }

    unsafe fn realloc(&self, ptr: *mut u8, layout: Layout, new_size: usize) -> *mut u8 {
        ALLOC_COUNT.fetch_add(1, Ordering::Relaxed);
        if new_size > layout.size() {
            ALLOC_BYTES.fetch_add(new_size - layout.size(), Ordering::Relaxed);
        }
        System.realloc(ptr, layout, new_size)
    }
}

fn reset_allocs() {
    ALLOC_COUNT.store(0, Ordering::Relaxed);
    ALLOC_BYTES.store(0, Ordering::Relaxed);
}

fn snapshot_allocs() -> (usize, usize) {
    (
        ALLOC_COUNT.load(Ordering::Relaxed),
        ALLOC_BYTES.load(Ordering::Relaxed),
    )
}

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
        let mut child = Command::new("python3")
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
            http: reqwest::Client::new(),
        }
    }

    async fn configure(&self, patch: Value) {
        self.http
            .post(format!("{}/_fake/config", self.base_url))
            .json(&patch)
            .send()
            .await
            .unwrap();
    }

    async fn reset(&self) {
        self.http
            .post(format!("{}/_fake/reset", self.base_url))
            .send()
            .await
            .unwrap();
    }

    async fn stats(&self) -> Value {
        self.http
            .get(format!("{}/_fake/requests", self.base_url))
            .send()
            .await
            .unwrap()
            .json()
            .await
            .unwrap()
    }
}

impl Drop for FakeServer {
    fn drop(&mut self) {
        let _ = self.child.kill();
        let _ = self.child.wait();
    }
}

struct CountingStore {
    inner: MemoryTokenStore,
    loads: AtomicUsize,
}

impl TokenStore for CountingStore {
    fn load(&self) -> Result<Option<Tokens>, needle_webapi::ApiError> {
        self.loads.fetch_add(1, Ordering::Relaxed);
        self.inner.load()
    }

    fn save(&self, tokens: &Tokens) -> Result<(), needle_webapi::ApiError> {
        self.inner.save(tokens)
    }

    fn clear(&self) -> Result<(), needle_webapi::ApiError> {
        self.inner.clear()
    }
}

fn build_bloated_page_json() -> Vec<u8> {
    let markets: Vec<String> = (0..185)
        .map(|i| {
            format!(
                "{}{}",
                char::from(b'A' + (i / 26) as u8),
                char::from(b'A' + (i % 26) as u8)
            )
        })
        .collect();
    let mut items = Vec::with_capacity(50);
    for i in 0..50 {
        items.push(json!({
            "added_at": "2026-01-01T00:00:00Z",
            "item": {
                "id": format!("track{i}"),
                "uri": format!("spotify:track:track{i}"),
                "type": "track",
                "name": format!("Track {i} 東京・ソウル・أغنية 🎵"),
                "artists": [
                    { "name": "Artist One", "id": "a1", "external_urls": { "spotify": "https://open.spotify.com/artist/a1" } },
                    { "name": "Artist Two", "id": "a2", "external_urls": { "spotify": "https://open.spotify.com/artist/a2" } }
                ],
                "album": {
                    "name": format!("Album {i}"),
                    "album_type": "album",
                    "release_date": "2024-01-01",
                    "available_markets": markets,
                    "images": [
                        { "url": "https://i.scdn.co/lg", "width": 640, "height": 640 },
                        { "url": "https://i.scdn.co/sm", "width": 64, "height": 64 }
                    ]
                },
                "available_markets": markets,
                "duration_ms": 210_000,
                "disc_number": 1,
                "track_number": i + 1,
                "explicit": false,
                "is_local": false,
                "popularity": 60,
                "external_ids": { "isrc": "USRC17607839" },
                "external_urls": { "spotify": "https://open.spotify.com/track/x" }
            }
        }));
    }
    serde_json::to_vec(&json!({
        "items": items,
        "limit": 50,
        "offset": 0,
        "total": 200,
        "next": "https://api.spotify.com/v1/me/tracks?limit=50&offset=50"
    }))
    .unwrap()
}

fn median_us(samples: &mut [f64]) -> f64 {
    samples.sort_by(|a, b| a.total_cmp(b));
    samples[samples.len() / 2]
}

fn future_ms(secs: u64) -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap()
        .as_millis() as u64
        + secs * 1000
}

#[tokio::main]
async fn main() {
    // 1. JSON decode benchmark + exact heap allocation counts.
    let payload = build_bloated_page_json();
    let payload_kb = payload.len() as f64 / 1024.0;
    let rounds = 40;
    let iters = 20;

    // Single-decode allocation counts (deterministic, runner-independent).
    reset_allocs();
    let val: Value = serde_json::from_slice(&payload).unwrap();
    let dom_songs: Vec<_> = val["items"]
        .as_array()
        .unwrap()
        .iter()
        .filter_map(parse_wrapped_track)
        .collect();
    assert_eq!(dom_songs.len(), 50);
    drop(dom_songs);
    drop(val);
    let (dom_allocs, dom_bytes) = snapshot_allocs();

    reset_allocs();
    let (stream_songs, more) = decode_paged_tracks(&payload).unwrap();
    assert!(more && stream_songs.len() == 50);
    drop(stream_songs);
    let (stream_allocs, stream_bytes) = snapshot_allocs();

    println!(
        "alloc 50-track bloated page ({payload_kb:.1} KiB): DOM={dom_allocs} allocs/{:.1} KiB, streaming={stream_allocs} allocs/{:.1} KiB ({:.1}x fewer allocs, {:.1}x fewer bytes)",
        dom_bytes as f64 / 1024.0,
        stream_bytes as f64 / 1024.0,
        dom_allocs as f64 / stream_allocs as f64,
        dom_bytes as f64 / stream_bytes as f64
    );

    let mut dom_samples = Vec::with_capacity(rounds);
    let mut stream_samples = Vec::with_capacity(rounds);
    for _ in 0..rounds {
        let t0 = Instant::now();
        let mut count = 0usize;
        for _ in 0..iters {
            let val: Value = serde_json::from_slice(&payload).unwrap();
            let songs: Vec<_> = val["items"]
                .as_array()
                .unwrap()
                .iter()
                .filter_map(parse_wrapped_track)
                .collect();
            count += songs.len();
        }
        assert_eq!(count, 50 * iters);
        dom_samples.push(t0.elapsed().as_secs_f64() * 1_000_000.0 / iters as f64);

        let t1 = Instant::now();
        let mut count2 = 0usize;
        for _ in 0..iters {
            let (songs, more) = decode_paged_tracks(&payload).unwrap();
            assert!(more);
            count2 += songs.len();
        }
        assert_eq!(count2, 50 * iters);
        stream_samples.push(t1.elapsed().as_secs_f64() * 1_000_000.0 / iters as f64);
    }

    let dom_med = median_us(&mut dom_samples);
    let stream_med = median_us(&mut stream_samples);
    println!(
        "parse 50-track bloated page ({payload_kb:.1} KiB): DOM={dom_med:.1} us, streaming={stream_med:.1} us, speedup={:.2}x",
        dom_med / stream_med
    );

    // 2. End-to-end coalescing, TTL cache, gzip wire size, token cache, playlists.
    let server = FakeServer::start();
    server
        .configure(json!({ "delay_ms": 20, "bloated_markets": true, "keep_alive": true }))
        .await;

    let store = Arc::new(CountingStore {
        inner: MemoryTokenStore::new(Some(Tokens {
            access_token: "seed-access-token".into(),
            refresh_token: Some("r".into()),
            expires_at_unix_ms: future_ms(3600),
            scope: Some(SCOPES.join(" ")),
        })),
        loads: AtomicUsize::new(0),
    });

    let cfg = ClientConfig {
        client_id: "bench-client-id".into(),
        auth_base_url: server.base_url.clone(),
        api_base_url: format!("{}/v1", server.base_url),
        request_timeout: Duration::from_secs(5),
        max_retry_after: Duration::from_secs(2),
        get_cache_ttl: Duration::from_secs(1),
        get_cache_max_entries: 32,
        quota_cooldown: Duration::from_secs(60),
    };
    let client = SpotifyClient::new(cfg, store.clone()).unwrap();

    // 8 concurrent identical searches -> 1 HTTP call.
    let t_coal = Instant::now();
    let mut tasks = Vec::new();
    for _ in 0..8 {
        let c = client.clone();
        tasks.push(tokio::spawn(async move { c.search("coal").await.unwrap() }));
    }
    for t in tasks {
        assert_eq!(t.await.unwrap().len(), 3);
    }
    let coal_ms = t_coal.elapsed().as_secs_f64() * 1000.0;
    let coal_hits = server.stats().await["requests"]
        .as_array()
        .unwrap()
        .iter()
        .filter(|r| r["path"] == "/v1/search")
        .count();
    println!(
        "8 concurrent identical searches: http_requests={coal_hits} (vs 8 without coalescing), elapsed={coal_ms:.1} ms"
    );

    // 5 repeat searches within TTL (pure cache hits).
    let t_cache = Instant::now();
    for _ in 0..5 {
        assert_eq!(client.search("coal").await.unwrap().len(), 3);
    }
    let cache_us = t_cache.elapsed().as_secs_f64() * 1_000_000.0;
    let total_search_hits = server.stats().await["requests"]
        .as_array()
        .unwrap()
        .iter()
        .filter(|r| r["path"] == "/v1/search")
        .count();
    println!(
        "5 repeat searches within TTL: total_http_requests={total_search_hits} (0 new), cache_elapsed={cache_us:.1} us"
    );

    // Uncompressed vs gzip wire size on 20 bloated liked(0) calls.
    server.reset().await;
    server
        .configure(json!({ "bloated_markets": true, "keep_alive": true, "gzip": false }))
        .await;
    let t_plain = Instant::now();
    for _ in 0..20 {
        client.clear_cache();
        assert_eq!(client.liked(0).await.unwrap().items.len(), 49);
    }
    let plain_ms = t_plain.elapsed().as_secs_f64() * 1000.0;
    let plain_wire = server.stats().await["bytes_sent"].as_u64().unwrap();

    server.reset().await;
    server
        .configure(json!({ "bloated_markets": true, "keep_alive": true, "gzip": true }))
        .await;
    let t_gz = Instant::now();
    for _ in 0..20 {
        client.clear_cache();
        assert_eq!(client.liked(0).await.unwrap().items.len(), 49);
    }
    let gz_ms = t_gz.elapsed().as_secs_f64() * 1000.0;
    let gz_wire = server.stats().await["bytes_sent"].as_u64().unwrap();
    let token_loads = store.loads.load(Ordering::Relaxed);

    println!(
        "20 uncached bloated liked(0) plain: wire={:.1} KiB, elapsed={plain_ms:.1} ms ({:.2} ms/call)",
        plain_wire as f64 / 1024.0,
        plain_ms / 20.0
    );
    println!(
        "20 uncached bloated liked(0) gzip:  wire={:.1} KiB ({:.1}x smaller), elapsed={gz_ms:.1} ms ({:.2} ms/call), token_store_loads={token_loads}",
        gz_wire as f64 / 1024.0,
        plain_wire as f64 / gz_wire as f64,
        gz_ms / 20.0
    );

    // Parallel playlists (250 playlists = 5 pages, concurrency cap 4).
    server.reset().await;
    server
        .configure(json!({ "playlist_count": 250, "playlist_delay_ms": 20, "keep_alive": true }))
        .await;
    client.clear_cache();
    let t_pl = Instant::now();
    assert_eq!(client.playlists().await.unwrap().len(), 250);
    let pl_ms = t_pl.elapsed().as_secs_f64() * 1000.0;
    let max_c = server.stats().await["max_playlist_concurrency"]
        .as_u64()
        .unwrap();
    println!(
        "250 playlists (5 pages, 20 ms delay): elapsed={pl_ms:.1} ms, max_concurrency={max_c}"
    );
}
