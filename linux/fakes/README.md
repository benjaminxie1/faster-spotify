# Fake Spotify server (`fake-spotify.py`)

Offline stand-in for Spotify Accounts (`accounts.spotify.com`) and the Web API (`api.spotify.com/v1`). Uses Python 3 stdlib only, binds to `127.0.0.1:0` (or `--port`), and handles concurrent requests.

## Running manually

```bash
python3 linux/fakes/fake-spotify.py --port 0
```

The bound port is printed on stdout (and written to `--port-file` if provided).

## Control endpoints

- `GET /_fake/health`: readiness probe (`{"ok": true}`).
- `POST /_fake/reset`: clears request log, auth codes, issued tokens, and resets config defaults.
- `GET /_fake/requests`: returns `{ "requests": [...], "max_playlist_concurrency": N, "bytes_sent": B }`.
- `POST /_fake/config`: updates runtime options:
  - `delay_ms`: default response delay in milliseconds.
  - `hang_paths`: path prefixes that hold the socket open without replying.
  - `rules`: list of `{ method?, path?, path_prefix?, status, headers?, body?, raw_body?, delay_ms?, hang?, remaining? }` overrides.
  - `refresh_returns_new_token`: bool (default `true`).
  - `refresh_invalid_grant`: bool (default `false`).
  - `revoke_tokens`: list of bearer tokens to treat as expired (`401`).
  - `add_valid_tokens`: list of bearer tokens to accept.
  - `bloated_markets`: bool (default `false`) — adds 185-country `available_markets` arrays to `/v1/me/tracks`.
  - `keep_alive`: bool (default `false`) — enables HTTP/1.1 persistent connections.
  - `gzip`: bool (default `false`) — compresses responses when client sends `Accept-Encoding: gzip`.
  - `playlist_count`, `playlist_delay_ms`, `liked_count`, `playlist_item_count`, `playback_state`.

No real Spotify accounts, keys, tokens, or network requests are ever used.
