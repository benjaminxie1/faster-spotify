import Foundation
// --engine-test: drives the real Engine and Player against fake-soloist.py. Touches no real settings and plays nothing.
func runEngineTest()->Never {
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
    wait("needs pairing"){p.engine == .needsPairing}
    precondition(log().contains("test-key-123") && !log().split(separator:"\n").contains{$0.contains("args") && $0.contains("test-key")})
    wait("paired"){p.engine == .ready}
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
    helper=[];p.send("track","d,e");wait("device is remembered"){helper==["track:d,e"]}
    fail=true;p.send("track","f,g");wait("falls back to Soloist"){p.now?.key=="f"};fail=false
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
    p.syncPlayback();p.output(here);settle(0.6)
    check("a late update from another device is ignored",p.outputName=="This Mac" && p.now?.key != "stale")
    p.receive(["event":"state","data":["device":["id":"phone","name":"Phone"],"item":["id":"spotify:track:pushed","name":"Old"],"is_playing":true] as Object])
    check("a pushed update from another device is ignored",p.outputName=="This Mac" && p.now?.key != "pushed")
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
    p.stop();RunLoop.main.run(until:Date()+0.5)
    precondition(!FileManager.default.fileExists(atPath:e.data.appendingPathComponent("ws.port").path));print("ok   quits with the app")
    try? FileManager.default.removeItem(at:temp);UserDefaults().removePersistentDomain(forName:suite)
    print("PASS");exit(0)
}
