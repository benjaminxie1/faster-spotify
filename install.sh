#!/bin/sh
# Installs or updates Faster Spotify from its newest release on GitHub.
#   curl -fsSL https://benjaminxie1.github.io/faster-spotify/install.sh | sh
# Everything runs from main, called on the last line, so a download cut short runs nothing. Nothing needs an administrator.
set -eu
REPO=https://github.com/benjaminxie1/faster-spotify
FROM="${FASTER_SPOTIFY_FROM:-$REPO/releases/latest/download}"
TO="${FASTER_SPOTIFY_TO:-/Applications}"
APP="Faster Spotify.app"
WORK=""
die(){ echo "Not installed: $1" >&2; exit 1; }
clean(){ [ -z "$WORK" ] || rm -rf "$WORK"; }
main(){
    [ "$(uname -s)" = Darwin ] || die "this is the Mac version. See $REPO for others."
    [ "$(sysctl -n hw.optional.arm64 2>/dev/null || echo 0)" = 1 ] || die "it needs a Mac with Apple silicon."
    [ "$(sw_vers -productVersion | cut -d. -f1)" -ge 15 ] || die "it needs macOS 15 or later."
    [ -w "$TO" ] || { TO="$HOME/Applications"; mkdir -p "$TO"; }
    if [ -d "$TO/$APP" ] && pgrep -qf "$TO/$APP/Contents/MacOS/"; then die "Faster Spotify is open. Quit it, then run this again."; fi
    WORK=$(mktemp -d); trap clean EXIT
    echo "Downloading Faster Spotify"
    curl -fsSL "$FROM/Faster-Spotify.zip" -o "$WORK/Faster-Spotify.zip" || die "the download failed."
    curl -fsSL "$FROM/SHA256SUMS" -o "$WORK/SHA256SUMS" || die "the checksum could not be downloaded."
    (cd "$WORK" && grep ' Faster-Spotify.zip$' SHA256SUMS | shasum -a 256 -c - >/dev/null 2>&1) || die "the download does not match its checksum."
    ditto -xk "$WORK/Faster-Spotify.zip" "$WORK/new" || die "the download could not be opened."
    codesign --verify --deep --strict "$WORK/new/$APP" 2>/dev/null || die "the app is damaged."
    # The old version goes only once the new one is beside it, and comes back if the swap fails.
    ditto "$WORK/new/$APP" "$TO/.$APP.new" || die "no room in $TO."
    if [ -d "$TO/$APP" ]; then mv "$TO/$APP" "$WORK/old"; fi
    mv "$TO/.$APP.new" "$TO/$APP" || { [ ! -d "$WORK/old" ] || mv "$WORK/old" "$TO/$APP"; die "the app could not be put in $TO."; }
    echo "Installed in $TO. Open it with: open \"$TO/$APP\""
}
main "$@"
