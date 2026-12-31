# `needle-webapi`

Cross-platform Spotify PKCE sign-in and Web API client. Linux-only code lives behind `src/platform/` (`0o600` secret file writes and XDG config dir on Unix; portable fallback for Windows).

## Quick contract for packages B, C, and D

- **No embedded client ID**: `ClientConfig::new(user_client_id)` rejects empty IDs. Each user provides their own Spotify Developer app client ID; redirect URI must be `http://127.0.0.1:<port><path>` (or `[::1]`), never `localhost`.
- **Scopes (`SCOPES`)**: 7 scopes only (`user-read-playback-state`, `user-modify-playback-state`, `user-read-currently-playing`, `playlist-read-private`, `playlist-read-collaborative`, `user-read-recently-played`, `user-library-read`).
- **Token storage**: pluggable `TokenStore` trait (`MemoryTokenStore`, atomic `0o600` `FileTokenStore`; OS keyring / Secret Service can implement it later without changing `SpotifyClient`).
- **Caching & rate limits**:
  - Single-flight token refresh (concurrent `401`s or expired tokens send exactly 1 refresh).
  - Pre-validated sensitive `Authorization` `HeaderValue` cached in memory (0 disk reads on fast path; call `reload_tokens()` if modified externally).
  - Concurrent identical `GET`s coalesce onto 1 HTTP request; if the leader task is cancelled, a waiting follower transparently takes over.
  - Bounded 1 s GET cache (max 32 entries) for catalog/library/devices/queue; `playback_state()` skips TTL cache so remote state stays fresh. Playback mutations invalidate `devices` and `queue` in O(1). Call `clear_cache()` on manual force-refresh.
  - `401` retries once; `429` parses `Retry-After` (seconds or HTTP-date, overflow-safe) and shares backoff; `QUOTA_EXCEEDED` trips a local 60 s circuit breaker (`clear_quota_pause()` to reset).
- **Wire decoding**: streaming `serde::Deserialize` with borrowed `Cow<'a, str>` fields skips unused Spotify fields (e.g., 185-country `available_markets`) directly in the byte stream; `reqwest` `gzip` is enabled automatically.

## Testing & benchmarking (offline only)

```bash
cd linux
cargo test --workspace
cargo run --release --example bench_webapi
```

Uses `linux/fakes/fake-spotify.py` (Python 3 stdlib, no network, no Spotify credentials).
