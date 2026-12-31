import CryptoKit
import Foundation
import Network
// --web-test: drives the real Web client against fake-spotify.py. No account, no browser, no real settings. Reports every failure.
func runWebTest()->Never {
    let temp=FileManager.default.temporaryDirectory.appendingPathComponent("web-test-"+UUID().uuidString)
    try! FileManager.default.createDirectory(at:temp,withIntermediateDirectories:true)
    let suite="local.benjaminx.Needle.webtest.\(getpid())";UserDefaults().removePersistentDomain(forName:suite)
    let defaults=UserDefaults(suiteName:suite)!
    let server=Process(),out=Pipe(),stay=Pipe()
    server.executableURL=URL(fileURLWithPath:"/usr/bin/env");server.arguments=["python3",FileManager.default.currentDirectoryPath+"/fake-spotify.py"]
    server.standardOutput=out;server.standardInput=stay;try! server.run()
    let base="http://127.0.0.1:"+String(decoding:out.fileHandleForReading.availableData,as:UTF8.self).trimmingCharacters(in:.whitespacesAndNewlines)
    var bad=0
    let door=UInt16(40000+getpid()%20000)   // several copies may test at once
    func check(_ ok:Bool,_ what:String,_ got:@autoclosure ()->Any=""){print(ok ? "ok  ":"FAIL",what,ok ? "":got());if !ok {bad+=1}}
    func settle(_ s:Double){RunLoop.main.run(until:Date()+s)}
    @discardableResult func wait(_ s:Double=6,_ ok:()->Bool)->Bool {let end=Date()+s;while !ok() && Date()<end {RunLoop.main.run(until:Date()+0.01)};return ok()}
    func http(_ path:String,_ body:Object?=nil)->Object {
        var r=URLRequest(url:URL(string:base+path)!),got:Object?
        if let body {r.httpMethod="POST";r.httpBody=try! JSONSerialization.data(withJSONObject:body)}
        URLSession.shared.dataTask(with:r){d,_,_ in let o=(try? JSONSerialization.jsonObject(with:d ?? Data())) as? Object ?? [:];DispatchQueue.main.async{got=o}}.resume()
        wait{got != nil};return got ?? [:]
    }
    func log(_ start:String="")->[Object] {(http("/_log")["log"] as? [Object] ?? []).filter{(($0["m"] as! String)+" "+($0["path"] as! String)).hasPrefix(start)}}
    func q(_ o:Object)->[String:String] {o["q"] as! [String:String]}
    func form(_ o:Object)->[String:String] {
        var c=URLComponents();c.percentEncodedQuery=(o["body"] as! String)
        return Dictionary(uniqueKeysWithValues:(c.queryItems ?? []).map{($0.name,$0.value ?? "")})
    }
    let earlier=String(repeating:"e",count:32)   // the ID of a sign-in from an older version
    let shared=temp.appendingPathComponent(earlier+"_token.json")
    /// A signed-in client. The file looks as the old helper wrote it.
    func client(expired:Bool=false,rules:[Object]=[])->Web {
        for f in (try? FileManager.default.contentsOfDirectory(at:temp,includingPropertiesForKeys:nil)) ?? [] {try? FileManager.default.removeItem(at:f)}
        defaults.removeObject(forKey:"clientID")
        let at=ISO8601DateFormatter().string(from:Date()+(expired ? -60:3600)).replacingOccurrences(of:"Z",with:".123456789Z")
        try! JSONSerialization.data(withJSONObject:["access_token":"old","expires_in":3600,"expires_at":at,"refresh_token":"keep","scope":"a b"]).write(to:shared)
        _=http("/_rules",["rules":rules])
        let w=Web(folder:temp,defaults:defaults);w.api=URL(string:base+"/v1/")!;w.accounts=URL(string:base+"/")!;w.port=door;return w
    }
    func saved()->Object {(try? JSONSerialization.jsonObject(with:Data(contentsOf:shared))) as? Object ?? [:]}
    func ask(_ w:Web,_ op:String,_ value:String="")->Object {var r:Object?;w.ask(op,value){r=$0};wait{r != nil};return r ?? ["error":"no reply"]}
    func rows(_ r:Object)->[Song] {((r["data"] as? [Object]) ?? ((r["data"] as? Object)?["items"] as? [Object]) ?? ((r["data"] as? Object)?["queue"] as? [Object]) ?? []).compactMap(Song.init)}
    func error(_ r:Object)->String {r["error"] as? String ?? "none"}
    func limit(_ after:Any,_ n:Int=1,_ match:String="GET /v1/search")->Object {["match":match,"status":429,"headers":["Retry-After":after],"body":["error":["status":429]],"times":n]}

    // Reading
    var w=client();check(w.signedIn,"takes over the old helper's sign-in")
    var r=ask(w,"search"," c++ & \"q\" "),s=rows(r)
    check(s.map{$0.key}==["t1","orig"],"search drops songs that cannot play",s.map{$0.key})
    check(s.first.map{$0.albumID=="al" && $0.kind=="track" && $0.title=="Song 1" && $0.artist=="Ann, Bob" && $0.album=="Album" && $0.seconds==201 && $0.cover=="https://i.scdn.co/64"} ?? false,"a song has all its parts",s)
    check(q(log()[0])["q"]=="c++ & \"q\"" && q(log()[0])["limit"]=="10","search text arrives as typed",log()[0])
    check(log().allSatisfy{!($0["raw"] as! String).contains("old") && $0["auth"] as! String=="Bearer old"},"the token is only in the header")
    check(rows(ask(w,"recent","0")).map{$0.key}==["t1","t2"],"recent drops repeats")
    r=ask(w,"liked","0");check(rows(r).count==2 && (r["data"] as? Object)?["more"] as? Bool==true,"liked says there is more")
    r=ask(w,"liked","50");check(rows(r).first?.key=="t50" && (r["data"] as? Object)?["more"] as? Bool==false,"liked, second page")
    check(rows(ask(w,"playlist","abc123:50")).map{$0.key}==["t1","t2"] && q(log("GET /v1/playlists/abc123/items")[0])["offset"]=="50","playlist songs, without podcasts and gaps")
    check(error(ask(w,"playlist","../me:0"))==Web.failed,"a strange playlist ID is not sent")
    s=rows(ask(w,"lists"));check(s.count==120 && s.map{$0.key}==(0..<120).map{"p\($0)"} && s[0].artist=="Ben" && s[0].cover=="https://i.scdn.co/pl","all playlists, in order",s.count)
    s=rows(ask(w,"queue"));check(s.map{$0.title}==["Song 5","Talk"] && s.last?.album=="Show","the queue, podcasts too",s)

    // Other devices
    w=client();check(error(ask(w,"next"))==Web.noDevice && log("POST").isEmpty,"no device, no command")
    r=ask(w,"devices");let d=(r["data"] as! Object)["devices"] as! [Object]
    check(d.map{$0["id"] as! String}==["d1","d2"] && (r["data"] as! Object)["selected"] as? String=="d2","devices, web player chosen",r)
    var states=[Object]();w.changed={states.append($0)}
    _=ask(w,"track","a,b");let sent=log("PUT /v1/me/player/play")
    check(sent.count==1 && (sent[0]["body"] as! String).contains("spotify:track:b") && q(sent[0])["device_id"]=="d2","plays several songs",sent)
    wait{states.count==2};check(states.count==2 && Song(states[0]["item"] as! Object)?.key=="t7","looks twice at what plays",states.count)
    states=[];w.watching={false};_=ask(w,"pause");settle(0.6);check(states.isEmpty && log("GET /v1/me/player").filter{$0["path"] as! String=="/v1/me/player"}.count==2,"does not look when nobody needs it")
    _=ask(w,"output","d1");check(w.target=="d1" && log("PUT /v1/me/player")[2]["body"] as! String != "","moves to another device")
    check(ask(w,"refresh")["data"] is NSNull,"a different device's state is not ours")
    for (op,v,p,k,x) in [("seek","5","seek","position_ms","5"),("volume","30","volume","volume_percent","30"),("shuffle","true","shuffle","state","true"),("repeat","context","repeat","state","context")] {
        _=ask(w,op,v);let l=log("PUT /v1/me/player/"+p);check(l.count==1 && q(l[0])[k]==x && q(l[0])["device_id"]=="d1",op,l)
    }
    _=ask(w,"add","zz");check(q(log("POST /v1/me/player/queue").first ?? ["q":[String:String]()])["uri"]=="spotify:track:zz","adds to the queue")
    _=ask(w,"list","pp");check((log("PUT /v1/me/player/play").last?["body"] as? String ?? "").contains("spotify:playlist:pp"),"plays a playlist")
    _=ask(w,"list","album:al");check((log("PUT /v1/me/player/play").last?["body"] as? String ?? "").contains("spotify:album:al"),"plays an album")
    _=http("/_rules",["rules":[["match":"POST /v1/me/player/next","status":404]]]);check(error(ask(w,"next"))==Web.noDevice && w.target==nil,"a device that is gone is forgotten")

    // Order: commands one after another, reads never behind them
    w=client(rules:[["match":"PUT /v1/me/player/play","delay":0.5]]);_=ask(w,"devices");var order=[String]()
    for (op,v) in [("track","a"),("pause",""),("search","x")] {w.ask(op,v){_ in order.append(op)}}
    wait{order.count==3};check(order==["search","track","pause"],"order of replies",order)

    // Tokens
    w=client(expired:true);var n=0;for i in 0..<5 {w.ask("search","s\(i)"){if $0["error"]==nil {n+=1}}}
    wait{n==5};check(n==5 && log("POST /api/token").count==1,"five requests, one refresh",log("POST /api/token").count)
    let f=form(log("POST /api/token")[0]);check(f["refresh_token"]=="keep" && f["client_id"]==earlier && f["grant_type"]=="refresh_token","the refresh is well formed")
    check((saved()["access_token"] as? String ?? "").hasPrefix("access") && (saved()["refresh_token"] as? String ?? "").hasPrefix("refresh") && saved()["expires_in"] is Int && saved()["scope"] as? String=="a b","saves both new tokens, as the old helper did",saved().keys)
    check((try? FileManager.default.attributesOfItem(atPath:shared.path)[.posixPermissions]) as? Int==0o600,"only you can read the file")
    check(try! FileManager.default.contentsOfDirectory(atPath:temp.path).count==1,"no scraps left behind")
    w=client(expired:true,rules:[["match":"POST /api/token","status":200,"body":["access_token":"n","expires_in":3600]]]);_=ask(w,"search","a");check(saved()["refresh_token"] as? String=="keep","keeps the refresh token when Spotify sends none")
    w=client(rules:[["match":"GET /v1/search","status":401]]);check(rows(ask(w,"search","a")).count==2 && log("POST /api/token").count==1,"a refused token is renewed once")
    w=client(rules:[["match":"GET /v1/search","status":401,"times":9]]);check(error(ask(w,"search","a")).hasPrefix("Sign in again") && log("GET /v1/search").count==2,"a second refusal is an error")
    w=client(expired:true,rules:[["match":"POST /api/token","status":400,"body":["error":"invalid_grant"]]]);var over=0;w.expired={over+=1}
    check(error(ask(w,"search","a")).contains("expired") && over==1 && !w.signedIn && saved().isEmpty,"an ended sign-in is removed")
    w=client(expired:true,rules:[["match":"POST /api/token","status":503]]);over=0;w.expired={over+=1};check(error(ask(w,"search","a"))==Web.failed && over==0 && w.signedIn,"a failing server does not sign you out")
    w=client(expired:true,rules:[["match":"POST /api/token","delay":0.5]]);var late=false;w.ask("search","a"){_ in late=true};settle(0.2);try! w.signOut();settle(0.8)
    check(!late && saved().isEmpty && !w.signedIn,"signing out during a refresh stays signed out")

    // From the review
    w=client();for i in 0..<150 {w.ask("search","z\(i)"){_ in};if i%3==0 {settle(Double(i%4)*0.0005)};w.stop()}
    check(rows(ask(w,"search","a")).count==2,"stopping just as a request starts is harmless")
    w=client(expired:true,rules:[["match":"POST /api/token","status":400,"body":["error":"invalid_request"]]]);over=0;w.expired={over+=1}
    check(error(ask(w,"search","a"))==Web.failed && over==0 && w.signedIn,"an odd refusal does not sign you out")
    w=client(expired:true,rules:[["match":"POST /api/token","delay":0.4]]);w.ask("search","a"){_ in};settle(0.2);w.stop();settle(0.6)
    check(saved()["refresh_token"] as? String != "keep" && rows(ask(w,"search","b")).count==2,"stopping during a refresh keeps the new token",saved().keys)
    w=client(expired:true);var told="";w.warn={told=$0};try! FileManager.default.setAttributes([.posixPermissions:0o500],ofItemAtPath:temp.path)
    check(rows(ask(w,"search","a")).count==2 && saved()["refresh_token"] as? String=="keep" && !told.isEmpty,"says when the sign-in cannot be saved",told)
    try! FileManager.default.setAttributes([.posixPermissions:0o700],ofItemAtPath:temp.path);_=ask(w,"search","b");check(saved()["refresh_token"] as? String != "keep","and saves it when it can")
    w=client();_=ask(w,"devices");_=http("/_rules",["rules":[["match":"GET /v1/me/player/queue","delay":0.4]]]);n=0
    w.ask("queue",""){_ in n+=1};settle(0.1);_=ask(w,"add","b");w.ask("queue",""){_ in n+=1};wait{n==2};check(log("GET /v1/me/player/queue").count==2,"the queue is read again after adding")
    w=client();_=ask(w,"devices");_=ask(w,"output","d1");states=[];w.changed={states.append($0)};_=ask(w,"pause");wait{states.count==2};check(states.count==2 && states[0]["item"]==nil,"says when nothing plays any more",states.count)
    w=client(rules:[["match":"GET /v1/me/playlists","status":200,"body":["total":2,"items":[NSNull(),["id":"p","name":"One"]]]]]);check(rows(ask(w,"lists")).map{$0.key}==["p"],"one empty entry does not hide the others")
    w=client(rules:[["match":"PUT /v1/me/player","status":404]]);_=ask(w,"devices");check(error(ask(w,"output","d1"))==Web.noDevice && w.target==nil,"a chosen device that is gone")

    // Limits
    w=client(rules:[limit(1)]);var t=Date();r=ask(w,"search","a");let took=Date().timeIntervalSince(t);check(rows(r).count==2 && took>=1 && log("GET /v1/search").count==2,"waits as told, then tries once more","\(took) \(log().map{"\($0["raw"]!) \($0["at"]!)"})")
    w=client(rules:[limit(60)]);check(error(ask(w,"search","a")).contains("rate limit"),"a long wait is an error at once");_=ask(w,"search","b");_=ask(w,"devices");check(log("GET").count==1,"and nothing is sent until it is over",log("GET").count)
    w=client();_=ask(w,"devices");_=http("/_rules",["rules":[limit(1,1,"GET /v1/me/player")]]);t=Date();check(ask(w,"refresh")["error"] != nil && Date().timeIntervalSince(t)<0.8,"background checks do not wait");check(ask(w,"pause")["error"]==nil,"a command after a short limit still works")
    w=client(rules:[["match":"GET /v1/search","status":429,"body":["error":["status":429,"reason":"QUOTA_EXCEEDED"]]]]);check(error(ask(w,"search","a")).contains("used up"),"a used-up quota says so");_=ask(w,"search","b");check(log("GET").count==1,"and stops asking")
    w=client(rules:[["match":"GET /v1/search","status":502]]);check(rows(ask(w,"search","a")).count==2,"a failed read is tried again")
    w=client();_=ask(w,"devices");_=http("/_rules",["rules":[["match":"POST /v1/me/player/next","status":502]]]);check(ask(w,"next")["error"] != nil && log("POST").count==1,"a failed command is not repeated")
    w=client(rules:[["match":"GET /v1/search","delay":0.2]]);n=0;for _ in 0..<3 {w.ask("search","same"){_ in n+=1}};wait{n==3};check(n==3 && log("GET").count==1,"the same question is asked once")
    _=ask(w,"search","same");check(log("GET").count==2,"but nothing old is kept")

    // Signing in, with a browser that opens spare connections
    w=client();try! w.signOut();var said:[String?]=[],page:URL?;w.openPage={page=$0}
    w.signIn{said.append($0)};check(said.count==1 && page==nil,"needs a client ID first");said=[]
    check(!w.useClientID("nope") && !w.useClientID(String(repeating:"g",count:32)) && w.useClientID(" 0123456789ABCDEF0123456789abcdef\n"),"checks the client ID")
    func visit(_ path:String)->Int {
        var code:Int?;let c=URLSessionConfiguration.ephemeral;c.timeoutIntervalForRequest=3
        URLSession(configuration:c).dataTask(with:URL(string:"http://127.0.0.1:\(door)"+path)!){_,h,_ in DispatchQueue.main.async{code=(h as? HTTPURLResponse)?.statusCode ?? -1}}.resume()
        wait{code != nil};return code ?? -2
    }
    w.signIn{said.append($0)};wait{page != nil}
    let p=Dictionary(uniqueKeysWithValues:(URLComponents(url:page ?? URL(string:"x:")!,resolvingAgainstBaseURL:false)?.queryItems ?? []).map{($0.name,$0.value ?? "")})
    check(page?.path=="/authorize" && p["code_challenge_method"]=="S256" && p["response_type"]=="code" && p["redirect_uri"]=="http://127.0.0.1:\(door)/login" && p["client_id"]=="0123456789abcdef0123456789abcdef","opens Spotify's page",page ?? "nothing")
    check(p["scope"]?.split(separator:" ").count==7 && !(p["scope"] ?? "").contains("playlist-modify") && !(p["scope"] ?? "").contains("library-modify"),"asks for seven permissions, none new")
    let idle=NWConnection(host:"127.0.0.1",port:NWEndpoint.Port(rawValue:door)!,using:.tcp);idle.start(queue:.main);settle(0.1)   // connects and says nothing
    check(visit("/favicon.ico")==404 && visit("/login?code=x&state=wrong")==404 && said.isEmpty,"ignores strangers")
    check(visit("/login?code=abc&state="+(p["state"] ?? ""))==200,"an idle connection is not in the way");wait{!said.isEmpty}
    let g=form(log("POST /api/token").last ?? ["body":""]);var hash=Data(SHA256.hash(data:Data((g["code_verifier"] ?? "").utf8))).base64EncodedString();hash=hash.replacingOccurrences(of:"+",with:"-").replacingOccurrences(of:"/",with:"_").replacingOccurrences(of:"=",with:"")
    check(said.count==1 && said[0]==nil && w.signedIn && g["code"]=="abc" && hash==p["code_challenge"],"signs in",said)
    check(FileManager.default.fileExists(atPath:temp.appendingPathComponent("0123456789abcdef0123456789abcdef_token.json").path) && rows(ask(w,"search","a")).count==2,"and works")
    idle.cancel();_=http("/_rules",["rules":[["match":"GET /v1/playlists","status":403]]]);check(error(ask(w,"playlist","abc:0")).contains("still play it"),"explains playlists it may not open")
    try! w.signOut();said=[];page=nil;w.signIn{said.append($0)};wait{page != nil};w.stop();settle(0.2);check(said.isEmpty && visit("/login")<0,"cancelling closes the door")
    page=nil;w.signIn{said.append($0)};wait{page != nil};let st=URLComponents(url:page!,resolvingAgainstBaseURL:false)!.queryItems!.first{$0.name=="state"}!.value!
    check(visit("/login?error=access_denied&state="+st)==200 && said==["Sign-in was cancelled."] && !w.signedIn,"saying no on Spotify's page",said)

    // A private copy with a client ID built in: plain Connect.
    w=client();try! w.signOut();w.builtIn=(earlier,"/given");said=[];page=nil;w.openPage={page=$0};w.signIn{said.append($0)};wait{page != nil}
    let own=URLComponents(url:page!,resolvingAgainstBaseURL:false)!.queryItems!;func item(_ n:String)->String {own.first{$0.name==n}?.value ?? ""}
    check(item("client_id")==earlier && item("redirect_uri")=="http://127.0.0.1:\(door)/given" && visit("/given?code=c&state="+item("state"))==200,"a private copy needs no client ID");wait{!said.isEmpty}
    check(said.count==1 && said[0]==nil && saved()["access_token"] is String,"and signs in",said);w.stop()

    // The whole app on top of it. Its player is a missing program in the same folder, so nothing plays.
    w=client(expired:true);let app=Player(),e=Engine(folder:temp,defaults:defaults);e.binary=temp.appendingPathComponent("none");app.attach(e);app.soloist=e;app.web=w
    app.start();check(app.connecting && !app.ready,"the app starts");wait{app.rows.count==2}
    check(app.ready && app.rows.count==2 && defaults.bool(forKey:"connected") && app.now==nil,"goes straight to the songs",app.message)
    app.query="x";app.load();wait{app.rows.last?.key=="orig"};check(app.rows.last?.key=="orig","searches")
    app.thisMac=false;app.listDevices();wait{app.now?.key=="t7"};check(app.outputName=="Web Player (Firefox)" && app.playing && app.elapsed==5,"follows another device")
    app.signOut();check(!app.ready && !w.signedIn && !defaults.bool(forKey:"connected"),"signs out")
    app.start();check(app.askID && !app.connecting,"asks for a client ID first")
    page=nil;w.openPage={page=$0};_=w.useClientID(String(repeating:"a",count:32));app.start();wait{page != nil};check(app.connecting && app.status.contains("browser"),"then waits for the browser")
    app.stop();check(!app.connecting && app.status=="Sign in to Spotify","cancel")
    w=client(expired:true,rules:[["match":"POST /api/token","status":400,"body":["error":"invalid_grant"]]]);app.web=w;app.start();wait{app.status.contains("expired")};check(!app.ready && !defaults.bool(forKey:"connected") && app.status.contains("expired"),"an ended sign-in returns to the first screen",app.status);app.stop()

    w.stop();server.terminate();try? FileManager.default.removeItem(at:temp);UserDefaults().removePersistentDomain(forName:suite)
    print(bad==0 ? "PASS":"FAIL \(bad)");exit(bad==0 ? 0:1)
}
