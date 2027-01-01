title: Getting started
order: 2
description: Install Faster Spotify, sign in with your own client ID and set up the player.

You need Spotify Premium, a Mac with Apple silicon and macOS 15 or later. Setting up takes about five minutes, once.

## Install

Follow the [download page](/download/), then open Faster Spotify.

## Get a client ID

Spotify lets only a few people share one client ID, so everyone makes their own. It is free.

1. Open the [Spotify developer dashboard](https://developer.spotify.com/dashboard) and sign in with your Spotify account.
2. Create an app. Any name will do.
3. As redirect URI, enter `http://127.0.0.1:8989/login` exactly.
4. If the form asks which API you will use, choose **Web API**.
5. Copy the client ID. You do not need the client secret, so leave it there.

## Sign in

Paste the client ID into Faster Spotify and choose to sign in. Spotify opens in your browser, asks whether the app may read your library, control playback, like songs and change your playlists, and sends you back. Your password stays between you and Spotify.

Spotify ends this kind of sign-in after six months. The app then asks you to sign in again.

## Set up the player

Sound comes from [Soloist](https://developer.spotify.com/documentation/soloist), Spotify's own player without a window.

1. Let the app download Soloist from Spotify. It is about 11 MB.
2. Make a free [Soloist key](https://developer.spotify.com/dashboard/soloist) and paste it.
3. In the Spotify app on a phone or computer on the same network, open the devices list and pick **Faster Spotify Player**. You do this once.

If the player is not in that list, see [Troubleshooting](/troubleshooting/#the-player-is-not-in-the-devices-list).

## Your first song

Press ⌘K, type a song or an artist, and press Return. ⌘/ shows every shortcut. Hold the pointer over any icon to see what it does.

The app follows your Mac's language. To choose another one for this app only, open System Settings → General → Language & Region → Applications.
