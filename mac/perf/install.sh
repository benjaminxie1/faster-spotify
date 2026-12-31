#!/bin/bash
# Quit the installed app politely, keep a dated copy of it, install the project build, open it.
set -eu
cd "$(dirname "$0")/.."
new="$PWD/Faster Spotify.app"; app="$HOME/Applications/Faster Spotify.app"; keep="$PWD/backup-installs/$(date +%Y%m%d-%H%M%S)"
codesign --verify --strict "$new"
osascript -e 'tell application id "local.benjaminx.Needle" to quit' || true
for _ in $(seq 40); do pgrep -f "$app/Contents/MacOS/Faster Spotify" >/dev/null || break; sleep 0.25; done
if pgrep -f "$app/Contents/MacOS/Faster Spotify" >/dev/null; then echo "still running; nothing changed" >&2; exit 1; fi
mkdir -p "$keep"; mv "$app" "$keep/"; cp -R "$new" "$app"; codesign --verify --strict "$app"
open "$app"; echo "installed; previous copy in $keep"
