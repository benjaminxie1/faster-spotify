# Faster Spotify

A macOS player for Spotify Premium, in Swift. It talks to the Spotify Web API itself (Web.swift) for search, library and other devices, and uses [Spotify Soloist](https://developer.spotify.com/documentation/soloist), Spotify's official headless player, for sound. No browser tab or Spotify Desktop needed.

## Playback

On first run the app walks through three steps: download Soloist from Spotify, paste a Soloist API key (made at https://developer.spotify.com/dashboard/soloist), then pick "Faster Spotify Player" once in the Spotify app on a phone on the same Wi-Fi. The app starts and stops Soloist itself. The Devices menu can still control other Spotify Connect devices.

Soloist lives in ~/Library/Application Support/Needle/bin, its key and session in Needle/soloist. Never commit or share either; Spotify does not allow redistributing the binary. Builds expire after 90 days, so the app fetches a new one after 45. Its control port is loopback only, on a random port, and has no authentication, so other programs on this Mac could reach it.

- Option + Space brings the window forward. Command + K focuses search. Type a song or artist, use arrows and press Return. During startup the native search field accepts a query before the library connects.
- Select a row with one click. Double-click a song or click its left play icon to play. Click a playlist to browse. The large play button starts a playlist in its Spotify context. Starting an individual track within a playlist plays the remainder of that page.
- Right-click a track to play or queue it. The queue button opens Next up alongside the list. Back and forward restore browsing history. Liked songs and playlist pages contain up to 50 items. Search returns up to ten tracks.
- Like a song with its heart, ⌘D (selected song) or ⇧⌘D (current song). Right-click a song to add it to a playlist or a new one. In your own playlists, drag songs or press ⌥⌘↑ and ⌥⌘↓ to move them, ⌘⌫ to remove one, ⌘Z to undo that within a few seconds, and the pencil or ⇧⌘R to rename. Removing a song removes every copy of it. All of it is in the Song menu.
- In a playlist or Liked Songs, click a heading (title, artist, album, date added, length) to sort, again to reverse, a third time for the original order. The arrows button and Edit > Sort This List By do the same, also when the window has no room for a column. Each list keeps its choice. ⌘F finds in the list by title, artist and album; Esc clears. Both work on the whole list, which loads in the background, 50 songs a request and two at a time. Playing starts at the chosen song and goes on in the order shown, for up to 200 songs. While sorted or searched, songs can be removed but not moved.
- ⇧⌘C copies the selected song's link, and so does a right-click. Paste an open.spotify.com link or spotify: address into the search field to open it. ⇧⌘Z removes a song again after ⌘Z put it back.
- Select several songs with ⌘-click, ⇧-click, ⇧↑ and ⇧↓, or ⌘A (every loaded song of the list); right-click for what can be done with all of them. ⌘C copies their links, one per line. In your own playlist ⌘V adds the song links on the clipboard, after asking when some are there already, and ⌘X copies and removes. ⌘Z takes either back. Text fields keep these keys while they hold text.
- Drag songs or an album cover onto one of your playlists or Liked Songs in the sidebar. Near an edge the list scrolls along.
- The arrows beside Library sort playlists, albums and podcasts by name, last played or date saved (Spotify gives no date for playlists). Drag rows for an order of your own, right-click to pin. This is kept on this Mac (Shelf.swift) and changes nothing at Spotify. Double-click a row to play it.
- The … on a playlist's page edits its name, description and who sees it, refreshes it, and adds it to or removes it from your library. Click a cover to see it large. Point at an album's year for the full date.
- Recently played > On this Mac is a longer history (Diary.swift). It is off until you turn it on, stays in history.jsonl in the app's folder, and can be cleared.
- ⌘/ lists every keyboard shortcut. The menus have them too. Playback and page shortcuts rest while you type in a text field, until you press Return; single keys (M, S, R, Q, L, ⇧← and ⇧→) work only when no text field has focus.
- ⇧⌘P opens the command palette: every menu command that can be used now, and every loaded playlist and album. Type to filter, choose with the arrows and Return, close with Escape.
- Playback > Sleep Timer pauses after 15, 30, 45 or 60 minutes, or when the song ends. Time asleep counts. The time left is shown beside the search field; click it to change or cancel. A right-click on the playing song offers the same.
- Right-click the Dock icon for the song's name, Play or Pause, Next and Previous.
- Space toggles playback outside a nonempty search. Escape and Command + W hide the window. Command + Q quits. Volume is specific to the selected device and depends on its capabilities.

Each person signs in with their own free client ID: create an app at https://developer.spotify.com/dashboard with the redirect URI `http://127.0.0.1:8989/login` (if the form asks for an API, choose **Web API**), then paste its client ID on the sign-in screen. The app asks for ten permissions: seven to read the library and control playback, and three to like songs and change your playlists. An older sign-in works as before without those three; choose **Sign in again to like songs and edit playlists** in the sidebar or the Faster Spotify menu to add them. A sign-in from version 0.5 or older keeps working until you sign out. Spotify does not list the songs of its own editorial playlists (you can still play them), and the sign-in ends after six months. The sign-in is kept in ~/Library/Application Support/Needle, readable only by you, and Sign Out removes it. To revoke access, manage connected apps in your Spotify account.

## Why Soloist

librespot, the usual open-source engine, gets "audio key error 0 1": Spotify is [phasing out](https://github.com/librespot-org/librespot/issues/1649) the key service it relies on, and there is no fix. Soloist is the supported replacement.

## Measurements

On one Apple silicon Mac with macOS 27, December 2026. Memory is macOS's physical footprint, the number Activity Monitor shows.

- **Opening**: 96 ms from start to the search window and 144 ms to the sign-in screen (medians, version 0.9, the same as 0.8 within 7 ms). The very first start after installing took 672 ms (0.7).
- **Memory**: while playing, ten minutes after opening, 48 MB for the app and 30 MB for Soloist (0.9). Version 0.8 had 82 MB and 50 MB after four and a half hours. Info.plist sets MallocSpaceEfficient for both.
- **Size**: 6.5 MB with the MilkDrop library, 5.9 MB without (0.9).

## Build

Run `bash ui.sh`; it needs only Xcode. `bash build.sh` also draws the icon. Then, all hidden, silent and offline:

- `"Faster Spotify.app/Contents/MacOS/Faster Spotify" --web-test`: sign-in, tokens, limits and requests against fake-spotify.py
- `--engine-test`: playback on this Mac against fake-soloist.py
- `--skin-test`: Winamp skins: thousands of damaged files, then the skinned mini player and its chooser. SKIN_PICTURES names a folder for its pictures
- `--lyrics-test`: lyrics, against fake-lrclib.py. LYRICS_PICTURES names a folder for its pictures
- `--milk-test`: MilkDrop downloads, presets and helper, against fake-projectm.c. MILK_PICTURES names a folder for its pictures. With `--test`, MILK_REAL names a folder with the real presets.zip and textures.zip and MILK_PICKS a file with a few of their paths: then only those are played, in the app's hidden window, from the question to the memory after closing
- `--bench-sort`: how long sorting and searching 10,000 made-up songs takes, the same songs in every run. It prints the time until the rows are in order and until the window has drawn them. Set SONGS for another number
- `--lang-test`: the interface in another language, see Languages
- `--test`: the interface; `python3 benchmark.py`: timing. `--bench-login` does the same for the sign-in screen, and fails if its first frame is not the finished screen (`SIDE=light` checks the light one)

## Languages

The app follows the Mac's language (System Settings > General > Language & Region sets it per app too): English, Chinese (simplified and traditional), Czech, Danish, Dutch, French, German, Indonesian, Italian, Japanese, Korean, Norwegian, Polish, Portuguese (Brazil and Portugal), Russian, Spanish, Swedish, Turkish, Ukrainian and Vietnamese. Names of songs, artists and playlists, and errors from Spotify, stay as they are. **The translations have not been checked by native speakers.** Part of the wording comes from Spotifast, under its MIT licence: lang/from-spotifast.txt lists it. Corrections go in lang/CODE.strings.

When you add or change a text:

- Write English in the Swift file. `Text("…")`, `Button("…")`, `.help("…")` and `.accessibilityLabel("…")` with the words in place are looked up by themselves. A String variable is not: use `tr(s)`, or `tr("Added to %@",name)` and `tr("%lld songs",n)` for names and numbers. `icon`, `Chip`, `BigButton`, `EmptyState`, `note` and menus call `tr` for you. Never build a sentence from pieces, and never pass a name through `tr`.
- `python3 lang.py missing` lists what each language still needs; add it to lang/*.strings. A text with a plural also goes in lang/en.strings. Something people never read goes in lang/not-text.txt.
- `bash ui.sh` stops when a translation is missing, unused or malformed, as `python3 lang.py` does. While parts are being joined, `JOINING=1 bash ui.sh` names them and builds; English stands in.
- `--lang-test -AppleLanguages "(de)"` reads the app in that language, hidden, and fails on leftover English or text that does not fit.

Right-to-left languages are not there yet. They would need the fixed x offsets, sliders, chevrons and drags mirrored, names kept in their own direction inside sentences, and six plural forms for Arabic.

## Lyrics

⌘L or the speech bubble opens lyrics for the playing song. They are off until you turn them on in that panel, because lrclib.net then gets each song's title, first artist, album and length. Nothing else is sent, and it asks only while lyrics can be seen. Lyrics that were found are kept in ~/Library/Caches/local.benjaminx.Needle/lyrics, at most 5 MB, one file a song with the words and times only; Settings turns that off and clears them. Whoever said yes before 0.9 has it off. Spotify's Developer Policy names third-party lyrics, so they can be left out: delete Lyrics.swift, LyricsShelf.swift, FullLyrics.swift, LyricsTest.swift and the `extras` line in ui.sh.

F (or ⇧⌘L) fills the screen with them, over the cover's colours or over the visualizer: V switches, N and P change its preset or style, Q shows the queue, and Esc or F leaves. The visualizer is dimmed behind the words so that they keep 4.5 to 1. From the visualizer, F puts the words over it and goes back to it.

## Looks

Settings > Appearance: dark and light with a theme for each, the accent (five colours, the theme's own, or the playing cover's), one line a song, typeface and text size, and the player bar's visualizer. A theme is four colours; Paint.swift works out the rest and moves any that could not be read. Theme files are JSON in Spotifast's form: `{"base": "dark", "name": "Plum", "colors": {"window": "#1b1022", "surface": "#2c1b38", "text": "#f0e6f6", "accent": "#e08cff"}}`. Left out colours stay the app's own, and other keys are passed over.

The player bar's visualizer (Strip.swift) listens the way the big one does, but only after that one or the equalizer has been used once, so it never makes macOS ask. It stops when paused, out of sight, on another device or with Reduce Motion.

## MilkDrop

MilkDrop is one more style in the visualizer (V): 9,795 [MilkDrop](https://github.com/projectM-visualizer/projectm) presets, drawn by libprojectM in a small sandboxed helper, milk-helper.c. N and P go to the next and previous preset, X to a random one, K keeps the one on the screen, D marks a favourite and ⌘F searches; each has a button too. A preset is first tried very small and out of sight. One that is too slow for this Mac or can't be drawn is skipped, and one that is only slow gets fewer pixels. The helper ends when another style is picked, the visualizer closes or Reduce Motion is turned on, and half a minute after the music stops.

- **The library** is not in this repository. `bash milk-library.sh libprojectM-4.1.8.tar.gz CMAKE NEW_FOLDER` builds it from projectM's own source and milk-library.patch. Put libprojectM-4.dylib in mac/build, or name it in MILK_LIBRARY, before `bash ui.sh`. Without it the app builds as before and does not offer MilkDrop. It is LGPL: a release needs libprojectM-4.1.8-changed.tar.gz, which the script also makes, beside the app. See THIRD_PARTY.md.
- **The presets and their pictures** have no licence, so they are not in the app or here. The app downloads them from the projectM project's pages (about 36 MB) after a yes, checks that the contents are the known ones, and can remove them again.

To leave all of it out, delete Milk.swift, MilkTest.swift, milk-helper.c, fake-projectm.c and their lines in ui.sh.

## Skins

The chooser (`SkinChooser` in SkinShelf.swift) is a row in Settings; View > Mini Player Skin… and a right-click on a skinned player lead there. Classic Winamp 2 skins (`.wsz`) can be dropped on any window; they are kept in the app's data folder under `skins`. The glass pill stays the default, and without a skin none of this code makes anything.

- Skin.swift reads the file: an archive of bitmaps and text files from a stranger. Only the 15 bitmaps and 3 text files it knows are unpacked, in memory, each with a limit; nothing from the archive is ever written to disk. Names, sizes and offsets in it are never trusted.
- SkinFace.swift is the state of the player, its controls with their places and hover labels, and the picture of both, 275 pixels wide. SkinWindow.swift is the window around it. SkinArt.swift draws the built-in skin, which also fills in for sheets a skin leaves out.
- The spectrum moves only when the equalizer or the visualizer has been turned on before, since both need macOS's permission to hear the player.
- There is no balance, no preamp, and no way to take a song out of the queue, because Spotify or our sound path has none; those parts of the picture stand still.

To leave all of it out, delete the Skin*.swift files and their line in ui.sh.

## Settings, the menu bar and starting at login

⌘, opens Settings (Settings.swift): one list of rows for each section, so a new choice is one more `Setting` in the list it belongs to. The palette lists every row too.

- **Menu bar and Dock** (Desk.swift): the menu-bar item can be turned off. Without the Dock icon it stays, because it is the only way back to the window.
- **Start at Login** uses macOS's own Login Items. "In the Menu Bar" is a small agent in the app, login.plist, that opens it with `--start-hidden`. Turn it off before deleting the app.
- **Spotify links**: the app can open spotify: addresses. It becomes the one that opens them only when chosen in Settings, or when no other app on the Mac can. An address opens a page and never starts music.
- **Updates** (Update.swift): once a day, api.github.com is asked for the newest release. Nothing about the listener is sent, and nothing is downloaded. It can be turned off.

Tests get pretend versions of all of these, so they never change the Mac.

## Control from outside

`Contents/Helpers/faster-spotify` (remote.c) controls the app that is running; `--help` lists what it can do, and Settings has the line that puts it in /usr/local/bin. It prints nothing when a command worked and ends with 1 when it did not. It speaks English.

It talks to the app through a socket in ~/Library/Application Support/Needle/control that only you can open. The app checks that the caller is you, and does only what `Player.remote` in Remote.swift names.

## Mini player and long sessions

- The mini player is a floating Liquid Glass pill, top right by default. Drag to move it, double-click to open the main window, right-click to hide it. Bring it back with the overlapping-squares button in the player bar or ⇧⌘M.
- The island player (Island.swift, ⇧⌘I, off at first) sits on the screen that has a notch; without one, a pill goes on the main screen. It shows only while a song is loaded. In full screen it stays beside the notch, where the screen is black anyway, and the pill stays away. At rest nothing in it counts or moves. Right-click turns it off.
- `"Faster Spotify.app/Contents/MacOS/Faster Spotify" --soak` runs 1,200 song changes and about 10,000 covers offline in under a minute, and fails if memory climbs 3 MB or more after warm-up. Result on 2026-12-30: 56.9 MB to 57.5 MB. It covers the app’s own window and images, not Soloist.

Tests and benchmarks run hidden: no visible window, Dock icon or focus change. Add `--visible` to watch one.
