"""Plays real MilkDrop presets through the real helper, off screen and silent, and says what goes wrong.
  python3 -I milk-survey.py HELPER LIBRARY PRESETS.zip TEXTURES OUT MODE [lanes=3]
MODE  all:I:N      every Nth preset from number I on, 4 pictures each: which ones fail, crash or hang
      look:N:SKIP  N presets spread over the pack, a second each in real time, 60 a second: black pictures, frame time, memory
      hostile      made-up attacks, and real presets with damage
      show:TEXT,.. pictures of the first preset whose path contains each text
The presets are strangers' files: read as bytes from the zip, never unpacked. Their names are only printed."""
import ctypes, json, math, os, random, struct, subprocess, sys, threading, time, zipfile, zlib
helper, library, pack, textures, out = map(os.path.abspath, sys.argv[1:6]); mode = sys.argv[6]; lanes = int(sys.argv[7]) if len(sys.argv) > 7 else 3
z = zipfile.ZipFile(pack); names = sorted(i.filename for i in z.infolist() if i.filename.endswith('.milk')); lock = threading.Lock()
io = ctypes.CDLL('/System/Library/Frameworks/IOSurface.framework/IOSurface'); cf = ctypes.CDLL('/System/Library/Frameworks/CoreFoundation.framework/CoreFoundation')
io.IOSurfaceLookup.restype = io.IOSurfaceGetBaseAddress.restype = ctypes.c_void_p
io.IOSurfaceGetBytesPerRow.restype = ctypes.c_size_t
for f in (io.IOSurfaceGetBaseAddress, io.IOSurfaceGetBytesPerRow, cf.CFRelease): f.argtypes = [ctypes.c_void_p]
io.IOSurfaceLock.argtypes = io.IOSurfaceUnlock.argtypes = [ctypes.c_void_p, ctypes.c_uint32, ctypes.c_void_p]
random.seed(5); low = 0.0; tune = []
for i in range(96000):   # two seconds of made-up music: a beat, a chord, some hiss
    t = i/48000; r = random.random()*2-1; low = .99*low+.05*r; beat = math.exp(-(t*2 % 1)*5)
    tune.append(.45*beat*math.sin(t*364)+.06*(math.sin(t*1382)+math.sin(t*1741)+math.sin(t*4146))+.2*low+.05*r*beat)
sound = struct.pack('96000f', *tune)

class Helper:
    def __init__(s):
        s.p = subprocess.Popen([helper, library, textures], stdin=-1, stdout=-1, stderr=subprocess.DEVNULL, env={}, cwd='/', bufsize=0); s.at = 0
    def ask(s, w, h, text=b'', smooth=0, wait=6.0):
        """(surface, failed, ms) or 'hung' or 'crashed N'"""
        hung = []; clock = threading.Timer(wait, lambda: (hung.append(1), s.p.kill())); clock.start()
        try:
            data = memoryview(struct.pack('7I', 0x4b4c494d, w, h, 60, len(text), smooth, 800)+text+sound[s.at*4:(s.at+800)*4]); s.at = (s.at+800) % 96000
            while data: data = data[s.p.stdin.write(data):]
            got = b''
            while len(got) < 16:
                more = s.p.stdout.read(16-len(got))
                if not more: raise BrokenPipeError
                got += more
        except OSError: return 'hung' if hung else f'crashed {s.p.wait()}'
        finally: clock.cancel()
        _, surface, failed, us = struct.unpack('4I', got); return surface, failed, us/1000
    def mb(s): 
        buf = (ctypes.c_uint64*64)(); libc.proc_pid_rusage(s.p.pid, 4, buf); return buf[9]/1e6   # ri_phys_footprint
    def end(s):
        try: s.p.stdin.close()
        except OSError: pass
        s.p.kill(); s.p.wait()
libc = ctypes.CDLL(None)

def pixels(surface, w, h):
    s = io.IOSurfaceLookup(surface); io.IOSurfaceLock(s, 1, None); row = io.IOSurfaceGetBytesPerRow(s)
    raw = ctypes.string_at(io.IOSurfaceGetBaseAddress(s), row*h); io.IOSurfaceUnlock(s, 1, None); cf.CFRelease(s); return raw, row
def light(surface, w, h):
    """mean and brightest of a grid of points, 0 to 255"""
    raw, row = pixels(surface, w, h); v = [max(raw[y*row+x*4:y*row+x*4+3]) for y in range(5, h, h//40) for x in range(5, w, w//40)]
    return sum(v)/len(v), max(v)
def png(surface, w, h, path):
    raw, row = pixels(surface, w, h); lines = bytearray()
    for y in range(h):
        line = raw[y*row:y*row+w*4]; rgb = bytearray(w*3); rgb[0::3] = line[2::4]; rgb[1::3] = line[1::4]; rgb[2::3] = line[0::4]; lines += b'\0'+rgb
    c = lambda k, d: struct.pack('>I', len(d))+k+d+struct.pack('>I', zlib.crc32(k+d))
    open(path, 'wb').write(b'\x89PNG\r\n\x1a\n'+c(b'IHDR', struct.pack('>IIBBBBB', w, h, 8, 2, 0, 0, 0))+c(b'IDAT', zlib.compress(bytes(lines), 6))+c(b'IEND', b''))
def text(n):
    with lock: return z.read(n)
def short(n): return n.split('/', 1)[1]
def run(items, each):
    """`lanes` helpers side by side; one that ends is replaced."""
    items = list(items); results = []; memory = []
    def lane(k):
        h = Helper()
        while True:
            with lock:
                if not items or time.time()-t0 > 230: break   # says how many it got to
                i = items.pop(0)
            r = each(h, i)
            with lock: results.append((i, r)); memory.append((time.time()-t0, k, h.mb() if not isinstance(r, str) else 0))
            if isinstance(r, str): h.end(); h = Helper()
        h.end()
    t0 = time.time(); all_ = [threading.Thread(target=lane, args=(k,)) for k in range(lanes)]; [t.start() for t in all_]; [t.join() for t in all_]
    m = [x[2] for x in memory if x[2]]; print(f'{len(results)} in {time.time()-t0:.0f} s, helper {min(m):.0f} to {max(m):.0f} MB, at the end {[round([x[2] for x in memory if x[1]==k][-1]) for k in range(lanes)]} MB')
    lane0 = [round(x[2]) for x in memory if x[1] == 0 and x[2]]; print('   one lane on its way:', lane0[::max(1, len(lane0)//8)])
    return results
def middle(v, p=.5): v = sorted(v); return v[min(len(v)-1, int(len(v)*p))]

if mode.startswith('all'):
    first, every = map(int, mode.split(':')[1:])
    def each(h, n):
        r = h.ask(640, 360, text(n))
        if isinstance(r, str): return r
        load, failed = r[2], r[1]
        for _ in range(3):
            r = h.ask(640, 360)
            if isinstance(r, str): return r
        return load, failed
    got = run(names[first::every], each); fell = [(short(n), r) for n, r in got if isinstance(r, str)]; refused = [short(n) for n, r in got if not isinstance(r, str) and r[1]]
    load = [r[0] for n, r in got if not isinstance(r, str)]
    print(f'loading: median {middle(load):.0f} ms, 95% {middle(load,.95):.0f}, worst {max(load):.0f}'); print(f'{len(refused)} refused, {len(fell)} ended the helper')
    for x in fell[:30]: print('  ', x[1], x[0])
    for x in refused[:8]: print('   refused', x)
    json.dump({'fell': fell, 'refused': refused}, open(f'{out}/all-{first}.json', 'w'))
elif mode.startswith('look'):
    count, skip = map(int, mode.split(':')[1:]); some = [names[(i*len(names)//count+skip) % len(names)] for i in range(count)]
    def each(h, n):
        r = h.ask(1280, 720, text(n)); ms = []; best = 0; start = time.time(); mean = 0
        if isinstance(r, str): return r
        failed = r[1]
        for i in range(75):
            time.sleep(max(0, start+(i+1)/60-time.time())); t = time.time(); r = h.ask(1280, 720)
            if isinstance(r, str): return r
            ms.append(r[2])
            if i % 12 == 11: a, b = light(r[0], 1280, 720); mean = max(mean, a); best = max(best, b)
        return failed, middle(ms), max(ms), mean, best
    got = run(some, each); ok = [(n, r) for n, r in got if not isinstance(r, str)]; ms = [r[1] for _, r in ok]
    print(f'a picture at 1280x720: median {middle(ms):.1f} ms, 95% {middle(ms,.95):.1f}, worst preset {max(ms):.1f}; over 16 ms: {sum(m>16 for m in ms)}')
    dark = [short(n) for n, r in ok if r[4] < 12]; print(f'{len(dark)} of {len(ok)} black for the whole second, {sum(r[0] for _, r in ok)} refused, {len(got)-len(ok)} ended the helper')
    for x in dark[:25]: print('   black', x)
    for n, r in got:
        if isinstance(r, str): print('  ', r, short(n))
    json.dump([(short(n), r) for n, r in got], open(f'{out}/look-{skip}.json', 'w'))
elif mode == 'hostile':
    shader = lambda body: '\n'.join(['[preset00]', 'PSVERSION=3', 'PSVERSION_WARP=3', 'PSVERSION_COMP=3', 'fRating=3']+[f'comp_{i+1}=`{l}' for i, l in enumerate(body.split('\n'))])+'\n'
    sums = lambda line: '[preset00]\nfRating=3\nper_frame_1='+line+'\n'
    # No endless loops in a shader: that would hang the graphics processor for everyone on this Mac.
    attacks = {'nothing': '', 'noise': bytes(random.randrange(1, 256) for _ in range(200000)), 'zeros': bytes(5000), 'name of 5,000 letters in a shader': shader('shader_body {\nfloat '+'a'*5000+' = 1;\nret = 1;\n}'),
        'brackets 20,000 deep in a shader': shader('shader_body {\nret = '+'('*20000+'1'+')'*20000+';\n}'), 'brackets 100,000 deep in an equation': sums('q1='+'('*100000+'1'+')'*100000+';'),
        'an equation that never ends': sums('while(1);'), 'loop of a billion': sums('loop(1000000000,q1=q1+1);'), 'far memory': sums('loop(1000,megabuf(q1*1000003)=q1;gmegabuf(q1*777777)=1;q1=q1+1);q2=megabuf(-1)+megabuf(1e18);'),
        'huge numbers': '[preset00]\nnWaveMode=99999999\nfWaveAlpha=1e38\nzoom=0\nsx=nan\nsy=inf\nnMotionVectorsX=1e9\nnMotionVectorsY=1e9\nshapecode_0_enabled=1\nshapecode_0_sides=2000000000\nshapecode_0_num_inst=2000000000\nwavecode_0_enabled=1\nwavecode_0_samples=2000000000\nwavecode_0_sep=-2000000000\n',
        'texture outside the folder': shader('sampler sampler_../../../../etc/passwd;\nshader_body {\nret = tex2D(sampler_main, uv).xyz;\n}'), 'a macro of itself': shader('#define A A A\nshader_body {\nret = A;\n}'), 'one line of 900,000 letters': '[preset00]\nper_frame_1='+'x=x+1;'*150000}
    good = [text(n) for n in names[7::len(names)//12]][:12]
    for name, a in attacks.items():
        h = Helper(); h.ask(320, 180, good[0]); r = h.ask(320, 180, a if isinstance(a, bytes) else a.encode(), wait=6)
        for _ in range(5):
            if not isinstance(r, str): r2 = h.ask(320, 180); r = r2 if isinstance(r2, str) else r
        after = r if isinstance(r, str) else 'refused' if r[1] else 'drawn'
        if not isinstance(r, str): r = h.ask(320, 180, good[1]); after += ', next preset '+(r if isinstance(r, str) else 'fine')
        print(f'   {name}: {after}'); h.end()
    def broken(i):
        d = bytearray(good[i % 12])
        if i % 4 == 0: del d[random.randrange(len(d)):]
        for _ in range(random.randrange(1, 30)):
            if d: d[random.randrange(len(d))] = random.randrange(256)
        if i % 4 == 1 and len(d) > 400: a = random.randrange(len(d)-300); d[a:a] = d[a:a+300]*random.randrange(1, 40)
        return bytes(d)
    def each(h, d):
        r = h.ask(320, 180, d)
        if not isinstance(r, str): r2 = h.ask(320, 180); r = r2 if isinstance(r2, str) else r
        return r
    got = run([broken(i) for i in range(1200)], each); ends = [r for _, r in got if isinstance(r, str)]
    print(f'1,200 damaged presets: {sum(1 for _, r in got if not isinstance(r, str) and r[1])} refused, {len(ends)} ended the helper {dict((e, ends.count(e)) for e in set(ends))}')
else:
    for k, want in enumerate(mode.split(':', 1)[1].split(',')):
        n = next(x for x in names if want in x); h = Helper(); r = h.ask(960, 540, text(n)); start = time.time()
        for i in range(240): time.sleep(max(0, start+i/60-time.time())); r = h.ask(960, 540)
        png(r[0], 960, 540, f'{out}/real-{k}.png'); print(k, short(n)); h.end()
