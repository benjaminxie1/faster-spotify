#!/bin/bash
# Turn Wi-Fi off for N seconds (default 25, max 60), then back on. Detached and double-guarded so it always comes back.
n=${1:-25}; [ "$n" -le 60 ] || n=60
on='networksetup -setairportpower en0 on'
nohup bash -c "trap '$on' EXIT; networksetup -setairportpower en0 off; sleep $n" >/dev/null 2>&1 &
nohup bash -c "sleep $((n+20)); $on; sleep 20; $on" >/dev/null 2>&1 &
echo "Wi-Fi off for $n s from $(date +%T)"
