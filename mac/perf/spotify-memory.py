# Memory (macOS physical footprint) of every official Spotify process.
# usage: spotify-memory.py <samples> <label>
import re
import statistics as st
import subprocess as s
import sys
import time


def out(*a):
    return s.run(a, capture_output=True, text=True).stdout


UNIT = {"KB": 1 / 1024, "MB": 1, "GB": 1024}


def snap():
    r = {}
    for line in out("ps", "axo", "pid=,command=").splitlines():
        pid, cmd = line.strip().split(" ", 1)
        if not cmd.startswith("/Applications/Spotify.app/"):
            continue
        kind = re.search(r"--type=([\w-]+)", cmd)
        sub = re.search(r"--utility-sub-type=(\w+)", cmd)
        name = (kind[1] if kind else "main") + (":" + sub[1] if sub else "")
        f = re.search(r"Footprint: ([\d.]+) (KB|MB|GB)", out("footprint", pid))
        if f:
            r[name] = r.get(name, 0) + float(f[1]) * UNIT[f[2]]
    return r


rows = []
for _ in range(int(sys.argv[1])):
    t = time.time()
    rows.append(snap())
    time.sleep(max(0, 1 - (time.time() - t)))

print("==", sys.argv[2])
med = {n: st.median(r.get(n, 0) for r in rows) for n in {k for r in rows for k in r}}
for n in sorted(med, key=med.get, reverse=True):
    print(f"{n:32}{med[n]:7.0f} MB")
tot = [sum(r.values()) for r in rows]
print(f"{'TOTAL':32}{st.median(tot):7.0f} MB   range {min(tot):.0f}-{max(tot):.0f}")
