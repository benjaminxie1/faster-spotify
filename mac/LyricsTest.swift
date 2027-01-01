import AppKit
import SwiftUI
// --lyrics-test: the LRC reader, the timing with a clock moved by hand, requests against fake-lrclib.py, then the real panel, hidden.
// Run it from mac/. Pictures land in the folder named by LYRICS_PICTURES. All words are made up.
func testLyrics(_ view:NSView){RunLoop.main.perform{runLyricsTest(view)}}   // not on the main queue, so replies can arrive while it waits
private func runLyricsTest(_ view:NSView){
    setbuf(stdout,nil)
    var bad=0
    func check(_ ok:Bool,_ what:String="still right",_ got:@autoclosure ()->Any=""){print(ok ? "ok  ":"FAIL",what,ok ? "":got());if !ok {bad+=1}}
    func settle(_ s:Double=0.03){RunLoop.main.run(until:Date()+s)}
    @discardableResult func wait(_ s:Double=5,_ ok:()->Bool)->Bool {let end=Date()+s;while !ok() && Date()<end {settle(0.01)};return ok()}
    func song(_ title:String,_ secs:Int=100,artist:String="Ann, the Fox",id:String?=nil,album:String="Kites & Co + 1")->Object {
        ["id":id ?? "spotify:track:"+title,"name":title,"artists":[["name":artist],["name":"Bob"]],"album":["name":album],"duration_ms":secs*1000+400]
    }
    func state(_ p:Player,_ s:Object?,_ at:Double=0,_ playing:Bool=true){p.receive(["event":"state","data":["item":s ?? [:],"is_playing":playing,"progress_ms":Int(at*1000)] as Object]);settle()}

    // Reading LRC
    func lrc(_ s:String)->[String] {LRC.parse(s).map{"\(Int(($0.at*1000).rounded())) \($0.text)"}}
    check(lrc("[00:01.50]one\n[00:02]two\r\n[1:03.250] three ")==["1500 one","2000 two","63250 three"],"reads stamps",lrc("[00:01.50]one\n[00:02]two\r\n[1:03.250] three "))
    check(lrc("[00:01.5]a\n[00:02.05]b\n[00:03:07]c")==["1500 a","2050 b","3070 c"],"fractions of one, two and three digits")
    check(lrc("[00:09.00][00:01.00]again\n[00:05.00]mid")==["1000 again","5000 mid","9000 again"],"several stamps on one line, sorted")
    check(lrc("[offset:+500]\n[00:02.00]a\n[00:00.20]b")==["0 b","1500 a"] && lrc("[00:02.00]a\n[offset: -500]")==["2500 a"],"an offset moves every line, wherever it stands")
    check(lrc("[ti:Kite]\n[ar:Ann]\nno stamp\n[00:7x]bad\n[00:61.00]bad\n[:]\n[\n[00:01.00]good\n[offset:x]")==["1000 good"],"skips tags and bad lines",lrc("[ti:Kite]\n[00:61.00]bad\n[00:01.00]good"))
    check(lrc("[00:01.00][softly] hum\n[00:02.00]<00:02.00>two <00:02.50>words")==["1000 [softly] hum","2000 two words"],"keeps words in brackets, drops word stamps")
    check(lrc("[00:01.00]a\n[00:02.00]\n[00:03.00]\n[00:04.00]b\n[00:04.00]b too")==["1000 a","2000 ","4000 b\nb too"],"one break, and a translation with its line")
    check(lrc("").isEmpty && lrc("[00:01.00]\n[00:02.00] ").isEmpty,"nothing to sing is not lyrics")

    // The server
    let server=Process(),out=Pipe(),stay=Pipe()
    server.executableURL=URL(fileURLWithPath:"/usr/bin/env");server.arguments=["python3",FileManager.default.currentDirectoryPath+"/fake-lrclib.py"]
    server.standardOutput=out;server.standardInput=stay;try! server.run()
    let base=URL(string:"http://127.0.0.1:"+String(decoding:out.fileHandleForReading.availableData,as:UTF8.self).trimmingCharacters(in:.whitespacesAndNewlines))!
    func http(_ path:String,_ body:Object?=nil)->Object {
        var r=URLRequest(url:URL(string:path,relativeTo:base)!),got:Object?
        if let body {r.httpMethod="POST";r.httpBody=try! JSONSerialization.data(withJSONObject:body)}
        URLSession.shared.dataTask(with:r){d,_,_ in let o=(try? JSONSerialization.jsonObject(with:d ?? Data())) as? Object ?? [:];DispatchQueue.main.async{got=o}}.resume()
        wait{got != nil};return got ?? [:]
    }
    func rules(_ r:[Object]){_=http("/_rules",["rules":r])}
    func log()->[Object] {http("/_log")["log"] as? [Object] ?? []}
    func paths()->[String] {log().map{($0["path"] as! String)+" "+(($0["q"] as! Object)["track_name"] as? String ?? "")}}
    func hit(_ title:String,_ more:Object=[:],synced:String?="[00:01.00]first paper boat\n[00:03.00]second paper boat\n[00:06.00]third paper boat",plain:String?=nil)->Object {
        ["path":"/api/get","title":title,"body":["trackName":title,"artistName":"Ann, the Fox","duration":100,"instrumental":false,"syncedLyrics":synced as Any? ?? NSNull(),"plainLyrics":plain as Any? ?? NSNull()] as Object].merging(more){$1}
    }
    var sent=[(op:String,value:String)]()
    func made(_ defaults:UserDefaults?=nil,on:Bool=true)->(Player,Lyrics) {
        let p=Player();p.mock=true;p.ready=true;sent=[]
        p.transport={let m=try! JSONSerialization.jsonObject(with:$0) as! Object;sent.append((m["op"] as! String,m["value"] as! String))}
        let l=Lyrics(p,defaults:defaults);l.base=base;l.gap=0.05;if on {l.turn(true)};return (p,l)
    }
    func has(_ l:Lyrics,_ first:String)->Bool {if case .synced(let a)=l.page {return a[0].text==first};return false}

    // Consent
    let suite="local.benjaminx.Needle.lyricstest.\(getpid())",store=UserDefaults(suiteName:suite)!
    check(Lyrics(Player()).base.host()=="127.0.0.1","a test cannot reach the real server")
    rules([hit("A"),hit("B")]);var (p,l)=made(store,on:false)
    state(p,song("A"));p.showLyrics=true;state(p,song("B"));l.retry();settle(0.3)
    check(l.page == .off && log().isEmpty,"nothing is sent before a yes",paths())
    l.turn(true);wait{has(l,"first paper boat")};check(paths()==["/api/get B"],"a yes asks for the playing song only",paths())
    let r:Object=log().first ?? [:],q:[String:String]=r["q"] as? [String:String] ?? [:],head:[String:String]=r["head"] as? [String:String] ?? [:]
    check(q==["track_name":"B","artist_name":"Ann, the Fox","album_name":"Kites & Co + 1","duration":"100"],"sends title, first artist, album and length",r)
    check((head["User-Agent"] ?? "").wholeMatch(of:#/Faster Spotify/[\d.]+/#) != nil && head["Accept-Language"]=="en" && head["Cookie"]==nil,"says the app's name and version, nothing else",head)
    check(made(store,on:false).1.on,"remembers the yes")
    l.turn(false);state(p,song("A"));settle(0.2);check(l.page == .off && log().count==1 && !store.bool(forKey:"lyrics"),"turning it off stops requests",paths())
    rules([hit("A",["delay":0.3])]);l.turn(true);settle(0.1);l.turn(false);settle(0.4);check(l.page == .off,"a reply after turning it off is ignored",l.page)
    UserDefaults().removePersistentDomain(forName:suite)

    // When it asks
    rules([hit("A",["delay":0.3],synced:"[00:01.00]old song"),hit("B")]);(p,l)=made();state(p,song("A"));settle(0.2)
    check(log().isEmpty,"does not ask while the panel is closed");p.showLyrics=true;settle(0.12);state(p,song("B"));var showed=false
    wait{showed=showed || has(l,"old song");return has(l,"first paper boat")};settle(0.4);check(!showed && has(l,"first paper boat"),"a late reply for an old song is ignored",l.page)
    rules((0..<9).map{hit("S\($0)",["delay":0.02])});l.gap=0.3;for i in 0..<9 {state(p,song("S\(i)"))};wait{has(l,"first paper boat")}
    check(paths().last=="/api/get S8" && paths().count<=3 && http("/_log")["most"] as? Int==1,"skipping through songs asks for few, one at a time",paths())
    l.gap=0;rules((0..<22).map{hit("T\($0)")});for i in 0..<22 {state(p,song("T\(i)"));wait{has(l,"first paper boat")}}
    let asked=log().count;state(p,song("T21"));state(p,song("T2"));check(has(l,"first paper boat") && log().count==asked && asked==22,"the last 20 songs are kept",asked)
    state(p,song("T0"));wait{log().count>asked};check(log().count==asked+1,"older ones are not")
    rules([hit("H",["delay":0.2])]);var visible=false;l.seen={visible};state(p,song("H"));settle(0.2);check(log().isEmpty,"does not ask behind other windows")
    visible=true;NotificationCenter.default.post(name:NSWindow.didChangeOcclusionStateNotification,object:nil);check(wait{has(l,"first paper boat")},"and asks once it is seen")
    rules([hit("C",["delay":0.2])]);state(p,song("C"));p.showLyrics=false;settle(0.4);p.showLyrics=true;check(wait{has(l,"first paper boat")},"closing and opening again works")

    // Answers
    func page(_ s:Object,_ r:[Object])->Lyrics.Page {rules(r);(p,l)=made();p.showLyrics=true;state(p,s);wait{l.page != .loading};return l.page}
    check(page(song("I"),[hit("I",["body":["instrumental":true]])]) == .instrumental,"instrumental")
    check(page(song("P"),[hit("P",synced:nil,plain:"red kite\n\nblue kite\n")]) == .plain(["red kite","","blue kite"]),"plain lyrics",l.page)
    check(page(song("P"),[hit("P",synced:"broken",plain:"red kite")]) == .plain(["red kite"]),"broken timing falls back to plain")
    check(page(song("N"),[]) == .missing && paths()==["/api/get N","/api/search N"],"not found, after one search",paths())
    state(p,song("N"),5);settle(0.2);check(log().count==2,"and it does not ask again")
    check(page(song("E",id:"spotify:episode:e"),[]) == .podcast && log().isEmpty,"podcasts are not looked up")
    check(Song(["id":"e","name":"E","kind":"episode"])?.kind=="episode","podcasts from other devices are known too")
    state(p,nil);check(l.page == .idle,"nothing playing",l.page)
    if case .failed=page(song("X"),[hit("X",["status":500,"times":1]),hit("X")]) {check(true,"a server error says so")} else {check(false,"a server error says so",l.page)}
    state(p,song("X"),3);settle(0.2);check(log().count==1,"and waits for the listener");l.retry();check(wait{has(l,"first paper boat")},"trying again works")
    (p,l)=made();l.base=URL(string:"http://127.0.0.1:9")!;p.showLyrics=true;state(p,song("X"));wait{l.page != .loading}
    check(l.page == .failed("Can’t reach lrclib.net. Check your connection."),"offline",l.page)

    // Limits
    rules([hit("R",["status":429,"headers":["Retry-After":1],"times":1]),hit("R"),hit("Q")]);(p,l)=made();p.showLyrics=true;state(p,song("R"));wait{l.page == .wait}
    check(l.page == .wait,"says it waits");p.showLyrics=false;settle(0.1);p.showLyrics=true;state(p,song("Q"));settle(0.2);check(log().count==1 && l.page == .wait,"another song waits too",paths())
    wait{has(l,"first paper boat")};let times=log().map{$0["at"] as! Double};check(times.count==2 && times[1]-times[0]>=1,"for as long as the server asks",times)

    // Search takes only the same song
    func found(_ title:String,_ artist:String,_ secs:Double,_ text:String)->Object {["trackName":title,"artistName":artist,"duration":secs,"syncedLyrics":"[00:01.00]"+text]}
    func search(_ s:Object,_ list:[Object])->Lyrics.Page {page(s,[["path":"/api/search","body":list]])}
    check(search(song("Kite"),[found("Kite","Ann, the Fox",104,"long"),found("Kite","Other",100,"other"),found("Kite (Live)","Ann, the Fox",100,"live"),found("Kites","Ann, the Fox",100,"more")]) == .missing,"refuses other lengths, artists and versions",l.page)
    _=search(song("Kité (feat. Bob) - 2011 Remaster"),[found("Other","Ann, the Fox",100,"no"),found("KITE","ann the fox",102.5,"yes")]);check(has(l,"yes"),"takes the same song in another spelling",l.page)
    check(((log().last?["q"] as? Object)?["track_name"] as? String)=="Kité","and searches for the plain title")
    _=search(song("夜",artist:"花"),[found("昼","花",100,"no"),found("夜","花",100,"yes")]);check(has(l,"yes"),"other scripts",l.page)
    check(search(song("???",artist:"!!!"),[found("!","!!!",100,"no")]) == .missing,"titles without letters are not all the same")

    // Timing, with a clock moved by hand
    rules([hit("A")]);var now=1000.0,due=[(at:Double,id:Int,f:()->Void)](),n=0
    (p,l)=made();l.gap=0;p.clock.time={now};l.later={s,f in n+=1;let id=n;due.append((now+s,id,f));return {due.removeAll{$0.id==id}}}
    func pass(_ s:Double){let end=now+s;while let d=due.filter({$0.at<=end}).min(by:{$0.at<$1.at}) {due.removeAll{$0.id==d.id};now=max(now,d.at);d.f()};now=end}
    p.showLyrics=true;state(p,song("A"),0.4);wait{has(l,"first paper boat")}
    check(l.current==nil && due.count==1,"before the first line",l.current as Any);pass(0.59);check(l.current==nil,"not early");pass(0.02);check(l.current==0,"the first line on time",l.current as Any)
    p.clock.seconds+=1;settle();check(l.current==0 && due.count==1,"the tick changes nothing");pass(2);check(l.current==1 && due.count==1,"the next line, one timer")
    state(p,song("A"),3.2,false);check(due.isEmpty,"no timer while paused");pass(60);check(l.current==1,"a pause holds the line")
    state(p,song("A"),3.2);pass(2.79);check(l.current==1);pass(0.02);check(l.current==2 && due.isEmpty,"resumes on time, and rests after the last line",due.count)
    p.elapsed=1;settle();check(l.current==0 && due.count==1,"follows a seek back",l.current as Any)
    p.thisMac=true;p.engineEvent(["type":"position_sync","position":["position_ms":2900,"speed":1] as Object]);settle();pass(0.09);check(l.current==0);pass(0.02);check(l.current==1,"follows the player's own position, to the millisecond",l.current as Any)
    l.following=false;l.seek(2);check(sent.last.map{$0.op=="seek" && $0.value=="6000"} ?? false && l.current != nil && l.following,"clicking a line seeks",sent);settle();check(l.current==2)
    p.elapsed=0;settle();p.showLyrics=false;check(due.isEmpty,"no timer once closed");p.showLyrics=true;pass(1.1);check(l.current==0,"right again when opened",l.current as Any)
    visible=false;l.seen={visible};l.sync();check(due.isEmpty,"no timer behind other windows");l.seen={true}
    l.following=false;state(p,song("B"),0);check(l.current==nil && l.following,"a new song starts over")
    p.openQueue();check(p.showQueue && !p.showLyrics,"the queue replaces the lyrics");p.showLyrics=true;check(!p.showQueue && p.showLyrics,"and the other way round")

    // The real panel
    let dir=ProcessInfo.processInfo.environment["LYRICS_PICTURES"] ?? NSTemporaryDirectory()
    func capture(_ name:String){
        view.layoutSubtreeIfNeeded();let rep=view.bitmapImageRepForCachingDisplay(in:view.bounds)!;view.cacheDisplay(in:view.bounds,to:rep)
        try! rep.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:dir).appendingPathComponent("lyrics-\(name).png"))
    }
    let words=["Paper boats on a silver stream","Count the lanterns, one by one","Hold the kite until it sings","","Morning folds the map away and nobody minds the longer road"]
    let long=(0..<40).map{(i:Int)->String in let at=i*3+2;return String(format:"[%02d:%02d.00]",at/60,at%60)+words[i%5]}.joined(separator:"\n")
    rules([hit("Lantern Weather",synced:long),hit("Plain Kite",synced:nil,plain:words.joined(separator:"\n")),hit("Hum",["body":["instrumental":true]]),hit("Busy",["status":429,"headers":["Retry-After":60]])])
    let g=player,rows=(0..<8).map{song(["Lantern Weather","Plain Kite","Hum","Busy"][$0%4],180+$0)}
    g.slim=false;g.mini=false;g.thisMac=false
    g.transport={let m=try! JSONSerialization.jsonObject(with:$0) as! Object;sent.append((m["op"] as! String,m["value"] as! String));g.receive(["id":m["id"]!,"data":rows])}
    g.receive(["event":"ready"]);state(g,rows[0],50);settle(0.3)
    func key(_ s:String)->Bool {NSApp.mainMenu!.performKeyEquivalent(with:NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:.command,timestamp:0,windowNumber:delegate.w.windowNumber,context:nil,characters:s,charactersIgnoringModifiers:s,isARepeat:false,keyCode:37)!)}
    check(key("l") && g.showLyrics,"⌘L opens the panel");lyrics.base=base;lyrics.gap=0;settle(0.5);capture("consent");check(lyrics.page == .off && log().isEmpty,"the panel asks first")
    lyrics.turn(true);wait{lyrics.current != nil};settle(0.8);capture("synced")
    func views(_ v:NSView)->[NSView] {[v]+v.subviews.flatMap(views)}
    func scroller()->NSScrollView? {views(view).compactMap{$0 as? NSScrollView}.max{$0.convert($0.bounds,to:nil).minX<$1.convert($1.bounds,to:nil).minX}}
    func y()->CGFloat {scroller()?.contentView.bounds.minY ?? -1}
    let first=y();check(lyrics.current==16 && first>200,"scrolled to the line",(lyrics.current as Any,first))
    state(g,rows[0],80);settle(0.8);let second=y();check(second>first+100 && lyrics.following,"glides on after a seek, still following",(first,second))
    if let s=scroller(),let e=CGEvent(scrollWheelEvent2Source:nil,units:.pixel,wheelCount:1,wheel1:300,wheel2:0,wheel3:0).flatMap(NSEvent.init(cgEvent:)) {s.scrollWheel(with:e)}
    settle(0.4);let away=y();check(!lyrics.following && away<second,"the wheel stops following",(second,away))
    state(g,rows[0],95);settle(0.6);check(abs(y()-away)<2,"and the list stays where it was put",(away,y()));capture("scrolled")

    // As VoiceOver sees it
    func get(_ e:AXUIElement,_ k:String)->AnyObject? {var v:AnyObject?;return AXUIElementCopyAttributeValue(e,k as CFString,&v) == .success ? v:nil}
    func read()->[(el:AXUIElement,name:String,on:Bool)] {
        var all=[(el:AXUIElement,name:String,on:Bool)]()
        func walk(_ e:AXUIElement){
            if get(e,"AXRole") as? String=="AXButton" {all.append((e,[get(e,"AXDescription"),get(e,"AXTitle")].compactMap{$0 as? String}.first{!$0.isEmpty} ?? "",get(e,"AXSelected") as? Bool ?? ((get(e,"AXValue") as? NSNumber)?.boolValue ?? false)))}
            for c in get(e,"AXChildren") as? [AXUIElement] ?? [] {walk(c)}
        }
        let me=AXUIElementCreateApplication(getpid());AXUIElementSetMessagingTimeout(me,3)
        for w in get(me,"AXWindows") as? [AXUIElement] ?? [] where get(w,"AXTitle") as? String=="Faster Spotify" {walk(w)}
        return all
    }
    var ax=read();for _ in 0..<40 where ax.isEmpty {settle(0.2);ax=read()}
    let spoken=ax.filter{$0.name=="Music" || (!$0.name.isEmpty && words.contains($0.name))}
    check(spoken.count==40 && ax.contains{$0.name=="Lyrics"} && ax.contains{$0.name=="Close lyrics"} && ax.contains{$0.name=="Turn off lyrics"},"VoiceOver reads every line and control",(spoken.count,ax.map{$0.name}))
    check(spoken.filter{$0.on}.count==1,"and knows the current one",spoken.filter{$0.on}.count)
    if let b=ax.first(where:{$0.name=="Back to current line"}) {AXUIElementPerformAction(b.el,"AXPress" as CFString)};settle(0.8);check(lyrics.following && y()>second,"one press goes back to the current line",(lyrics.following,y()))
    if let b=spoken.first {AXUIElementPerformAction(b.el,"AXPress" as CFString)};settle(0.8);check(lyrics.current==0 && sent.last?.value=="2000" && y()<20,"pressing a line plays from it",(lyrics.current as Any,sent.last as Any,y()))

    for (i,name) in [(1,"plain"),(2,"instrumental"),(3,"busy")] {state(g,rows[i]);wait{lyrics.page != .loading};settle(0.4);capture(name)}
    lyrics.base=URL(string:"http://127.0.0.1:9")!;lyrics.turn(false);state(g,song("Gone"));let quiet=log().count;settle(0.2);check(lyrics.page == .off && log().count==quiet,"off again")
    g.openQueue();settle(0.5);check(!g.showLyrics && g.showQueue,"the queue takes its place");_=key("l");settle(0.5);check(g.showLyrics && !g.showQueue,"⌘L takes it back");_=key("l");check(!g.showLyrics,"and closes it")
    g.showLyrics=true;g.stop();check(!g.showLyrics,"signing out closes it")
    check(NSApp.windows.allSatisfy{$0.alphaValue==0 || !$0.isVisible} && !NSApp.isActive,"nothing was shown")
    server.terminate();print(bad==0 ? "PASS":"FAIL \(bad)");exit(bad==0 ? 0:1)
}
