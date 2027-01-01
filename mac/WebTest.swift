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
    func client(expired:Bool=false,rules:[Object]=[],scope:String="a b")->Web {
        for f in (try? FileManager.default.contentsOfDirectory(at:temp,includingPropertiesForKeys:nil)) ?? [] {try? FileManager.default.removeItem(at:f)}
        defaults.removeObject(forKey:"clientID")
        let at=ISO8601DateFormatter().string(from:Date()+(expired ? -60:3600)).replacingOccurrences(of:"Z",with:".123456789Z")
        try! JSONSerialization.data(withJSONObject:["access_token":"old","expires_in":3600,"expires_at":at,"refresh_token":"keep","scope":scope]).write(to:shared)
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
    check(rows(ask(w,"playlist","abc123:50")).map{$0.place}==[50,54],"but with their real places")
    check(error(ask(w,"playlist","../me:0"))==Web.failed,"a strange playlist ID is not sent")
    s=rows(ask(w,"lists"));check(s.count==120 && s.map{$0.key}==(0..<120).map{"p\($0)"} && s[0].artist=="Ben" && s[0].cover=="https://i.scdn.co/pl","all playlists, in order",s.count)
    s=rows(ask(w,"queue"));check(s.map{$0.title}==["Song 5","Talk"] && s.last?.album=="Show","the queue, podcasts too",s)

    // Albums and artists
    func part(_ r:Object,_ k:String)->[Song] {((r["data"] as? Object)?[k] as? [Object] ?? []).compactMap(Song.init)}
    func about(_ r:Object,_ k:String)->Song? {((r["data"] as? Object)?[k] as? Object).flatMap(Song.init)}
    func more(_ r:Object)->Bool? {(r["data"] as? Object)?["more"] as? Bool}
    w=client();r=ask(w,"albums","0");s=rows(r)
    check(s.map{$0.key}==["al0","al1"] && more(r)==true && s[0].kind=="album" && s[0].title=="Album 0" && s[0].artist=="Ann, Bob" && s[0].artistID=="ann" && s[0].cover=="https://i.scdn.co/64","saved albums, without gaps",r)
    r=ask(w,"albums","50");check(rows(r).first?.key=="al50" && more(r)==false && q(log("GET /v1/me/albums").last ?? ["q":[String:String]()])["limit"]=="50","saved albums, second page",r)
    r=ask(w,"album","al1:0");s=rows(r)
    check(s.map{$0.key}==["t1","t3"] && s.allSatisfy{$0.album=="Album 1" && $0.albumID=="al1" && $0.cover=="https://i.scdn.co/64" && $0.kind=="track"} && more(r)==false,"an album's songs know their album",r)
    check(about(r,"album")?.kind=="album" && about(r,"album")?.key=="al1" && log("GET /v1/albums").count==1,"and a short album takes one request",log("GET /v1/albums").count)
    r=ask(w,"album","big:0");check(rows(r).count==50 && more(r)==true,"a long album comes 50 at a time",rows(r).count)
    r=ask(w,"album","big:50");check(rows(r).map{$0.key}==(50..<70).map{"t\($0)"} && more(r)==false && about(r,"album")?.key=="big" && rows(r).first?.album=="Album 1","a long album, second page",rows(r).count)
    // Podcasts: empty entries and episodes that can't be played are left out, and the newest comes first
    r=ask(w,"shows","0");s=rows(r);check(s.map{$0.key}==["sh0"] && s[0].kind=="show" && s[0].artist=="60 episodes" && s[0].detail=="About  it" && more(r)==true,"saved podcasts",r)
    r=ask(w,"show","sh1:50");s=rows(r);check(s.map{$0.key}==["ep53","ep51"] && s.allSatisfy{$0.kind=="episode" && $0.album=="Show 1" && $0.albumID=="sh1" && $0.detail=="Line two" && $0.seconds==60} && s[0].date=="2026-01-26" && more(r)==false && about(r,"show")?.key=="sh1","a podcast's episodes",r)
    r=ask(w,"search","talk");check(part(r,"songs").map{$0.key}==["t1"] && part(r,"shows").map{$0.key}==["sh1"] && part(r,"episodes").map{$0.kind}==["episode"] && log("GET /v1/search").count==1,"search finds podcasts in the same request",r)
    for (v,want) in [("track:c++ x","t1"),("album:big: one","al6"),("playlist:x","pl6")] {let f=rows(ask(w,"find",v));check(f.map{$0.key}==[want] && q(log("GET /v1/search").last!)["q"]==String(v[v.index(after:v.firstIndex(of:":")!)...]),"the best match for "+v,f)}
    check(error(ask(w,"find","user:x"))==Web.failed,"and no other kind")
    w=client();r=ask(w,"artist","ann");s=part(r,"albums")
    check(about(r,"artist").map{$0.kind=="artist" && $0.key=="ann" && $0.title=="Ann \"A\" & Co" && $0.cover=="https://i.scdn.co/160"} ?? false,"an artist",r)
    check(part(r,"songs").map{$0.key}==["t1"],"only songs by this artist, not by a namesake",part(r,"songs"))
    check(q(log("GET /v1/search").first ?? ["q":[String:String]()])["q"]=="artist:\"Ann A & Co\"","the artist's name is quoted safely",log("GET /v1/search"))
    check(s.count==29 && Set(s.map{$0.title}).count==29 && s.first?.key=="al0" && s.last?.key=="al29" && s[0].kind=="album","30 albums in order, repeats dropped",s.map{$0.key})
    check(log("GET /v1/artists/ann/albums").count==3 && log("GET /v1/artists/ann/albums").allSatisfy{q($0)["limit"]=="10"},"albums, 10 a request")
    r=ask(w,"artist","few");check(part(r,"albums").count==2 && log("GET /v1/artists/few/albums").count==1,"few albums, one request")
    for (op,v) in [("album","../me:0"),("artist","../me"),("artist",""),("saved","a,b/c")] {check(error(ask(w,op,v))==Web.failed,"\(op) refuses a strange ID")}
    r=ask(w,"saved",(1...45).map{"t\($0)"}.joined(separator:","));let kept=(r["data"] as? Object)?["saved"] as? [Bool] ?? [],asked=log("GET /v1/me/library/contains").map{q($0)["uris"]!.split(separator:",").count}
    check(kept==(1...45).map{$0%10==1} && asked.sorted()==[5,40],"which songs are liked, 40 a request",r)
    check(q(log("GET /v1/me/library/contains").first ?? ["q":["uris":""]])["uris"]!.hasPrefix("spotify:track:t"),"liked songs are asked for by address")
    check(((ask(w,"saved","")["data"] as? Object)?["saved"] as? [Bool])==[] && log("GET /v1/me/library/contains").count==2,"no songs, no request")
    _=http("/_rules",["rules":[["match":"GET /v1/me/library","status":200,"body":[true]]]]);check(error(ask(w,"saved","a,b"))==Web.failed,"an answer of the wrong length is not trusted")

    // Changing the library and playlists
    let full=(Web.scopes+Web.editScopes).joined(separator:" ")
    func body(_ o:Object?)->Object {(try? JSONSerialization.jsonObject(with:Data((o?["body"] as? String ?? "").utf8))) as? Object ?? [:]}
    w=client();check(!w.canEdit && w.editing && ask(w,"like","t1")["error"] != nil && log().isEmpty,"no permission, nothing sent")
    s=rows(ask(w,"lists"));check(s.count==120 && !s.contains{$0.own} && log("GET /v1/me").allSatisfy{$0["path"] as! String != "/v1/me"},"and nobody asks who you are")
    w=client(scope:Web.scopes.joined(separator:" ")+" user-library-modify playlist-modify-public");check(!w.canEdit,"two of the three permissions are not enough")
    w=client(scope:full);check(w.canEdit,"all three are")
    s=rows(ask(w,"lists"));_=ask(w,"lists");check(s.count==120 && s.filter{$0.own}.map{$0.key}==["p1","p2"] && s.filter{$0.mine}.map{$0.key}==["p1"] && log("GET /v1/me").filter{$0["path"] as! String=="/v1/me"}.count==1,"knows your own and shared playlists, and asks who you are once",s.filter{$0.own})
    w.stop();_=ask(w,"lists");check(log("GET /v1/me").filter{$0["path"] as! String=="/v1/me"}.count==2,"and again after a new start")
    for (op,m) in [("like","PUT"),("unlike","DELETE")] {
        r=ask(w,op,"t9");let l=log(m+" /v1/me/library");check(r["data"] is NSNull && l.count==1 && q(l[0])["uris"]=="spotify:track:t9",op,r)
    }
    func songs()->[String] {rows(ask(w,"playlist","mine:0")).map{$0.key}}
    s=rows(ask(w,"playlist","abc:0"));check(s.map{$0.by}==["Ben","zed"] && s.map{$0.added}==[1793008800,0],"who added a song, by name when known, and when",s.map{($0.by,$0.added)})
    r=ask(w,"playlist","abc:0");check((r["data"] as? Object)?["total"] as? Int==55,"how many songs a playlist has")
    r=ask(w,"liked","0");check(rows(r).first?.added==1793008800 && (r["data"] as? Object)?["total"] as? Int==52,"when a song was liked, and how many there are",rows(r).first?.added ?? 0)
    let linked=(ask(w,"about","4uLU6hMCjMI75M1A2tKUQC")["data"] as? Object).flatMap(Song.init);check(linked?.title=="Linked" && linked?.own==true && linked?.mine==true && linked?.artist=="Ben","the playlist of a link",linked as Any)
    let count0=log("GET /v1/search").count;s=rows(ask(w,"search","https://open.spotify.com/intl-de/track/4uLU6hMCjMI75M1A2tKUQC?si=x"));check(s.map{$0.key}==["t7"] && log("GET /v1/search").count==count0,"a song's link finds that song without a search",s.map{$0.key})
    check(error(ask(w,"about","../me"))==Web.failed,"a strange ID is not sent")
    r=ask(w,"plAdd","mine:t7");check(r["data"] is NSNull && body(log("POST /v1/playlists/mine/items").last)["uris"] as? [String]==["spotify:track:t7"] && songs()==["t1","t2","t3","t7"],"adds to a playlist",r)
    r=ask(w,"plRemove","mine:t2");check(r["data"] is NSNull && songs()==["t1","t3","t7"],"removes from a playlist",r)
    r=ask(w,"plMove","mine:0:3");check(r["data"] is NSNull && songs()==["t3","t7","t1"] && body(log("PUT /v1/playlists/mine/items").last)["range_length"] as? Int==1,"moves a song down",r)
    _=ask(w,"plMove","mine:2:0");check(songs()==["t1","t3","t7"],"moves a song up")
    let puts=log("PUT /v1/playlists/mine/items").count;r=ask(w,"plMove","mine:0:3:t3");check(error(r).contains("changed somewhere else") && songs()==["t1","t3","t7"] && log("PUT /v1/playlists/mine/items").count==puts,"does not move another song when the playlist changed elsewhere",r)
    _=ask(w,"plMove","mine:0:3:t1");check(songs()==["t3","t7","t1"],"moves the song it expects",songs());_=ask(w,"plMove","mine:2:0:t1")
    _=ask(w,"plAdd","mine:t2:1");check(songs()==["t1","t2","t3","t7"],"puts a song back where it was",songs());_=ask(w,"plRemove","mine:t2")
    r=ask(w,"plCreate"," Road: trip ");let made=(r["data"] as? Object).flatMap(Song.init)
    check(made.map{$0.key=="new" && $0.title=="Road: trip" && $0.kind=="playlist" && $0.own && $0.mine && $0.artist=="Ben"} ?? false && body(log("POST /v1/me/playlists").last)["public"] as? Bool==false,"makes a private playlist",r)
    r=ask(w,"plRename","mine:A: b");check(r["data"] is NSNull && body(log("PUT /v1/playlists/mine").last)["name"] as? String=="A: b" && log("PUT /v1/playlists/mine").last?["path"] as? String=="/v1/playlists/mine","renames, colons and all",r)
    // Several songs in one request
    _=ask(w,"plAdd","mine:t8,t9,t10:1");check(songs()==["t1","t8","t9","t10","t3","t7"] && body(log("POST /v1/playlists/mine/items").last)["position"] as? Int==1,"adds several songs at a place",songs())
    _=ask(w,"plMove","mine:1:5:t8,t9");check(songs()==["t1","t10","t3","t8","t9","t7"] && body(log("PUT /v1/playlists/mine/items").last)["range_length"] as? Int==2,"moves songs that stand together",songs())
    let puts2=log("PUT /v1/playlists/mine/items").count;r=ask(w,"plMove","mine:0:5:t1,t2");check(error(r).contains("changed somewhere else") && log("PUT /v1/playlists/mine/items").count==puts2,"looks at every song it is about to move",r)
    let drops=log("DELETE /v1/playlists/mine/items").count;_=ask(w,"plRemove","mine:t8,t9,t10");check(songs()==["t1","t3","t7"] && log("DELETE /v1/playlists/mine/items").count==drops+1,"removes several in one request",songs())
    _=ask(w,"unlike","t1,t2");check(log("DELETE /v1/me/library").last.map(q)?["uris"]=="spotify:track:t1,spotify:track:t2","several likes in one request")
    r=ask(w,"plEdit","mine:{\"description\":\"a: b\",\"public\":false}");let sent0=log("PUT /v1/playlists/mine").last;check(r["data"] is NSNull && sent0?["path"] as? String=="/v1/playlists/mine" && body(sent0)["description"] as? String=="a: b" && body(sent0)["public"] as? Bool==false && body(sent0)["name"]==nil,"changes only the details given",body(sent0))
    for (op,m) in [("follow","PUT"),("unfollow","DELETE")] {r=ask(w,op,"abc");check(r["data"] is NSNull && log(m+" /v1/me/library").last.map(q)?["uris"]=="spotify:playlist:abc",op,r)}
    check(linked?.detail=="A &amp; B" && linked?.visible==true,"what a playlist says about itself, and whether others see it")
    r=ask(w,"contexts");check(r["data"] as? [String:Int]==["playlist:p1":1793008800,"album:al":1793008800],"when lists were last played",r)
    s=rows(ask(w,"news"));check(s.map{$0.key}==["ep80","ep70","ep81","ep71"] && s[0].album=="Show 8","the newest episodes of saved podcasts, without old ones or a podcast that failed",s.map{$0.key})
    s=rows(ask(w,"albums"));check(s.first?.added==1793008800 && s.first?.date=="2026-10-05","when an album was saved and when it came out",s.first as Any)
    let far=(0..<101).map{"t\($0)"}.joined(separator:",")
    var refused=0;for (op,v) in [("plAdd","mine:"+far),("plRemove","mine:"+far),("like",far),("plAdd","mine:t1,,t2"),("plRemove","mine:t1,../x"),("plEdit","mine:{"),("plEdit","mine:{\"name\":\" \"}"),("plMove","mine:0:2:t1,")] {let n=log().count;if ask(w,op,v)["error"] != nil && log().count==n {refused+=1}};check(refused==8,"nor one that is too long or broken",refused)
    refused=0;let before=log().count;for (op,v) in [("like",""),("plAdd","mine"),("plAdd","mine:../x"),("plAdd","mine:t1:x"),("plAdd","mine:t1:-1"),("plRemove",":t1"),("plMove","mine:1"),("plMove","mine:-1:2"),("plMove","mine:a:2"),("plCreate","  "),("plRename","mine: "),("plRename","mine")] where ask(w,op,v)["error"] != nil {refused+=1}
    check(refused==12 && log().count==before,"half a request is never sent",refused)
    w=client(rules:[["match":"PUT /v1/me/library","status":403]],scope:full);check(error(ask(w,"like","a")).contains("denied") && ask(w,"like","b")["error"]==nil,"a refused change does not block the next")
    // A read that began before a change must not answer one that began after it.
    for (op,v,want) in [("plAdd","mine:t7",["t1","t2","t3","t7"]),("plRemove","mine:t1",["t2","t3"]),("plMove","mine:0:2",["t2","t1","t3"])] {
        w=client(rules:[["match":"GET /v1/playlists/mine/items","delay":0.8]],scope:full);var old:Object?;w.ask("playlist","mine:0"){old=$0};wait{log("GET").count==1}
        _=ask(w,op,v);let new=songs();check(new==want && old==nil,"\(op): a new read is really new",new);wait{old != nil};check(old.map(rows)?.map{$0.key}==["t1","t2","t3"],"and the old one still ends")
    }
    w=client(rules:[["match":"PUT /v1/me/library","delay":0.6]],scope:full);_=ask(w,"devices");var turn=[String]()
    for (op,v) in [("like","a"),("unlike","a"),("pause",""),("next","")] {w.ask(op,v){_ in turn.append(op)}}
    wait{turn.count==4};check(turn==["pause","next","like","unlike"],"changes keep their order and never hold up the player",turn);w.stop()   // or its look at the player lands in a later log
    w=client(rules:[["match":"PUT /v1/me/library","delay":0.4]],scope:full);var after=false;w.ask("like","a"){_ in after=true};w.ask("like","b"){_ in after=true};settle(0.1);w.stop();settle(0.6);check(!after && log("PUT").count==1,"stopping drops waiting changes")

    // Other devices
    w=client();check(error(ask(w,"next"))==Web.noDevice && log("POST").isEmpty,"no device, no command")
    r=ask(w,"devices");let d=(r["data"] as! Object)["devices"] as! [Object]
    check(d.compactMap(Output.init).filter{!$0.locked}.map(\.id)==["d1","d2"] && (r["data"] as! Object)["selected"] as? String=="d2","devices, web player chosen",r)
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
    _=ask(w,"add","episode:e1");check(q(log("POST /v1/me/player/queue").last!)["uri"]=="spotify:episode:e1","adds an episode to the queue")
    _=ask(w,"addOn","mac1 episode:e2");let on=q(log("POST /v1/me/player/queue").last!);check(on["uri"]=="spotify:episode:e2" && on["device_id"]=="mac1" && w.target=="d1","adds to a device without moving to it",on)
    _=ask(w,"episode","e1");check((log("PUT /v1/me/player/play").last?["body"] as? String ?? "").contains("spotify:episode:e1"),"plays an episode")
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
    check(p["scope"].map{Set($0.split(separator:" ").map(String.init))}==Set(Web.scopes+["user-library-modify","playlist-modify-public","playlist-modify-private"]),"asks for ten permissions")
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

    page=nil;said=[];w.editing=false;w.signIn{said.append($0)};wait{page != nil};let more3=URLComponents(url:page!,resolvingAgainstBaseURL:false)!.queryItems!
    check(Set(more3.first{$0.name=="scope"}!.value!.split(separator:" ").map(String.init))==Set(Web.scopes) && Web.scopes.count==7,"without editing, seven")
    _=http("/_rules",["rules":[["match":"POST /api/token","status":200,"body":["access_token":"n","refresh_token":"m","expires_in":3600,"scope":full]]]]);_=visit("/login?code=c&state="+more3.first{$0.name=="state"}!.value!);wait{!said.isEmpty}
    check(said.count==1 && said[0]==nil && w.canEdit,"and then may edit",said);try! w.signOut();check(!w.canEdit,"until you sign out")

    // Signing in again from inside the app, for likes and edits. The old sign-in stays until the new one is there.
    func owned(_ scope:String,expired:Bool=false,rules:[Object]=[])->Web {
        let w=client(expired:expired,scope:scope);_=w.useClientID(earlier);_=http("/_rules",["rules":rules]);w.openPage={page=$0};page=nil;return w
    }
    func come(_ answer:String){wait{page != nil};let s=URLComponents(url:page!,resolvingAgainstBaseURL:false)!.queryItems!.first{$0.name=="state"}!.value!;page=nil;_=visit("/login?\(answer)&state="+s)}
    let granted:Object=["match":"POST /api/token","status":200,"body":["access_token":"n","refresh_token":"m","expires_in":3600,"scope":full]]
    w=owned(Web.scopes.joined(separator:" "),rules:[granted]);let p2=Player();p2.web=w;p2.ready=true;p2.checkEdit()
    check(p2.offerEdit && !p2.canEdit && p2.edit==nil,"an older sign-in is offered likes and edits")
    p2.signAgain();come("error=access_denied");check(p2.ready && p2.message=="Sign-in was cancelled." && p2.offerEdit && w.signedIn && ask(w,"recent","0")["error"]==nil,"saying no keeps everything as it was",p2.message)
    p2.signAgain();come("code=c");wait{p2.canEdit};check(p2.canEdit && !p2.offerEdit && p2.ready && p2.message.contains("now like songs"),"saying yes turns them on without signing out",p2.message)
    wait{p2.edit?.lists != nil};check(p2.edit?.lists?.count==2,"and your playlists can be changed");p2.canEdit=false;w.stop()
    w=owned(full);p2.web=w;p2.checkEdit();check(p2.canEdit && !p2.offerEdit,"a new sign-in is not asked again");p2.canEdit=false;p2.ready=false
    w=owned("a b",expired:true,rules:[["match":"POST /api/token","delay":0.6,"status":200,"body":["access_token":"late","refresh_token":"late","expires_in":3600]],granted])
    w.ask("search","a"){_ in};wait{log("POST").count==1};said=[];w.signIn{said.append($0)};come("code=c");wait{!said.isEmpty};settle(0.8)
    check(w.canEdit && saved()["refresh_token"] as? String=="m","a late token of the old sign-in does not replace the new one",saved()["refresh_token"] ?? "-")
    w=client();check(w.needsOwnID,"a sign-in from 0.5 needs your own client ID first")
    // Nothing of the old sign-in may go before Spotify has said yes to the new client ID.
    let newID=String(repeating:"a",count:32),old3=client();w=old3;w.openPage={page=$0};page=nil
    let p3=Player();p3.web=w;p3.ready=true;p3.checkEdit();p3.signAgain();check(p3.askID && p3.ready && w.signedIn,"asking for the client ID stops nothing")
    p3.keepID();check(!p3.askID && p3.ready,"and there is a way back")
    p3.signAgain();p3.useID(newID);check(!p3.askID && p3.ready && w.ownID==nil,"music goes on while the browser is open")
    come("error=access_denied");check(p3.ready && p3.message=="Sign-in was cancelled." && w.ownID==nil && w.signedIn && ask(w,"recent","0")["error"]==nil && Web(folder:temp,defaults:defaults).signedIn,"saying no to a new client ID keeps the old sign-in, also after a restart",p3.message)
    _=http("/_rules",["rules":[["match":"POST /api/token","status":400,"body":["error":"invalid_client"]]]]);p3.message="";p3.signAgain();p3.useID(newID);come("code=c");wait{!p3.message.isEmpty && !p3.message.contains("browser")}
    check(w.ownID==nil && w.signedIn && p3.ready,"nor does a wrong client ID harm it",p3.message)
    p3.library.rows["lists"]=[Song(["id":"p1","name":"List 1","kind":"playlist"])!]
    _=http("/_rules",["rules":[granted]]);p3.signAgain();p3.useID(newID);come("code=c");wait{p3.canEdit};check(w.ownID==newID && w.signedIn && p3.canEdit && p3.ready,"saying yes takes the new one",w.ownID ?? "-")
    wait{p3.library.rows["lists"]!.contains{$0.own}};check(p3.library.rows["lists"]!.contains{$0.own},"and the sidebar knows which playlists are yours")
    p3.canEdit=false;p3.ready=false;w.stop()

    // A private copy with a client ID built in: plain Connect.
    w=client();try! w.signOut();w.builtIn=(earlier,"/given");said=[];page=nil;w.openPage={page=$0};w.signIn{said.append($0)};wait{page != nil}
    let own=URLComponents(url:page!,resolvingAgainstBaseURL:false)!.queryItems!;func item(_ n:String)->String {own.first{$0.name==n}?.value ?? ""}
    check(item("client_id")==earlier && item("redirect_uri")=="http://127.0.0.1:\(door)/given" && visit("/given?code=c&state="+item("state"))==200,"a private copy needs no client ID");wait{!said.isEmpty}
    check(said.count==1 && said[0]==nil && saved()["access_token"] is String,"and signs in",said);w.stop()

    // Speakers that Spotify lets no other app control.
    func devices(_ w:Web)->[Output] {((ask(w,"devices","playing")["data"] as? Object)?["devices"] as? [Object] ?? []).compactMap(Output.init)}
    func names(_ all:[Output],_ locked:Bool)->[String] {all.filter{$0.locked==locked}.map(\.name)}
    let sonos:Object=["id":NSNull(),"name":"Living Room","type":"Speaker","is_restricted":true,"volume_percent":20],alone:Object=["match":"GET /v1/me/player/devices","status":200,"body":["devices":[["id":"d2","name":"Web Player (Firefox)"]]]]
    func plays(_ d:Object)->Object {["match":"GET /v1/me/player","status":200,"times":9,"body":["device":d,"is_playing":true,"item":["id":"t1","type":"track","name":"Theirs"]]]}
    w=client();var all=devices(w)
    check(names(all,false)==["Phone","Web Player (Firefox)"] && names(all,true)==["TV","Kitchen"],"names the devices it cannot control, after the others",all.map(\.name))
    check(log("GET").count==1,"and asks nothing more while one of ours is active",log("GET").count)
    w=client(rules:[alone,plays(sonos)]);all=devices(w)
    check(names(all,true)==["Living Room"] && all.last?.playing==true && w.target=="d2","names a speaker that plays but is not in the list, and never targets it",all)
    w=client(rules:[alone,plays(sonos)]);_=ask(w,"devices");check(log("GET").count==1,"a start does not wait for that")
    w=client(rules:[alone,["match":"GET /v1/me/player","status":500]]);check(names(devices(w),false)==["Web Player (Firefox)"],"the list still comes when that question fails")
    w=client(rules:[alone,plays(["id":NSNull(),"name":"Needle","is_restricted":true])]);check(names(devices(w),true).isEmpty,"the old helper's names stay hidden")
    w=client(rules:[alone,plays(["id":"d2","name":"Web Player (Firefox)","is_restricted":true])]);all=devices(w);check(names(all,true)==["Web Player (Firefox)"] && all.count==1 && w.target==nil,"a device that became restricted is no longer ours",all)
    w=client();_=ask(w,"devices");_=http("/_rules",["rules":[plays(["id":"d2","name":"Web Player (Firefox)","is_restricted":true])]])
    check(ask(w,"refresh")["data"] is NSNull && w.target==nil,"nor is its music");_=ask(w,"pause");check(log("PUT").isEmpty,"and no command goes to it",log("PUT"))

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
