"""lab.py runs base.app new.app: alternates launches so background load hits both alike."""
import subprocess,time,os,sys,re,random,statistics as st
n=int(sys.argv[1]);apps={'base':sys.argv[2],'new':sys.argv[3]}
r={k:dict(launch=[],shell=[],reopen=[],cpu=[],work=[],peak=[]) for k in apps}
def run(k):
    b=os.path.join(apps[k],'Contents/MacOS/Faster Spotify');t=time.monotonic()
    p=subprocess.Popen(['/usr/bin/time','-l',b,'--bench'],stdout=subprocess.PIPE,stderr=subprocess.PIPE,text=True)
    first=p.stdout.readline();ms=(time.monotonic()-t)*1000;out,err=p.communicate(timeout=45)
    assert p.returncode==0 and first.startswith('search '),(k,p.returncode,first,out,err[-300:])
    g=lambda x,s:float(re.search(x,s)[1])
    u,s=g(r'([\d.]+) user',err),g(r'([\d.]+) sys',err)
    return dict(launch=ms,shell=ms+g(r'library shell (\d+)',out)-g(r'search (\d+)',first),reopen=g(r'reopen (\d+)',out),cpu=(u+s)*1000,work=g(r'(\d+)\s+instructions retired',err)/1e6,peak=g(r'(\d+)\s+peak memory footprint',err)/1048576)
for i in range(n+2):
    for k in (list(apps) if i%2 else list(apps)[::-1]):
        v=run(k)
        if i>=2:
            for m in v:r[k][m].append(v[m])
p95=lambda v:sorted(v)[int(-(-0.95*len(v)//1))-1]
print(f'load {os.getloadavg()[0]:.1f}, {n} launches each')
print(f'{"":8}{"base med":>10}{"new med":>10}{"base p95":>10}{"new p95":>10}   median change (95% range)')
random.seed(1)
for m,u in (('launch','ms'),('shell','ms'),('reopen','ms'),('cpu','ms'),('work','M instructions'),('peak','MB')):
    a,b=r['base'][m],r['new'][m];d=[y-x for x,y in zip(a,b)]
    bs=sorted(st.median(random.choices(d,k=n)) for _ in range(2000))
    print(f'{m:8}{st.median(a):10.1f}{st.median(b):10.1f}{p95(a):10.1f}{p95(b):10.1f}   {st.median(d):+.1f} {u} ({bs[50]:+.1f} to {bs[1949]:+.1f})')
