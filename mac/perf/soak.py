#!/usr/bin/env python3
"""Log footprint and CPU of the INSTALLED Faster Spotify and its children. Reads only; never controls playback.
usage: soak.py <seconds> <out.csv> [interval=10] [warmup=600]     summary only: soak.py --report <out.csv> [warmup]"""
import subprocess as s, re, sys, time, csv, statistics as st, json, os
HOME=os.path.expanduser("~"); APP=HOME+"/Applications/Faster Spotify.app/Contents/MacOS/Faster Spotify"
SOLO=HOME+"/Library/Application Support/Needle/bin/soloist"; DATA=HOME+"/Library/Application Support/Needle/soloist"
NAMES=["app","helper","soloist","crashpad"]; UNIT={"KB":1/1024,"MB":1,"GB":1024}
def out(*a):
    try: return s.run(a,capture_output=True,text=True,timeout=20).stdout
    except s.TimeoutExpired: return ""
def pids():
    r={}
    for l in out("ps","axo","pid=,command=").splitlines():
        p,c=l.strip().split(" ",1)
        if c.startswith(APP+" Audio"): r["helper"]=p
        elif c.startswith(APP): r["app"]=p
        elif c.startswith(SOLO+" --device-name"): r["soloist"]=p
        elif c.startswith(SOLO+" --type=crashpad"): r["crashpad"]=p
    return r
def cpu(p):
    t=out("ps","-o","time=","-p",p).strip()
    if not t: return 0.0
    v=0.0
    for x in t.replace("-",":").split(":"): v=v*60+float(x)
    return v
def mem(p):
    m=re.search(r"Footprint: ([\d.]+) (KB|MB|GB)",out("footprint",p)); return float(m[1])*UNIT[m[2]] if m else 0.0
def playing():
    try:
        d=json.loads(out(SOLO,"ctl","now","--json","--data-dir",DATA)); return d.get("status","?"),(d.get("position") or {}).get("position_ms",0)
    except Exception: return "unreachable",0
def report(path,warm):
    rows=list(csv.DictReader(open(path)))
    late=[r for r in rows if float(r["t"])>=warm] or rows
    n=max(3,min(30,len(late)//4)); a,b=late[:n],late[-n:]
    med=lambda rs,k:st.median(float(r[k]) for r in rs)
    print(f"{len(rows)} samples over {float(rows[-1]['t'])/60:.1f} min, warm-up {warm/60:.0f} min")
    for k in NAMES+["total"]: print(f"{k:9} start {med(a,k):6.1f}  end {med(b,k):6.1f}  growth {med(b,k)-med(a,k):+5.1f}  max {max(float(r[k]) for r in rows):6.1f} MB")
    print(f"cpu       median {med(late,'cpu'):.2f}% of one core, max {max(float(r['cpu']) for r in late):.2f}%")
    print("playing in",sum(r["status"]=="playing" for r in rows),"of",len(rows),"samples; pid sets seen:",len({r["pids"] for r in rows}))
if __name__=="__main__":
    if sys.argv[1]=="--report": report(sys.argv[2],float(sys.argv[3]) if len(sys.argv)>3 else 600); sys.exit()
    secs,path=float(sys.argv[1]),sys.argv[2]; step=float(sys.argv[3]) if len(sys.argv)>3 else 10; warm=float(sys.argv[4]) if len(sys.argv)>4 else 600
    f=open(path,"w",newline=""); w=csv.writer(f); w.writerow(["t"]+NAMES+["total","cpu","status","position_ms","pids"])
    t0=time.time(); prev=None; i=0
    while time.time()-t0<secs:
        now=time.time(); ps=pids(); m={k:mem(ps[k]) if k in ps else 0.0 for k in NAMES}
        c=sum(cpu(p) for p in ps.values()); ids="/".join(ps.get(k,"-") for k in NAMES)
        pct=0.0 if not prev or prev[2]!=ids else 100*(c-prev[1])/(now-prev[0]); prev=(now,c,ids)
        q,pos=playing()
        w.writerow([round(now-t0,1)]+[round(m[k],2) for k in NAMES]+[round(sum(m.values()),2),round(pct,2),q,pos,ids]); f.flush()
        i+=1; time.sleep(max(0,t0+i*step-time.time()))
    f.close(); report(path,warm)
