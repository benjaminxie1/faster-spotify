<p align="center">
  <img src="assets/logo.svg" alt="Faster Spotify logo: a play button made of sound bars" width="128" height="128">
</p>

<h1 align="center">Faster Spotify</h1>

<p align="center"><strong>Your Spotify, in a 6.5 MB Mac app.</strong><br>Linux and Windows versions are being built.</p>

<p align="center">
  <a href="https://github.com/benjaminxie1/faster-spotify/releases/latest/download/Faster-Spotify.zip"><strong>Download for Mac</strong></a> ·
  <a href="#install">Install</a> ·
  <a href="https://benjaminxie1.github.io/faster-spotify/getting-started/">Getting started</a> ·
  <a href="https://benjaminxie1.github.io/faster-spotify/using-faster-spotify/">Everyday use</a> ·
  <a href="CONTRIBUTING.md">Contribute</a>
</p>

<p align="center">
  <img src="https://img.shields.io/badge/Built_with-Swift-35c463?labelColor=101216" alt="Built with Swift">
  <img src="https://img.shields.io/badge/macOS-Apple_silicon-35c463?labelColor=101216" alt="macOS on Apple silicon">
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-35c463?labelColor=101216" alt="MIT license"></a>
</p>

![The Home page with albums and playlists and the player bar, showing sample music](assets/hero.png)

Faster Spotify is a Spotify client written in Swift with Apple's own SwiftUI and AppKit. It plays music through [Soloist](https://developer.spotify.com/documentation/soloist), Spotify's official lightweight player, and has no browser engine.

**You need Spotify Premium.**

## What you can do

| Feature | What it does |
|---|---|
| **Play on this Mac** | Music plays in the app itself. No browser tab and no Spotify desktop app. |
| **Your library** | Home, albums, artists, playlists, Liked Songs and podcasts. |
| **Search** | Start typing as soon as the window appears, or paste a Spotify link. |
| **Likes and playlists** | Like songs, and make, edit and reorder your playlists. ⌘Z brings back a song you removed. |
| **Several songs at once** | Select, copy, paste and drag songs between playlists. |
| **Your order** | Sort the library, drag it into your own order, and pin what you use most. |
| **Sort and find** | Sort a playlist by title, artist, album, date or length. ⌘F searches the whole list. |
| **Your own music files** | Play folders from your Mac in the same window. |
| **Other devices** | Control playback on a phone, speaker or another computer. |
| **Mini player and island** | A small floating player (⇧⌘M), which can wear classic Winamp skins, and one around the notch (⇧⌘I). |
| **Menu bar** | Play, skip and find the window from the menu bar. Hide the Dock icon or start at login if you like. |
| **Command line** | `faster-spotify next`, and the rest of the controls, from scripts and shortcuts. |
| **Lyrics, equalizer, visualizer** | Off until you turn them on. [More below](#lyrics-equalizer-and-visualizer). |
| **Keyboard** | ⌥Space brings the window forward, ⌘K searches, ⇧⌘P finds any command, ⌘/ lists every shortcut. |
| **Your look** | Dark, light or your own themes, an accent that can follow the cover, text sizes, and 22 languages. |

![A playlist in light mode, showing sample songs](assets/playlist-light.png)

## Install

One line in Terminal downloads the newest version, checks it and puts it in Applications:

```sh
curl -fsSL https://benjaminxie1.github.io/faster-spotify/install.sh | sh
```

You can also [download the app](https://github.com/benjaminxie1/faster-spotify/releases/latest/download/Faster-Spotify.zip) (3 MB) and move it to Applications. macOS then asks you to allow it once, because the app is not registered with Apple: see [Download](https://benjaminxie1.github.io/faster-spotify/download/).

Or build it yourself, with Xcode installed:

```sh
git clone https://github.com/benjaminxie1/faster-spotify.git
cd faster-spotify/mac
bash build.sh
```

Then move `Faster Spotify.app` from the `mac` folder to Applications. It is made for macOS 15 and later, and has been tested on macOS 27 with Apple silicon.

## Start listening

1. **Get a client ID.** In the [Spotify developer dashboard](https://developer.spotify.com/dashboard), create an app with the redirect URI `http://127.0.0.1:8989/login`. If the form asks which API you will use, choose **Web API**. It is free. Everyone uses their own, because Spotify limits how many people can share one.
2. **Sign in.** Paste the client ID into Faster Spotify, sign in, approve it in your browser and come back.
3. **Set up the player.** The app downloads Soloist from Spotify (about 11 MB) and asks for a free [Soloist key](https://developer.spotify.com/dashboard/soloist).
4. **Pair it once.** In the Spotify app on a phone or computer on the same network, pick **Faster Spotify Player** from the devices list. If it does not appear, allow Faster Spotify under System Settings → Privacy & Security → Local Network.

## Lyrics, equalizer and visualizer

Each is off until you turn it on. Spotify's rules may not allow them, so decide for yourself. All three can be left out when you build the app.

- **Lyrics** (⌘L, or F for the whole window) follow the song, and a click on a line jumps there. They come from [lrclib.net](https://lrclib.net), which gets each song's title, artist, album and length.
- **Equalizer** (⌥⌘E) has ten bands and works on music played on this Mac.
- **Visualizer** (⇧⌘E) has ten styles that move with the music and a calm one that never flashes. You can add your own. It also plays 9,795 MilkDrop presets, which the app downloads if you agree. (An app you build yourself needs [one extra step](mac/README.md#milkdrop) for them.) **Some styles can flash.**

macOS asks for permission to capture sound for the last two. Nothing is recorded, saved or sent.

![The visualizer with the Hills style](assets/visualizer.jpg)

## How fast, how small

Version 0.9, measured in December 2026 on one Apple silicon Mac.

| | |
|---|---|
| Opens in | 0.14 s, to the sign-in screen |
| Memory while playing, player included | 78 MB, ten minutes after opening |
| App size | 6.5 MB, plus Spotify's player |

## What it cannot do

- Play without Spotify Premium, or download Spotify music for offline listening.
- Show recommendations, new releases or an artist's top songs. Spotify does not give these to other apps.
- List the songs in Spotify's own playlists. You can still play them.
- Remember where you stopped in a podcast.

## Help and privacy

| Guide | |
|---|---|
| [Getting started](https://benjaminxie1.github.io/faster-spotify/getting-started/) | Client ID, sign-in and the player |
| [Everyday use](https://benjaminxie1.github.io/faster-spotify/using-faster-spotify/) | Shortcuts, playlists, skins, themes and commands |
| [Troubleshooting](https://benjaminxie1.github.io/faster-spotify/troubleshooting/) | When something does not work |
| [Privacy](https://benjaminxie1.github.io/faster-spotify/privacy/) | What stays on your Mac and what is sent |
| [What Spotify allows](https://benjaminxie1.github.io/faster-spotify/what-spotify-allows/) | Why some features are missing |

- Your sign-in and player key stay on your Mac. The app sends no analytics.
- Found a bug or have an idea? [Open an issue](https://github.com/benjaminxie1/faster-spotify/issues/new/choose).

## Contributing

Bug reports, translations and pull requests are welcome: see [CONTRIBUTING.md](CONTRIBUTING.md). No native speaker has checked the translations yet. You can run every check without a Spotify account. They are silent and never open a window:

```sh
bash QUALITY_GATES.sh
```

- `mac/` is the Swift app. Its texts are in `mac/lang/`.
- `linux/` is an early start on Linux and Windows. It has no window yet.
- `assets/` has the logo and the pictures on this page.

Never put keys, tokens or Spotify's player in an issue or pull request.

## License

[MIT](LICENSE). It covers this code, not Spotify's player, name or content. Notices for code from other projects are in [THIRD_PARTY.md](THIRD_PARTY.md).

Faster Spotify is not affiliated with, endorsed by or sponsored by Spotify. Spotify is a trademark of Spotify AB.
