#!/bin/bash
# Quality gates for the Mac app. Offline: no account, no real Soloist, no visible windows.
# PREVIOUS=".../Contents/MacOS/Faster Spotify" bash QUALITY_GATES.sh   run every gate; exit 1 if any fails
cd "$(dirname "$0")/mac" || exit 2
out=../.gates; mkdir -p "$out"; bad=0
app="Faster Spotify.app/Contents/MacOS/Faster Spotify"
ok(){ printf 'PASS  %-14s %s\n' "$1" "$2"; }
no(){ printf 'FAIL  %-14s %s\n' "$1" "$2"; bad=1; }
limit(){ perl -e 'alarm shift; exec @ARGV or die' "$@"; }

if bash ui.sh >"$out/build.log" 2>&1; then ok build "$(grep -c 'warning:' "$out/build.log") warnings"; else no build "see .gates/build.log"; tail -20 "$out/build.log"; exit 1; fi
# The lab build gets its own identity, so it can never read or write the installed app's settings.
plutil -replace CFBundleIdentifier -string local.benjaminx.Needle.lab "Faster Spotify.app/Contents/Info.plist"
codesign -fs - "Faster Spotify.app" 2>/dev/null
bin="$PWD/$app"

# Two at a time: these check timing, and seven at once on a Mac in Low Power Mode fail for want of a processor.
mkdir -p "$out/done"; t(){ (cd "$3" && limit $2 "$bin" --$1-test) >"$out/$1.log" 2>&1; echo $? >"$out/done/$1"; }
(cd "$out" && limit 400 "$bin" --test) >"$out/ui.log" 2>&1 & ui=$!
(for x in engine web lyrics sound milk; do t $x 120 "$PWD"; done; t skin 120 "$out") & rest=$!
if wait $ui && grep -q '^PASS' "$out/ui.log"; then ok ui-flow "browse, play, queue, devices, mini player"; else no ui-flow "see .gates/ui.log"; tail -5 "$out/ui.log"; fi
wait $rest
if [ "$(cat "$out/done/engine")" = 0 ] && grep -q '^PASS' "$out/engine.log"; then ok correctness "$(grep -c '^ok' "$out/engine.log") engine checks"; else no correctness "see .gates/engine.log"; tail -5 "$out/engine.log"; fi

if [ "$(cat "$out/done/web")" = 0 ] && grep -q '^PASS' "$out/web.log"; then ok web "$(grep -c '^ok' "$out/web.log") sign-in and request checks"; else no web "see .gates/web.log"; grep FAIL "$out/web.log"; fi

if [ "$(cat "$out/done/lyrics")" = 0 ] && grep -q '^PASS' "$out/lyrics.log"; then ok lyrics "timing, requests, panel"; else no lyrics "see .gates/lyrics.log"; fi
if [ "$(cat "$out/done/sound")" = 0 ] && grep -q '^PASS' "$out/sound.log"; then ok sound "never louder, limiter, routes"; else no sound "see .gates/sound.log"; fi
if [ "$(cat "$out/done/milk")" = 0 ] && grep -q '^PASS' "$out/milk.log"; then ok milk "downloads, presets, helper, sandbox"; else no milk "see .gates/milk.log"; fi
if [ "$(cat "$out/done/skin")" = 0 ] && grep -q '^PASS' "$out/skin.log"; then ok skins "broken files, mini player, chooser"; else no skins "see .gates/skin.log"; fi
# Hard on the graphics chip, so only when asked for: VISUAL=memory bash QUALITY_GATES.sh
if [ "$VISUAL" = memory ]; then (cd "$out" && VISUAL_COST=memory limit 400 "$bin" --test) >"$out/visual.log" 2>&1 & vi=$!
if wait $vi && grep -q '^PASS' "$out/visual.log"; then ok visual-memory "$(sed -n 's/^PASS visualizer memory: //p' "$out/visual.log")"; else no visual-memory "see .gates/visual.log"; tail -3 "$out/visual.log"; fi
fi

# Languages: every text translated, and no English left or cut off in the longest and the shortest ones.
if python3 -I lang.py >"$out/lang.log" 2>&1; then ok texts "$(sed 's/^PASS //' "$out/lang.log")"; else no texts "see .gates/lang.log"; head -5 "$out/lang.log"; fi
for l in de ru ja; do if (cd "$out" && limit 120 "$bin" --lang-test -AppleLanguages "($l)") >"$out/lang-$l.log" 2>&1; then ok "lang-$l" "$(grep -o '^READ [0-9]* texts' "$out/lang-$l.log")"; else no "lang-$l" "see .gates/lang-$l.log"; fi; done

# Auth: permissions stay as they are, and no secret is in the tree.
have=$(sed -n '/static let scopes/,/static let editScopes/p' Web.swift | grep -oE '"[a-z-]+"' | sort | shasum | cut -c1-12)
[ "$have" = 9f1ea8f11702 ] && ok auth-scopes "the ten permissions are unchanged" || no auth-scopes "permissions changed: needs the user's OK"
if git grep -nIE '(access|refresh)_token"? *[:=] *"[A-Za-z0-9_-]{20,}|BEGIN [A-Z ]*PRIVATE KEY' -- . >/dev/null; then no auth-secrets "possible secret in the tree"; else ok auth-secrets "none found"; fi
grep -q 'fileHandleForWriting.write(contentsOf:Data((key' Engine.swift && ok auth-key "key goes over stdin, never in arguments" || no auth-key "check saveKey"

# Rate limits: typing waits before searching, and remote playback is polled at most every 10 s.
wait=$(grep -oE 'p\.load\(0\.[0-9]+\)' Window.swift | grep -oE '0\.[0-9]+' | sort -n | head -1); poll=$(grep -oE 'withTimeInterval:[0-9.]+,repeats:true\)\{\[weak self\] _ in self\?\.syncPlayback' Player.swift | grep -oE '[0-9.]+' | head -1)
awk "BEGIN{exit !(${wait:-0}>=0.2 && ${poll:-0}>=10)}" && ok rate-limit "search waits ${wait}s, polls every ${poll}s" || no rate-limit "search waits ${wait:-?}s, polls every ${poll:-?}s"

# Accessibility: read the running window the way VoiceOver does. Every control has a name; rows and sliders work when pressed.
a11y=$(grep -oE '^UNNAMED [0-9]+' "$out/ui.log" | grep -oE '[0-9]+')
[ "$a11y" = 0 ] && ok a11y "every control named, $(sed -n 's/^READ //p' "$out/ui.log") read" || no a11y "${a11y:-unknown number of} unnamed controls, see .gates/ui.log"

# Speed: this build and the last release open in turns, so both meet the same Mac. PREVIOUS is the older app's program; 20% and 15 ms are allowed.
size=$(stat -f %z "$app"); z0=$(stat -f %z "$PREVIOUS" 2>/dev/null)
if [ ! -x "$PREVIOUS" ]; then echo "INFO  latency        not compared: name the last release's program in PREVIOUS"; else
if limit 170 python3 race.py "$PREVIOUS" "$bin" >"$out/bench.log" 2>&1; then ok latency "$(tail -1 "$out/bench.log")"; else no latency "$(tail -1 "$out/bench.log")"; fi
fi
# Memory: 1,200 song changes and 10,000 covers, as the app runs when opened normally. It may not keep climbing.
# Allocations swing by 25,000 while it runs. When a short run is in doubt, one of 4,800 changes decides, after its warm-up: a leak is four times as large there, a swing is not.
soak(){ SOAK_CYCLES=$1 MallocSpaceEfficient=1 limit $2 "$bin" --soak >"$out/soak.log" 2>&1; }
if soak 1200 120 || { echo "INFO  memory         short run in doubt: $(sed -n 's/^allocations //p' "$out/soak.log" | head -1); now a long one"; soak 4800 400; }; then ok memory "$(sed -n 's/^soak PASS: //p' "$out/soak.log")"; else no memory "$(grep -E '^(soak|allocations)' "$out/soak.log" | tr '\n' ' ')"; fi
echo "INFO  size           $size bytes (was ${z0:-?}); load $(sysctl -n vm.loadavg | cut -d' ' -f2); Swift lines $(cat Engine.swift Web.swift Player.swift Window.swift Mini.swift main.swift | wc -l | tr -d ' ')"
exit $bad
