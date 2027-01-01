import SwiftUI
import AppKit
/// Shortcuts, their window, the sleep timer and the Dock menu. Hidden, in the real window. Reports every failure.
func testKeys(_ p:Player,_ songs:[Object],_ capture:(String)->Void){
    var bad=0,sent=[String]()
    func want(_ ok:Bool,_ why:String,_ got:@autoclosure ()->Any=""){if ok {print("ok",why)} else {bad+=1;print("FAIL",why,"-",got())}}
    let old=p.transport,oldMac=p.thisMac,settle={(t:Double) in RunLoop.main.run(until:Date()+t)}
    p.transport={
        let m=try! JSONSerialization.jsonObject(with:$0) as! Object,op=m["op"] as! String,v=m["value"] as! String
        sent.append(["seek","volume","shuffle","repeat"].contains(op) ? op+" "+v:op)
        p.receive(["id":m["id"]!,"data":op=="queue" ? ["queue":songs] as Object:songs])
    }
    func state(_ i:Int?,_ at:Double=50,_ playing:Bool=true,shuffle:Bool=false,mode:String="off"){
        var d:Object=["is_playing":playing,"progress_ms":Int(at*1000),"shuffle_state":shuffle,"repeat_state":mode]
        if let i {d["item"]=songs[i]}
        p.receive(["event":"state","data":d])
    }
    func did(_ f:()->Void)->[String] {sent=[];f();return sent}
    let w=delegate.w!,bar=NSApp.mainMenu!
    func event(_ item:NSMenuItem,again:Bool=false)->NSEvent {
        let k=item.keyEquivalent,arrow=(NSUpArrowFunctionKey...NSRightArrowFunctionKey).contains(Int(k.unicodeScalars.first!.value))
        var f=item.keyEquivalentModifierMask;if arrow {f.formUnion([.function,.numericPad])};if k != k.lowercased() {f.insert(.shift)}
        return NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:f,timestamp:0,windowNumber:w.windowNumber,context:nil,characters:k,charactersIgnoringModifiers:k,isARepeat:again,keyCode:0)!
    }
    @discardableResult func press(_ item:NSMenuItem?,again:Bool=false)->Bool {
        guard let item else{return false}
        NSApp.postEvent(event(item,again:again),atStart:true)
        return bar.performKeyEquivalent(with:NSApp.nextEvent(matching:.keyDown,until:Date()+1,inMode:.default,dequeue:true)!)
    }
    let all=bar.items.flatMap{$0.submenu?.items ?? []}.filter{!$0.keyEquivalent.isEmpty && !($0.action.map(NSStringFromSelector) ?? "").hasPrefix("_")}
        .filter{i in i.action.map{delegate.responds(to:$0) || ["performClose:","hide:","terminate:","undo:","cut:","copy:","paste:","selectAll:"].contains(NSStringFromSelector($0))} ?? false}   // macOS adds its own
    func find(_ sign:String)->NSMenuItem? {all.first{keySign($0)==sign}}
    func key(_ sign:String,again:Bool=false)->[String] {did{press(find(sign),again:again)}}

    // Each key, with nothing being typed
    p.showQueue=false;p.query="";p.navigate("recent");p.resetVolume();settle(0.2);w.makeFirstResponder(nil);state(1)
    want(key("⌥⌘→")==["seek 60000"],"⌥⌘→ goes on 10 s",sent);want(key("⌥⌘←")==["seek 50000"],"⌥⌘← goes back 10 s",sent)
    state(1,4);want(key("⌥⌘←")==["seek 0"],"seeking back stops at the start",sent)
    p.volume=64;p.resetVolume();want(key("⌃⌘M")==["volume 0"] && p.volume==0,"⌃⌘M mutes",sent)
    want(key("⌃⌘M")==["volume 64"] && p.volume==64,"and unmutes to the old level",sent)
    want(key("⌃⌘H")==["shuffle true"],"⌃⌘H shuffles",sent);state(1,shuffle:true);want(key("⌃⌘H")==["shuffle false"],"and stops shuffling",sent)
    var modes=[String]();for m in ["off","context","track"] {state(1,mode:m);modes+=key("⌃⌘R")}
    want(modes==["repeat context","repeat track","repeat off"],"⌃⌘R goes through all, one and off",modes);state(1)
    want(key("⌥⌘U")==["queue"] && p.showQueue,"⌥⌘U opens the queue",sent);_=key("⌥⌘U");want(!p.showQueue && find("⌥⌘U") != nil,"and closes it")
    _=key("⌘2");want(p.section=="liked","⌘2 opens Liked Songs",p.section)
    let mini=p.mini;_=key("⇧⌘M");want(p.mini != mini,"⇧⌘M still works");_=key("⇧⌘M")
    want(["⌥⌘→","⌥⌘←","⌃⌘M","⌃⌘H","⌃⌘R","⌥⌘U"].allSatisfy{find($0) != nil && key($0,again:true).isEmpty},"a held key does these once",sent)

    // Single keys, and every one of them typed into search
    func single(_ sign:String,_ more:NSEvent.ModifierFlags=[])->Bool {
        let arrow=["⇧←":NSLeftArrowFunctionKey,"⇧→":NSRightArrowFunctionKey][sign],c=arrow.map{String(UnicodeScalar($0)!)} ?? sign.lowercased()
        let e=NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:more.union(arrow != nil || sign=="?" ? .shift:[]),timestamp:0,windowNumber:w.windowNumber,context:nil,characters:c,charactersIgnoringModifiers:more.contains(.shift) ? c.uppercased():c,isARepeat:false,keyCode:0)!
        NSApp.postEvent(e,atStart:true);return delegate.letter(NSApp.nextEvent(matching:.keyDown,until:Date()+1,inMode:.default,dequeue:true)!)
    }
    p.volume=64;p.resetVolume();state(1)
    let lone=did{for s in ["⇧→","⇧←","M","S","R"] {_=single(s)}};want(lone==["seek 60000","seek 50000","volume 0","shuffle true","repeat context"],"single keys",lone)
    _=single("Q");want(p.showQueue,"Q opens the queue");_=single("L");want(p.showLyrics && !p.showQueue,"L opens the lyrics");_=single("L");p.showQueue=false
    want(did{want(!single("M",.shift) && !single("M",.command) && !single("M",.option) && single("S"),"only without other keys")}==["shuffle true"],"and nothing else is sent",sent)
    _=single("/");settle(0.3);want(w.firstResponder is NSTextView,"/ goes to search")
    want(letters.allSatisfy{!single($0.sign)} && KeysWindow.open==nil,"a search field gets every single key as text");w.makeFirstResponder(nil);settle(0.2)
    _=single("?");want(KeysWindow.open != nil,"? shows the shortcuts");KeysWindow.open?.close()

    // Nothing takes another's keys, or macOS's. ⌘P was here before.
    let signs=all.map(keySign);want(Set(signs).count==signs.count && signs.count>20,"no key is used twice",signs)
    let macOS=Set("ABCDFGIJMNOSTUVXZ,`-=:;".map{"⌘\($0)"}+["⇧⌘3","⇧⌘4","⇧⌘5","⇧⌘/","⇧⌘?","⇧⌘A","⇧⌘C","⇧⌘G","⇧⌘N","⇧⌘P","⇧⌘Q","⇧⌘S","⇧⌘V","⇧⌘Z","⌥⌘C","⌥⌘D","⌥⌘F","⌥⌘H","⌥⌘I","⌥⌘M","⌥⌘Q","⌥⌘S","⌥⌘T","⌥⌘V","⌥⌘W","⌃⌘A","⌃⌘D","⌃⌘F","⌃⌘N","⌃⌘Q","⌃⌘T","⌃⌘V","⌘↑","⌘↓","⌘←","⌘→","⇧⌘←","⇧⌘→"])
    let asked:Set=["⇧⌘P","⌘,"]   // Page Setup elsewhere, the palette here; ⌘, is Settings everywhere
    let editing:Set=["⌘Z","⌘X","⌘C","⌘V","⌘A"]
    want(macOS.intersection(signs).subtracting(editing).subtracting(asked).isEmpty && find("⌘/") != nil,"no macOS key is taken",macOS.intersection(signs).subtracting(editing))

    // Typing in search, with every shortcut
    let playsOn:Set=["⌘0","⌘K","⌘L","⌘↩","⇧⌘M","⇧⌘I","⌃⌘S","⌘/","⇧⌘P","⌘,"]   // answer the search or only change the window
    let leave:Set=["⌘H","⌘Q","⌘W"]
    p.navigate("recent");delegate.focus();settle(0.3)
    let field=w.firstResponder as? NSTextView;want(field != nil,"the search field has focus",w.firstResponder as Any)
    want(key("⌃⌘→")==["next"],"an empty search field holds no key back",sent)
    field?.insertText("slow",replacementRange:NSRange(location:NSNotFound,length:0));settle(0.4)
    want(p.query=="slow" && delegate.typing,"typing is noticed",p.query)
    let level=p.volume
    for item in all where !playsOn.contains(keySign(item)) && !leave.contains(keySign(item)) && !editing.contains(keySign(item)) {
        let ops=key(keySign(item))
        want(ops.isEmpty && p.query=="slow" && p.section=="search" && p.volume==level && !p.showQueue && field?.string=="slow",keySign(item)+" rests while typing",(ops,p.query,p.section,p.volume))
        p.showQueue=false;if p.query != "slow" {p.search("slow");p.load();settle(0.2)}
    }
    want(!delegate.typing || keyAction(49,[],typing:true,emptySearch:false,control:false) == .none,"Space types a space")
    _=key("⌘L");want(p.showLyrics,"⌘L works while typing");_=key("⌘L");_=key("⇧⌘M");want(p.mini != mini,"⇧⌘M works while typing");_=key("⇧⌘M")
    w.makeFirstResponder(nil);_=key("⌘K");settle(0.2);want(w.firstResponder is NSTextView,"⌘K goes to search")
    entered=p.query;want(!delegate.typing && key("⌃⌘→")==["next"],"after Return the keys work again",sent)
    (w.firstResponder as? NSTextView)?.insertText("x",replacementRange:NSRange(location:NSNotFound,length:0));settle(0.4)
    want(delegate.typing && key("⌃⌘→").isEmpty,"until the text changes",sent)
    // The mouse can still use the menu
    let click=NSEvent.mouseEvent(with:.leftMouseDown,location:.zero,modifierFlags:[],timestamp:0,windowNumber:0,context:nil,eventNumber:0,clickCount:1,pressure:1)!
    NSApp.postEvent(click,atStart:true);_=NSApp.nextEvent(matching:.leftMouseDown,until:Date()+1,inMode:.default,dequeue:true)
    want(find("⌃⌘→").map{delegate.validateMenuItem($0)} ?? false,"a click in the menu works while typing")
    entered=nil;w.makeFirstResponder(nil);p.search("");p.navigate("recent");settle(0.2)
    p.ready=false;want(["⌥⌘→","⌃⌘M","⌃⌘H","⌃⌘R","⌥⌘U"].allSatisfy{key($0).isEmpty} && !p.showQueue && !(find("⌃⌘M").map{delegate.validateMenuItem($0)} ?? true),"nothing works signed out",sent);p.ready=true

    // The shortcuts window
    press(find("⌘/"));let sheet=KeysWindow.open
    want(sheet?.isVisible==true && sheet?.alphaValue==0,"⌘/ opens the shortcuts, hidden in tests")
    let lines=keyLines().flatMap{$0.lines},listed=Set(lines.flatMap{$0.sign.components(separatedBy:"  or  ")})
    want(Set(signs).subtracting(editing).subtracting(["⌘H","⌘Q"]).isSubset(of:listed) && listed.isSuperset(of:["Space","⌥Space","↩","Esc","⌘K","⌘L","⇧⌘M"]+letters.map{$0.sign}),"it lists them all",Set(signs).subtracting(listed))
    want(!lines.contains{$0.title.contains("Close All") || $0.title.contains("Emoji") || $0.title.contains("Dictation")},"and nothing macOS added",lines)
    let extra=bar.item(withTitle:"Go")!.submenu!.addItem(withTitle:"Extra",action:#selector(Delegate.goBack),keyEquivalent:"9")
    want(keyLines().flatMap{$0.lines}.contains{$0.title=="Extra" && $0.sign=="⌘9"},"a new menu key lists itself");extra.menu?.removeItem(extra)
    want(plainKeys.allSatisfy{k in k.codes.allSatisfy{keyAction($0,[],typing:false,emptySearch:true,control:false)==k.does}},"plain keys do what it says")
    if let v=sheet?.contentView {
        settle(0.2);let rep=v.bitmapImageRepForCachingDisplay(in:v.bounds)!;v.cacheDisplay(in:v.bounds,to:rep)
        try! rep.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:FileManager.default.currentDirectoryPath+"/keys.png"))
    }
    sheet?.cancelOperation(nil);want(sheet != nil && KeysWindow.open==nil && sheet?.isVisible==false,"Escape closes it")
    press(find("⌘/"));press(find("⌘/"));want(find("⌘/") != nil && KeysWindow.open==nil,"⌘/ closes it too")

    // Sleep timer, with time moved by hand
    let z=sleeper,menu=bar.item(withTitle:"Playback")!.submenu!.items.first{$0.title.hasPrefix("Sleep Timer")}
    var at=Date(timeIntervalSince1970:1_000_000),up=1000.0,due=[(at:Date,w:DispatchWorkItem)](),most=0
    let real=(z.now,z.later,p.clock.time)
    z.now={at};z.later={s,w in due.removeAll{$0.w.isCancelled};due.append((at+s,w));most=max(most,due.count)};p.clock.time={up}
    func waiting()->Int {due.filter{!$0.w.isCancelled}.count}
    func pass(_ s:Double,asleep:Bool=false){   // asleep: only wall time passes, and timers run late, at the end
        let end=at+s
        if asleep {at=end}
        while let d=due.filter({!$0.w.isCancelled && $0.at<=end}).min(by:{$0.at<$1.at}) {
            due.removeAll{$0.w===d.w};if !asleep {up+=max(0,d.at.timeIntervalSince(at));at=max(at,d.at)};d.w.perform()
        }
        if !asleep {up+=max(0,end.timeIntervalSince(at));at=end}
    }
    func choose(_ i:Int){let m=menu!.submenu!;m.update();m.performActionForItem(at:i)}
    want(menu?.submenu?.items.map{$0.title}==["15 Minutes","30 Minutes","45 Minutes","60 Minutes","End of This Song","","Turn Off"],"the menu offers the times",menu?.submenu?.items.map{$0.title} as Any)
    if menu != nil {
        p.thisMac=false;state(1,10);sent=[]
        want(z.plan == .off && z.work==nil && waiting()==0,"no timer while off")
        choose(0);want(z.plan == .minutes(15) && z.left=="15 min" && menu!.title=="Sleep Timer · 15 min","15 minutes, and the menu says so",(z.left,menu!.title))
        pass(59);want(z.left=="15 min","steady within a minute",z.left);pass(2);want(z.left=="14 min","it counts down",z.left);settle(0.3);capture("sleep")
        want(most==1 && waiting()==1,"one timer at a time",(most,waiting()))
        pass(13*60+58);want(sent.isEmpty && z.left=="1 min","not early",(sent,z.left));pass(2);want(sent==["pause"] && z.plan == .off && waiting()==0 && menu!.title=="Sleep Timer","pauses on time and is off again",(sent,z.plan,waiting()))
        sent=[];state(1,10);choose(3);want(z.left=="60 min","an hour",z.left);choose(1);want(z.left=="30 min" && waiting()==1,"another choice replaces it",(z.left,waiting()))
        choose(6);want(z.plan == .off && waiting()==0 && z.left.isEmpty,"can be cancelled");pass(7200);want(sent.isEmpty,"and then does nothing",sent)
        choose(2);pass(3600,asleep:true);want(sent==["pause"] && z.plan == .off,"the Mac slept past the end: pauses on waking",(sent,z.left))
        sent=[];choose(2);pass(1200,asleep:true);want(sent.isEmpty && z.left=="25 min","the Mac slept a while: the time counted",(sent,z.left));choose(6)
        choose(0);state(1,10,false);pass(901);want(sent.isEmpty && z.plan == .off,"already paused: asks nothing",sent)
        // End of this song: 194 s long
        state(1,100);sent=[];choose(4);want(z.plan == .song && z.left=="This song" && waiting()==1,"end of this song")
        pass(93);want(sent.isEmpty,"plays to the end",sent);pass(1.1);want(sent==["pause"] && z.plan == .off,"then pauses",(sent,z.plan))
        sent=[];state(1,100);choose(4);state(1,190);pass(3.9);want(sent.isEmpty,"not before the end after a seek",sent);pass(0.2);want(sent==["pause"],"follows a seek",sent)
        sent=[];state(1,100);choose(4);state(1,120,false);want(waiting()==0,"no timer while paused");pass(500);state(1,120);want(z.plan == .song,"still on after a pause",z.plan);pass(74.1);want(sent==["pause"],"a pause makes it wait",sent)
        sent=[];state(1,100);choose(4);pass(20);state(2,0);want(sent.isEmpty && z.plan == .off && waiting()==0,"picking another song cancels it",(sent,z.plan))
        state(1,100);choose(4);pass(93);state(2,0);want(sent==["pause"] && z.plan == .off,"the next song started a moment early: pauses it",(sent,z.plan))
        sent=[];state(1,100);choose(4);state(nil,0,false);want(z.plan == .song && waiting()==0,"no song reported for a moment: waits",z.plan);state(1,100);pass(94.1);want(sent==["pause"],"and goes on",sent)
        sent=[];state(1,100,mode:"track");choose(4);pass(94.1);want(sent==["pause"],"stops a repeating song after this play",sent)
        sent=[];p.thisMac=true;state(1,100);choose(4);pass(600,asleep:true);want(sent.isEmpty && z.plan == .song,"this Mac slept, and the song with it",(sent,z.plan))
        pass(93);want(sent.isEmpty,"not early after waking",sent);pass(1.1);want(sent==["pause"],"then it plays out",sent)
        p.thisMac=false;sent=[];state(1,100);choose(4);pass(600,asleep:true);want(sent==["pause"],"another device played on while this Mac slept",sent)
        state(nil);menu!.submenu!.update();want(!menu!.submenu!.items[4].isEnabled && menu!.submenu!.items[0].isEnabled,"no song, no end of song")
        state(1);choose(0);p.ready=false;want(z.plan == .off && waiting()==0,"signing out cancels it");p.ready=true
    }
    (z.now,z.later,p.clock.time)=real
    // The real clock
    let step=z.later;z.later={_,w in step(0.05,w)};let base=Date();var jump=0.0;z.now={base+jump}
    state(1);sent=[];z.set(.minutes(15));jump=900;settle(0.3);want(sent==["pause"],"a real timer fires",sent);(z.now,z.later)=(real.0,real.1)

    // Dock menu
    func dock()->NSMenu? {let m=delegate.applicationDockMenu(NSApp);m?.update();return m}
    state(1);var d=dock();want(d?.items.map{$0.title}==["Night Crossing · June Hollow","Pause","Next","Previous"],"the Dock menu names the song",d?.items.map{$0.title} as Any)
    want(d.map{m in did{for i in 1...3 {m.performActionForItem(at:i)}}}==["pause","next","previous"],"and controls it",sent)
    want(d?.items.map{$0.isEnabled}==[false,true,true,true],"the name is not a button")
    state(1,50,false);want(dock()?.items[1].title=="Play","Play when paused")
    state(nil);d=dock();want(d?.items.map{$0.isEnabled}==[false,true,false,false] && d?.items[0].title=="Nothing playing","nothing playing",d?.items.map{$0.isEnabled} as Any)
    p.ready=false;want(dock()==nil && delegate.responds(to:#selector(NSApplicationDelegate.applicationDockMenu(_:))),"no Dock menu signed out");p.ready=true

    want(NSApp.windows.allSatisfy{$0.alphaValue==0 || !$0.isVisible} && !NSApp.isActive,"nothing was shown")
    p.transport=old;p.thisMac=oldMac
    check(bad==0,"\(bad) key checks")
}
