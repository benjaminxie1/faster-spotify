import AppKit
import SwiftUI

/// Selecting, copying, dragging, the library's order, details of a playlist, the history and new episodes, against a small Spotify that can hold its answers or refuse.
func testLists(_ p:Player,_ view:NSView,_ shot:(String)->Void){
    let look=delegate.w.appearance,old=p.transport,oldMac=p.thisMac,song0=p.now,w=delegate.w!,was=w.frame,k=p.picks,side=p.library;var bad=[String]()
    func want(_ ok:Bool,_ why:@autoclosure ()->String,_ line:Int=#line){if !ok {bad.append("\(line): "+why())}}
    func rest(_ t:Double=0.08){RunLoop.main.run(until:Date()+t)}
    /// A dialog alone, dark and light.
    func sheet<V:View>(_ v:V,_ name:String){
        for (look,pre) in [(NSAppearance.Name.darkAqua,""),(.aqua,"light-")] {
            let h=NSHostingView(rootView:v);h.appearance=NSAppearance(named:look);h.frame=NSRect(origin:.zero,size:h.fittingSize);let back=NSWindow(contentRect:h.frame,styleMask:.borderless,backing:.buffered,defer:true);back.isReleasedWhenClosed=false;back.appearance=h.appearance;back.contentView=h;rest(0.2)
            let r=h.bitmapImageRepForCachingDisplay(in:h.bounds)!;h.cacheDisplay(in:h.bounds,to:r);try! r.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:FileManager.default.currentDirectoryPath+"/"+pre+name+".png"))
        }
    }
    let words=["Night Crossing","Blue Hour","Slow Motion","Tidal","Equinox","Open Roads","Solstice"]
    func id(_ n:Int)->String {String(format:"%022d",n)}   // as long as Spotify's, so it makes a link
    func song(_ key:String)->Object {
        let n=Int(key.filter(\.isNumber)) ?? 0
        return ["id":key,"name":"\(words[n%7]) \(n)","kind":"track","artists":[["name":["June Hollow","Meridian"][n%2],"id":"ar\(n%2)"]],"album":["name":"After Hours","id":"al1","artwork":"https://i.scdn.co/image/cover\(n%5)"],"duration_ms":(150+n%90)*1000]
    }
    var names=["mine":"Road trip","other":"Kitchen","long":"Everything","theirs":"Their mix"],about=[String:Object]()
    var followed=true,lists=[String:[String]](),saved=Set<String>(),log=[String](),refuse=[String:Int](),hold=false,waiting=[(Any,String,String)]()   // refuse: after so many that work
    func row(_ i:String)->Object {["id":i,"name":names[i] ?? i,"kind":"playlist","owner":[i=="theirs" ? "Ola":"Ben"],"own":i != "theirs","mine":i != "theirs","detail":"Songs for <a href=\"spotify:playlist:\(id(9))\">the road</a> &amp; more at https://example.com/a?b=1"].merging(about[i] ?? [:]){$1}}
    func serve(_ n:Any,_ op:String,_ value:String){
        if let left=refuse[op] {if left==0 {p.receive(["id":n,"error":"Spotify said no"]);return};refuse[op]=left-1}
        let v=value.split(separator:":",maxSplits:op=="plEdit" ? 1:9).map(String.init);var d:Any=NSNull()
        func many(_ s:String,_ most:Int)->[String] {let a=s.split(separator:",").map(String.init);want(a.count<=most,"\(op) with \(a.count) songs");return a}
        switch op {
        case "playlist","liked":
            let all=op=="liked" ? saved.sorted():lists[v[0]] ?? [],at=Int(v.last!)!
            d=["more":all.count>at+50,"total":all.count,"items":all.enumerated().dropFirst(at).prefix(50).map{song($1).merging(["position":$0]){$1}}] as Object
        case "saved":d=["saved":many(value,40).map{saved.contains($0)}] as Object
        case "like":saved.formUnion(many(value,40))
        case "unlike":saved.subtract(many(value,40))
        case "plAdd":let s=many(v[1],100);if v.count>2 {lists[v[0]]!.insert(contentsOf:s,at:Int(v[2])!)} else {lists[v[0]]!+=s}
        case "plRemove":let s=Set(many(v[1],100));lists[v[0]]!.removeAll{s.contains($0)}
        case "plMove":
            let a=Int(v[1])!,b=Int(v[2])!,s=many(v[3],50)
            want(Array(lists[v[0]]![a..<a+s.count])==s,"moves the wrong songs: \(value)")
            lists[v[0]]!.removeSubrange(a..<a+s.count);lists[v[0]]!.insert(contentsOf:s,at:b>a ? b-s.count:b)
        case "plCreate":names["new"]=value;lists["new"]=[];d=row("new")
        case "plEdit":
            let new=try! JSONSerialization.jsonObject(with:Data(v[1].utf8)) as! Object
            if let n=new["name"] as? String {names[v[0]]=n};if let t=new["description"] {about[v[0],default:[:]]["detail"]=t};if let b=new["public"] {about[v[0],default:[:]]["public"]=b}
        case "about":d=row(value)
        case "lists":d=["mine","other","long","theirs"].filter{$0 != "theirs" || followed}.map(row)
        case "follow":followed=true
        case "unfollow":followed=false
        case "album":d=["more":false,"items":(200..<212).map{song(id($0))},"album":["id":v[0],"name":"After Hours","kind":"album","date":"2026-10-05","artists":[["name":"Meridian","id":"ar1"]],"artwork":"https://i.scdn.co/image/cover1"]] as Object
        case "albums":d=["more":value=="0","items":(value=="0" ? 0..<50:50..<60).map{["id":"al\($0)","name":"Album \(99-$0)","kind":"album","added_at":"2026-01-\(10+$0%15)T00:00:00Z"]}] as Object
        case "contexts":d=["playlist:other":900,"playlist:mine":500,"album:al5":300]
        case "show":d=["more":false,"items":[["id":"ep1","name":"The baker","kind":"episode","duration_ms":60000]],"show":["id":v[0],"name":"Night Shift","kind":"show"]] as Object
        case "recent","shows","search":d=[Object]()
        default:break
        }
        p.receive(["id":n,"data":d])
    }
    p.transport={
        let m=try! JSONSerialization.jsonObject(with:$0) as! Object,op=m["op"] as! String,v=m["value"] as! String
        log.append(op+" "+v)
        if hold {waiting.append((m["id"]!,op,v))} else {serve(m["id"]!,op,v)}
    }
    func release(){while !waiting.isEmpty {let x=waiting.removeFirst();serve(x.0,x.1,x.2)}}
    func ops(_ s:String)->[String] {log.filter{$0.hasPrefix(s)}}
    func keys()->[Int] {p.rows.map{Int($0.key)!}}
    func at(_ l:String)->[Int] {lists[l]!.map{Int($0)!}}
    func open(_ l:String){
        hold=false;release();rest(0.05);refuse=[:];p.order.clear();p.order.forgetAll();p.pages=p.pages.filter{!$0.key.hasPrefix("playlist")}
        lists=["mine":(0..<8).map(id),"other":[2,50].map(id),"long":(0..<230).map(id),"theirs":(20..<26).map(id),"new":[]];p.query="";p.showQueue=false
        p.navigate("playlist",Song(row(l)));rest(0.05);log=[]
    }
    func hit(_ i:Int,_ f:NSEvent.ModifierFlags=[]){k.flags={f};k.click(i);k.flags={[]}}
    p.canEdit=true;let e=p.edit!;e.lookAfter=0;e.settle=0.02;p.thisMac=false;p.message="";clipboard.clearContents()
    side.clear();side.load(force:true)

    // Choosing
    open("mine");hit(2,.command);want(!k.many && p.selected==2,"⌘-click without a first click picked the top row too");hit(4,.command);hit(6,.command);want(k.rows==[2,4,6],"⌘-click: \(k.rows)")
    hit(4,.command);want(k.rows==[2,6],"⌘-click again takes it out: \(k.rows)");hit(1);hit(4,.shift);want(k.rows==[1,2,3,4],"⇧-click: \(k.rows)");hit(2,.shift);want(k.rows==[1,2],"⇧-click back: \(k.rows)")
    hit(6,.command);hit(7,[.command,.shift]);want(k.rows==[1,2,6,7],"⇧⌘-click adds: \(k.rows)");hit(3);want(!k.many && k.rows==[3],"a plain click ends it")
    for _ in 0..<2 {k.extend(1)};want(k.rows==[3,4,5],"⇧↓: \(k.rows)");for _ in 0..<3 {k.extend(-1)};want(k.rows==[2,3] && p.selected==2,"⇧↑ past the start: \(k.rows)");_=p.move(0,1);want(!k.many && p.selected==3,"an arrow key ends it")
    k.all();want(k.count==8,"⌘A: \(k.count)");p.navigate("liked");want(!k.many,"another page kept the selection");p.history(-1);want(!k.many,"coming back brought it along")
    open("long");p.order.press(.title);rest();want(p.rows.count==230,"\(p.rows.count) rows");hit(3);hit(6,.shift);let four=Set(k.songs.map{$0.key});p.order.press(.title);want(Set(k.songs.map{$0.key})==four,"sorting lost the selection")
    p.order.openFind();p.order.search("tidal");k.all();want(k.count==p.rows.count && k.count==33,"⌘A in a search: \(k.count)");p.order.closeFind()
    // The keys, and who gets them
    func key(_ c:String,_ f:NSEvent.ModifierFlags,_ code:UInt16=0)->NSEvent {NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:f,timestamp:0,windowNumber:w.windowNumber,context:nil,characters:c,charactersIgnoringModifiers:c,isARepeat:false,keyCode:code)!}
    open("mine");w.makeFirstResponder(nil);hit(1);want(k.key(key("\u{F701}",[.shift,.function,.numericPad],125)) && k.rows==[1,2],"the ⇧↓ key: \(k.rows)");want(k.key(key("\u{1b}",[],53)) && !k.many,"Esc ends the selection");want(!k.key(key("\u{1b}",[],53)),"the next Esc hides the window")
    for s in ["selectAll:","copy:","cut:","paste:"] {let t=NSApp.target(forAction:NSSelectorFromString(s),to:nil,from:nil);want((t as AnyObject?)===delegate || t==nil && !NSApp.isActive,"\(s) goes to \(String(describing:t))")}
    let menu=NSApp.mainMenu!.item(withTitle:"Edit")!.submenu!
    func can(_ t:String)->Bool {delegate.validateMenuItem(menu.item(withTitle:t)!)}
    want(can("Cut") && can("Copy") && can("Paste") && can("Select All"),"the Edit menu in an own playlist")
    delegate.focus();rest();if let t=w.firstResponder as? NSTextView {
        t.string="";want(k.key(key("a",.command)) && k.count==8,"⌘A in an empty search field");want(!k.key(key("v",.command)),"⌘V in the search field is for a link")
        t.string="abc";want(!k.key(key("a",.command)) && !k.key(key("x",.command)),"the field keeps its keys while it holds text");t.string=""
    }
    w.makeFirstResponder(nil)

    // Links: copy, cut, paste
    open("mine");hit(1);hit(3,.shift);k.copy();let text=clipboard.string(forType:.string) ?? "";want(text==(1...3).map{"https://open.spotify.com/track/"+id($0)}.joined(separator:"\n"),"copied \(text)")
    open("other");k.paste();rest();want(at("other")==[2,50] && k.ask?.there==[id(2)] && log.allSatisfy{!$0.hasPrefix("plAdd")},"songs already there were added without asking: \(at("other"))");sheet(AskAdd(p:p,a:k.ask!),"lists-ask")
    k.answer(false);rest();want(at("other")==[2,50,1,3] && keys()==at("other"),"only the others: \(at("other")), on screen \(keys())");want(e.canUndo,"no undo for a paste");e.undoRemove();rest();want(at("other")==[2,50],"undo of a paste: \(at("other"))")
    k.paste();k.answer(true);rest();want(at("other")==[2,50,1,2,3] && !e.canUndo,"added anyway, and Undo would take the old one along: \(at("other"))")
    clipboard.clearContents();clipboard.setString("https://open.spotify.com/album/\(id(7)) hello\nspotify:track:\(id(60))  https://open.spotify.com/intl-de/track/\(id(61))?si=1",forType:.string);k.paste();rest();want(at("other").suffix(2)==[60,61],"links that are no songs are skipped: \(at("other"))")
    clipboard.clearContents();clipboard.setString("nothing",forType:.string);k.paste();want(p.message.contains("no song links"),"nothing to paste: \(p.message)")
    open("theirs");log=[];clipboard.setString(text,forType:.string);hit(0);hit(1,.shift);k.paste();k.cut();want(ops("pl").filter{$0.hasPrefix("plA") || $0.hasPrefix("plR")}.isEmpty && !can("Cut") && !can("Paste") && can("Copy"),"changed someone else's playlist: \(log)")
    open("mine");hit(1);hit(3,.shift);hit(6,.command);k.cut();want(at("mine")==[0,4,5,7] && keys()==[0,4,5,7] && ops("plRemove").count==1 && clipboard.string(forType:.string)?.split(separator:"\n").count==4,"cut: \(at("mine")) \(ops("plRemove"))");want(p.message=="Removed 4 songs","says \(p.message)")
    rest();e.undoRemove();rest();want(at("mine")==Array(0..<8) && keys()==Array(0..<8) && ops("plAdd").count==2,"undo puts runs back: \(at("mine")) \(ops("plAdd"))");want(e.canRedo,"no redo");e.redoRemove();rest();want(at("mine")==[0,4,5,7],"redo")
    // 230 songs at once, in requests of 100, and nothing is lost when Spotify stops halfway
    open("long");p.order.press(.artist);rest();k.all();log=[];k.remove();rest();want(at("long").isEmpty && ops("plRemove").count==3,"removed all: \(at("long").count) left in \(ops("plRemove").count) requests");e.undoRemove();rest();want(at("long")==Array(0..<230),"undo of 230 songs")
    open("long");p.order.press(.artist);rest();k.all();refuse=["plRemove":1];k.remove();want(at("long").count==130 && p.rows.count==130 && p.message.contains("Only some of the songs were removed"),"half a removal: \(at("long").count) left, \(p.rows.count) shown, \(p.message)")
    refuse=[:];want(e.canUndo,"no undo for half a removal");e.undoRemove();want(at("long").count==130 && e.canUndo,"an early press lost the offer");rest(0.2);e.undoRemove();rest();want(at("long")==Array(0..<230),"undo of half a removal: \(at("long").count)")
    k.all();k.remove();refuse=["plAdd":1];e.undoRemove();want(at("long").count==100 && p.rows.count==100 && p.message.contains("Only some of the songs were put back"),"half an undo: \(at("long").count), \(p.message)");refuse=[:];rest();want(e.canUndo,"an undo that failed can't be tried again");e.undoRemove();rest();want(at("long")==Array(0..<230),"the rest of an undo: \(at("long").count)")
    // Copies of a song on other pages go too and come back where they were
    open("long");lists["long"]![120]=id(3);lists["long"]![121]=id(4);let copies=at("long");hit(3);hit(4,.shift);k.remove();rest();want(at("long").count==226,"copies stayed: \(at("long").count)");e.undoRemove();rest();want(at("long")==copies,"copies came back elsewhere")
    // Changed on a phone since it was sorted
    open("long");p.order.press(.title);rest();let chosen=p.rows.prefix(5).map{$0.key};lists["long"]!.insert(id(900),at:0);p.order.at=Date(timeIntervalSinceNow:-90);hit(0);hit(4,.shift);k.remove();want(at("long").count==231 && p.message.contains("changed somewhere else"),"removed \(chosen) by old places");rest()
    // Many to another playlist, and a refusal halfway
    open("long");p.order.press(.title);rest();k.all();let other=Song(row("other"))!;k.add(k.songs,to:other);k.answer(false);rest();want(at("other").count==230,"\(at("other").count) in the other playlist")
    lists["other"]=[];refuse=["plAdd":2];k.add(k.songs,to:other);want(at("other").count==200 && p.message.contains("Only 200 songs"),"half an addition: \(at("other").count) \(p.message)");refuse=[:];e.undoRemove();want(at("other").isEmpty,"undo of half an addition")
    hold=true;k.add(k.songs,to:other);want(e.saving,"quitting would not wait");release();hold=false;rest()
    // A new playlist from a selection
    open("mine");hit(0);hit(2,.shift);k.newList();want(e.creating != nil && e.others.count==2,"new playlist");e.create("Fresh");rest();want(at("new")==[0,1,2],"went into the new playlist: \(at("new"))")
    // Likes, 40 a request
    saved=[];e.forgetLikes();open("long");p.order.press(.title);rest();k.all();log=[];k.like(true);rest();want(saved.count==230 && ops("like").count==6,"liked \(saved.count) in \(ops("like").count)")
    refuse=["unlike":1];k.like(false);want(saved.count==190 && p.rows.filter{e.liked($0.key)}.count==190 && p.message=="Spotify said no","half of an unlike: \(saved.count)");refuse=[:];rest()
    // The queue, in order
    open("mine");hit(5);hit(3,.shift);log=[];k.queue();want(ops("add").map{Int($0.dropFirst(4))!}==[3,4,5] && p.message=="Added 3 songs to the queue","queued \(ops("add")) \(p.message)")

    // Moving several: every set of rows to every place, checked against the plain answer
    for set in [[0,1],[1,3],[0,2,7],[5,6,7],[2,3,4,6]] {for to in [0,1,3,4,8] {
        open("mine");let all=Array(0..<8),moved=all.filter{set.contains($0)},good=all.filter{$0<to && !set.contains($0)}+moved+all.filter{$0>=to && !set.contains($0)}
        e.moveAll(set,to:to);want(at("mine")==good && keys()==good,"\(set) to \(to): \(at("mine")), on screen \(keys()), not \(good)")
    }}
    open("mine");refuse=["plMove":1];e.moveAll([1,3,5],to:8);rest();want(keys()==at("mine") && p.message=="Spotify said no","a refused move: \(keys()) and \(at("mine"))")

    // Real drags: the selection inside the list, to the sidebar, and an album. All of the sidebar fits, so nothing scrolls it.
    w.setFrame(NSRect(x:was.minX,y:was.minY,width:was.width,height:940),display:true);rest(0.2)
    func views(_ v:NSView)->[NSView] {[v]+v.subviews.flatMap(views)}
    func list()->NSScrollView {views(w.contentView!).compactMap{$0 as? NSScrollView}.filter{$0.frame.width>300}.max{($0.documentView?.frame.height ?? 0)<($1.documentView?.frame.height ?? 0)}!}
    let high=w.contentView!.bounds.height
    func mouse(_ t:NSEvent.EventType,_ x:CGFloat,_ y:CGFloat,_ n:Int=1){w.sendEvent(NSEvent.mouseEvent(with:t,location:NSPoint(x:x,y:high-y),modifierFlags:.command,timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:w.windowNumber,context:nil,eventNumber:0,clickCount:n,pressure:1)!);rest(0.04)}
    /// Where row i is, from the window's top.
    func y(_ i:Int)->CGFloat {let d=list().documentView!,top=d.frame.height-CGFloat(p.rows.count)*Edit.rowHeight-Size.page;return high-d.convert(NSPoint(x:0,y:top+CGFloat(i)*Edit.rowHeight+28),to:nil).y}
    func down(){let l=list(),d=l.documentView!;l.contentView.scroll(to:NSPoint(x:0,y:max(0,d.frame.height-l.contentView.bounds.height)));l.reflectScrolledClipView(l.contentView);rest(0.1)}
    open("mine");side.filter="lists";rest(0.3);down();hit(5);hit(6,.shift)
    mouse(.leftMouseDown,500,y(5));mouse(.leftMouseDragged,500,y(5)-12);mouse(.leftMouseDragged,500,y(4)-26);want(p.carry.label.contains("1 more"),"the label says \(p.carry.label)");mouse(.leftMouseUp,500,y(4)-26);rest();want(at("mine")==[0,1,2,3,5,6,4,7],"two songs dragged: \(at("mine"))")
    var spots=[String:CGPoint]()   // the sidebar's rows: Liked Songs, Recently played, Local files, then playlists
    func find(){p.carry.lift(.songs([p.rows[0]]));for n in stride(from:CGFloat(150),to:high-100,by:14) {p.carry.move(CGPoint(x:100,y:n));rest(0.03);if let t=p.carry.target,spots[t]==nil {spots[t]=CGPoint(x:100,y:n+12)}};p.carry.cancel()}
    find();want(Set(spots.keys)==["liked","playlist:mine","playlist:other","playlist:long"] || Set(spots.keys).isSuperset(of:["liked","playlist:mine","playlist:other"]) && spots["playlist:theirs"]==nil,"places to drop: \(spots.keys)")
    if let to=spots["playlist:other"],let heart=spots["liked"] {
        down();hit(0);hit(1,.shift);rest()
        mouse(.leftMouseDown,500,y(6));mouse(.leftMouseDragged,490,y(6)-9);mouse(.leftMouseDragged,300,to.y);mouse(.leftMouseDragged,to.x,to.y);want(p.carry.target=="playlist:other" && e.drag.away,"over \(p.carry.target ?? "nothing")");shot("lists-drag")
        mouse(.leftMouseUp,to.x,to.y);rest();want(at("other").count==3 && !p.carry.on && at("mine")==[0,1,2,3,5,6,4,7],"one unselected song to a playlist: \(at("other")) \(at("mine"))")
        saved=[];e.forgetLikes();rest();mouse(.leftMouseDown,500,y(7));mouse(.leftMouseDragged,490,y(7)-9);mouse(.leftMouseDragged,heart.x,heart.y);mouse(.leftMouseUp,heart.x,heart.y);rest();want(saved.count==1,"a song dropped on Liked Songs: \(saved)")
        lists["other"]=[];p.carry.lift(.album(Song(["id":"al1","name":"After Hours","kind":"album"])!));p.carry.move(to);rest();want(p.carry.label=="After Hours","label");p.carry.drop();rest();want(at("other")==Array(200..<212),"an album: \(at("other"))")
        // Sorted, songs can't be moved but still be carried away
        p.order.press(.title);rest();down();p.message="";lists["other"]=[];mouse(.leftMouseDown,500,y(3));mouse(.leftMouseDragged,490,y(3)-9);mouse(.leftMouseDragged,to.x,to.y);want(p.message.isEmpty,"said \(p.message)");mouse(.leftMouseUp,to.x,to.y);rest();want(at("other").count==1,"carried from a sorted list");p.order.choose(nil);rest()
    }
    // Near an edge
    want(Carry.speed(200,400)==0 && Carry.speed(0,400) == -900 && Carry.speed(400,400)==900 && Carry.speed(36,400)<0 && Carry.speed(36,400) > -300,"speeds")
    open("long");rest(0.3);let l=list(),f=l.convert(l.bounds,to:nil),low=high-f.minY;p.carry.lift(.songs([p.rows[0]]));p.carry.move(CGPoint(x:500,y:low-4));rest(0.4);let went=l.contentView.bounds.minY
    want(went>150,"near the lower edge the list went to \(went)");p.carry.move(CGPoint(x:500,y:low-200));rest(0.1);let stood=l.contentView.bounds.minY;rest(0.2);want(l.contentView.bounds.minY==stood,"it went on scrolling in the middle");p.carry.move(CGPoint(x:500,y:low-4));p.carry.cancel();rest(0.1);let end=l.contentView.bounds.minY;rest(0.2);want(l.contentView.bounds.minY==end,"it went on after the drag")

    // The library's order
    let o=side.order,suite=UserDefaults(suiteName:"local.needle.liststest")!;suite.removePersistentDomain(forName:"local.needle.liststest");o.defaults=suite
    func shown()->[String] {o.rows(side.filter).map{$0.key}}
    p.source="";side.clear();side.load(force:true);want(shown()==["mine","other","long","theirs"],"Spotify's order: \(shown())");log=[]
    o.choose(.name,"lists");want(shown()==["long","other","mine","theirs"],"by name: \(shown())");o.choose(.recent,"lists");want(shown()==["other","mine","long","theirs"] && ops("contexts").count==1,"by last played: \(shown())")
    p.source="playlist:long";want(shown().first=="long","what starts playing now comes first: \(shown())");p.source=""
    let mix=side.rows["lists"]!;o.pin(mix[3],true);want(shown()==["theirs","long","other","mine"],"pinned: \(shown())");o.place(mix[0],by:"long",after:false);want(shown()==["theirs","mine","long","other"] && o.by("lists") == .own,"own order: \(shown())")
    o.only(true);want(shown()==["mine","long","other"],"only mine: \(shown())");o.only(false);o.pin(mix[1],true);o.place(mix[1],by:"theirs",after:false);want(shown()==["other","theirs","mine","long"],"pins in another order: \(shown())")
    side.rows["lists"]!.insert(Song(row("new"))!,at:2);want(shown()==["other","theirs","new","mine","long"],"a new playlist comes after the pins: \(shown())");o.choose(.name,"lists");o.choose(.own,"lists");want(shown().suffix(2)==["mine","long"],"the own order was lost: \(shown())")
    let again=SideOrder(side);again.defaults=suite;want(again.by("lists") == .own && again.pinned(mix[1]) && again.rows("lists").map{$0.key}==shown(),"a restart forgot the order")
    want(!o.choices("lists").contains(.added) && log.allSatisfy{["contexts","lists"].contains(String($0.split(separator:" ")[0]))},"the order changed something at Spotify: \(log)")
    rest(0.2);shot("lists-library")
    side.filter="albums";want(side.rows["albums"]!.count==50,"albums");o.choose(.added,"albums");want(side.rows["albums"]!.count==60 && o.rows("albums").first!.added>=o.rows("albums").last!.added,"all albums are needed to sort them: \(side.rows["albums"]!.count)");o.choose(.recent,"albums");want(shown().first=="al5","albums by last played: \(shown().prefix(3))")
    o.choose(.spotify,"albums");side.rows["albums"]=[];side.load(force:true);let moved=side.rows["albums"]![3];o.place(moved,by:"al0",after:false);want(shown().first=="al3" && shown().count==60 && shown().last=="al59","dragging an album before all were loaded: \(shown().count)")
    let sort=NSApp.mainMenu!.item(withTitle:"View")!.submenu!.item(withTitle:"Sort Library By")!.submenu!;want(delegate.validateMenuItem(sort.items[1]) && sort.items.contains{delegate.validateMenuItem($0) && $0.state == .on && $0.title=="My own order"},"the View menu")
    side.filter="lists";o.forget();want(suite.data(forKey:"library")==nil && shown()==side.rows["lists"]!.map{$0.key},"signing out keeps the order");o.defaults=nil;suite.removePersistentDomain(forName:"local.needle.liststest")
    // Playing from the sidebar
    side.load(force:true);saved=Set((0..<3).map(id));p.navigate("recent");p.pages=[:];log=[];p.playLiked();want(log==["liked 0","track "+(0..<3).map(id).joined(separator:",")] && p.source=="liked","Liked Songs from the sidebar: \(log)");log=[];p.playShow("sh1");want(log==["show sh1:0","episode ep1"] && p.source=="show:sh1","a podcast from the sidebar: \(log)")
    open("mine");rest(0.3)
    if let to=spots["playlist:other"] {
        let count=clicks;log=[];clicks={1};mouse(.leftMouseDown,to.x,to.y);mouse(.leftMouseUp,to.x,to.y);rest();want(p.playlist?.key=="other" && ops("list ").isEmpty,"one click opened \(p.playlist?.key ?? "-") \(log)")
        clicks={2};mouse(.leftMouseDown,to.x,to.y,2);mouse(.leftMouseUp,to.x,to.y,2);rest();want(ops("list other").count==1,"a double click played \(log)");clicks=count
        if let low=spots["playlist:long"],let top=spots["playlist:mine"] {   // a row dragged above another one
            let page=p.playlist?.key;mouse(.leftMouseDown,low.x,low.y);mouse(.leftMouseDragged,low.x,low.y-9);mouse(.leftMouseDragged,top.x,top.y+4);mouse(.leftMouseDragged,top.x,top.y);shot("lists-arrange");mouse(.leftMouseUp,top.x,top.y);rest()
            want(shown()==["long","mine","other","theirs"] && p.playlist?.key==page,"a playlist dragged up: \(shown())");o.forget();rest()
        }else{want(false,"no rows to drag: \(spots.keys)")}
    }

    // Details
    let blurb=Blurb.text("A &amp; B &#39;x&#x27; <b>bold</b> <a href=\"spotify:playlist:\(id(9))\">road</a> 1 < 2 https://example.com/a?b=1 <a href='javascript:alert(1)'>no</a> &bogus;")
    want(String(blurb.characters)=="A & B 'x' bold road 1 < 2 https://example.com/a?b=1 no &bogus;","description: \(String(blurb.characters))");want(blurb.runs.compactMap{$0.link?.absoluteString}==["https://open.spotify.com/playlist/"+id(9),"https://example.com/a?b=1"],"links: \(blurb.runs.compactMap{$0.link})")
    want(Blurb.safe("file:///etc/passwd")==nil && Blurb.safe("https://a@b.com")==nil && Blurb.safe("mailto:a@b.c")==nil && String(Blurb.text("").characters).isEmpty && String(Blurb.text("a < b & c").characters)=="a < b & c","odd text")
    let page=p.web.openPage;var web=[String]();p.web.openPage={web.append($0.absoluteString)};open("mine");p.openLink(URL(string:"https://example.com/a")!);want(web==["https://example.com/a"] && p.playlist?.key=="mine","a web link: \(web)")
    p.openLink(URL(string:"https://open.spotify.com/playlist/"+id(9))!);rest();want(p.playlist?.key==id(9) && web.count==1,"a Spotify link opened \(p.playlist?.key ?? "-")");p.web.openPage=page
    open("mine");hit(0);hit(1,.shift);rest(0.3);shot("lists-details");w.appearance=NSAppearance(named:.aqua);rest(0.3);shot("light-lists-details");p.navigate("history");rest(0.3);shot("light-lists-history");w.appearance=look;open("mine");log=[];let list0=p.playlist!;p.change(list0,name:"Road trip",detail:"New words",visible:true);rest()
    want(ops("plEdit").count==1 && !log[0].contains("name") && p.playlist?.detail=="New words" && p.playlist?.visible==true && side.rows["lists"]!.first?.detail=="New words","details: \(log) \(p.playlist?.detail ?? "")")
    refuse=["plEdit":0];p.change(p.playlist!,name:"X",detail:"",visible:false);want(p.playlist?.title=="Road trip" && p.playlist?.detail=="New words" && p.playlist?.visible==true && p.message=="Spotify said no","a refused change stayed");refuse=[:];log=[];p.change(p.playlist!,name:"Road trip ",detail:"New words",visible:nil);want(ops("plEdit").isEmpty,"sent nothing new")
    names["mine"]="From a phone";lists["mine"]!.append(id(77));let rows=p.rows.count;hold=true;p.refreshPage();want(p.rows.count==rows,"Refresh emptied the page");hold=false;release();rest();want(p.playlist?.title=="From a phone" && p.rows.count==rows+1,"Refresh: \(p.playlist?.title ?? "") \(p.rows.count)");refuse=["about":0];p.refreshPage();want(p.rows.count==rows+1 && p.message=="Spotify said no","a failed refresh");refuse=[:];names["mine"]="Road trip"
    side.load(force:true);let theirs=Song(row("theirs"))!,mineOne=Song(row("mine"))!;want(p.follows(theirs)==true && p.follows(mineOne)==nil,"what can be followed");hold=true;p.follow(theirs,false);want(p.follows(theirs)==false && log.last=="unfollow theirs","unfollow: \(log.last ?? "")");hold=false;release();want(e.canUndo,"no undo for unfollowing");log=[];e.undoRemove();want(log.first=="follow theirs","undo: \(log)")
    refuse=["unfollow":0];side.load(force:true);p.follow(theirs,false);want(p.follows(theirs)==true,"a refused unfollow stayed");refuse=[:]
    p.copyWords(CopyWords.all[2].text(Song(song(id(1)))!));want(clipboard.string(forType:.string)=="Meridian - Blue Hour 1","copied \(clipboard.string(forType:.string) ?? "")")
    func date(_ s:String)->String {Song(["id":"a","name":"A","kind":"album","date":s])!.released}
    want(date("2026-10-05")=="Oct 5, 2026" && date("2026-10").contains("Oct") && !date("2026-10").contains("1,") && date("1969")=="1969" && date("")=="","dates: \(date("2026-10-05")), \(date("2026-10")), \(date("1969"))")
    p.navigate("album",Song(["id":"al1","name":"After Hours","kind":"album"]));rest(0.3);want(p.playlist?.year=="2026","the album's year: \(p.playlist?.date ?? "-")");shot("lists-album");p.bigCover=p.playlist;rest(0.3);shot("lists-cover");p.bigCover=nil
    sheet(EditDetails(p:p,s:list0),"lists-edit")

    // The history of this Mac
    let folder=FileManager.default.temporaryDirectory.appendingPathComponent("needle-history-\(UUID().uuidString)"),d=p.diary;d.file=folder.appendingPathComponent("history.jsonl")
    func plays(_ i:Int,_ at:Int=0){p.receive(["event":"state","data":["item":song(id(i)),"is_playing":true,"progress_ms":at*1000] as Object])}
    plays(1,40);d.check();want(!FileManager.default.fileExists(atPath:folder.path),"kept something while it was off");p.navigate("history");rest(0.2);want(p.rows.isEmpty,"rows while off");shot("lists-history-off")
    d.turn(true);plays(2);d.check();want(p.pages["history:0"]?.rows.isEmpty ?? true,"");p.clock.set(31);d.check();d.check();p.load(force:true);want(p.rows.map{$0.key}==[id(2)],"after 31 seconds: \(p.rows.map{$0.key})")
    plays(3);p.clock.set(10);d.check();plays(4,35);d.check();p.load(force:true);want(p.rows.map{$0.key}==[id(4),id(2)] && p.rows[0].artist=="Meridian" || p.rows[0].artist=="June Hollow","a skipped song counts: \(p.rows.map{$0.key})")
    let mode=(try? FileManager.default.attributesOfItem(atPath:d.file!.path))?[.posixPermissions] as? Int;want(mode==0o600,"others can read it: \(mode ?? 0)")
    for i in 0..<120 {d.add(Song(song(id(i)))!,at:Date(timeIntervalSinceNow:Double(i-120)*3600*6))};p.load(force:true);want(p.rows.count==50 && p.more && p.parts.count>1 && p.parts.reduce(0){$0+$1.count}==50,"pages and days: \(p.rows.count) \(p.parts.count)");rest(0.3);shot("lists-history")
    p.offset=100;p.load();want(p.rows.count==22 && !p.more,"the last page: \(p.rows.count)");p.offset=0
    d.limit=1000;d.add(Song(song(id(5)))!);p.load(force:true);want(p.rows[0].key==id(5),"after the oldest went");d.limit=8_000_000
    d.turn(false);want(p.rows.count==50,"turning it off threw it away");d.clear();want(p.rows.isEmpty && !FileManager.default.fileExists(atPath:d.file!.path),"cleared");d.file=nil;try? FileManager.default.removeItem(at:folder)

    w.setFrame(was,display:true);p.canEdit=false;rest();p.transport=old;p.thisMac=oldMac;p.now=song0;side.clear();p.pages=[:];p.back=[];p.forwardStack=[];p.playlist=nil;p.query="";p.tab="recent";p.offset=0;p.message="";p.source="";p.load()
    check(bad.isEmpty,"lists\n - "+bad.joined(separator:"\n - "))
}
