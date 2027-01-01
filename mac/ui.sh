# Builds the whole app. Needs only Xcode.
set -e
cd "$(dirname "$0")"
bundle="Faster Spotify.app/Contents"
mkdir -p "$bundle"/{MacOS,Resources}
cp Info.plist "$bundle/"
cp ../THIRD_PARTY.md "$bundle/Resources/"
rm -f "$bundle/MacOS/Faster Spotify Audio" "$bundle/Resources/spotify-player-LICENSE"   # the Rust helper of 0.5 and older
# For a private copy only: CLIENT_ID=... CLIENT_PATH=/login bash ui.sh skips the client ID step. Never give that copy away.
[ -z "${CLIENT_ID:-}" ] || { plutil -insert BuiltInClientID -string "$CLIENT_ID" "$bundle/Info.plist"; plutil -insert BuiltInClientPath -string "${CLIENT_PATH:-/login}" "$bundle/Info.plist"; }
extras="-D LYRICS Lyrics.swift LyricsTest.swift"   # lyrics from lrclib.net: delete these two files and this line to leave them out
extras="${extras:-} -D SOUND Sound.swift SoundTest.swift Visual.swift VisualTest.swift"; plutil -insert NSAudioCaptureUsageDescription -string "Lets the equalizer and visualizer work on the music this app plays. Nothing is recorded, saved or sent." "$bundle/Info.plist"   # equalizer and visualizer: the same
extras="${extras:-} -D MILK Milk.swift MilkTest.swift"   # MilkDrop presets: the same, with milk-helper.c and fake-projectm.c
mkdir -p "$bundle/Helpers"; clang -target "$(uname -m)-apple-macos15.0" -Wall -Os milk-helper.c -framework OpenGL -framework IOSurface -framework CoreFoundation -o "$bundle/Helpers/Visuals"; strip "$bundle/Helpers/Visuals"; codesign -fs - -i local.benjaminx.Needle.visuals "$bundle/Helpers/Visuals"
# The library that draws them, if milk-library.sh has made it: build/libprojectM-4.dylib, or name another in MILK_LIBRARY. Without it the app does not offer MilkDrop.
milk="${MILK_LIBRARY:-build/libprojectM-4.dylib}"; rm -f "$bundle/Helpers/libprojectM-4.dylib"
if [ -f "$milk" ] && lipo -archs "$milk" | grep -qw "$(uname -m)"; then cp "$milk" "$bundle/Helpers/libprojectM-4.dylib"; codesign -fs - -i libprojectM-4 "$bundle/Helpers/libprojectM-4.dylib"; else echo "Without MilkDrop: no $milk"; fi
python3 -I lang.py build "$bundle/Resources"   # every language: see lang.py
swiftc -target "$(uname -m)-apple-macos15.0" -whole-module-optimization -Osize Lang.swift LangTest.swift Engine.swift EngineTest.swift Web.swift WebTest.swift Player.swift Theme.swift Look.swift Welcome.swift Window.swift Speakers.swift Pages.swift Library.swift Edit.swift Order.swift Link.swift OrderTest.swift Mini.swift Keys.swift KeysTest.swift Tests.swift DesignTest.swift Soak.swift Bench.swift ${extras:-} Podcasts.swift Files.swift PodcastTest.swift FilesTest.swift main.swift Launch.swift Palette.swift PaletteTest.swift Island.swift IslandTest.swift -o "$bundle/MacOS/Faster Spotify"
strip -x "$bundle/MacOS/Faster Spotify"   # names nobody needs at run time: half the file
codesign -fs - "Faster Spotify.app"
