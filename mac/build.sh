#!/bin/bash
set -eu
cd "$(dirname "$0")"
bash ui.sh
swift Icon.swift
iconutil -c icns Needle.iconset -o "Faster Spotify.app/Contents/Resources/Faster Spotify.icns"
codesign --force --sign - "Faster Spotify.app"
codesign --verify --deep --strict "Faster Spotify.app"
