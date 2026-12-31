#!/usr/bin/env python3
"""Warm launch, process start to a drawn, typeable search window (mock, no account). usage: launch.py [runs=40] [app bundle]"""
import subprocess,time,sys,pathlib,statistics as st
n=int(sys.argv[1]) if len(sys.argv)>1 else 40
app=pathlib.Path(sys.argv[2]) if len(sys.argv)>2 else pathlib.Path(__file__).resolve().parents[1]/"Faster Spotify.app"
v=[]
for i in range(n+3):
    t=time.monotonic(); p=subprocess.Popen([app/"Contents/MacOS/Faster Spotify","--bench"],stdout=subprocess.PIPE,text=True)
    assert p.stdout.readline().startswith("search "); ms=(time.monotonic()-t)*1000
    p.communicate(timeout=45); assert p.returncode==0
    if i>=3: v.append(ms)     # first 3 warm the caches
v.sort(); print(f"{n} warm launches: median {st.median(v):.0f} ms, p95 {v[int(-(-0.95*n//1))-1]:.0f} ms, min {v[0]:.0f}, max {v[-1]:.0f}")
