#!/bin/bash
# Quality gates for the Mac app. Offline: no account, no real Soloist, no visible windows.
# bash QUALITY_GATES.sh            run every gate; exit 1 if any fails
# bash QUALITY_GATES.sh --baseline also save the speed and size numbers later runs are compared with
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

(cd "$out" && limit 280 "$bin" --test) >"$out/ui.log" 2>&1 & ui=$!
limit 120 "$bin" --engine-test >"$out/engine.log" 2>&1 & en=$!
limit 120 "$bin" --web-test >"$out/web.log" 2>&1 & we=$!
limit 120 "$bin" --lyrics-test >"$out/lyrics.log" 2>&1 & ly=$!
limit 120 "$bin" --sound-test >"$out/sound.log" 2>&1 & so=$!
limit 120 "$bin" --milk-test >"$out/milk.log" 2>&1 & mi=$!
if wait $ui && grep -q '^PASS' "$out/ui.log"; then ok ui-flow "browse, play, queue, devices, mini player"; else no ui-flow "see .gates/ui.log"; tail -5 "$out/ui.log"; fi
if wait $en && grep -q '^PASS' "$out/engine.log"; then ok correctness "$(grep -c '^ok' "$out/engine.log") engine checks"; else no correctness "see .gates/engine.log"; tail -5 "$out/engine.log"; fi

if wait $we && grep -q '^PASS' "$out/web.log"; then ok web "$(grep -c '^ok' "$out/web.log") sign-in and request checks"; else no web "see .gates/web.log"; grep FAIL "$out/web.log"; fi

if wait $ly && grep -q '^PASS' "$out/lyrics.log"; then ok lyrics "timing, requests, panel"; else no lyrics "see .gates/lyrics.log"; fi
if wait $so && grep -q '^PASS' "$out/sound.log"; then ok sound "never louder, limiter, routes"; else no sound "see .gates/sound.log"; fi
if wait $mi && grep -q '^PASS' "$out/milk.log"; then ok milk "downloads, presets, helper, sandbox"; else no milk "see .gates/milk.log"; fi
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

# Speed: median of 7 mock launches. The machine is shared, so allow 20% and 15 ms before calling it slower.
limit 120 python3 benchmark.py 7 >"$out/bench.log" 2>&1; read -r start _ reopen < <(grep '^Median' "$out/bench.log" | grep -oE '[0-9.]+ ms' | tr -d ' ms' | xargs)   # search, sign-in screen, reopen
size=$(stat -f %z "$app")
if [ -z "$start" ]; then no latency "benchmark did not finish"; else
[ "$1" = --baseline ] && { echo "$start $reopen $size" >"$out/speed"; }
read -r s0 r0 z0 < "$out/speed" 2>/dev/null || { s0=$start; r0=$reopen; z0=$size; }
awk "BEGIN{exit !($start<=$s0*1.2+15 && $reopen<=$r0*1.2+15)}" && ok latency "launch ${start} ms (was $s0), reopen ${reopen} ms (was $r0)" || no latency "launch ${start} ms (was $s0), reopen ${reopen} ms (was $r0)"
fi
echo "INFO  size           $size bytes (was ${z0:-?}); load $(sysctl -n vm.loadavg | cut -d' ' -f2); Swift lines $(cat Engine.swift Web.swift Player.swift Window.swift Mini.swift main.swift | wc -l | tr -d ' ')"
exit $bad
