import AppKit
import SwiftUI
/// Saved pages, held search results and sign-out, with replies released by hand.
func testPages(_ p:Player,_ songs:[Object]){
    let old=p.transport
    var held=[(id:Any,op:String,value:String)]()
    p.transport={let m=try! JSONSerialization.jsonObject(with:$0) as! Object;held.append((m["id"]!,m["op"] as! String,m["value"] as! String))}
    func reply(_ n:Int,_ rows:[Object]?){
        let h=held[n];p.receive(rows.map{["id":h.id,"data":$0]} ?? ["id":h.id,"error":"offline"])
    }
    p.showQueue=false;p.pages=[:];p.query="";p.navigate("lists");precondition(p.busy && p.rows.isEmpty)
    reply(0,songs);p.navigate("playlist",p.rows[2]);reply(1,Array(songs.prefix(3)));p.selected=1
    p.history(-1);precondition(p.rows.count==8 && !p.busy && held.count==2,"Back must be instant and ask for nothing")
    p.history(1);precondition(p.rows.count==3 && p.playlist?.key=="test2" && held.count==2)
    p.freshFor["lists"]=0;p.history(-1);p.selected=4
    precondition(p.rows.count==8 && !p.busy && held.count==3,"an older page shows at once and refreshes")
    reply(2,Array(songs.dropFirst()));precondition(p.rows.count==7 && p.selected==3,"the same song stays selected")
    p.load();reply(3,nil);precondition(p.rows.count==7 && p.message=="offline","a failed refresh keeps the page")
    p.query="a";p.load();precondition(p.rows.isEmpty && !p.stale,"playlists must not show as search results")
    reply(4,songs);p.query="ab";p.load();precondition(p.stale && p.rows.count==8)
    p.play(3);precondition(held.count==6,"old results must not play")
    p.query="abc";p.load();reply(5,Array(songs.prefix(1)));precondition(p.stale && p.rows.count==8,"a late reply must not replace the page")
    reply(6,Array(songs.prefix(2)));precondition(!p.stale && p.rows.count==2)
    p.query="abcd";p.load();reply(7,nil);precondition(p.rows.isEmpty && !p.busy && !p.stale)
    p.query="abc";p.load(force:true);precondition(held.count==9);reply(8,songs)
    for i in 0..<20 {p.query="q\(i)";p.load();reply(held.count-1,songs)};precondition(p.pages.count==12)
    p.query="";p.freshFor["lists"]=nil;p.transport=old
}
/// Back, messages and the queue, with replies released by hand. Reports every failure, not only the first.
func testBrowsing(_ p:Player,_ songs:[Object]){
    let old=p.transport;var bad=[String](),held=[(id:Any,op:String)]()
    func want(_ ok:Bool,_ why:String){if !ok {bad.append(why)}}
    p.transport={let m=try! JSONSerialization.jsonObject(with:$0) as! Object;held.append((m["id"]!,m["op"] as! String))}
    func answer(_ op:String,_ data:Any?,last:Bool=true){
        let i=(last ? held.lastIndex{$0.op==op}:held.firstIndex{$0.op==op})!;let h=held.remove(at:i)
        p.receive(data.map{["id":h.id,"data":$0]} ?? ["id":h.id,"error":"offline"])
    }
    func fresh(){held=[];p.pages=[:];p.back=[];p.forwardStack=[];p.query="";p.tab="recent";p.playlist=nil;p.showQueue=false;p.message=""}
    // Back after a search that was cleared
    fresh();p.navigate("liked");for _ in 0..<3 {p.search("a");p.load();p.search("");p.load()}
    p.history(-1);want(p.section=="recent","Back after a cleared search went to \(p.section)")
    fresh();p.navigate("liked");p.navigate("liked");p.history(-1);want(p.section=="recent","Back after opening the same page twice went to \(p.section)")
    fresh();p.navigate("liked");p.search("a");p.load();p.history(-1);want(p.section=="liked","Back from a search went to \(p.section)")
    p.history(1);want(p.section=="search" && p.query=="a","Forward to the search went to \(p.section)")
    // Back to a page that is no longer saved
    fresh();p.navigate("liked");answer("liked",songs);p.selected=5;p.navigate("lists");p.pages=[:]
    let watch=p.$selected.sink{if $0==5 && p.rows.isEmpty {bad.append("the place was restored before the list was there, so it cannot scroll")}}
    p.history(-1);answer("liked",songs)
    want(p.selected==5,"Back lost the place: row \(p.selected)")
    fresh();p.navigate("liked");answer("liked",songs);p.selected=5;p.navigate("lists");p.pages=[:];p.history(-1);answer("liked",Array(songs.prefix(2)))
    want(p.selected==1,"a shorter list selected row \(p.selected) of 2");watch.cancel()
    // Messages
    fresh();p.navigate("liked");answer("liked",nil);p.send("pause");answer("pause",[:] as Object);want(p.message=="offline","pausing hid the list's error")
    p.send("add","x");answer("add",[:] as Object);want(p.message=="Added to queue","no word that the song was added")
    RunLoop.main.run(until:Date()+3);want(p.message=="offline","after adding a song the message is '\(p.message)'")
    p.send("next");answer("next",nil);p.send("next");answer("next",[:] as Object);want(p.message=="offline","a command's own error stayed: '\(p.message)'")
    // Queue replies out of order
    fresh();p.navigate("recent");p.openQueue();p.reloadQueue()
    answer("queue",["queue":Array(songs.suffix(1))] as Object);answer("queue",["queue":songs] as Object)
    want(p.queue.count==1,"an older queue reply replaced the newer one");want(!p.queueLoading,"the queue still says loading")
    p.openQueue();p.openQueue();p.reloadQueue();answer("queue",["queue":songs] as Object,last:false);want(p.queueLoading,"the first of two replies ended the wait")
    answer("queue",["queue":songs] as Object)
    // A search that starts with a space
    fresh();p.navigate("liked");p.search(" ");p.load();p.search(" a");p.load();p.history(-1);want(p.section=="liked","Back from a search that began with a space went to \(p.section)")
    // The same song twice in a list that refreshes
    fresh();let twice=songs.prefix(5)+songs.prefix(1);p.freshFor["liked"]=0;p.navigate("liked");answer("liked",Array(twice));p.navigate("lists");p.navigate("liked");p.selected=5
    answer("liked",Array(twice)+[songs[6]]);want(p.selected==5,"a refresh moved the selection to row \(p.selected)");p.freshFor["liked"]=nil
    // A page starts at its top, also when it was saved; so do new search results
    fresh();func views(_ v:NSView)->[NSView] {[v]+v.subviews.flatMap(views)}
    let long=(0..<50).map{songs[$0%songs.count]},turn={RunLoop.main.run(until:Date()+0.3)}
    func list()->NSScrollView? {views(delegate.w.contentView!).compactMap{$0 as? NSScrollView}.max{($0.documentView?.frame.height ?? 0)<($1.documentView?.frame.height ?? 0)}}
    func scroll(){turn();if let l=list() {l.contentView.scroll(to:NSPoint(x:0,y:1500));l.reflectScrolledClipView(l.contentView)};turn();want((list()?.contentView.bounds.minY ?? 0)>1000,"the test could not scroll")}
    p.navigate("lists");answer("lists",long);p.navigate("liked");answer("liked",long);scroll();p.navigate("lists");turn()
    want((list()?.contentView.bounds.minY ?? -1)<60,"a saved page opened scrolled down to \(list()?.contentView.bounds.minY ?? -1)")
    p.search("a");p.load();answer("search",long);scroll();p.search("ab");p.load();answer("search",long.reversed());turn()
    want((list()?.contentView.bounds.minY ?? -1)<60,"new results opened scrolled down to \(list()?.contentView.bounds.minY ?? -1)")
    // Volume: slow replies, and changes made elsewhere right after ours
    fresh();p.resetVolume();p.volume=50;p.volumeLimit=0;p.changeVolume(60);p.heardVolume(50);answer("volume",[:] as Object);want(p.volume==60,"after a slow reply the volume says \(p.volume), not 60")
    let mac=p.thisMac;p.thisMac=true   // other devices are asked again every 10 s instead
    p.volumeLimit=5;p.volumeRest=0.3;p.resetVolume();p.volume=50;p.changeVolume(60);answer("volume",[:] as Object);p.heardVolume(20)
    want(p.volume==60,"a report right after a change moved the volume");RunLoop.main.run(until:Date()+0.6);want(p.volume==20,"a change made elsewhere was lost: \(p.volume)");p.volumeRest=2;p.thisMac=mac
    // Errors about commands go away when the next one works
    p.message="";p.resetVolume();p.volume=50;p.changeVolume(60);answer("volume",nil);want(p.message=="offline","no word that the volume failed")
    p.send("pause");answer("pause",[:] as Object);want(p.message.isEmpty,"the volume's error stayed after a command worked")
    fresh();p.transport=old;p.load()
    check(bad.isEmpty,"browsing\n - "+bad.joined(separator:"\n - "))
}
/// Optimized builds drop precondition messages, so say what failed first.
func broke(_ why:String)->Never {print("FAIL",why);exit(1)}
func check(_ ok:Bool,_ why:@autoclosure ()->String="",line:Int=#line){if !ok {broke("line \(line) "+why())}}
/// Presses the real menu shortcuts, then reads the window the way VoiceOver does and presses what it finds.
func testControls(_ p:Player,_ songs:[Object],_ sent:@escaping ()->[String],_ done:@escaping ()->Void){
    for (code,flags,typing,empty,control,want) in [
        (125,[],true,false,true,.down),(126,[.numericPad,.function],false,true,true,.up),(36,[],true,false,false,.open),(36,[],false,true,true,.none),
        (49,[],false,true,false,.toggle),(49,[],true,true,false,.toggle),(49,[],true,false,false,.none),(49,[],false,true,true,.none),(125,.command,false,true,false,.none),(0,[],false,true,false,.none)
    ] as [(UInt16,NSEvent.ModifierFlags,Bool,Bool,Bool,KeyAction)] {
        check(keyAction(code,flags,typing:typing,emptySearch:empty,control:control)==want,"key \(code)")
    }
    func press(_ key:Int,_ flags:NSEvent.ModifierFlags,again:Bool=false)->Bool {
        let t=String(UnicodeScalar(key)!)
        let e=NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:flags,timestamp:0,windowNumber:delegate.w.windowNumber,context:nil,characters:t,charactersIgnoringModifiers:t,isARepeat:again,keyCode:0)!
        NSApp.postEvent(e,atStart:true)   // so NSApp.currentEvent is this key, as in real use
        return NSApp.mainMenu!.performKeyEquivalent(with:NSApp.nextEvent(matching:.keyDown,until:Date()+1,inMode:.default,dequeue:true)!)
    }
    func ascii(_ c:Character)->Int {Int(c.asciiValue!)}
    p.showQueue=false;p.query="";p.pages=[:];p.back=[]
    p.receive(["event":"state","data":["item":songs[1],"is_playing":true,"progress_ms":56000] as Object])
    p.navigate("recent");p.selected=2
    var n=sent().count
    func expect(_ ops:[String],_ why:String){check(Array(sent().dropFirst(n))==ops,"\(why): \(sent().dropFirst(n))");n=sent().count}
    let fn:NSEvent.ModifierFlags=[.command,.control,.function,.numericPad]
    check(press(ascii("p"),.command));expect(["pause"],"⌘P")
    check(press(NSRightArrowFunctionKey,fn) && press(NSLeftArrowFunctionKey,fn));expect(["next","previous"],"skip keys")
    p.volume=95;check(press(NSUpArrowFunctionKey,fn) && p.volume==100);p.volume=3;check(press(NSDownArrowFunctionKey,fn) && p.volume==0);expect(["volume","volume"],"volume keys")
    p.volume=0;_=press(NSDownArrowFunctionKey,fn);expect([],"volume already at 0")
    check(press(13,.command));expect(["add"],"⌘Return")
    let spoken=p.notice;_=press(13,.command);expect(["add"],"⌘Return again");check(p.message=="Added to queue" && p.notice==spoken+1,"a repeated message must be spoken")
    for (key,flags) in [(13,.command),(ascii("p"),.command),(NSRightArrowFunctionKey,fn),(NSLeftArrowFunctionKey,fn)] as [(Int,NSEvent.ModifierFlags)] {_=press(key,flags,again:true)}
    expect([],"held keys must not repeat")
    // Volume with held replies: one request at a time, newest level next, late reports ignored, failure restores the real level.
    let old=p.transport;var out=[(id:Any,value:String)]()
    p.transport={let m=try! JSONSerialization.jsonObject(with:$0) as! Object;out.append((m["id"]!,m["value"] as! String))}
    p.volume=50;p.resetVolume();for _ in 0..<4 {_=press(NSUpArrowFunctionKey,fn,again:true)}
    check(p.volume==90 && out.map{$0.value}==["60"],"held volume sent \(out.map{$0.value})")
    p.heardVolume(60);check(p.volume==90,"a late report moved the volume")
    p.receive(["id":out[0].id,"data":NSNull()]);check(out.map{$0.value}==["60","90"],"newest level \(out.map{$0.value})")
    p.receive(["id":out[1].id,"error":"offline"]);check(p.volume==60 && p.message=="offline","restored \(p.volume)")
    p.resetVolume();p.heardVolume(33);check(p.volume==33);p.message="";p.transport=old
    check(press(ascii("3"),.command) && p.section=="lists");expect(["lists"],"⌘3")
    _=press(13,.command);expect([],"⌘Return on a playlist")
    check(press(ascii("["),.command) && p.section=="recent" && press(ascii("]"),.command) && p.section=="lists");expect([],"⌘[ and ⌘]")
    p.ready=false;_=press(ascii("p"),.command);_=press(ascii("1"),.command);expect([],"shortcuts while signed out");p.ready=true

    typealias Item=(el:AXUIElement,role:String,name:String,value:String,actions:[String])
    func get(_ e:AXUIElement,_ k:String)->AnyObject? {var v:AnyObject?;return AXUIElementCopyAttributeValue(e,k as CFString,&v) == .success ? v:nil}
    func read()->[Item]{
        var all=[Item]()
        func walk(_ e:AXUIElement){
            var a:CFArray?;AXUIElementCopyActionNames(e,&a)
            let own=(get(e,"AXSubrole") as? String ?? "").hasSuffix("Button")   // the window's own close, minimize and zoom
            let name=[get(e,"AXDescription"),get(e,"AXTitle")].compactMap{$0 as? String}.first{!$0.isEmpty} ?? ""
            if !own {all.append((e,get(e,"AXRole") as? String ?? "",name,(get(e,"AXValueDescription") ?? get(e,"AXValue")).map{"\($0)"} ?? "",a as? [String] ?? []))}
            if get(e,"AXRole") as? String=="AXScrollBar" {return}
            for c in get(e,"AXChildren") as? [AXUIElement] ?? [] {walk(c)}
        }
        let me=AXUIElementCreateApplication(getpid());AXUIElementSetMessagingTimeout(me,3)
        for w in get(me,"AXWindows") as? [AXUIElement] ?? [] where get(w,"AXTitle") as? String=="Faster Spotify" {walk(w)}
        return all
    }
    let settle={(t:Double) in RunLoop.main.run(until:Date()+t)}
    DispatchQueue.main.async {
        func main(_ f:()->Void){f();settle(0.25)}
        func act(_ i:Item?,_ name:String){
            guard let i,let a=i.actions.first(where:{$0==name || $0.hasPrefix("Name:"+name+"\n")}) else{broke("no \(name) on \(String(describing:i?.name))")}
            AXUIElementPerformAction(i.el,a as CFString);settle(0.15)
        }
        main{p.navigate("recent");p.selected=2;n=sent().count}
        // macOS can answer with no windows at first. Wait for it: an empty answer would also hide unnamed controls.
        var seen=read();for _ in 0..<20 where seen.isEmpty {settle(0.15);seen=read()}
        check(!seen.isEmpty,"accessibility: no window to read");func find(_ name:String)->Item? {seen.first{$0.name==name}}
        let bare=seen.filter{["AXButton","AXSlider","AXTextField","AXUnknown"].contains($0.role) && $0.name.isEmpty && $0.actions != ["AXShowMenu","AXConfirm"]}
        print("UNNAMED",bare.count,bare.map{$0.role+" "+$0.value});print("READ",seen.filter{!$0.name.isEmpty}.count);print("CONTROLS",seen.filter{!$0.name.isEmpty}.map{$0.name})
        let row=find("Slow Motion, Ellis Park, Side B, 3:27")
        act(row,"Add to queue");main{expect(["add"],"row: add to queue")}
        act(find("Night Crossing, June Hollow, First Light, 3:14"),"AXPress");main{expect(["track"],"row: play")}
        check(find("Night Crossing, June Hollow, First Light, 3:14")?.value=="Now playing","row says \(find("Night Crossing, June Hollow, First Light, 3:14")?.value ?? "-")")
        check(find("Position")?.value=="0:56 of 3:14" && find("Pause") != nil,"position \(find("Position")?.value ?? "-")")
        for n in ["Position","Volume"] {check(find(n)?.role=="AXSlider","\(n) is \(find(n)?.role ?? "missing")")}
        act(find("Position"),"AXIncrement");main{check(p.elapsed==61,"elapsed \(p.elapsed)");expect(["seek"],"position")}
        main{p.volume=50;n=sent().count};act(find("Volume"),"AXDecrement");main{check(p.volume==40,"volume \(p.volume)");expect(["volume"],"volume")}
        // Leaving the search field, as a click on a page or row does, must leave no control holding Return and Space.
        let w=delegate.w!
        act(find("Liked Songs"),"AXPress");settle(0.3)
        check(w.firstResponder===w && !w.contentView!.acceptsFirstResponder,"leaving search left \(type(of:w.firstResponder!)) focused")
        main{p.navigate("lists");n=sent().count};seen=read()
        act(find("Tidal, Meridian"),"Play");main{expect(["list"],"playlist: play")}
        act(find("Tidal, Meridian"),"AXPress");main{check(p.section=="playlist" && p.playlist?.title=="Tidal");expect(["playlist"],"playlist: open")}
        DispatchQueue.main.async(execute:done)
    }
}
func test(_ view:NSView) {
    func capture(_ name:String){
        view.layoutSubtreeIfNeeded()
        let rep=view.bitmapImageRepForCachingDisplay(in:view.bounds)!
        view.cacheDisplay(in:view.bounds,to:rep)
        try! rep.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:FileManager.default.currentDirectoryPath+"/"+name+".png"))
    }
    setbuf(stdout,nil)
    let p=player
    p.slim=false
    p.mini=true       // start from a known state, not the saved setting
    p.thisMac=false   // this test covers remote Connect devices; --engine-test covers this Mac
    var commands=[String]()
    let songs:[Object]=["Blue Hour","Night Crossing","Slow Motion","Tidal","Equinox","Open Roads","Solstice","Circles"].enumerated().map { i,t in
        ["id":"spotify:track:test\(i)","name":t,"artists":[["name":["Meridian","June Hollow","Ellis Park"][i%3]]],"album":["name":["After Hours","First Light","Side B"][i%3]],"duration":["secs":181+13*i]]
    }
    p.transport={bytes in
        let m=try! JSONSerialization.jsonObject(with:bytes) as! Object
        let op=m["op"] as! String
        commands.append(op)
        if op=="track" && p.section != "search"{precondition((m["value"] as! String).hasPrefix("test1"))}
        var data:Any=songs
        if op=="devices" {data=["local":"local","selected":"local","devices":[["id":"local","name":"Faster Spotify","volume_percent":67]]] as Object}
        if op=="liked" || op=="playlist"{data=["items":songs,"more":true] as Object}
        if op=="queue"{data=["queue":songs]}
        p.receive(["id":m["id"]!,"data":data])
    }
    DispatchQueue.main.asyncAfter(deadline:.now()+0.4){
        capture("login")
        p.askID=true;RunLoop.main.run(until:Date()+0.05);capture("clientid");p.askID=false
        for (i,phase) in [Engine.Phase.missing,.needsKey,.needsPairing,.ready].enumerated() {
            p.engine=phase
            let v=NSHostingView(rootView:Setup(p:p).background(Color(white:0.12)));v.frame=NSRect(origin:.zero,size:v.fittingSize);v.appearance=NSAppearance(named:.darkAqua)
            v.layoutSubtreeIfNeeded()
            let rep=v.bitmapImageRepForCachingDisplay(in:v.bounds)!;v.cacheDisplay(in:v.bounds,to:rep)
            try! rep.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:FileManager.default.currentDirectoryPath+"/setup\(i+1).png"))
        }
        p.engine = .missing
        p.receive(["event":"ready"])
        p.receive(["event":"state","data":["item":songs[1],"is_playing":true,"progress_ms":56000] as Object])
        DispatchQueue.main.asyncAfter(deadline:.now()+0.6){
            print("Before capture",commands,p.busy,p.ready,p.replies.keys,p.rows.count,p.now?.key ?? "-",p.elapsed)
            precondition(p.rows.count==8 && p.now?.key=="test1" && p.elapsed==56)
            capture("library")
            p.play(1);p.toggle();p.send("add",p.rows[0].key)
            p.tab="liked";p.load()
            DispatchQueue.main.asyncAfter(deadline:.now()+0.1){
                precondition(p.more && p.rows.count==8)
                p.tab="queue";p.load()
                DispatchQueue.main.asyncAfter(deadline:.now()+0.1){
                    precondition(p.rows.count==8)
                    p.query="slow motion";p.load(0.02);p.play(0)
                    DispatchQueue.main.asyncAfter(deadline:.now()+0.1){
                        precondition(commands==["recent","track","pause","add","liked","queue","search","track"])
                        p.navigate("lists");p.enter()
                        precondition(p.section=="playlist" && p.rows.count==8 && p.more)
                        p.history(-1);precondition(p.section=="lists")
                        p.history(1);precondition(p.section=="playlist")
                        p.listDevices();precondition(p.outputs.count==1 && p.volume==67)
                        p.changeVolume(42);precondition(p.volume==42)
                        p.slim=true   // the queue picture also shows the closed library
                        p.openQueue();precondition(p.showQueue && p.queue.count==8)
                        DispatchQueue.main.asyncAfter(deadline:.now()+0.6){
                            capture("queue")
                            p.slim=false
                            // Mini player: visible once signed in, right-click hides it, the menu brings it back.
                            let mini=delegate.mini!
                            if hidden {precondition(NSApp.windows.allSatisfy{$0.alphaValue==0 || !$0.isVisible} && NSApp.activationPolicy() == .accessory && !NSApp.isActive,"tests must stay hidden")}
                            precondition(mini.isVisible && mini.level == .floating)
                            mini.sendEvent(NSEvent.mouseEvent(with:.rightMouseDown,location:NSPoint(x:80,y:40),modifierFlags:[],timestamp:0,windowNumber:mini.windowNumber,context:nil,eventNumber:0,clickCount:1,pressure:1)!)
                            precondition(!p.mini)
                            DispatchQueue.main.asyncAfter(deadline:.now()+0.1){
                                precondition(!mini.isVisible)
                                delegate.toggleMini()
                                DispatchQueue.main.asyncAfter(deadline:.now()+0.1){
                                    precondition(mini.isVisible)
                                    // The search field sits under the transparent title bar and must still get clicks.
                                    let top=view.superview!,hit=top.hitTest(NSPoint(x:400,y:top.bounds.height-20))
                                    precondition(hit?.isDescendant(of:view)==true,"title bar covers the search field")
                                    testPages(p,songs);testBrowsing(p,songs)
                                    testControls(p,songs,{commands}){
                                    print("PASS",commands)
                                    if CommandLine.arguments.contains("--hold") {
                                        p.showQueue=false;p.query="";p.tab="recent";p.load()
                                        p.receive(["event":"state","data":["item":songs[1],"is_playing":true,"progress_ms":56000] as Object])
                                        print("windows",delegate.w.windowNumber,mini.windowNumber,mini.frame)
                                    }else{NSApp.terminate(nil)}
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
