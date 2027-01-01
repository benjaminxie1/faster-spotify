import Combine
import Foundation
// --engine-test: drives the real Engine and Player against fake-soloist.py. Touches no real settings and plays nothing.
func runEngineTest()->Never {
    setbuf(stdout,nil)
    let temp=FileManager.default.temporaryDirectory.appendingPathComponent("engine-test-"+UUID().uuidString)
    let suite="local.benjaminx.Needle.test.\(getpid())";UserDefaults().removePersistentDomain(forName:suite)
    let p=Player(),e=Engine(folder:temp,defaults:UserDefaults(suiteName:suite)!)
    e.cache=temp.appendingPathComponent("cache")
    p.attach(e);p.soloist=e
    func wait(_ what:String,_ ok:()->Bool){
        let end=Date()+6
        while !ok() && Date()<end {RunLoop.main.run(until:Date()+0.02)}
        guard ok() else{print("FAIL",what,p.engine,p.message);e.stop();exit(1)}
        print("ok  ",what)
    }
    func log()->String {(try? String(contentsOf:e.data.appendingPathComponent("log"),encoding:.utf8)) ?? ""}
    // --engine-test --real: install the real Soloist into a temp folder and stop at the pairing step (nothing signs in).
    if CommandLine.arguments.contains("--real") {
        p.ready=true;e.binary=temp.appendingPathComponent("bin/soloist")
        var err:String?="pending";e.install{err=$0}
        let end=Date()+60;while err=="pending" && Date()<end {RunLoop.main.run(until:Date()+0.05)}
        print("install",err ?? "ok");p.startEngine()
        wait("real: asks for key"){p.engine == .needsKey}
        p.saveEngineKey("throwaway-test-key"){if let x=$0 {print("key error",x)}}
        let t0=Date();wait("real: starts, control port works, needs pairing"){p.engine == .needsPairing}
        print("ready to pair after",Int(Date().timeIntervalSince(t0)*1000),"ms")
        RunLoop.main.run(until:Date()+3)
        let ps=Process();ps.executableURL=URL(fileURLWithPath:"/bin/sh");ps.arguments=["-c","for x in $(pgrep -f '\(temp.path)'); do footprint $x | grep -m1 Footprint; done; dns-sd -B _spotify-connect._tcp local & sleep 2; kill $!"];try! ps.run();ps.waitUntilExit()
        e.stop();RunLoop.main.run(until:Date()+1.5)
        print("stopped cleanly",!FileManager.default.fileExists(atPath:e.data.appendingPathComponent("ws.port").path))
        try? FileManager.default.removeItem(at:temp);UserDefaults().removePersistentDomain(forName:suite);exit(0)
    }
    var helper=[String]()
    var fail=false,slow=false,silent=false
    let settle:(Double)->Void={RunLoop.main.run(until:Date()+$0)}
    p.transport={bytes in
        let m=try! JSONSerialization.jsonObject(with:bytes) as! Object,op=m["op"] as! String
        helper.append(op+":"+(m["value"] as! String))
        if fail && op=="track" {p.receive(["id":m["id"]!,"error":"nope"]);return}
        let d:Any=op=="devices" ? ["local":"","devices":[["id":"dev1","name":Engine.deviceName,"volume_percent":50]]] as Object : [Object]()
        if silent {return}
        guard slow else{p.receive(["id":m["id"]!,"data":d]);return}
        // Like the real service: replies take a moment, and a list only starts on the player some time after its reply.
        DispatchQueue.main.asyncAfter(deadline:.now()+0.12){p.receive(["id":m["id"]!,"data":d])}
        if op=="track" {
            let first=(m["value"] as! String).split(separator:",")[0]
            DispatchQueue.main.asyncAfter(deadline:.now()+0.45){e.command("play",["uri":"spotify:track:"+first])}
        }
    }
    p.ready=true
    p.startEngine();wait("missing binary asks for setup"){p.engine == .missing && p.needsSetup}
    p.send("resume");wait("play before setup opens setup"){p.showSetup && p.message.contains("Finish")}
    e.binary=URL(fileURLWithPath:FileManager.default.currentDirectoryPath+"/fake-soloist.py")
    e.defaults.set(Date(),forKey:"soloistInstalled")   // never download during tests
    p.startEngine();wait("asks for key"){p.engine == .needsKey}
    p.saveEngineKey("bad key"){_ in};precondition(!e.hasKey)
    p.saveEngineKey("test-key-123"){_ in}
    let unpaired=e.data.appendingPathComponent("unpaired");wait("starts"){p.engine == .starting}
    try! Data().write(to:unpaired);e.pairingGrace=0.6;p.startEngine();wait("needs pairing"){p.engine == .needsPairing}
    try! FileManager.default.removeItem(at:unpaired);e.pairingGrace=4;p.showSetup=false
    var phases=[Engine.Phase]();let watch=p.$engine.dropFirst().sink{phases.append($0)};p.startEngine()
    precondition(log().contains("test-key-123") && !log().split(separator:"\n").contains{$0.contains("args") && $0.contains("test-key")})
    wait("paired"){p.engine == .ready}
    watch.cancel();if p.showSetup || phases.contains(.needsPairing) {print("FAIL a paired player asks to be set up again at every start: \(phases)");e.stop();exit(1)}
    print("ok   a paired player starts without the setup")
    if helper.contains("devices:") {print("FAIL asks Spotify for devices before anyone opens the list");e.stop();exit(1)}
    print("ok   no device lookup at launch")
    p.send("track","abc");wait("plays a song"){p.playing && p.now?.key=="abc" && p.now?.title=="Song" && p.now?.artist=="Artist" && p.now?.seconds==210 && p.now?.cover=="https://i.scdn.co/d"}
    precondition(!helper.contains{$0.hasPrefix("track")})
    p.toggle();wait("pauses"){!p.playing}
    p.toggle();wait("resumes"){p.playing}
    p.send("seek","90000");wait("seeks"){p.elapsed==90 || p.elapsed==91}
    p.changeVolume(33);wait("volume"){p.volume==33 && log().contains("\"volume\": 33")}
    p.send("shuffle","true");wait("shuffle"){p.shuffle}
    p.send("repeat","context");wait("repeat all"){p.mode=="context"}
    p.send("repeat","track");wait("repeat one"){p.mode=="track"}
    p.send("repeat","off");wait("repeat off"){p.mode=="off"}
    p.reloadQueue();wait("queue"){p.queue.first?.title=="Next" && !p.queueLoading}
    p.send("previous");wait("shows player errors"){p.message=="no previous"}
    p.send("list","pl1");wait("plays a playlist"){log().contains("spotify:playlist:pl1")}
    p.send("track","a,b,c");wait("multi-track goes to this Mac via Web API"){helper.suffix(2)==["output:dev1","track:a,b,c"]}
    helper=[];p.send("episode","ep1");wait("an episode plays through Soloist"){p.now?.key=="ep1" && p.now?.kind=="episode"};precondition(helper.isEmpty)
    p.send("add","episode:ep2");wait("an episode is queued through the Web API, on this Mac"){helper==["devices:","addOn:dev1 episode:ep2"]}
    helper=[];p.send("track","d,e");wait("device is remembered"){helper==["track:d,e"]}
    fail=true;p.send("track","f,g");wait("falls back to Soloist"){p.now?.key=="f"};fail=false
    // A music file and the player on this Mac take turns.
    do {
        let song=temp.appendingPathComponent("one.mp3"),out=FakeOut();try! Data("x".utf8).write(to:song)
        let f=Files(p,defaults:nil,store:nil);f.out=out;p.files=f;f.put([FileTrack(path:song.path,size:1,changed:0,title:"My file",artist:"Me",seconds:200,ok:true)])
        p.rows=f.shelf.songs;p.tab="files"
        p.changeVolume(40);settle(0.3);p.send("track","abc");wait("Spotify plays before a file"){p.playing && p.now?.key=="abc"}
        p.play(0);if out.sounding {print("FAIL a file sounds before Spotify is quiet");e.stop();exit(1)}
        wait("a file starts once Spotify has paused"){out.sounding && p.playing && p.now?.title=="My file" && log().split(separator:"\n").last{$0.contains("pause") || $0.contains("\"play\"")}?.contains("pause")==true}
        p.changeVolume(60);wait("one volume for both"){log().contains("\"volume\": 60") && abs(out.level-0.216)<0.001};settle(0.4);precondition(p.volume==60 && p.now?.title=="My file")
        e.command("play",["uri":"spotify:track:phone"]);wait("Spotify started from elsewhere ends the file"){!out.sounding && !p.local && p.playing && p.now?.key=="phone" && p.volume==60}
        p.play(0);wait("a file again"){out.sounding};p.send("track","def");wait("a song ends the file"){!out.sounding && p.now?.key=="def" && p.playing}
        slow=true;p.send("track","n1,n2");settle(0.05);p.play(0);settle(0.2)
        if out.sounding {print("FAIL a file sounds while a list is still starting");e.stop();exit(1)}
        settle(1.8);wait("a file picked while a list starts plays alone"){out.sounding && p.now?.title=="My file" && log().split(separator:"\n").last{$0.contains("pause") || $0.contains("\"play\"")}?.contains("pause")==true};slow=false
        p.files.back();wait("back to Spotify"){!p.local && !p.playing && p.now?.key=="n1"}
        p.rows=[];p.tab="recent"
    }
    // Something pressed while a list is still starting must win over the list, not be undone by it.
    slow=true
    for (name,known,gap) in [("device known",true,0.05),("device unknown",false,0.05),("device known",true,0.3)] {
        if !known {p.helperTarget=""}
        p.send("track","m1,m2,m3");settle(gap);p.send("track","solo");settle(1.6)
        wait("song clicked \(gap) s after a list wins (\(name))"){p.now?.key=="solo" && p.playing}
    }
    for before in [true,false] {
        p.send(before ? "resume":"pause");settle(0.2)
        p.send("track","m4,m5");settle(0.05);p.toggle();settle(1.6)
        wait("pause while a list starts stays paused (\(before ? "was playing":"was paused"))"){p.now?.key=="m4" && !p.playing}
    }
    p.send("track","m6,m7");settle(0.05);p.toggle();settle(0.05);p.toggle();settle(1.6)
    wait("pause then play while a list starts plays"){p.now?.key=="m6" && p.playing}
    p.send("track","m8,m9");settle(0.05);p.send("next");settle(1.6)
    wait("next while a list starts applies to the list"){
        let lines=log().split(separator:"\n");return (lines.lastIndex{$0.contains("skip_next")} ?? 0) > (lines.lastIndex{$0.contains("spotify:track:m8")} ?? .max)}
    p.send("track","m10,m11");settle(0.05);p.send("track","m12,m13");settle(2.2)
    wait("second of two lists wins"){p.now?.key=="m12" && p.playing}
    slow=false;silent=true
    p.send("track","lost1,lost2");settle(0.05);p.send("track","after")
    wait("a list that never answers does not block the next song"){p.now?.key=="after"}
    silent=false
    p.output(Output(["id":"phone","name":"Phone","volume_percent":9])!)
    wait("switches to another device"){!p.thisMac && p.targetID=="phone"}
    helper=[];p.send("pause");precondition(helper==["pause:"])
    p.output(Output(["id":p.localID,"name":Engine.deviceName])!);wait("switches back"){p.thisMac && log().contains("activate")}
    slow=true;p.listDevices();let looking=p.listing;settle(0.4)
    if !looking || p.listing || p.outputs.isEmpty {print("FAIL device list says when it is loading");e.stop();exit(1)}
    print("ok   device list says when it is loading");slow=false
    // A device list asked for before a pick arrives after it: the pick stays.
    do {
        let p2=Player();var late:(()->Void)?
        p2.ready=true;p2.thisMac=false
        p2.transport={bytes in
            let m=try! JSONSerialization.jsonObject(with:bytes) as! Object
            let reply={(d:Any) in p2.receive(["id":m["id"]!,"data":d])}
            if m["op"] as! String=="devices" {late={reply(["local":"","selected":"phone","devices":[["id":"phone","name":"Phone"],["id":"tablet","name":"Tablet"]]] as Object)}} else {reply(NSNull())}
        }
        p2.listDevices();p2.output(Output(["id":"tablet","name":"Tablet"])!);late?()
        if p2.targetID != "tablet" || p2.outputName != "Tablet" || p2.outputs.count != 2 {print("FAIL a late device list undid the pick:",p2.outputName);e.stop();exit(1)}
        print("ok   a late device list does not undo a pick");p2.refresh?.invalidate()
    }
    // Switching devices: the last choice wins, whatever order the replies arrive in.
    func check(_ what:String,_ ok:Bool){
        if ok {print("ok  ",what)} else {print("FAIL",what);if !CommandLine.arguments.contains("--keep-going") {e.stop();exit(1)}}
    }
    let phone=Output(["id":"phone","name":"Phone"])!,here=Output(["id":"dev1","name":Engine.deviceName])!
    func backHere(){p.localID="dev1";p.output(here);settle(0.5)}
    slow=true;p.helperTarget="";helper=[]
    p.send("track","s1,s2");settle(0.02);p.output(phone);settle(1)
    check("picking a device while a list starts sticks",helper.last{$0.hasPrefix("output:")}=="output:phone" && !p.thisMac)
    backHere()
    p.output(phone);settle(0.02);p.output(here);settle(0.6)
    check("switching back before the first switch replies sticks",p.thisMac && p.outputName=="This Mac")
    backHere();p.output(phone);settle(0.4)
    let usual=p.transport
    p.transport={bytes in
        let m=try! JSONSerialization.jsonObject(with:bytes) as! Object
        guard m["op"] as? String=="refresh" else{usual?(bytes);return}
        let old:Object=["device":["id":"phone","name":"Phone"],"item":["id":"spotify:track:stale","name":"Old"],"is_playing":true]
        DispatchQueue.main.asyncAfter(deadline:.now()+0.2){p.receive(["id":m["id"]!,"data":old])}
    }
    p.volume=100;p.syncPlayback();p.output(here)
    check("this Mac does not take over the other device's volume",p.volume==e.defaults.integer(forKey:"volume"));settle(0.6)
    check("a late update from another device is ignored",p.outputName=="This Mac" && p.now?.key != "stale")
    p.receive(["event":"state","data":["device":["id":"phone","name":"Phone"],"item":["id":"spotify:track:pushed","name":"Old"],"is_playing":true] as Object])
    check("a pushed update from another device is ignored",p.outputName=="This Mac" && p.now?.key != "pushed")
    // Never louder than the slider: whatever starts waits until the player itself reports the slider's volume.
    do {
        p.transport=usual;slow=false;backHere();p.changeVolume(70);settle(0.5)
        let song=temp.appendingPathComponent("two.mp3"),out=FakeOut();try! Data("x".utf8).write(to:song)
        let f=Files(p,defaults:e.defaults,store:nil),old=p.files;f.out=out;p.files=f;f.put([FileTrack(path:song.path,size:1,changed:0,title:"My file",artist:"Me",seconds:200,ok:true)])
        func mark(_ s:String,_ on:Bool){let u=e.data.appendingPathComponent(s);if on {try! Data().write(to:u)} else {try? FileManager.default.removeItem(at:u)}}
        func loud(_ from:Int)->[Int] {log().dropFirst(from).split(separator:"\n").compactMap{l in l.hasPrefix("[\"sounds\"") ? Int(l.filter(\.isNumber)):nil}}
        func file(){p.rows=f.shelf.songs;p.tab="files";p.play(0);wait("a file plays"){out.sounding}}
        mark("slowvol",true);p.output(phone);settle(0.3);file();p.changeVolume(20);settle(0.2)
        var n=log().count;mark("carry",true);p.output(here);p.send("track","after");settle(1.2);mark("carry",false)
        check("picking this Mac starts nothing louder than the slider: \(loud(n)), \(p.volume)",loud(n)==[20,20] && p.volume==20 && p.now?.key=="after")
        p.changeVolume(60);settle(0.7);n=log().count;p.changeVolume(15);p.send("next");settle(0.7);check("nor does Next right after the slider: \(loud(n))",loud(n)==[15] && p.volume==15)
        p.send("pause");settle(0.2);p.changeVolume(50);settle(0.7);n=log().count;p.changeVolume(10);p.toggle();p.toggle();settle(0.8);check("Play and Pause while it waits is Pause: \(loud(n))",loud(n).isEmpty && !p.playing)
        p.changeVolume(40);settle(0.7);n=log().count;p.startEngine();file();p.changeVolume(12);wait("ready again"){p.engine == .ready};settle(0.6);p.send("track","later");settle(0.8)
        check("nor a player that started before the slider moved: \(loud(n)), \(p.volume)",loud(n)==[12] && p.volume==12 && !out.sounding)
        p.startEngine();wait("ready once more"){p.engine == .ready};n=log().count;p.send("track","soon");settle(0.6)
        check("a song asked for at once after a start sends no volume: \(loud(n))",loud(n)==[12] && !log().dropFirst(n).contains("set_volume"))
        p.changeVolume(45);settle(0.7);mark("fixedvol",true);n=log().count;p.changeVolume(10);p.send("next");settle(3);check("a player that keeps its volume is shown as loud as it is: \(loud(n)), \(p.volume)",loud(n)==[45] && p.volume==45)
        mark("fixedvol",false);mark("slowvol",false)
        // A phone starts this Mac's player while another device is chosen here and a file plays
        p.output(phone);e.command("pause");settle(0.4);file();e.command("play",["uri":"spotify:track:phone"]);wait("a file ends when a phone starts this Mac's player"){!out.sounding && !p.local}
        // The same with a paused file that goes on, and with a file started then
        func on()->Bool {log().split(separator:"\n").last{$0.contains("\"pause\"") || $0.contains("\"play\"")}?.contains("\"play\"")==true}
        var both=false;out.onPlay={if on() {both=true}}
        e.command("pause");settle(0.3);file();p.send("pause");e.command("play",["uri":"spotify:track:phone"]);settle(0.3);p.send("resume");settle(0.6)
        check("a paused file goes on only when this Mac's player is silent",out.sounding && !on() && !both)
        f.leave();e.command("play",["uri":"spotify:track:phone2"]);settle(0.3);p.rows=f.shelf.songs;p.tab="files";p.play(0);settle(0.6)
        check("and so does a new one",out.sounding && !on() && !both);out.onPlay={};f.leave()
        // The slider stays with the listener while a start waits
        e.command("pause");backHere();p.changeVolume(90);settle(2.5);mark("slowvol",true);p.changeVolume(88);p.send("next");var jumps=[String]()
        for v in stride(from:86,to:6,by:-2) {let was=p.volume;settle(0.06);if p.volume>was {jumps.append("\(was) to \(p.volume)")};p.changeVolume(v)}
        settle(2.5);check("the slider jumps while it is moved: \(jumps), \(p.volume)",jumps.isEmpty && p.volume==8);mark("slowvol",false)
        // Whatever the player leaves out, a start waits no longer than its limit, and happens once
        f.patience=0.6;p.matchLimit=0.5
        for gone in [["novol"],["noanswer"],["novol","noanswer","nostate"]] {
            let name=gone.joined(separator:", ");for g in gone {mark(g,true)}
            p.startEngine();wait("ready with \(name)"){p.engine == .ready}
            func starts(_ what:String,_ limit:Double,_ go:()->Void){
                n=log().count;let t=Date();go();func times()->Int {log().dropFirst(n).components(separatedBy:"spotify:track:"+what+"\"").count-1}
                while times()==0 && Date().timeIntervalSince(t)<limit+3 {settle(0.02)}
                let took=Date().timeIntervalSince(t);settle(0.4);check("\(name): \(what) starts once in time: \(times()) after \(String(format:"%.1f",took)) s",times()==1 && took<limit+0.3)
            }
            starts("one",0.5){p.send("track","one")}
            p.changeVolume(30);starts("two",0.5){p.send("track","two")};check("\(name): the volume was sent",log().contains("\"volume\": 30"))
            starts("here",0.5){p.output(phone);settle(0.05);p.output(here);p.send("track","here")}
            p.changeVolume(25);silent=true;starts("l1",3.6){p.send("track","l1,l2")};silent=false;settle(1.5)   // and the Web API is silent too
            p.send("track","m1,m2");settle(0.05);starts("held",3.6){p.send("track","held")};settle(1)
            p.rows=f.shelf.songs;p.tab="files";p.message="";p.play(0);settle(1.4);check("\(name): a file starts or says why: \(p.message)",out.sounding != p.message.contains("didn’t pause"));f.leave()
            for g in gone {mark(g,false)}
        }
        f.patience=6;p.matchLimit=1.5;p.startEngine();wait("all is well again"){p.engine == .ready};settle(0.3)
        f.quit();p.files=old;p.rows=[];p.tab="recent";e.command("pause");backHere()
    }
    // A device that Spotify lets no other app control
    p.transport=usual;slow=false;p.output(phone);settle(0.4);helper=[]
    let room=Output(["id":"son","name":"Living Room","is_restricted":true]),bare=Output(["id":NSNull(),"name":"Kitchen"])
    check("a restricted device and one without an ID are locked",room?.locked==true && bare?.locked==true && !phone.locked)
    for d in [room,bare] {if let d {p.output(d)}};settle(0.2)
    check("neither can be picked",helper.isEmpty && p.targetID=="phone" && p.outputName=="Phone")
    p.receive(["event":"state","data":["device":["id":NSNull(),"name":"Living Room","is_restricted":true],"item":["id":"spotify:track:theirs","name":"Theirs"],"is_playing":true] as Object])
    check("its music is not shown as ours",p.now?.key != "theirs" && !p.playing && p.outputName=="Phone")
    p.transport=usual;slow=false;backHere()
    p.reloadQueue();e.stop()
    check("queue stops loading when the player stops",!p.queueLoading)
    p.startEngine();wait("restarts after a stop"){p.engine == .ready}
    p.saveEngineKey("test-key-123"){_ in};p.stop();settle(1.5)
    check("signing out while saving a key keeps the player off",!FileManager.default.fileExists(atPath:e.data.appendingPathComponent("ws.port").path))
    p.stop();p.ready=true;p.startEngine();wait("starts again after signing in"){p.engine == .ready}
    let kids=Process();kids.executableURL=URL(fileURLWithPath:"/usr/bin/pkill");kids.arguments=["-KILL","-f",e.data.path];try! kids.run();kids.waitUntilExit()
    wait("reports a crash"){if case .failed=p.engine {return true};return false}
    p.startEngine();wait("recovers"){p.engine == .ready}
    // Clearing what the player keeps: it must be closed first, and come back
    let kept=e.cache.appendingPathComponent("songs/one");try! FileManager.default.createDirectory(at:kept.deletingLastPathComponent(),withIntermediateDirectories:true);try! Data(count:50_000).write(to:kept)
    let was=e.pid;var cleared=false,ranThen=true;p.clearMusic{cleared=true;ranThen=was.map{kill($0,0)==0} ?? true}
    wait("the cache is cleared"){cleared};check("with the player stopped, and only the cache",!ranThen && Bin.size(e.cache)==0 && FileManager.default.fileExists(atPath:e.cache.path) && e.hasKey)
    wait("and the player is back"){p.engine == .ready && e.pid != nil && e.pid != was}
    p.stop();RunLoop.main.run(until:Date()+0.5)
    precondition(!FileManager.default.fileExists(atPath:e.data.appendingPathComponent("ws.port").path));print("ok   quits with the app")
    try? FileManager.default.removeItem(at:temp);UserDefaults().removePersistentDomain(forName:suite)
    print("PASS");exit(0)
}
