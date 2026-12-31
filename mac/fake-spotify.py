#!/usr/bin/env python3
"""Stand-in for Spotify's Web API and sign-in, for --web-test. Prints its port. No real account, no network.
POST /_rules {"rules":[{"match":"GET /v1/search","status":429,"headers":{},"body":{},"delay":0,"times":1}]} overrides replies; GET /_log lists requests."""
import json,sys,threading,time,urllib.parse as u
from http.server import ThreadingHTTPServer,BaseHTTPRequestHandler
lock=threading.Lock(); log=[]; rules=[]; count=[0]
img=lambda *w:[{"url":f"https://i.scdn.co/{x}","width":x} for x in w]
def track(i,**k): return {"type":"track","id":f"t{i}","name":f"Song {i}","duration_ms":200000+i*1000,"artists":[{"name":"Ann"},{"name":"Bob"}],"album":{"id":"al","name":"Album","images":img(640,300,64)},**k}
def reply(method,path,q):
    n=int(q.get("offset",0)); lim=int(q.get("limit",50))
    if path=="/v1/search": return {"tracks":{"items":[track(1),track(2,is_playable=False),track(3,linked_from={"id":"orig"}),track(4,id=None)]}}
    if path=="/v1/me/player/recently-played": return {"items":[{"track":track(1)},{"track":track(2)},{"track":track(9,name="Song 1")}]}
    if path=="/v1/me/tracks": return {"items":[{"track":track(n+i)} for i in range(2)],"next":"more" if n==0 else None}
    if path=="/v1/me/playlists": return {"total":120,"items":[{"id":f"p{i}","name":f"List {i}","owner":{"display_name":"Ben","id":"b"},"images":[{"url":"https://i.scdn.co/pl","width":None}]} for i in range(n,min(120,n+lim))]}
    if path.startswith("/v1/playlists/"): return {"items":[{"item":track(1)},{"track":track(2)},{"item":None},{"item":{"type":"episode","id":"e","name":"Talk"}}],"next":None}
    if path=="/v1/me/player/devices": return {"devices":[{"id":"d0","name":"Faster Spotify","is_restricted":False},{"id":"d1","name":"Phone","is_active":True,"is_restricted":False,"volume_percent":30},{"id":"d2","name":"Web Player (Firefox)","is_restricted":False,"volume_percent":50},{"id":"d3","name":"TV","is_restricted":True}]}
    if path=="/v1/me/player/queue": return {"queue":[track(5),{"type":"episode","id":"e","name":"Talk","duration_ms":1000,"show":{"name":"Show"},"images":img(300)}]}
    if path=="/v1/me/player" and method=="GET": return {"device":{"id":"d2","name":"Web Player (Firefox)","volume_percent":50},"item":track(7),"is_playing":True,"progress_ms":5000,"shuffle_state":False,"repeat_state":"off"}
    if path=="/api/token":
        count[0]+=1; return {"access_token":f"access{count[0]}","refresh_token":f"refresh{count[0]}","expires_in":3600,"token_type":"Bearer","scope":"a b"}
    return None
class H(BaseHTTPRequestHandler):
    protocol_version="HTTP/1.1"
    def log_message(self,*a): pass
    def go(self):
        raw=self.rfile.read(int(self.headers.get("Content-Length",0) or 0)).decode(); path,_,qs=self.path.partition("?"); q=dict(u.parse_qsl(qs))
        if path=="/_log": return self.out(200,{},{"log":log})
        if path=="/_rules":
            with lock: rules[:]=json.loads(raw)["rules"]; log.clear()
            return self.out(200,{},{})
        with lock:
            log.append({"m":self.command,"path":path,"q":q,"raw":self.path,"body":raw,"auth":self.headers.get("Authorization",""),"at":time.time()})
            rule=next((r for r in rules if (self.command+" "+path).startswith(r["match"]) and r.get("times",1)>0),None)
            if rule: rule["times"]=rule.get("times",1)-1
        if rule:
            time.sleep(rule.get("delay",0))
            if "status" in rule: return self.out(rule["status"],rule.get("headers",{}),rule.get("body"))
        self.out(200,{},reply(self.command,path,q)) if self.command=="GET" or path=="/api/token" else self.out(204,{},None)
    do_GET=do_POST=do_PUT=go
    def out(self,status,headers,body):
        b=b"" if body is None else json.dumps(body).encode()
        try:
            self.send_response(status)
            for k,v in headers.items(): self.send_header(k,str(v))
            self.send_header("Content-Length",str(len(b))); self.end_headers(); self.wfile.write(b)
        except (BrokenPipeError,ConnectionResetError): pass
s=ThreadingHTTPServer(("127.0.0.1",0),H); s.daemon_threads=True
print(s.server_port,flush=True)
threading.Thread(target=lambda:(sys.stdin.read(),__import__("os")._exit(0)),daemon=True).start()   # ends with the app
s.serve_forever()
