# Faster Spotify

A macOS player for Spotify Premium, in Swift. It talks to the Spotify Web API itself (Web.swift) for search, library and other devices, and uses [Spotify Soloist](https://developer.spotify.com/documentation/soloist), Spotify's official headless player, for sound. No browser tab or Spotify Desktop needed.

## Playback

On first run the app walks through three steps: download Soloist from Spotify, paste a Soloist API key (made at https://developer.spotify.com/dashboard/soloist), then pick "Faster Spotify Player" once in the Spotify app on a phone on the same Wi-Fi. The app starts and stops Soloist itself. The Devices menu can still control other Spotify Connect devices.

Soloist lives in ~/Library/Application Support/Needle/bin, its key and session in Needle/soloist. Never commit or share either; Spotify does not allow redistributing the binary. Builds expire after 90 days, so the app fetches a new one after 45. Its control port is loopback only, on a random port, and has no authentication, so other programs on this Mac could reach it.

- Option + Space brings the window forward. Command + K focuses search. Type a song or artist, use arrows and press Return. During startup the native search field accepts a query before the library connects.
- Select a row with one click. Double-click a song or click its left play icon to play. Click a playlist to browse. The large play button starts a playlist in its Spotify context. Starting an individual track within a playlist plays the remainder of that page.
- Right-click a track to play or queue it. The queue button opens Next up alongside the list. Back and forward restore browsing history. Liked songs and playlist pages contain up to 50 items. Search returns up to ten tracks.
- Space toggles playback outside a nonempty search. Escape and Command + W hide the window. Command + Q quits. Volume is specific to the selected device and depends on its capabilities.

This is an unofficial local app. Each person signs in with their own free client ID: create an app at https://developer.spotify.com/dashboard with **Web API** ticked and the redirect URI `http://127.0.0.1:8989/login`, then paste its client ID on the sign-in screen. The app asks for seven permissions, all for reading the library and controlling playback; it cannot change your library or playlists. A sign-in from version 0.5 or older keeps working until you sign out. Spotify does not list the songs of its own editorial playlists (you can still play them), and the sign-in ends after six months. The sign-in is kept in ~/Library/Application Support/Needle, readable only by you, and Sign Out removes it. To revoke access, manage connected apps in your Spotify account.

## Why Soloist

librespot, the usual open-source engine, gets "audio key error 0 1": Spotify is [phasing out](https://github.com/librespot-org/librespot/issues/1649) the key service it relies on, and there is no fix. Soloist is the supported replacement.

## Measurements

The browser figures below are from an old version. In 0.4, with Soloist playing, app, Rust helper and player together use 86.7 MB (median of 25 samples, range 87-90); see perf/soloist-memory.py.

The official Spotify app (perf/spotify-memory.py, 2026-12-30): 996 MB idle about 20 s after launch, 943 MB while playing (median of 25 samples, range 931-945). It was freshly opened and not browsed, so longer sessions may differ.

Five warm-cache process starts reached the first native search window in 253–285 ms, median 254 ms. Reopening took 21–36 ms, median 30 ms. This is a synthetic test from process spawn to window display with a simulated connection. It excludes time for Spotify data, browser startup, and first audio. Cold launches and launches under memory pressure can be slower.

During verified browser playback 30 one-second samples of macOS physical footprint yielded 58.37 MiB median for the app and helper and 482.61 MiB median including Firefox’s Spotify content process. The combined range was 464.32–548.21 MiB. This excludes shared Firefox processes and cannot isolate other work sharing the same content process. See perf/working.csv, perf/report.py and perf/final-times.log. The earlier 62.2 MiB reading was silent.

## Build

Run `bash ui.sh`; it needs only Xcode. `bash build.sh` also draws the icon. Then, all hidden, silent and offline:

- `"Faster Spotify.app/Contents/MacOS/Faster Spotify" --web-test`: sign-in, tokens, limits and requests against fake-spotify.py
- `--engine-test`: playback on this Mac against fake-soloist.py
- `--test`: the interface; `python3 benchmark.py`: timing

Up to 0.5 this was done by a 28 MB Rust helper built from spotify-player.

## Mini player and long sessions (0.4)

- The mini player is a floating Liquid Glass pill, top right by default. Drag to move it, double-click to open the main window, right-click to hide it. Bring it back with the overlapping-squares button in the player bar or ⇧⌘M.
- `"Faster Spotify.app/Contents/MacOS/Faster Spotify" --soak` runs 1,200 song changes and about 10,000 covers offline in under a minute, and fails if memory climbs 3 MB or more after warm-up. Result on 2026-12-30: 56.9 MB to 57.5 MB. It covers the app’s own window and images, not Soloist.

Tests and benchmarks run hidden: no visible window, Dock icon or focus change. Add `--visible` to watch one. In 0.4.1, a song, pause or next pressed while a list is still starting now takes effect instead of being undone by the list.
