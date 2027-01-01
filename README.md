<p align="center">
  <img src="assets/logo.svg" alt="Faster Spotify logo: a play button made of sound bars" width="128" height="128">
</p>

<h1 align="center">Faster Spotify</h1>

<p align="center"><strong>Your Spotify, in a 4 MB Mac app.</strong><br>Linux and Windows versions are being built.</p>

<p align="center">
  <a href="#install"><strong>Install</strong></a> ·
  <a href="#start-listening">Getting started</a> ·
  <a href="mac/README.md">User guide</a> ·
  <a href="#contributing">Contribute</a>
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
| **Likes and playlists** | Like songs, and make, rename and reorder your playlists. ⌘Z brings back a song you removed. |
| **Sort and find** | Sort a playlist by title, artist, album, date or length. ⌘F searches the whole list. |
| **Your own music files** | Play folders from your Mac in the same window. |
| **Other devices** | Control playback on a phone, speaker or another computer. |
| **Mini player and island** | A small floating player (⇧⌘M), and one around the notch (⇧⌘I). |
| **Lyrics, equalizer, visualizer** | Off until you turn them on. [More below](#lyrics-equalizer-and-visualizer). |
| **Keyboard** | ⌥Space brings the window forward, ⌘K searches, ⇧⌘P finds any command, ⌘/ lists every shortcut. |
| **Your look** | Dark or light, five accent colors, and 22 languages. |

![A playlist in light mode, showing sample songs](assets/playlist-light.png)

## Install

There is no download yet. With Xcode installed, build it:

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

- **Lyrics** (⌘L) follow the song, and a click on a line jumps there. They come from [lrclib.net](https://lrclib.net), which gets each song's title, artist, album and length.
- **Equalizer** (⌥⌘E) has ten bands and works on music played on this Mac.
- **Visualizer** (⇧⌘E) has ten styles that move with the music and a calm one that never flashes. You can add your own. With [one extra build step](mac/README.md#milkdrop) it also plays 9,795 MilkDrop presets, which the app downloads if you agree. **Some styles can flash.**

macOS asks for permission to capture sound for the last two. Nothing is recorded, saved or sent.

![The visualizer with the Hills style](assets/visualizer.jpg)

## How fast, how small

Measured in December 2026 on one Apple silicon Mac.

| | |
|---|---|
| Opens in | 0.14 s (version 0.7, to the sign-in screen) |
| Memory while playing, player included | 101 MB (version 0.6) |
| Memory while paused, player included | 88 MB (version 0.8) |
| App size | 4.4 MB, plus Spotify's player |

## What it cannot do

- Play without Spotify Premium, or download Spotify music for offline listening.
- Show recommendations, new releases or an artist's top songs. Spotify does not give these to other apps.
- List the songs in Spotify's own playlists. You can still play them.
- Remember where you stopped in a podcast.

## Help and privacy

- The [user guide](mac/README.md) has every shortcut and control.
- Your sign-in and player key stay on your Mac. The app sends no analytics.
- Found a bug or have an idea? [Open an issue](https://github.com/benjaminxie1/faster-spotify/issues).

## Contributing

Bug reports, translations and pull requests are welcome. No native speaker has checked the translations yet. You can run every check without a Spotify account. They are silent and never open a window:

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
