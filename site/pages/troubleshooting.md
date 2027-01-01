title: Troubleshooting
order: 4
description: Fixes for signing in, pairing the player, missing songs and slow answers from Spotify.

## Signing in fails

- **"Invalid redirect URI"**: the address in your Spotify dashboard has to be `http://127.0.0.1:8989/login`, letter for letter. `localhost` does not work.
- **The browser says it cannot connect**: another program may be using port 8989. Quit it, then sign in again.
- **It worked before**: sign-ins end after six months. Sign in again with the same client ID.

## The player is not in the devices list

1. Check that the phone or computer is on the same network as your Mac. A guest network or a VPN can hide them from each other.
2. Open System Settings → Privacy & Security → Local Network and allow Faster Spotify.
3. Try the Spotify app on your Mac instead of a phone. You need it only for this step.

## Spotify is slow or asks to wait

Spotify limits how many requests each client ID may send. The app waits for as long as Spotify asks and then goes on. Music keeps playing meanwhile.

If a client ID is used in another program too, the two share one limit. Give each its own.

## A playlist shows no songs

Spotify does not give other apps the songs of playlists it makes itself, such as Discover Weekly. You can still play them.

## The equalizer or visualizer does nothing

Both work on music played on this Mac, not on other devices. macOS asks for permission to capture sound the first time. To allow it later, open System Settings → Privacy & Security → Screen & System Audio Recording.

## Likes and playlist changes do not work

An older sign-in may lack that permission. Choose **Sign in again to like songs and edit playlists** in the Faster Spotify menu.

## Something else

[Open an issue](https://github.com/benjaminxie1/faster-spotify/issues/new/choose) with your macOS version, the app version and what you did. Never include your client secret, Soloist key or sign-in.
