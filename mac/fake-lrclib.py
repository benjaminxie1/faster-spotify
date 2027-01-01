#!/usr/bin/env python3
"""Stand-in for lrclib.net, for --lyrics-test. Prints its port. Every word in it is made up.
POST /_rules {"rules":[{"path":"/api/get","title":"A","status":200,"headers":{},"body":{},"delay":0,"times":9}]} sets replies; GET /_log lists requests. Anything else is 404."""
import json,os,sys,threading,time,urllib.parse as u
from http.server import ThreadingHTTPServer,BaseHTTPRequestHandler
lock=threading.Lock(); log=[]; rules=[]; busy=[0,0]
class H(BaseHTTPRequestHandler):
    protocol_version="HTTP/1.1"
    def log_message(self,*a): pass
    def go(self):
        raw=self.rfile.read(int(self.headers.get("Content-Length",0) or 0)); path,_,qs=self.path.partition("?"); q=dict(u.parse_qsl(qs))
        if path=="/_log": return self.out(200,{},{"log":log,"most":busy[1]})
        if path=="/_rules":
            with lock: rules[:]=json.loads(raw)["rules"]; log.clear(); busy[1]=0
            return self.out(200,{},{})
        with lock:
            busy[0]+=1; busy[1]=max(busy)
            log.append({"path":path,"q":q,"raw":self.path,"head":dict(self.headers),"at":time.time()})
            r=next((r for r in rules if r["path"]==path and r.get("title",q.get("track_name"))==q.get("track_name") and r.get("times",9)>0),{"status":404,"body":{"name":"TrackNotFound"}})
            r["times"]=r.get("times",9)-1
        time.sleep(r.get("delay",0))
        with lock: busy[0]-=1
        self.out(r.get("status",200),r.get("headers",{}),r.get("body"))
    do_GET=do_POST=go
    def out(self,status,headers,body):
        b=json.dumps(body).encode()
        try:
            self.send_response(status)
            for k,v in headers.items(): self.send_header(k,str(v))
            self.send_header("Content-Length",str(len(b))); self.end_headers(); self.wfile.write(b)
        except (BrokenPipeError,ConnectionResetError): pass
s=ThreadingHTTPServer(("127.0.0.1",0),H); s.daemon_threads=True
print(s.server_port,flush=True)
threading.Thread(target=lambda:(sys.stdin.read(),os._exit(0)),daemon=True).start()   # ends with the app
s.serve_forever()
