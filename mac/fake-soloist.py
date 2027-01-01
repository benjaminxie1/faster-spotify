#!/usr/bin/env python3
"""Stand-in for Soloist: same CLI and WebSocket protocol, no audio. Used by --engine-test."""
import sys,os,socket,base64,hashlib,struct,json,time,signal,threading
a=sys.argv[1:]
opt=lambda n:a[a.index(n)+1]
data=opt("--data-dir"); log=lambda *x:open(os.path.join(data,"log"),"a").write(json.dumps(x)+"\n")
if a[0]=="setup-api-key":
    key=sys.stdin.readline().strip(); log("key",key); sys.exit(0 if key else 1)
if os.path.exists(os.path.join(data,"expire")): os.remove(os.path.join(data,"expire")); sys.exit(10)
log("args",a)
s=socket.create_server(("127.0.0.1",0))
port=os.path.join(data,"ws.port"); open(port,"w").write(str(s.getsockname()[1]))
def bye(*_): os.path.exists(port) and os.remove(port); os._exit(0)
signal.signal(signal.SIGTERM,bye)
c,_=s.accept(); f=c.makefile("rb"); h={}
f.readline()
while (l:=f.readline().strip()): k,v=l.decode().split(":",1); h[k.lower()]=v.strip()
acc=base64.b64encode(hashlib.sha1((h["sec-websocket-key"]+"258EAFA5-E914-47DA-95CA-C5AB0DC85B11").encode()).digest()).decode()
c.sendall(("HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: "+acc+"\r\n\r\n").encode())
def send(o):
    b=json.dumps(o).encode(); n=len(b)
    c.sendall(b"\x81"+(bytes([n]) if n<126 else b"\x7e"+struct.pack(">H",n))+b)
ent=lambda u,n:{"uri":u,"entity_type":"track","decorations":{"identity":{"name":n},"visual_identity":{"cover":[{"url":"https://i.scdn.co/s","size":"small"},{"url":"https://i.scdn.co/d","size":"default"}]},"parent":{"entity":{"decorations":{"identity":{"name":"Album"}}}},"creators":[{"entity":{"decorations":{"identity":{"name":"Artist"}}}}],"playback":{"duration_ms":210000}}}
st={"status":"idle","uri":"","pos":0,"vol":int(opt("--initial-volume")),"sh":False,"ctx":False,"tr":False}
has=lambda n:os.path.exists(os.path.join(data,n))   # what a test asks for: "unpaired" never signs in, "carry" music comes along on activate, "slowvol" is late, "fixedvol" never obeys, "novol", "noanswer" and "nostate" leave something out
def state(): has("nostate") or send(({} if has("novol") else {"volume":st["vol"]})|{"type":"playback_state","status":st["status"],"item":ent(st["uri"],"Song") if st["uri"] else {},"is_active":True,
  "position":{"position_ms":st["pos"],"timestamp_ms":int(time.time()*1000),"speed":1.0 if st["status"]=="playing" else 0.0},
  "options":{"shuffle":st["sh"],"repeat":"track" if st["tr"] else "context" if st["ctx"] else "off"}})
send({"type":"auth_state","logged_in":False,"is_active":False})
has("unpaired") or threading.Timer(.4,lambda:(send({"type":"auth_state","logged_in":True,"is_active":True}),state())).start()
while True:
    x=f.read(2)
    if len(x)<2: bye()
    n=x[1]&127
    if n==126: n=struct.unpack(">H",f.read(2))[0]
    m=f.read(4); b=bytes(v^m[i%4] for i,v in enumerate(f.read(n)))
    if x[0]&15==8: bye()
    if x[0]&15!=1: continue
    q=json.loads(b); k=q["command"]; log("cmd",q)
    if k=="get_queue": send({"type":"queue_changed","previous":[],"upcoming":[{"uid":"1","source":"queue","item":ent("spotify:track:next","Next")}]}); continue
    if k=="activate" and has("carry"): st["status"]="playing"; st["uri"]="spotify:track:carried"
    if k=="play": st["status"]="playing"; st["uri"]=q.get("uri",st["uri"]); st["pos"]=0 if "uri" in q else st["pos"]
    if k=="pause": st["status"]="paused"
    if k=="seek": st["pos"]=q["position_ms"]
    if k=="set_volume" and not has("fixedvol"):
        def louder(v=q["volume"]): st["vol"]=v; log("volume",v); has("novol") or has("nostate") or send({"type":"volume_changed","volume":v})
        threading.Timer(.3,louder).start() if has("slowvol") else st.update(vol=q["volume"])
    if k in ("play","activate","skip_next") and st["status"]=="playing": log("sounds",st["vol"])
    if k=="set_shuffle": st["sh"]=q["enabled"]
    if k=="set_repeat_context": st["ctx"]=q["enabled"]
    if k=="set_repeat_track": st["tr"]=q["enabled"]
    if k=="skip_prev": send({"type":"error","message":"no previous"}); continue
    if k!="get_state" and not has("noanswer"): send({"type":"command_result","command":k})
    state()
