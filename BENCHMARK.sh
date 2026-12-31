#!/bin/bash
# Benchmark for the Mac app. Offline and hidden: mock data, no account, no player, no visible window.
#   bash BENCHMARK.sh [runs=30]      compare this tree with the baseline build in .lab/base, alternating launches
#   bash BENCHMARK.sh ui [runs=6]    the same for everyday actions, in instructions per action
#   bash BENCHMARK.sh --set-base     build this tree and make it the baseline
# Primary: warm launch to a typeable search window, p95 (goal < 200 ms). Cap: peak app memory +2 MB. Invariants: both suites pass.
cd "$(dirname "$0")" || exit 2
mkdir -p .lab; app="Faster Spotify.app"
(cd mac && bash ui.sh) >.lab/build.log 2>&1 || { tail -20 .lab/build.log; exit 1; }
plutil -replace CFBundleIdentifier -string local.benjaminx.Needle.lab "mac/$app/Contents/Info.plist"
codesign -fs - "mac/$app" 2>/dev/null
if [ "$1" = --set-base ]; then rm -rf .lab/base; mkdir .lab/base; cp -R "mac/$app" .lab/base/; echo "baseline set"; exit; fi
if [ "$1" = ui ]; then python3 -I labui.py "${2:-6}" ".lab/base/$app" "mac/$app" || exit 1
else python3 -I lab.py "${1:-30}" ".lab/base/$app" "mac/$app" || exit 1; fi
bad=0; bin="$PWD/mac/$app/Contents/MacOS/Faster Spotify"; mkdir -p .lab/ui
(cd .lab/ui && perl -e 'alarm 60; exec @ARGV' "$bin" --test >../ui.log 2>&1) & a=$!
(cd mac && perl -e 'alarm 90; exec @ARGV' "$bin" --engine-test >../.lab/engine.log 2>&1) & b=$!
wait $a && grep -q '^PASS' .lab/ui.log && echo "PASS interface" || { echo "FAIL interface"; tail -3 .lab/ui.log; bad=1; }
wait $b && grep -q '^PASS' .lab/engine.log && echo "PASS player ($(grep -c '^ok' .lab/engine.log) checks)" || { echo "FAIL player"; tail -3 .lab/engine.log; bad=1; }
exit $bad
