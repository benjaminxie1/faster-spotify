#!/usr/bin/env python3
"""Stand-in for Spotify's Web API and sign-in, for --web-test. Prints its port. No real account, no network.
POST /_rules {"rules":[{"match":"GET /v1/search","status":429,"headers":{},"body":{},"delay":0,"times":1}]} overrides replies; GET /_log lists requests."""
import json,sys,threading,time,urllib.parse as u
from http.server import ThreadingHTTPServer,BaseHTTPRequestHandler
lock=threading.Lock(); log=[]; rules=[]; count=[0]; mine=[]   # mine: song numbers in playlist "mine", the one that edits really change
img=lambda *w:[{"url":f"https://i.scdn.co/{x}","width":x} for x in w]
def track(i,**k): return {"type":"track","id":f"t{i}","name":f"Song {i}","duration_ms":200000+i*1000,"artists":[{"name":"Ann"},{"name":"Bob"}],"album":{"id":"al","name":"Album","images":img(640,300,64)},**k}
def album(i,**k): return {"type":"album","id":f"al{i}","name":f"Album {i}","artists":[{"name":"Ann","id":"ann"},{"name":"Bob","id":"bob"}],"images":img(640,300,64),**k}
def show(i): return {"type":"show","id":f"sh{i}","name":f"Show {i}","description":"About  it","total_episodes":60,"images":img(640,300,64)}   # no publisher: Spotify took it out
def episode(i,**k): return {"type":"episode","id":f"ep{i}","name":f"Episode {i}","description":"Line\n two","release_date":f"2026-01-{1+i%28:02d}","release_date_precision":"day","duration_ms":60000,"images":img(300,64),**k}
def short(i,**k): t=track(i,**k); del t["album"]; return t   # songs inside an album do not name it
def edit(method,path,body):
    if path=="/v1/me/playlists": return {"id":"new","name":body["name"],"public":body["public"],"owner":{"display_name":"Ben","id":"ben"},"images":None}
    if path=="/v1/playlists/mine/items":
        if method=="POST": at=body.get("position",len(mine)); mine[at:at]=[int(x.split(":t")[-1]) for x in body["uris"]]
        if method=="DELETE": mine[:]=[i for i in mine if f"spotify:track:t{i}" not in [x["uri"] for x in body["items"]]]
        if method=="PUT":
            a,b,n=body["range_start"],body["insert_before"],body.get("range_length",1); x=mine[a:a+n]; del mine[a:a+n]; at=b-n if b>a else b; mine[at:at]=x
        return {"snapshot_id":"s"}
    return None
def reply(method,path,q):
    n=int(q.get("offset",0)); lim=int(q.get("limit",50))
    if path=="/v1/me/shows" and lim==8: return {"items":[{"added_at":"2026-10-26T10:00:00Z","show":show(i)} for i in (7,8,9)],"next":"more"}   # the newest episodes on Home
    if path in("/v1/shows/sh7/episodes","/v1/shows/sh8/episodes"):
        day=lambda d:time.strftime("%Y-%m-%d",time.gmtime(time.time()-d*86400))
        return {"items":[episode(int(path[12])*10+i,release_date=day(d)) for i,d in enumerate((1,5,60) if "sh7" in path else (0,3))]}
    if path=="/v1/me": return {"id":"ben","display_name":"Ben"}
    if path=="/v1/me/albums": return {"items":[{"added_at":"2026-10-26T10:00:00Z","album":album(n,release_date="2026-10-05")},None,{"album":None},{"album":album(n+1)}],"next":"more" if n==0 else None}
    if path=="/v1/me/shows": return {"items":[{"show":show(n)},None,{"show":None}],"next":"more" if n==0 else None}
    if path=="/v1/shows/sh1": return show(1)
    if path=="/v1/shows/sh1/episodes": return {"items":[episode(n+1),None,episode(n+3),episode(n+2,is_playable=False)],"next":"more" if n==0 else None}
    if path=="/v1/search" and q["q"]=="talk": return {"tracks":{"items":[track(1)]},"shows":{"items":[None,show(1)]},"episodes":{"items":[None,episode(4)]}}
    if path=="/v1/search" and q["type"]=="album": return {"albums":{"items":[None,album(6),album(7)]}}
    if path=="/v1/search" and q["type"]=="playlist": return {"playlists":{"items":[None,{"id":"pl6","name":"List 6","owner":{"display_name":"Ben","id":"ben"}}]}}
    if path=="/v1/me/library/contains": return [x.endswith("1") for x in q["uris"].split(",")]
    if path=="/v1/albums/big": return album(1,id="big",tracks={"items":[short(i) for i in range(20)],"next":"more"})
    if path=="/v1/albums/big/tracks": return {"items":[short(i) for i in range(n,min(n+lim,70))],"next":"more" if n+lim<70 else None}
    if path.startswith("/v1/albums/"): return album(1,tracks={"items":[short(1),None,short(2,is_playable=False),short(3)],"next":None})
    if path in("/v1/artists/ann","/v1/artists/few"): return {"id":path[12:],"type":"artist","name":'Ann "A" & Co',"images":img(640,160)}
    if path=="/v1/artists/few/albums": return {"total":2,"items":[album(1),album(2)],"next":None}
    if path=="/v1/artists/ann/albums": return {"total":45,"items":[None]+[album(i,name="Album 1" if i==11 else f"Album {i}") for i in range(n,n+lim)],"next":"more"}
    if path=="/v1/search" and q["q"].startswith("artist:"): return {"tracks":{"items":[track(1,artists=[{"name":"Bob","id":"bob"},{"name":"Ann","id":"ann"}]),None,track(2,artists=[{"name":"Ann","id":"other"}])]}}
    if path=="/v1/playlists/mine/items": return {"items":[{"item":track(i)} for i in mine[n:n+lim]],"next":None}
    if path=="/v1/search": return {"tracks":{"items":[track(1),track(2,is_playable=False),track(3,linked_from={"id":"orig"}),track(4,id=None)]}}
    if path=="/v1/me/player/recently-played": return {"items":[{"track":track(1),"played_at":"2026-10-26T10:00:00.123Z","context":{"uri":"spotify:playlist:p1"}},{"track":track(2),"played_at":"2026-10-26T09:00:00Z","context":None},{"track":track(9,name="Song 1"),"played_at":"2026-10-26T08:00:00Z","context":{"uri":"spotify:playlist:p1"}}]}
    if path=="/v1/me/tracks": return {"total":52,"items":[{"added_at":"2026-10-26T10:00:00Z","track":track(n+i)} for i in range(2)],"next":"more" if n==0 else None}
    if path=="/v1/me/playlists": return {"total":120,"items":[{"id":f"p{i}","name":f"List {i}","owner":{"display_name":"Ben","id":"ben" if i==1 else "b"},"collaborative":i==2,"images":[{"url":"https://i.scdn.co/pl","width":None}]} for i in range(n,min(120,n+lim))]}
    if path=="/v1/playlists/4uLU6hMCjMI75M1A2tKUQC": return {"id":path[14:],"name":"Linked","description":"A &amp; B","public":True,"owner":{"id":"ben","display_name":"Ben"},"images":[]}
    if path=="/v1/tracks/4uLU6hMCjMI75M1A2tKUQC": return track(7)
    if path.startswith("/v1/playlists/"): return {"total":55,"items":[{"added_at":"2026-10-26T10:00:00Z","added_by":{"id":"ben"},"item":track(1)},None,{"item":None},{"item":{"type":"episode","id":"e","name":"Talk"}},{"added_at":None,"added_by":{"id":"zed"},"track":track(2)}],"next":None}
    if path=="/v1/me/player/devices": return {"devices":[{"id":"d0","name":"Faster Spotify","is_restricted":False},{"id":"d1","name":"Phone","is_active":True,"is_restricted":False,"volume_percent":30},{"id":"d2","name":"Web Player (Firefox)","is_restricted":False,"volume_percent":50},{"id":"d3","name":"TV","is_restricted":True},{"id":None,"name":"Kitchen","type":"Speaker","is_restricted":True}]}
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
            with lock: rules[:]=json.loads(raw)["rules"]; log.clear(); mine[:]=[1,2,3]
            return self.out(200,{},{})
        with lock:
            log.append({"m":self.command,"path":path,"q":q,"raw":self.path,"body":raw,"auth":self.headers.get("Authorization",""),"at":time.time()})
            rule=next((r for r in rules if (self.command+" "+path).startswith(r["match"]) and r.get("times",1)>0),None)
            if rule: rule["times"]=rule.get("times",1)-1
            edits=self.command!="GET" and not (rule and "status" in rule) and path.startswith(("/v1/me/playlists","/v1/playlists/"))
            body=edit(self.command,path,json.loads(raw)) if edits else reply(self.command,path,q) if self.command=="GET" or path=="/api/token" else None   # before the delay: a slow answer is an old one
        if rule:
            time.sleep(rule.get("delay",0))
            if "status" in rule: return self.out(rule["status"],rule.get("headers",{}),rule.get("body"))
        self.out(204 if body is None and self.command!="GET" else 200,{},body)
    do_GET=do_POST=do_PUT=do_DELETE=go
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
