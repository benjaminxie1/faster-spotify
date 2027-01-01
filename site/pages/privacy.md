title: Privacy
order: 5
description: What Faster Spotify keeps on your Mac, and what it sends to whom.

Faster Spotify has no server and sends no analytics. It talks to Spotify, and to the few others listed below.

## What stays on your Mac

- Your sign-in, client ID, Soloist and its key are in `~/Library/Application Support/Needle`, readable only by your account. Signing out removes the sign-in.
- Cover pictures are kept only in memory. Spotify's player keeps up to 512 MB of music so that songs start sooner. Settings can clear it.
- Lyrics you have seen are kept, up to 5 MB. Settings can turn this off and clear them.
- A longer listening history is kept only if you turn that on. It can be cleared.
- Settings are kept where macOS keeps them for every app.

## What is sent, and to whom

| To | When | What |
|---|---|---|
| Spotify | Always | Your searches, library requests and playback commands, with your sign-in |
| lrclib.net | When you open lyrics, unless you turn them off in Settings | Title, artist, album and length of the song |
| projectM's pages on GitHub | Only if you download MilkDrop presets | A download, nothing about you |
| GitHub | Once a day, unless you turn update checks off | A request for the newest version number |

Like any website, each of these sees your internet address.

## Sound

The equalizer and visualizer read the sound of the player on your Mac, after macOS has asked you. Nothing is recorded, saved or sent.

## This website

It has no cookies, scripts or analytics. GitHub hosts it and can see visits, as [its privacy statement](https://docs.github.com/en/site-policy/privacy-policies/github-general-privacy-statement) explains.
