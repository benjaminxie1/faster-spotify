"""Time external process start to the native search window, then in-process reopen. No account access."""
import subprocess,time,os,sys,statistics,pathlib
binary=pathlib.Path(__file__).resolve().parent/'Faster Spotify.app/Contents/MacOS/Faster Spotify'
starts=[];reopens=[]
for i in range(int(sys.argv[1]) if len(sys.argv)>1 else 5):
    start=time.monotonic()
    p=subprocess.Popen([binary,'--bench'],stdout=subprocess.PIPE,text=True,env={**os.environ,'NSUnbufferedIO':'YES'})
    first=p.stdout.readline()
    elapsed=round((time.monotonic()-start)*1000)
    rest=p.communicate(timeout=45)[0]
    assert p.returncode==0 and first.startswith('search ') and 'reopen ' in rest,(p.returncode,first,rest)
    reopen=int(rest.split('reopen ')[-1])
    print('Launch to search',elapsed,'ms. Reopen',reopen,'ms.',flush=True)
    starts.append(elapsed);reopens.append(reopen)
print('Median launch to search',statistics.median(starts),'ms. Median reopen',statistics.median(reopens),'ms.')
