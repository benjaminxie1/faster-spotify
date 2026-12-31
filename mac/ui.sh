# Builds the whole app. Needs only Xcode.
set -e
cd "$(dirname "$0")"
bundle="Faster Spotify.app/Contents"
mkdir -p "$bundle"/{MacOS,Resources}
cp Info.plist "$bundle/"
rm -f "$bundle/MacOS/Faster Spotify Audio" "$bundle/Resources/spotify-player-LICENSE"   # the Rust helper of 0.5 and older
# For a private copy only: CLIENT_ID=... CLIENT_PATH=/login bash ui.sh skips the client ID step. Never give that copy away.
[ -z "${CLIENT_ID:-}" ] || { plutil -insert BuiltInClientID -string "$CLIENT_ID" "$bundle/Info.plist"; plutil -insert BuiltInClientPath -string "${CLIENT_PATH:-/login}" "$bundle/Info.plist"; }
swiftc -whole-module-optimization -Osize Engine.swift EngineTest.swift Web.swift WebTest.swift Player.swift Window.swift Mini.swift Tests.swift Soak.swift Bench.swift main.swift -o "$bundle/MacOS/Faster Spotify"
codesign -fs - "Faster Spotify.app"
