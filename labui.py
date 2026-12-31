"""labui.py runs base.app new.app: instructions per everyday action, median of alternating runs.
--test keeps a build that does not know --bench-ui hidden: without it, one opened its sign-in window (round 2)."""
import subprocess,sys,os,statistics as st
n=int(sys.argv[1]);A={'base':sys.argv[2],'new':sys.argv[3]};R={}
for i in range(n):
    for k in (list(A) if i%2 else list(A)[::-1]):
        p=subprocess.run([os.path.join(A[k],'Contents/MacOS/Faster Spotify'),'--bench-ui','--test'],capture_output=True,text=True,timeout=60)
        assert p.returncode==0 and 'memory ' in p.stdout,(k,p.returncode,p.stdout[-300:],p.stderr[-300:])
        for l in p.stdout.split('\n'):
            if '\t' in l: a,v=l.split('\t');R.setdefault(a,{}).setdefault(k,[]).append(float(v))
            elif l.startswith('memory '): R.setdefault('memory MB',{}).setdefault(k,[]).append(float(l.split()[1]))
print(f'{n} runs each, M instructions per action, load {os.getloadavg()[0]:.1f}\n{"":16}{"base":>9}{"new":>9}{"change":>9}   spread base / new')
for a,v in R.items():
    b,c=st.median(v['base']),st.median(v['new']);w=lambda x:f'{min(x):.1f}-{max(x):.1f}'
    print(f'{a:16}{b:9.2f}{c:9.2f}{(c/b-1)*100 if b else 0:+8.0f}%   {w(v["base"])} / {w(v["new"])}')
