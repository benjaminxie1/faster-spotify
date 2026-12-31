<p align="center">
  <img src="assets/icon.png" alt="Faster Spotify icon" width="88" height="88">
</p>

<h1 align="center">Faster Spotify</h1>

<p align="center"><strong>Your Spotify, in a 2 MB Mac app.</strong><br>Linux and Windows versions are being built.</p>

<p align="center">
  <a href="#install"><strong>Install</strong></a> ·
  <a href="#start-listening">Getting started</a> ·
  <a href="mac/README.md">User guide</a> ·
  <a href="#contributing">Contribute</a>
</p>

<p align="center">
  <img src="https://img.shields.io/badge/Built_with-Swift-f05138" alt="Built with Swift">
  <img src="https://img.shields.io/badge/macOS-24292f" alt="macOS">
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-2ea44f" alt="MIT license"></a>
</p>

Faster Spotify is a Spotify client written in Swift with Apple's own SwiftUI and AppKit. It plays music through [Soloist](https://developer.spotify.com/documentation/soloist), Spotify's official lightweight player, and has no browser engine.

**You need Spotify Premium.**

**This is early.** You build it yourself for now, and it has only been used on one Mac.

![The Faster Spotify window with recently played songs and the player bar, showing sample songs](assets/screenshot.png)

[Features](#what-you-can-do) · [Install](#install) · [First song](#start-listening) · [Mini player](#the-mini-player) · [Measurements](#how-fast-how-small) · [Help](#guides-and-help)

## What you can do

| Feature | What it does |
|---|---|
| **Library and search** | Open recently played, Liked Songs and your playlists. Start typing as soon as the window appears. |
| **Playback on this Mac** | Music plays in the app itself. No browser tab and no Spotify desktop app. |
| **Your other devices** | Control playback on a phone, speaker or another computer from the Devices menu. |
| **Queue** | See what is next beside the list, and add songs to it. |
| **Mini player** | A small floating player that stays on top. |
| **Keyboard** | ⌥Space brings the window forward, ⌘K searches, arrows and Return pick and play, Space pauses. Media keys work too. |

Being worked on: Home, albums, artist pages, liking songs, playlist editing, optional lyrics, an equalizer and visualizers.

## Install

There is no download yet. With Xcode installed, build it:

```sh
git clone https://github.com/benjaminxie1/faster-spotify.git
cd faster-spotify/mac
bash build.sh
```

Then move `Faster Spotify.app` from the `mac` folder to Applications. It is built and tested on macOS 27 with Apple silicon.

## Start listening

1. **Get a client ID.** In the [Spotify developer dashboard](https://developer.spotify.com/dashboard), create an app with **Web API** ticked and the redirect URI `http://127.0.0.1:8989/login`. It is free. Everyone uses their own, because Spotify limits how many people can share one.
2. **Sign in.** Paste the client ID into Faster Spotify and choose **Connect Spotify**. Approve it in your browser and come back.
3. **Set up the player.** The app downloads Soloist from Spotify (about 26 MB) and asks for a free [Soloist key](https://developer.spotify.com/dashboard/soloist).
4. **Pair it once.** In the Spotify app on a phone or computer on the same network, pick **Faster Spotify Player** from the devices list. If it does not appear, allow Faster Spotify under System Settings → Privacy & Security → Local Network.

## The mini player

A glass pill that floats above your other windows. Drag it anywhere, double-click it to open the main window, and right-click it to hide it. Bring it back with ⇧⌘M.

## How fast, how small

Measured in December 2026 on one Apple silicon Mac.

| | Faster Spotify | Official app |
|---|---|---|
| Memory while playing, player included | 87 MB (version 0.4) | 943 MB |
| App size | 2.2 MB, plus Spotify's 26 MB player | not measured |
| Launch to a search field you can type in | 0.11 s, with simulated data | not measured |

The app's own memory stayed at 56 MB through 1,200 simulated song changes. The official app was freshly opened, so its number may differ in longer use. More in [mac/README.md](mac/README.md#measurements).

## Guides and help

| You want to… | Read |
|---|---|
| Learn the shortcuts and controls | [User guide](mac/README.md#playback) |
| Know why it uses Soloist | [Why Soloist](mac/README.md#why-soloist) |
| Know what is stored | Your sign-in and player key stay on your Mac, in `~/Library/Application Support/Needle`. The app sends no analytics. **Sign Out** removes the sign-in. |
| Report a bug or suggest something | [Open an issue](https://github.com/benjaminxie1/faster-spotify/issues) |

## Contributing

Bug reports and pull requests are welcome. You can run every check without a Spotify account. They are silent and never open a window:

```sh
bash QUALITY_GATES.sh
```

- `mac/` is the Swift app.
- `linux/` is the start of the Rust version for Linux and Windows. Sign-in and search work against a simulated Spotify; there is no window yet.
- `BENCHMARK.sh` compares the speed of two builds.

Much of the code is written with AI coding tools and checked by these tests. Never put keys, tokens or Spotify's player in an issue or pull request.

## License

[MIT](LICENSE). It covers this code, not Spotify's player, name or content.

Faster Spotify is not affiliated with, endorsed by or sponsored by Spotify. Spotify is a trademark of Spotify AB. The layout of this page follows [Spotifast](https://github.com/crmne/spotifast), another native Spotify client.
