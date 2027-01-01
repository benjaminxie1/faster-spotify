"""Opening speed of an older build and this one, in turns. race.py OLD NEW. Ends with 1 when the new one is over 20% and 15 ms slower."""
import subprocess,time,os,statistics,sys
apps=sys.argv[1:3];out=[[[],[],[]] for _ in apps]
for i in range(10):
    for k in ([0,1] if i%2 else [1,0]):
        for j,flag in enumerate(['--bench','--bench-login']):
            env={**os.environ,'NSUnbufferedIO':'YES'};env.pop('MallocSpaceEfficient',None)
            if k:env['MallocSpaceEfficient']='1'   # as its Info.plist has it
            for attempt in range(3):   # 0.8 fails when the pointer rests where its button is; this build may not
              t=time.monotonic();p=subprocess.Popen([apps[k],flag],stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True,env=env);p.stdout.readline();d=(time.monotonic()-t)*1000
              rest=p.communicate(timeout=45)[0]
              if k or not p.returncode:break
            if p.returncode:sys.exit(f'{["the older build","this build"][k]} {flag} ended with {p.returncode}: '+' '.join(rest.split('\n')))
            if i:
                out[k][j].append(d)
                if not j:out[k][2].append(int(rest.split('reopen ')[-1]))
old,new=[[round(statistics.median(x)) for x in o] for o in out]
print(f'search {new[0]} ms (was {old[0]}), sign-in screen {new[1]} ms (was {old[1]}), reopen {new[2]} ms (was {old[2]})')
sys.exit(any(n>o*1.2+15 for n,o in zip(new,old)))
