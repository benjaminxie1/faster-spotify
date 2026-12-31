#!/usr/bin/env python3
"""Standalone fake Spotify Accounts + Web API server for offline tests.

No real network calls, no Spotify credentials, Python 3 stdlib only.
Binds to 127.0.0.1:0 (or --port), handles concurrent requests, and supports
dynamic fault injection (slow, failing, 401, 429, QUOTA_EXCEEDED, hung replies)
through /_fake/* endpoints.
"""

from __future__ import annotations

import argparse
import base64
import gzip
import hashlib
import json
import os
import signal
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from typing import Any
from urllib.parse import parse_qs, urlencode, urlparse


def b64url_sha256(verifier: str) -> str:
    digest = hashlib.sha256(verifier.encode("ascii")).digest()
    return base64.urlsafe_b64encode(digest).rstrip(b"=").decode("ascii")


MARKETS_185 = [f"{chr(65 + (i // 26))}{chr(65 + (i % 26))}" for i in range(185)]


def make_track(
    track_id: str,
    title: str,
    artists: list[str],
    album: str = "Test Album",
    duration_ms: int = 210_000,
    small_cover: str = "https://i.scdn.co/image/small",
    large_cover: str = "https://i.scdn.co/image/large",
    bloated_markets: bool = False,
) -> dict[str, Any]:
    album_obj: dict[str, Any] = {
        "name": album,
        "images": [
            {"url": large_cover, "width": 640, "height": 640},
            {"url": small_cover, "width": 64, "height": 64},
        ],
    }
    track_obj: dict[str, Any] = {
        "id": track_id,
        "uri": f"spotify:track:{track_id}",
        "type": "track",
        "name": title,
        "artists": [{"name": a} for a in artists],
        "album": album_obj,
        "duration_ms": duration_ms,
    }
    if bloated_markets:
        album_obj["available_markets"] = MARKETS_185
        album_obj["external_urls"] = {"spotify": f"https://open.spotify.com/album/{track_id}"}
        album_obj["release_date"] = "2024-01-01"
        album_obj["album_type"] = "album"
        track_obj["available_markets"] = MARKETS_185
        track_obj["external_urls"] = {"spotify": f"https://open.spotify.com/track/{track_id}"}
        track_obj["external_ids"] = {"isrc": f"USRC{track_id.upper()[:8]:0<8}"}
        track_obj["disc_number"] = 1
        track_obj["track_number"] = 1
        track_obj["explicit"] = False
        track_obj["is_local"] = False
        track_obj["popularity"] = 50
    return track_obj


DEFAULT_SEARCH_TRACKS = [
    make_track("s1", "First Light", ["Clara"], "Morning", 185_000),
    make_track("s2", "東京・ソウル・أغنية 🎵", ["Artist A", "Artist B"], "Unicode LP", 240_000),
    make_track("s3", "Late Train", ["Nightline"], "Transit", 198_000),
]


class FakeState:
    def __init__(self) -> None:
        self.lock = threading.Lock()
        self.reset()

    def reset(self) -> None:
        with self.lock:
            self.requests: list[dict[str, Any]] = []
            self.auth_codes: dict[str, dict[str, str]] = {}
            self.valid_tokens: set[str] = {"seed-access-token"}
            self.revoked_tokens: set[str] = set()
            self.token_seq = 0
            self.playlist_active = 0
            self.max_playlist_concurrency = 0
            self.bytes_sent = 0
            self.config: dict[str, Any] = {
                "delay_ms": 0,
                "hang_paths": [],
                "rules": [],
                "refresh_returns_new_token": True,
                "refresh_invalid_grant": False,
                "playlist_count": 3,
                "playlist_delay_ms": 0,
                "liked_count": 65,
                "playlist_item_count": 55,
                "bloated_markets": False,
                "keep_alive": False,
                "gzip": False,
                "playback_state": {
                    "is_playing": True,
                    "progress_ms": 42_000,
                    "shuffle_state": True,
                    "repeat_state": "context",
                    "item": make_track("now1", "Now Playing", ["House Band"], "Live", 200_000),
                    "device": {
                        "id": "dev-local",
                        "name": "Simulated Player",
                        "volume_percent": 65,
                        "is_active": True,
                        "is_restricted": False,
                    },
                },
            }

    def next_token(self, prefix: str) -> str:
        with self.lock:
            self.token_seq += 1
            tok = f"{prefix}-{self.token_seq}"
            if prefix == "access":
                self.valid_tokens.add(tok)
            return tok

    def record(self, method: str, path: str, query: str, headers: dict[str, str], body: str) -> None:
        with self.lock:
            self.requests.append(
                {
                    "method": method,
                    "path": path,
                    "query": query,
                    "authorization": headers.get("authorization", ""),
                    "body": body,
                    "ts_ms": int(time.time() * 1000),
                }
            )

    def match_rule(self, method: str, path: str) -> dict[str, Any] | None:
        with self.lock:
            rules = self.config.get("rules", [])
            for rule in rules:
                rem = rule.get("remaining")
                if rem is not None and rem <= 0:
                    continue
                rm = rule.get("method")
                if rm and rm.upper() != method.upper():
                    continue
                prefix = rule.get("path_prefix", "")
                if prefix and not path.startswith(prefix):
                    continue
                exact = rule.get("path")
                if exact and path != exact:
                    continue
                if rem is not None:
                    rule["remaining"] = rem - 1
                return dict(rule)
        return None


def make_handler(state: FakeState):
    class Handler(BaseHTTPRequestHandler):
        protocol_version = "HTTP/1.1"

        def log_message(self, format: str, *args: Any) -> None:  # noqa: A002
            pass

        def _read_body(self) -> str:
            length = int(self.headers.get("Content-Length", "0") or "0")
            if length <= 0:
                return ""
            return self.rfile.read(length).decode("utf-8", errors="replace")

        def _send_json(
            self,
            status: int,
            payload: Any,
            extra_headers: dict[str, str] | None = None,
        ) -> None:
            raw = json.dumps(payload).encode("utf-8")
            self._send_bytes(status, raw, "application/json", extra_headers)

        def _conn_header(self) -> str:
            with state.lock:
                ka = bool(state.config.get("keep_alive", False))
            if ka and self.headers.get("Connection", "").lower() != "close":
                self.close_connection = False
                return "keep-alive"
            self.close_connection = True
            return "close"

        def _send_bytes(
            self,
            status: int,
            raw: bytes,
            content_type: str = "application/json",
            extra_headers: dict[str, str] | None = None,
        ) -> None:
            accept_enc = self.headers.get("Accept-Encoding", "").lower()
            with state.lock:
                use_gzip = bool(state.config.get("gzip", False)) and "gzip" in accept_enc
            headers_out = dict(extra_headers or {})
            if use_gzip and raw and "Content-Encoding" not in headers_out:
                raw = gzip.compress(raw, compresslevel=6)
                headers_out["Content-Encoding"] = "gzip"
            if not self.path.startswith("/_fake/"):
                with state.lock:
                    state.bytes_sent += len(raw)
            try:
                self.send_response(status)
                self.send_header("Content-Type", content_type)
                self.send_header("Content-Length", str(len(raw)))
                self.send_header("Connection", self._conn_header())
                for k, v in headers_out.items():
                    self.send_header(k, str(v))
                self.end_headers()
                if raw:
                    self.wfile.write(raw)
            except (BrokenPipeError, ConnectionResetError):
                pass

        def _send_empty(self, status: int, extra_headers: dict[str, str] | None = None) -> None:
            try:
                self.send_response(status)
                self.send_header("Content-Length", "0")
                self.send_header("Connection", self._conn_header())
                if extra_headers:
                    for k, v in extra_headers.items():
                        self.send_header(k, str(v))
                self.end_headers()
            except (BrokenPipeError, ConnectionResetError):
                pass

        def _hang_forever(self) -> None:
            # Hold socket open without replying until the client closes or times out.
            try:
                self.connection.settimeout(1.0)
                for _ in range(30):
                    try:
                        chunk = self.connection.recv(1)
                        if not chunk:
                            return
                    except TimeoutError:
                        continue
            except OSError:
                pass

        def _check_bearer(self) -> tuple[bool, str]:
            auth = self.headers.get("Authorization", "")
            if not auth.startswith("Bearer "):
                return False, ""
            tok = auth[len("Bearer ") :].strip()
            with state.lock:
                if tok in state.revoked_tokens:
                    return False, tok
                if tok in state.valid_tokens:
                    return True, tok
            return False, tok

        def _handle_control(self, method: str, path: str, body: str) -> bool:
            if path == "/_fake/health":
                self._send_json(200, {"ok": True})
                return True
            if path == "/_fake/reset" and method == "POST":
                state.reset()
                self._send_json(200, {"ok": True})
                return True
            if path == "/_fake/config" and method == "POST":
                patch = json.loads(body or "{}")
                with state.lock:
                    if "revoke_tokens" in patch:
                        for t in patch.pop("revoke_tokens"):
                            state.revoked_tokens.add(t)
                    if "add_valid_tokens" in patch:
                        for t in patch.pop("add_valid_tokens"):
                            state.valid_tokens.add(t)
                            state.revoked_tokens.discard(t)
                    state.config.update(patch)
                self._send_json(200, {"ok": True})
                return True
            if path == "/_fake/requests" and method == "GET":
                with state.lock:
                    reqs = list(state.requests)
                    max_c = state.max_playlist_concurrency
                    bytes_sent = state.bytes_sent
                self._send_json(
                    200,
                    {
                        "requests": reqs,
                        "max_playlist_concurrency": max_c,
                        "bytes_sent": bytes_sent,
                    },
                )
                return True
            return False

        def _dispatch(self, method: str) -> None:
            parsed = urlparse(self.path)
            path = parsed.path
            qs = parse_qs(parsed.query, keep_blank_values=True)
            body = self._read_body()
            headers_lc = {k.lower(): v for k, v in self.headers.items()}

            if self._handle_control(method, path, body):
                return

            state.record(method, path, parsed.query, headers_lc, body)

            # Check fault-injection rules first.
            rule = state.match_rule(method, path)
            if rule is not None:
                if rule.get("hang"):
                    self._hang_forever()
                    return
                delay = int(rule.get("delay_ms", 0))
                if delay > 0:
                    time.sleep(delay / 1000.0)
                status = int(rule.get("status", 500))
                extra_headers = rule.get("headers") or {}
                if "raw_body" in rule:
                    self._send_bytes(
                        status,
                        rule["raw_body"].encode("utf-8"),
                        extra_headers.get("Content-Type", "text/plain"),
                        extra_headers,
                    )
                    return
                payload = rule.get("body", {"error": {"status": status, "message": "Injected fault"}})
                if payload is None:
                    self._send_empty(status, extra_headers)
                else:
                    self._send_json(status, payload, extra_headers)
                return

            with state.lock:
                hang_paths = list(state.config.get("hang_paths", []))
                default_delay = int(state.config.get("delay_ms", 0))

            if any(path.startswith(p) for p in hang_paths):
                self._hang_forever()
                return
            if default_delay > 0:
                time.sleep(default_delay / 1000.0)

            if path == "/authorize" and method == "GET":
                self._handle_authorize(qs)
            elif path == "/api/token" and method == "POST":
                self._handle_token(body)
            elif path.startswith("/v1/"):
                self._handle_api(method, path, qs, body)
            else:
                self._send_json(404, {"error": {"status": 404, "message": f"Unknown path {path}"}})

        def _handle_authorize(self, qs: dict[str, list[str]]) -> None:
            def one(k: str) -> str:
                return qs.get(k, [""])[0]

            client_id = one("client_id")
            redirect_uri = one("redirect_uri")
            response_type = one("response_type")
            challenge = one("code_challenge")
            method = one("code_challenge_method")
            auth_state = one("state")
            scope = one("scope")

            if response_type != "code" or method != "S256" or not client_id or not challenge or not auth_state:
                self._send_json(400, {"error": "invalid_request"})
                return
            if not (redirect_uri.startswith("http://127.0.0.1:") or redirect_uri.startswith("http://[::1]:")):
                self._send_json(400, {"error": "invalid_redirect_uri"})
                return

            code = state.next_token("code")
            with state.lock:
                state.auth_codes[code] = {
                    "client_id": client_id,
                    "redirect_uri": redirect_uri,
                    "code_challenge": challenge,
                    "scope": scope,
                }
            sep = "&" if "?" in redirect_uri else "?"
            location = f"{redirect_uri}{sep}{urlencode({'code': code, 'state': auth_state})}"
            self._send_empty(302, {"Location": location})

        def _handle_token(self, body: str) -> None:
            form = parse_qs(body, keep_blank_values=True)

            def one(k: str) -> str:
                return form.get(k, [""])[0]

            grant_type = one("grant_type")
            client_id = one("client_id")
            if not client_id:
                self._send_json(400, {"error": "invalid_client", "error_description": "missing client_id"})
                return

            if grant_type == "authorization_code":
                code = one("code")
                redirect_uri = one("redirect_uri")
                verifier = one("code_verifier")
                with state.lock:
                    entry = state.auth_codes.pop(code, None)
                if entry is None:
                    self._send_json(400, {"error": "invalid_grant", "error_description": "unknown code"})
                    return
                if entry["client_id"] != client_id or entry["redirect_uri"] != redirect_uri:
                    self._send_json(400, {"error": "invalid_grant", "error_description": "mismatch"})
                    return
                if b64url_sha256(verifier) != entry["code_challenge"]:
                    self._send_json(400, {"error": "invalid_grant", "error_description": "bad pkce verifier"})
                    return
                access = state.next_token("access")
                refresh = state.next_token("refresh")
                self._send_json(
                    200,
                    {
                        "access_token": access,
                        "token_type": "Bearer",
                        "expires_in": 3600,
                        "refresh_token": refresh,
                        "scope": entry["scope"],
                    },
                )
                return

            if grant_type == "refresh_token":
                refresh_in = one("refresh_token")
                if not refresh_in:
                    self._send_json(400, {"error": "invalid_request"})
                    return
                with state.lock:
                    inv = bool(state.config.get("refresh_invalid_grant", False))
                    send_new_refresh = bool(state.config.get("refresh_returns_new_token", True))
                if inv:
                    self._send_json(400, {"error": "invalid_grant", "error_description": "Refresh token revoked"})
                    return
                access = state.next_token("access")
                resp: dict[str, Any] = {
                    "access_token": access,
                    "token_type": "Bearer",
                    "expires_in": 3600,
                }
                if send_new_refresh:
                    resp["refresh_token"] = state.next_token("refresh")
                self._send_json(200, resp)
                return

            self._send_json(400, {"error": "unsupported_grant_type"})

        def _handle_api(self, method: str, path: str, qs: dict[str, list[str]], body: str) -> None:
            ok, _tok = self._check_bearer()
            if not ok:
                self._send_json(401, {"error": {"status": 401, "message": "The access token expired"}})
                return

            def q_int(name: str, default: int) -> int:
                try:
                    return int(qs.get(name, [str(default)])[0])
                except ValueError:
                    return default

            if path == "/v1/search" and method == "GET":
                limit = q_int("limit", 10)
                if limit > 10:
                    self._send_json(400, {"error": {"status": 400, "message": "Invalid limit"}})
                    return
                items = DEFAULT_SEARCH_TRACKS[:limit]
                self._send_json(200, {"tracks": {"items": items, "limit": limit, "total": len(DEFAULT_SEARCH_TRACKS)}})
                return

            if path == "/v1/me/player/recently-played" and method == "GET":
                items = [
                    {"track": make_track("r1", "Repeat Name", ["One"], "A", 180_000)},
                    {"track": make_track("r2", "Unique Song", ["Two"], "B", 200_000)},
                    {"track": make_track("r3", "Repeat Name", ["Three"], "C", 190_000)},
                    {"item": make_track("r4", "Feb Shape", ["Four"], "D", 210_000)},
                ]
                self._send_json(200, {"items": items})
                return

            if path == "/v1/me/tracks" and method == "GET":
                limit = q_int("limit", 50)
                offset = q_int("offset", 0)
                with state.lock:
                    total = int(state.config.get("liked_count", 65))
                    bloated = bool(state.config.get("bloated_markets", False))
                end = min(offset + limit, total)
                items = []
                for idx in range(offset, end):
                    if idx == 1:
                        items.append({"item": None})
                        continue
                    key = "item" if idx % 2 == 0 else "track"
                    items.append(
                        {
                            key: make_track(
                                f"lk{idx}",
                                f"Liked {idx}",
                                ["Artist"],
                                "Liked LP",
                                180_000,
                                bloated_markets=bloated,
                            )
                        }
                    )
                nxt = f"http://127.0.0.1/v1/me/tracks?limit={limit}&offset={end}" if end < total else None
                self._send_json(200, {"items": items, "limit": limit, "offset": offset, "total": total, "next": nxt})
                return

            if path == "/v1/me/playlists" and method == "GET":
                limit = q_int("limit", 50)
                offset = q_int("offset", 0)
                with state.lock:
                    total = int(state.config.get("playlist_count", 3))
                    delay = int(state.config.get("playlist_delay_ms", 0))
                    state.playlist_active += 1
                    if state.playlist_active > state.max_playlist_concurrency:
                        state.max_playlist_concurrency = state.playlist_active
                try:
                    if delay > 0:
                        time.sleep(delay / 1000.0)
                    end = min(offset + limit, total)
                    items = [
                        {
                            "id": f"pl{idx}",
                            "uri": f"spotify:playlist:pl{idx}",
                            "name": f"Playlist {idx}",
                            "owner": {"display_name": f"Owner {idx}"},
                            "images": [
                                {"url": f"https://i.scdn.co/pl/{idx}/lg"},
                                {"url": f"https://i.scdn.co/pl/{idx}/sm"},
                            ],
                        }
                        for idx in range(offset, end)
                    ]
                    nxt = f"http://127.0.0.1/v1/me/playlists?limit={limit}&offset={end}" if end < total else None
                    self._send_json(200, {"items": items, "limit": limit, "offset": offset, "total": total, "next": nxt})
                finally:
                    with state.lock:
                        state.playlist_active -= 1
                return

            if path.startswith("/v1/playlists/") and path.endswith("/items") and method == "GET":
                pl_id = path[len("/v1/playlists/") : -len("/items")]
                if pl_id in ("restricted", "missing"):
                    self._send_json(404, {"error": {"status": 404, "message": "Resource not found"}})
                    return
                limit = q_int("limit", 50)
                offset = q_int("offset", 0)
                with state.lock:
                    total = int(state.config.get("playlist_item_count", 55))
                end = min(offset + limit, total)
                items = []
                for idx in range(offset, end):
                    if idx == 2:
                        items.append({"item": None})
                    elif idx == 3:
                        items.append({"item": {"type": "episode", "id": "ep1", "name": "Podcast Ep"}})
                    else:
                        items.append({"item": make_track(f"{pl_id}-t{idx}", f"Track {idx}", ["PL Artist"], "PL Album", 195_000)})
                nxt = f"http://127.0.0.1/v1/playlists/{pl_id}/items?limit={limit}&offset={end}" if end < total else None
                self._send_json(200, {"items": items, "limit": limit, "offset": offset, "total": total, "next": nxt})
                return

            if path == "/v1/me/player/devices" and method == "GET":
                self._send_json(
                    200,
                    {
                        "devices": [
                            {
                                "id": "dev-local",
                                "name": "Simulated Player",
                                "volume_percent": 65,
                                "is_active": True,
                                "is_restricted": False,
                            },
                            {
                                "id": "dev-phone",
                                "name": "Phone",
                                "volume_percent": 40,
                                "is_active": False,
                                "is_restricted": False,
                            },
                            {
                                "id": "dev-locked",
                                "name": "Restricted Speaker",
                                "volume_percent": 20,
                                "is_active": False,
                                "is_restricted": True,
                            },
                        ]
                    },
                )
                return

            if path == "/v1/me/player" and method == "GET":
                with state.lock:
                    ps = state.config.get("playback_state")
                if ps is None:
                    self._send_empty(204)
                else:
                    self._send_json(200, ps)
                return

            if path == "/v1/me/player/queue" and method == "GET":
                self._send_json(
                    200,
                    {
                        "currently_playing": make_track("now1", "Now Playing", ["House Band"], "Live", 200_000),
                        "queue": [
                            make_track("q1", "Up Next 1", ["Queue Artist"], "Queue LP", 170_000),
                            make_track("q2", "Up Next 2", ["Queue Artist"], "Queue LP", 180_000),
                        ],
                    },
                )
                return

            if path in (
                "/v1/me/player",
                "/v1/me/player/play",
                "/v1/me/player/pause",
                "/v1/me/player/seek",
                "/v1/me/player/volume",
                "/v1/me/player/shuffle",
                "/v1/me/player/repeat",
            ) and method == "PUT":
                self._send_empty(204)
                return

            if path in (
                "/v1/me/player/next",
                "/v1/me/player/previous",
                "/v1/me/player/queue",
            ) and method == "POST":
                self._send_empty(204)
                return

            self._send_json(404, {"error": {"status": 404, "message": f"Unhandled {method} {path}"}})

        def do_GET(self) -> None:  # noqa: N802
            self._dispatch("GET")

        def do_POST(self) -> None:  # noqa: N802
            self._dispatch("POST")

        def do_PUT(self) -> None:  # noqa: N802
            self._dispatch("PUT")

    return Handler


def main() -> None:
    parser = argparse.ArgumentParser(description="Fake Spotify server for offline tests")
    parser.add_argument("--port", type=int, default=0, help="Port to bind on 127.0.0.1 (0 for ephemeral)")
    parser.add_argument("--port-file", type=str, default="", help="Write bound port to this file")
    args = parser.parse_args()

    state = FakeState()
    server = ThreadingHTTPServer(("127.0.0.1", args.port), make_handler(state))
    server.daemon_threads = True
    port = server.server_address[1]

    if args.port_file:
        with open(args.port_file, "w", encoding="utf-8") as fh:
            fh.write(f"{port}\n")

    print(port, flush=True)

    def stop(_signum: int, _frame: Any) -> None:
        threading.Thread(target=server.shutdown, daemon=True).start()

    signal.signal(signal.SIGTERM, stop)
    signal.signal(signal.SIGINT, stop)

    try:
        server.serve_forever(poll_interval=0.1)
    finally:
        server.server_close()


if __name__ == "__main__":
    main()
