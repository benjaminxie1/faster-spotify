title: Download
order: 1
description: Install Faster Spotify on a Mac with one line, from a download, or from source.

For Macs with Apple silicon and macOS 15 or later. It has been tested on macOS 27. You need Spotify Premium.

## With one line

Paste this into Terminal. It downloads the newest version from GitHub, checks it against its published checksum and puts the app in your Applications folder.

```
curl -fsSL https://benjaminxie1.github.io/faster-spotify/install.sh | sh
```

[Read the script](/install.sh) first if you like. To update, quit the app and run the line again. Your sign-in stays.

## As a download

1. [Download Faster Spotify](https://github.com/benjaminxie1/faster-spotify/releases/latest/download/Faster-Spotify.zip) (3 MB), open the `.zip` and move **Faster Spotify** to Applications.
2. Open it once. macOS says that it cannot check the app, because it is not registered with Apple, which costs $99 a year.
3. Open System Settings → Privacy & Security, scroll down and choose **Open Anyway**.

To check a download yourself, compare `shasum -a 256` of the file with `SHA256SUMS` in the [same release](https://github.com/benjaminxie1/faster-spotify/releases/latest).

## From source

With Xcode installed:

```
git clone https://github.com/benjaminxie1/faster-spotify.git
cd faster-spotify/mac
bash build.sh
```

Then move `Faster Spotify.app` from the `mac` folder to Applications. An app you build yourself opens without a warning.

## Linux and Windows

Both are being built and have no window yet. The early code is in the [linux folder](https://github.com/benjaminxie1/faster-spotify/tree/main/linux).

## Remove it

Sign out in the app, then move it to the Trash. To remove the player and its key too, delete `~/Library/Application Support/Needle`.

Next: [Getting started](/getting-started/)
