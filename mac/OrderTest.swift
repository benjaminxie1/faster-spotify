import AppKit
import SwiftUI

/// Sorting, searching, columns, links and Redo, against a small Spotify that can hold its answers or refuse.
func testOrder(_ p:Player,_ view:NSView,_ capture:(String)->Void){
    p.canEdit=true
    let old=p.transport,o=p.order,w=delegate.w!,was=w.frame,e=p.edit!;var bad=[String]()
    func want(_ ok:Bool,_ why:@autoclosure ()->String,_ line:Int=#line){if !ok {bad.append("\(line): "+why())}}
    func rest(_ t:Double=0.06){RunLoop.main.run(until:Date()+t)}
    // Sorting on its own
    func song(_ id:String,_ t:String,_ a:String="A",_ b:String="B",_ s:Int=100,_ at:String="",_ by:String="")->Object {
        ["id":id,"name":t,"kind":"track","artists":[["name":a,"id":a.filter(\.isLetter)]],"album":["name":b,"id":b.filter(\.isLetter)],"duration_ms":s*1000,"added_at":at,"added_by":by]
    }
    func order(_ s:[Object],_ by:Order.By,_ up:Bool=true)->String {
        var f=Folded();f.add(s.compactMap(Song.init));return f.sorted(Array(0..<Int32(f.count)),Order.Sort(by,up)).map{s[Int($0)]["id"] as! String}.joined()
    }
    let few=[song("a","Zebra","Bo","Two",300,"2024-02-29T10:00:00Z"),song("b","élan","ann","Two",100,"2023-01-01T00:00:00Z"),song("c","Elan vital","Ann","One",200,"2025-01-01T00:00:00Z"),song("d","apple","bo","Two",100,"1970-01-01T00:00:00Z"),song("e","APPLE","Cy","One",250)]
    want(order(few,.title)=="debca","titles, capitals and accents aside: \(order(few,.title))");want(order(few,.title,false)=="acbde","backwards, equal titles as in the list: \(order(few,.title,false))")
    want(order(few,.artist)=="cbade","an artist's albums together: \(order(few,.artist))");want(order(few,.album)=="ceabd" && order(few,.length)=="bdcea" && order(few,.added)=="debac","album \(order(few,.album)), length \(order(few,.length)), date \(order(few,.added))")
    want(order([song("a","Abcdefghij2"),song("b","Abcdefghij1"),song("c","Abcdefgh")],.title)=="cba","titles that differ late")
    want(order([],.title)=="" && order([song("a","","","")],.artist)=="a","nothing to sort")
    var many=(0..<3000).map{i in song("\(i)","\(["ß","Ω","Ab","aB","Zz","é"][i*7%6])\(i*7919%997)")};many.append(song("x","日本"))
    var f=Folded();f.add(many.compactMap(Song.init));let all=Array(0..<Int32(f.count)),done=f.sorted(all,Order.Sort(.title))
    func plain(_ i:Int32)->[UInt8] {var b=[UInt8]();Folded.fold(many[Int(i)]["name"] as! String,into:&b);return b}
    want(Set(done)==Set(all) && zip(done,done.dropFirst()).allSatisfy{let a=plain($0),b=plain($1);return a==b ? $0<$1:a.lexicographicallyPrecedes(b)},"3,001 songs in order")
    want(when("2024-02-29T10:00:01Z")==1709200801 && when("1970-01-01T00:00:00Z")==0 && when("soon")==0 && when(nil)==0 && when("2026-13-01T00:00:00Z")==0,"reading dates")
    let day=when("2026-10-26T12:00:00Z"),now=Date(timeIntervalSince1970:Double(day))
    want(addedText(day,now:now)=="Today" && addedText(day-86400,now:now)=="Yesterday" && addedText(day-5*86400,now:now)=="5 days ago" && addedText(day-90*86400,now:now).contains("2026") && addedText(0)=="","dates in words")

    // A list of 230 songs. Every third is gone or a podcast on the real Spotify's page: here number 7.
    var lists=[String:[Object]](),log=[String](),hold=false,waiting=[(Any,String,String)](),refuse=Set<String>(),most=0
    var all0=[String:Object]()
    func make(_ n:Int,_ who:[String]=["Ben"])->[Object] {(0..<n).map{i in
        song("s\(i)",["River","Aurora","glass","Été","Night Drive","Mono"][i*5%6]+" \(i*37%n)",["Meridian","June Hollow","Ellis Park"][i%3],["After Hours","First Light"][i%2],120+i*53%240,"20\(10+i%15)-0\(1+i%9)-11T08:00:00Z",who[i%who.count])}}
    func ids(_ l:String)->[String] {lists[l]!.map{$0["id"] as! String}}
    func serve(_ id:Any,_ op:String,_ value:String){
        let v=value.split(separator:":").map(String.init)
        if refuse.contains(op) || refuse.contains(op+" "+value) {p.receive(["id":id,"error":"Spotify said no"]);return}
        var d:Any=NSNull()
        switch op {
        case "playlist","liked":
            let l=lists[op=="liked" ? op:v[0]] ?? [],at=Int(v.last!)!
            d=["more":l.count>at+50,"total":l.count,"items":l.enumerated().dropFirst(at).prefix(50).filter{$1["id"] as! String != "s7"}.map{i,s in op=="liked" ? s:s.merging(["position":i]){$1}}] as Object
        case "saved":let ids=value.split(separator:",");want(ids.count<=40,"asked about \(ids.count)");d=["saved":ids.map{k in lists["liked"]!.contains{$0["id"] as! String==String(k)}}] as Object
        case "plMove":let a=Int(v[1])!,b=Int(v[2])!;want(ids(v[0])[a]==v[3],"moves the wrong song");let s=lists[v[0]]!.remove(at:a);lists[v[0]]!.insert(s,at:b>a ? b-1:b)
        case "plRemove":lists[v[0]]!.removeAll{$0["id"] as! String==v[1]}
        case "plAdd":lists[v[0]]!.insert(contentsOf:v[1].split(separator:",").map{all0[String($0)]!},at:v.count>2 ? Int(v[2])!:lists[v[0]]!.count)
        case "about":d=["id":value,"name":"Found it","kind":"playlist","owner":["Ola"]] as Object
        case "album":d=["more":false,"items":make(3),"album":["id":v[0],"name":"Linked","kind":"album"]] as Object
        case "lists","albums","search","recent":d=[Object]()
        default:break
        }
        p.receive(["id":id,"data":d])
    }
    p.transport={
        let m=try! JSONSerialization.jsonObject(with:$0) as! Object,op=m["op"] as! String,v=m["value"] as! String
        log.append(op+" "+v)
        if hold {waiting.append((m["id"]!,op,v));most=max(most,waiting.filter{$0.1=="playlist" || $0.1=="liked"}.count)} else {serve(m["id"]!,op,v)}
    }
    func release(_ n:Int=1000){for _ in 0..<n where !waiting.isEmpty {let x=waiting.removeFirst();serve(x.0,x.1,x.2)}}
    func asked(_ op:String)->[String] {log.filter{$0.hasPrefix(op+" ")}}
    func titles()->[String] {p.rows.map{$0.title}}
    func low(_ s:[String])->Bool {let b=s.map{t->[UInt8] in var b=[UInt8]();Folded.fold(t,into:&b);return b};return zip(b,b.dropFirst()).allSatisfy{!$1.lexicographicallyPrecedes($0)}}
    func list(_ id:String,own:Bool=true,mine:Bool=true)->Song {Song(["id":id,"name":"Long drive","kind":"playlist","owner":["Ben"],"own":own,"mine":mine])!}
    func open(_ id:String,own:Bool=true,mine:Bool=true){hold=false;release();rest(0.03);refuse=[];log=[];p.showQueue=false;p.query="";p.navigate("playlist",list(id,own:own,mine:mine))}
    func fresh(){for s in make(230) {all0[s["id"] as! String]=s};hold=false;release();o.clear();o.forgetAll();p.pages=[:];lists=["long":make(230),"short":make(6),"ours":make(12,["Ben","Ola"]),"liked":make(120),"none":[]]}
    e.lookAfter=0;e.settle=0.02;p.thisMac=false;fresh()

    // Three clicks on a heading
    open("long");let first=titles();want(p.rows.count==49 && p.more && !o.on && asked("playlist").count==1,"nothing extra is read before sorting: \(log)")
    hold=true;o.press(.title);want(o.on && p.rows.count==49 && low(titles()) && !p.busy,"what is here is sorted at once");want(o.progress==nil,"progress before the first answer")
    release(1);want(o.progress==Order.Progress(have:50,all:230),"progress \(String(describing:o.progress))");rest();capture("sort-loading")
    let part=titles();release(1);want(titles()==part,"rows jumped during loading");want(waiting.filter{$0.1=="playlist"}.count<=2 && most<=2,"\(most) requests at once: \(waiting.map{$0.1+" "+$0.2})")
    e.remove(0);want(p.message.contains("Wait until") && asked("plRemove").isEmpty,"removed before all was loaded: \(p.message)")
    while !waiting.isEmpty {release()};hold=false
    want(p.rows.count==229 && low(titles()) && o.progress==nil && !p.more && p.offset==0,"the whole list, sorted: \(p.rows.count)");want(asked("playlist").count<=6,"pages read: \(asked("playlist"))")
    rest();capture("sort-title");let n=log.count
    o.press(.title);want(low(titles().reversed()) && o.sort?.up==false,"second click");o.press(.artist);want(o.sort==Order.Sort(.artist) && low(p.rows.map{$0.artist}),"another heading");want(log.dropFirst(n).filter{$0.hasPrefix("playlist")}.isEmpty,"read again for another order")
    o.press(.artist);o.press(.artist);want(o.sort==nil && !o.on && titles()==first && p.more,"third click gives the list back: \(p.rows.count)");want(asked("playlist").count<=6,"the first page was read again")
    // Kept for each list
    o.press(.length);p.navigate("playlist",list("short"));want(o.sort==nil && p.rows.count==6,"another list has its own order");o.press(.album);p.history(-1);want(o.sort==Order.Sort(.length) && p.rows.count==229,"back to the first: \(p.rows.count)")
    let suite=UserDefaults(suiteName:"local.needle.ordertest")!;suite.removePersistentDomain(forName:"local.needle.ordertest");o.defaults=suite;o.press(.length)
    want(suite.dictionary(forKey:"sorts") as? [String:String]==["playlist:long":"-length","playlist:short":"album"],"saved: \(suite.dictionary(forKey:"sorts") ?? [:])")
    let again=Order(p);again.defaults=suite;_=again.takes("playlist");want(again.sort==Order.Sort(.length,false),"the choice survives a restart");o.forgetAll();want(suite.dictionary(forKey:"sorts")==nil,"signing out forgets it");o.defaults=nil;suite.removePersistentDomain(forName:"local.needle.ordertest")
    // Playing: what is shown, in that order
    fresh();open("long");o.press(.title);p.play(3);want(asked("track").last=="track "+p.rows[3..<203].map{$0.key}.joined(separator:","),"plays on from there");want(p.source=="playlist:long","source \(p.source)")
    p.playPage?();want(asked("list").isEmpty && asked("track").last!.hasPrefix("track "+p.rows[0].key+","),"the play button starts the shown order")
    // Moving is off, and says why. Removing takes the right song and every copy, and Undo puts them back where they were
    lists["long"]![200]["id"]="s4";fresh();lists["long"]![200]=lists["long"]![4];open("long");o.press(.title)
    p.selected=5;e.nudge(5,1);want(p.message.contains("off while the list is sorted") && asked("plMove").isEmpty,"moved: \(p.message)");let note=p.notice
    e.dragged(from:20,to:200);e.dragged(from:20,to:210);want(e.drag.from==nil && p.notice==note,"dragging repeats the message");capture("sort-moving")
    let before=ids("long"),shown=p.rows,i=p.rows.firstIndex{$0.key=="s4"}!,third=p.rows.first{$0.key=="s50"}!
    e.remove(i);want(!ids("long").contains("s4") && ids("long").count==228 && p.rows.count==227 && low(titles()) && p.message.hasPrefix("Removed all 2"),"removed from a sorted list: \(p.message) \(p.rows.count)")
    want(p.rows.first{$0.key=="s50"}!.place==third.place!-1,"later songs moved up a place");rest();capture("sort-undo")
    want(asked("playlist").count<=6,"read it all again after a change: \(asked("playlist").count)")
    want(!e.canRedo,"Redo before Undo");e.undoRemove();want(ids("long")==before && p.rows==shown,"undo in a sorted list: \(asked("plAdd"))");want(e.canRedo && !e.canUndo,"no Redo after Undo");rest();capture("redo")
    e.redoRemove();want(!ids("long").contains("s4") && p.rows.count==227 && e.canUndo && !e.canRedo,"redo");e.undoRemove();want(ids("long")==before,"undo after redo")
    log=[];e.move(1,to:4);want(p.rows==shown && ids("long")==before && asked("plMove").isEmpty && p.message.contains("Moving songs is off"),"moved in a sorted list: \(p.message)")
    refuse=["plRemove"];e.remove(i);want(p.rows==shown && p.message=="Spotify said no" && !o.sure,"a refused removal");refuse=[];rest(0.1);want(o.sure && p.rows==shown,"reads the list again after a refusal")
    // Changed on a phone since it was read
    fresh();open("long");o.press(.title);let place=p.rows.firstIndex{$0.key=="s60"}!;lists["long"]!.insert(song("phone","Phone"),at:0);o.at=Date(timeIntervalSinceNow:-90);let phone=ids("long")
    e.remove(place);want(ids("long")==phone && p.message.contains("changed somewhere else"),"removed by an old place: \(p.message)");rest(0.1);want(o.sure && p.rows.count==230 && p.rows.contains{$0.key=="phone"},"not read again: \(p.rows.count)")
    o.at=Date(timeIntervalSinceNow:-90);log=[];e.remove(p.rows.firstIndex{$0.key=="s60"}!);want(asked("playlist")==["playlist long:61"] && !ids("long").contains("s60"),"one look before removing: \(asked("playlist"))");e.undoRemove();want(ids("long")==phone,"undo after that look")
    // Two removals at once, the first still on its way; then Undo; then back to the usual order, where moving works again
    fresh();open("long");o.press(.album);let full=ids("long"),one=p.rows[10],two=p.rows[150];hold=true;e.remove(10);e.remove(p.rows.firstIndex{$0.key==two.key}!);e.undoRemove();hold=false;while !waiting.isEmpty {release()}
    want(ids("long")==full.filter{$0 != one.key},"two removals and one Undo: \(ids("long").count)");want(Set(p.rows.map{$0.key})==Set(ids("long")).subtracting(["s7"]) && o.songs.allSatisfy{ids("long")[$0.place!]==$0.key},"places on screen are not Spotify's")
    hold=true;e.remove(0);o.press(.album);o.press(.album);want(o.sort != nil && p.message.contains("Still saving"),"the list was swapped during a change");while !waiting.isEmpty {release()};hold=false;rest()
    o.choose(nil);let start=ids("long");e.move(1,to:4);want(ids("long")==[start[0],start[2],start[3],start[1]]+start[4...] && asked("plMove").count==1,"moving after sorting: \(p.message)");rest()
    do {
    // A menu stays on the song it was opened on, whatever the list does under it
    func menu(_ i:Int)->RowMenu {let s=p.rows[i];return RowMenu(r:RowEdit(e:e,liked:e.liked(s.key),own:e.own,lists:e.listsVersion,list:p.playlist?.key ?? ""),i:i,s:s)}
    func gone(_ was:[String])->[String] {was.filter{!ids("long").contains($0)}}
    func right()->Bool {o.songs.allSatisfy{s in s.place.map{ids("long").indices.contains($0) && ids("long")[$0]==s.key} ?? false}}
    fresh();open("long");let begun=ids("long");hold=true;o.press(.title);release(1);rest()
    var m=menu(10);while !waiting.isEmpty {release()};hold=false;rest();want(p.rows[10].key != m.s.key,"the list did not change under the menu")
    m.remove();want(gone(begun)==[m.s.key],"a menu removed \(gone(begun)), not \(m.s.key)");e.undoRemove();want(ids("long")==begun,"undo after that")
    m=menu(10);log=[];p.play(m.s,150);want(p.selected==10 && asked("track").first?.hasPrefix("track "+m.s.key)==true,"a menu played \(p.rows[p.selected].key)")
    m=menu(10);o.choose(nil);log=[];m.move(1);let at=begun.firstIndex(of:m.s.key)!;want(asked("plMove")==["plMove long:\(at):\(at+2):\(m.s.key)"],"a menu moved \(asked("plMove"))");rest()
    m=menu(5);let there=ids("long");o.press(.title);o.openFind();o.search("nosuchsong");log=[];p.message="";m.remove();m.move(1);want(ids("long")==there && p.message==Player.changed,"a menu about a song that is not here: \(p.message)")
    p.message="";p.play(m.s,m.i);want(asked("track").isEmpty && p.message==Player.changed,"played a song that is not here");o.closeFind()
    open("long");m=menu(p.rows.firstIndex{$0.key=="s3"}!);open("short");let both=ids("short");p.message="";m.remove();want(ids("short")==both && ids("long")==there && p.message==Player.changed,"a menu of one playlist changed another: \(p.message)")
    // Two copies and neither where it was: which one is meant cannot be known
    lists["short"]=make(4)+[make(4)[1]]+make(6)[4...];p.load(force:true);m=menu(1);lists["short"]!.insert(song("phone","Phone"),at:0);p.load(force:true);let six0=ids("short");p.message="";m.move(1);want(ids("short")==six0 && p.message==Player.changed,"moved one of two copies: \(p.message)")
    // "Like" likes, also when the answer that it is liked already comes while the menu is open
    fresh();open("long");rest();m=RowMenu(r:RowEdit(e:e,liked:false,own:true,lists:0,list:"long"),i:0,s:p.rows[0]);want(e.liked(m.s.key),"song 0 should be liked");log=[];m.like();rest();want(asked("unlike").isEmpty && e.liked(m.s.key),"Like in a menu unliked")
    // The menu bar: chosen after the selection went to another song
    do {
        let bar=NSApp.mainMenu!.item(withTitle:"Song")!.submenu!,cut=bar.items.first{$0.title=="Remove from This Playlist"}!,all=ids("long")
        o.press(.title);p.selected=10;let s=p.rows[10];_=e.validateMenuItem(cut);p.selected=20;NSApp.sendAction(cut.action!,to:cut.target,from:cut);want(all.filter{!ids("long").contains($0)}==[s.key],"the menu bar removed another song");e.undoRemove()
        _=e.validateMenuItem(cut);p.selected=30;let now=p.rows[30].key;_=e.validateMenuItem(cut);NSApp.sendAction(cut.action!,to:cut.target,from:cut);want(all.filter{!ids("long").contains($0)}==[now],"a key press after that removed the older song");e.undoRemove();rest()
    }
    // Dragged while the list changed: the line was drawn between other songs
    fresh();open("long");e.dragged(from:20,to:200);want(e.drag.from==0,"no drag");p.rows.remove(at:2);log=[];p.message="";e.dropped();want(asked("plMove").isEmpty && p.message==Player.changed,"dropped into a list that changed: \(asked("plMove"))")
    // Changes in the usual order reach the list that is held for sorting
    fresh();open("long");o.press(.length);o.choose(nil);rest();let fourth=p.rows[3].key;e.remove(3);rest(0.1);o.press(.title);want(o.sure && !p.rows.contains{$0.key==fourth} && right(),"a removed song is back after sorting")
    let whole=ids("long");e.remove(p.rows.firstIndex{$0.key=="s100"}!);e.undoRemove();rest(0.1);want(ids("long")==whole,"undo put s100 at \(ids("long").firstIndex(of:"s100") ?? -1), not \(whole.firstIndex(of:"s100")!)")
    fresh();open("long");o.press(.length);o.choose(nil);p.offset=50;p.load();rest();e.move(20,to:2);rest(0.1);p.offset=0;p.load();o.press(.title);want(right(),"a move on the second page is not known to the sorted list")
    // The first page still looks right, but someone moved songs further down
    fresh();open("long");o.press(.title);let l=lists["long"]!.remove(at:200);lists["long"]!.insert(l,at:120);let moved=ids("long");o.at=Date(timeIntervalSinceNow:-90);p.navigate("recent");p.history(-1);want(!o.old && o.far && !right(),"the case is not made")
    e.remove(p.rows.firstIndex{$0.key=="s150"}!);want(ids("long")==moved && p.message.contains("changed somewhere else"),"removed by an old place after a look at the first page: \(p.message)");rest(0.1)
    // Undo after the list was read again and someone else had changed it
    fresh();open("long");o.press(.title);e.remove(p.rows.firstIndex{$0.key=="s60"}!);lists["long"]!.insert(song("phone","Phone"),at:0);let theirs=ids("long");o.read();want(e.canUndo,"no undo to refuse");e.undoRemove();rest();want(ids("long")==theirs && p.message.contains("can’t be put back"),"undo by old places: \(p.message)")
    // A song added while the list is being read
    fresh();open("long");hold=true;o.press(.title);release(4);e.add(p.rows[0],to:list("long"));let late=waiting.removeLast();p.receive(["id":late.0,"data":NSNull()]);while !waiting.isEmpty {release()}   // the pages were written before the song came
    hold=false;lists["long"]!.append(all0[late.2.split(separator:":").last.map(String.init)!]!);rest(0.15);want(o.sure && o.songs.count==ids("long").count-1,"a song added meanwhile is missing: \(o.songs.count) of \(ids("long").count)")
    // Liked Songs, unliked in the usual order
    fresh();p.navigate("liked");o.press(.length);o.choose(nil);rest();let heartless=p.rows[4];e.known[heartless.key] == true ? e.like(heartless):want(false,"not liked");rest(0.1);o.press(.title);want(!p.rows.contains{$0.key==heartless.key},"an unliked song is back after sorting");rest()
    // The re-read after a removal still gets the list from before it: Undo works all the same, and a real change by someone else still refuses
    for off in [0,50] {
        func start(){fresh();open("long");if off>0 {p.offset=off;p.load();rest()}}
        start();let was=ids("long"),old=lists["long"]!;e.remove(3);let now=lists["long"]!;lists["long"]=old;rest(0.15);lists["long"]=now
        want(e.canUndo && p.rows.count==(off==0 ? 49:50),"the late answer is not made");e.undoRemove();rest(0.1);want(ids("long")==was,"undo after a late answer, page \(off): \(p.message)")
        for at in [0,off+3] {
            start();e.remove(3);lists["long"]!.insert(song("phone","Phone"),at:at);let theirs=ids("long");rest(0.15);want(e.canUndo,"no undo to refuse");e.undoRemove();rest(0.1)
            want(ids("long")==theirs && p.message.contains("can’t be put back"),"undo into a list someone changed at \(at), page \(off): \(p.message)")
        }
    }
    // Copies beyond the first pages: all are counted, in a playlist of a usual length
    func long(_ n:Int,_ copies:[Int]){fresh();let all=make(n);for x in all {all0[x["id"] as! String]=x};lists["huge"]=all.enumerated().map{copies.contains($0) ? all[copies[0]]:$1}}
    long(400,[320,360]);open("huge");p.offset=350;p.load();rest()
    let was=ids("huge");e.remove(p.rows.firstIndex{$0.key=="s320"}!);want(ids("huge").count==398 && p.message.hasPrefix("Removed all 2") && e.canUndo,"copies at 320 and 360: \(p.message)");rest(0.15);e.undoRemove();rest(0.1);want(ids("huge")==was,"undo of both: \(p.message)")
    // Too long to count: no Undo when copies went that nobody saw, Undo when the numbers prove there were none
    long(2000,[700,1510]);open("huge");p.offset=1500;p.load();rest();log=[];hold=true;e.remove(p.rows.firstIndex{$0.key=="s700"}!);while !waiting.isEmpty {release()};hold=false;want(ids("huge").count==1998 && !e.canUndo && p.message.hasPrefix("Removed all 2") && asked("playlist").count<=8,"an unseen copy in a long list: \(e.canUndo) \(p.message) \(asked("playlist").count)")
    let less=ids("huge");e.undoRemove();rest();want(ids("huge")==less,"undo without an offer")
    long(2000,[1510]);open("huge");p.offset=1500;p.load();rest();let one0=ids("huge"),full0=lists["huge"]!;hold=true;let k=p.rows.firstIndex{$0.key=="s1510"}!;e.remove(k)
    while !waiting.isEmpty && !log.contains(where:{$0.hasPrefix("plRemove")}) {release(1)};release(1);want(e.canUndo && ids("huge").count==1999,"no Undo while it is looked up")
    let gone0=lists["huge"]!;lists["huge"]=full0;release();lists["huge"]=gone0;hold=false;rest(0.15);release();want(e.canUndo,"no Undo after the second look: \(p.message)");e.undoRemove();rest(0.1);want(ids("huge")==one0,"undo in a long list")
    // ⌘Z at once in a list too long to count: remembered, and done or refused when Spotify has answered. Never silence.
    func early(_ copies:[Int],before:()->Void={},_ then:()->Void={}){
        long(2000,copies);open("huge");p.offset=1500;p.load();rest();before();hold=true;e.remove(p.rows.firstIndex{$0.key=="s\(copies[0])"}!)
        while !waiting.isEmpty && !log.contains(where:{$0.hasPrefix("plRemove")}) {release(1)}
        release(1);let left=ids("huge");want(e.canUndo,"no Undo to press at once");e.undoRemove();e.undoRemove();want(e.saving,"Quit would not wait for the undo")
        want(ids("huge")==left && asked("plAdd").isEmpty && p.message.hasPrefix("Putting back") && !e.canUndo,"an early press: \(p.message)");then();hold=false;while !waiting.isEmpty {release()};rest(0.15)
    }
    early([1510]);want(ids("huge")==one0 && asked("plAdd").count==1 && p.message.hasPrefix("Put back"),"an early press was lost: \(p.message) \(asked("plAdd"))")
    early([1510],before:{lists["huge"]!.insert(all0["s5"]!,at:0)});want(asked("plAdd").isEmpty && p.message.contains("changed somewhere else"),"put back one place off: \(p.message) \(asked("plAdd"))")
    early([700,1510]);want(ids("huge").count==1998 && asked("plAdd").isEmpty && p.message.contains("it’s not certain"),"an early press that cannot be done: \(p.message)")
    early([1510],{refuse=["playlist"]});want(ids("huge").count==1999 && p.message.contains("it’s not certain"),"no answer after an early press: \(p.message)");refuse=[]
    early([1510],{e.nudge(5,1)});want(asked("plAdd").isEmpty && asked("plMove").count==1 && p.message.contains("it’s not certain"),"another change after an early press: \(p.message)")
    early([1510],{p.navigate("playlist",list("short"))});want(ids("huge").count==1999 && ids("short").count==6 && p.message.contains("because you left"),"left after an early press: \(p.message)")
    // Queue, play and the selection after a song went over the edge
    do {
        fresh();open("long");let q=NSApp.mainMenu!.item(withTitle:"Playback")!.submenu!.items.first{$0.action == #selector(Delegate.addSelected)}!
        p.selected=4;let s=p.rows[4];want(delegate.validateMenuItem(q),"no queue item");p.selected=9;log=[];NSApp.sendAction(q.action!,to:q.target,from:q);want(asked("add")==["add "+s.entry],"queued \(asked("add")), not \(s.key)")
        p.selected=9;let t=p.rows[9];_=delegate.validateMenuItem(q);log=[];NSApp.sendAction(q.action!,to:q.target,from:q);want(asked("add")==["add "+t.entry],"queued an older choice: \(asked("add"))")
        // The buttons' own code, on a row whose number is out of date
        let card=Card(p:p,i:2,s:t,current:false,selected:false,still:true);log=[];card.start();want(p.selected==9 && asked("track").first?.hasPrefix("track "+t.key)==true,"a cover's play button played row 2")
        let row=SongRow(p:p,i:2,s:t,number:3,current:false,playing:false,selected:false,hovered:false,lists:false,fit:Columns(700),still:true,edit:nil,hover:.constant(nil),unfocus:{});log=[];row.play();want(p.selected==9 && asked("track").first?.hasPrefix("track "+t.key)==true,"a row's play button played row 2")
        // Moved down to page 2, but by the time that page is read someone has put a song before it: the moved song is selected, not the one in its place
        fresh();open("long");p.selected=48;let last=p.rows.count-1,over=p.rows[last].key;p.selected=last;hold=true;e.nudge(last,1);release(1);lists["long"]!.insert(song("phone","Phone"),at:0);hold=false;release();rest(0.15)
        want(p.offset==50 && p.rows[p.selected].key==over,"after the edge \(p.rows[p.selected].key) is selected, not \(over)")
    }
    fresh();lists["liked"]=make(120)
    }
    // Redo in the usual order, from the keyboard
    fresh();open("short");p.selected=2;let six=ids("short");e.remove(2);e.undoRemove();rest();want(ids("short")==six && e.canRedo,"undo in the usual order")
    func key(_ chars:String,_ flags:NSEvent.ModifierFlags,_ code:UInt16)->NSEvent {NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:flags,timestamp:0,windowNumber:w.windowNumber,context:nil,characters:chars,charactersIgnoringModifiers:chars,isARepeat:false,keyCode:code)!}
    let shiftZ=NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[.command,.shift],timestamp:0,windowNumber:w.windowNumber,context:nil,characters:"z",charactersIgnoringModifiers:"Z",isARepeat:false,keyCode:6)!   // as a keyboard sends it
    want(w.performKeyEquivalent(with:shiftZ),"⇧⌘Z was not taken");rest();want(ids("short").count==5 && e.canUndo,"⇧⌘Z: \(ids("short"))")

    // Find
    fresh();open("long");_=NSApp.mainMenu!.performKeyEquivalent(with:key("f",.command,3));rest()
    // The line needs a turn or two of the run loop to take the keyboard: up to 0.3 s was measured on a busy Mac, and it always came.
    let asked2=Date();while !o.typing && Date().timeIntervalSince(asked2)<2 {rest(0.02)};want(o.finding && o.typing,"⌘F opens the line and takes the keyboard");want(asked("playlist").count==1,"reads everything before a letter is typed")
    hold=true;o.search("aur");want(!p.rows.isEmpty && titles().allSatisfy{$0.hasPrefix("Aurora")},"filters what is here at once");while !waiting.isEmpty {release()};hold=false
    let hits=lists["long"]!.filter{($0["name"] as! String).hasPrefix("Aurora")}.count;want(p.rows.count==hits,"searches all of it: \(p.rows.count) of \(hits)");let reads=asked("playlist").count
    o.search("AURORA ellis  pa");want(!p.rows.isEmpty && p.rows.allSatisfy{$0.title.hasPrefix("Aurora") && $0.artist=="Ellis Park"},"every word counts");rest();capture("find")
    o.search("ete first");want(!p.rows.isEmpty && p.rows.allSatisfy{$0.title.hasPrefix("Été") && $0.album=="First Light"},"accents and albums");o.press(.title);want(low(titles()) && p.rows.count<60 && !p.rows.isEmpty,"sorted and searched")
    e.nudge(0,1);want(asked("plMove").isEmpty && p.message.contains("sorted"),"moved while sorted")
    o.choose(nil);e.nudge(0,1);want(p.message.contains("during a search"),"moved during a search: \(p.message)")
    do {let hits=p.rows,whole=ids("long");e.move(0,to:2);want(hits.count>1 && p.rows==hits && ids("long")==whole && asked("plMove").isEmpty && p.message.contains("Moving songs is off"),"moved in a search: \(p.message)")}
    let victim=p.rows[1],count=p.rows.count;e.remove(1);want(!ids("long").contains(victim.key) && ids("long").count==229 && p.rows.count==count-1,"remove a found song");e.undoRemove();want(ids("long")[victim.place!]==victim.key && p.rows.count==count,"undo a found song")
    p.selected=0;p.play(1);want(asked("track").last=="track "+p.rows[1...].map{$0.key}.joined(separator:","),"plays only what was found")
    o.search("nosuchsong");want(p.rows.isEmpty && !p.busy,"nothing found");rest();capture("find-none");want(asked("playlist").count==reads,"read again while typing")
    want(o.key(key("\u{F701}",[],125)) && !o.key(key("a",[],0)) && o.key(key("\r",[],36)),"keys in the line")
    want(o.key(key("\u{1b}",[],53)) && !o.finding && o.find.isEmpty && !o.on && p.rows.count==49 && w.isVisible,"Esc clears");want(!o.key(key("\u{1b}",[],53)),"a second Esc is the window's")
    o.openFind();o.search("mono");p.navigate("playlist",list("short"));want(!o.finding && o.find.isEmpty && p.rows.count==6,"another page closes the search")
    o.openFind();o.search("mono");p.search("x");p.load();want(!o.finding && !o.on && !o.here,"the main search closes it too");o.openFind();want(!o.finding,"⌘F on a page without a list")

    // Loading that fails, leaving halfway, a list that changes meanwhile
    fresh();open("long");refuse=["playlist long:100"];o.press(.title);want(o.failed=="Spotify said no" && !p.rows.isEmpty && !o.sure,"a page that fails: \(o.failed)");rest();capture("sort-failed")
    refuse=[];o.read();want(o.failed.isEmpty && o.sure && p.rows.count==229,"try again")
    fresh();open("long");hold=true;o.press(.title);release(2);p.navigate("playlist",list("short"));let left=log.count;while !waiting.isEmpty {release()};hold=false;want(p.rows.count==6 && !log.dropFirst(left).contains{$0.hasPrefix("playlist long")} && o.progress==nil,"goes on reading a list that was left")
    fresh();open("long");hold=true;o.press(.title);release(2);lists["long"]!.removeFirst(3);while !waiting.isEmpty {release()};hold=false;want(Set(p.rows.map{$0.key})==Set(ids("long")).subtracting(["s7"]) && p.rows.count==226,"songs removed elsewhere meanwhile: \(p.rows.count)")
    refuse=["playlist"];p.pages=[:];o.clear();o.press(.title);p.load(force:true);want(!p.pageError.isEmpty || o.sort==nil,"no page at all");refuse=[]
    // Coming back: at once, and one page tells whether it is still right
    fresh();open("long");o.press(.title);p.selected=40;p.navigate("recent");log=[];p.history(-1);want(p.rows.count==229 && p.selected==40 && log.filter{$0.hasPrefix("playlist")}.isEmpty,"back at once: \(p.rows.count) \(p.selected)")
    p.load(force:true);want(asked("playlist").count==5,"⌘R reads it all")
    // Liked Songs
    fresh();hold=false;p.navigate("liked");o.press(.title);want(p.rows.count==119 && low(titles()),"liked songs sorted: \(p.rows.count)");rest();log=[]
    let loved=p.rows[2];e.like(loved);want(asked("unlike").count==1 && p.rows.count==119,"unlike");rest(0.1);want(p.rows.count==118 && !p.rows.contains{$0.key==loved.key} && asked("liked").isEmpty,"leaves after a moment, without reading all again: \(p.rows.count) \(asked("liked"))")
    e.like(Song(song("s999","Aaa"))!);want(p.rows.first?.key=="s999" && p.rows[0].added>when("2026-01-01T00:00:00Z"),"a new like appears in its place")
    // Which songs are liked is asked only for those in view
    fresh();lists["long"]=(0..<2000).map{song("q\($0)","Song \($0)")};open("long");o.press(.title);rest(0.2);let saved=asked("saved").reduce(0){$0+$1.split(separator:",").count};want(p.rows.count==2000 && saved>0 && saved<200,"asked about \(saved) songs");want(asked("playlist").count<=41,"\(asked("playlist").count) pages")
    fresh();open("none");o.press(.title);want(p.rows.isEmpty && !p.busy && o.sure,"an empty list")

    // Columns
    want(Columns(700,dated:true,shared:true).date==0 && Columns(800,dated:true,shared:true).date>0 && Columns(800,dated:true,shared:true).by==0 && Columns(1000,dated:true,shared:true).by>0 && Columns(1000).date==0,"columns by width")
    fresh();open("long");want(o.dated && !o.shared,"one person's list");open("ours",mine:false);want(o.shared && p.rows[1].by=="Ola","a shared list");o.press(.added)
    w.setFrame(NSRect(x:was.minX,y:was.minY,width:1320,height:was.height),display:true);rest(0.3);capture("sort-shared");w.setFrame(was,display:true);rest(0.2);capture("sort-narrow")
    p.navigate("recent");want(!o.dated && !o.shared,"no such columns elsewhere")
    // Named controls
    open("long");rest(0.2)
    func get(_ x:AXUIElement,_ k:String)->AnyObject? {var v:AnyObject?;return AXUIElementCopyAttributeValue(x,k as CFString,&v) == .success ? v:nil}
    func named(_ x:AXUIElement,_ depth:Int=0)->[String] {depth>60 ? []:["AXDescription","AXTitle"].compactMap{get(x,$0) as? String}+(get(x,"AXChildren") as? [AXUIElement] ?? []).flatMap{named($0,depth+1)}}
    // macOS hides every window from this while the screen is locked, and may hand back the app inside itself.
    if (CGSessionCopyCurrentDictionary() as? Object)?["CGSSessionScreenIsLocked"] as? Bool==true {print("NOTE not run, the screen is locked: names of the sort and find controls")}
    else {
        let names=Set((get(AXUIElementCreateApplication(getpid()),"AXWindows") as? [AXUIElement] ?? []).filter{get($0,"AXTitle") as? String=="Faster Spotify"}.flatMap{named($0)})
        for name in ["Sort by title","Sort by artist","Sort by album","Sort by length","Sort this list","Find in this list"] {want(names.contains{$0.hasPrefix(name)},"no control named \(name)")}
    }
    // Own files: rows like songs, but not Spotify's. A playlist of ours was open just before.
    fresh();open("short");o.press(.title);rest();let list6=ids("short")
    do {
        p.navigate("files");rest(0.1);let mine=["b","a","c"].map{Song(["id":$0,"name":"File "+$0,"kind":"file"] as Object)!};p.rows=mine;p.selected=0;log=[]
        want(!o.here && !o.on,"sorting reached own files");o.press(.title);o.search("a");o.openFind();rest()
        e.remove(0);e.move(0,to:2);e.nudge(0,1);e.like(mine[0]);e.add(mine[0],to:p.playlist ?? list("short"));p.copyLink(mine[0]);rest()
        want(p.rows==mine && !o.finding && ids("short")==list6 && !e.liked("b") && ["like","unlike","plAdd","plRemove","plMove"].allSatisfy{asked($0).isEmpty},"an own file was sorted or edited: \(log) \(p.rows.map{$0.key})")
        want(SongLink(mine[0])==nil,"a link to an own file")
    }
    open("long");rest()
    let menu=NSApp.mainMenu!.item(withTitle:"Edit")!.submenu!,by=menu.item(withTitle:"Sort This List By")!.submenu!;by.update()
    by.performActionForItem(at:by.items.firstIndex{$0.title=="Date Added"}!);want(o.sort==Order.Sort(.added),"sorting from the menu bar");by.update();want(by.items.contains{$0.title.hasPrefix("Date Added") && $0.state == .on},"the menu shows the choice")
    want(keyLines().flatMap{$0.lines}.contains{$0.sign=="⌘F"} && keyLines().flatMap{$0.lines}.contains{$0.sign=="⌘D"},"the shortcuts window lists them")

    // Links
    let id="4uLU6hMCjMI75M1A2tKUQC"
    for (t,k) in [("https://open.spotify.com/track/\(id)?si=ab&nd=1","track"),("http://open.spotify.com/intl-de/album/\(id)/","album"),(" spotify:artist:\(id)\n","artist"),("spotify:user:me:playlist:\(id)","playlist"),("https://open.spotify.com/user/me/playlist/\(id)","playlist"),("spotify://playlist/\(id)","playlist"),("open.spotify.com/album/\(id)#x","album"),("HTTPS://OPEN.SPOTIFY.COM/track/\(id)","track")] {want(SongLink(t)?.kind==k && SongLink(t)?.id==id,"\(t) is \(String(describing:SongLink(t)))")}
    for t in ["","album","spotify:album:4uLU6","https://evil.com/album/\(id)","https://open.spotify.com.evil.com/album/\(id)","https://open.spotify.com/show/\(id)","https://open.spotify.com/","spotify:album:4uLU6hMCjMI75M1A2tKUQ/","spotify:album:\(id)x","blue hour"] {want(SongLink(t)==nil,"\(t) is no link")}
    p.navigate("liked");p.selected=0;log=[]
    let field={()->NSTextView? in w.firstResponder as? NSTextView}
    NotificationCenter.default.post(name:Notification.Name("FocusNeedle"),object:nil);rest(0.1);field()?.insertText("https://open.spotify.com/album/\(id)",replacementRange:NSRange(location:0,length:0));rest(0.15)
    want(p.section=="album" && p.playlist?.key==id && p.playlist?.title=="Linked" && p.query.isEmpty && field()?.string=="","a pasted album: \(p.section) \(p.query) \(field()?.string ?? "-")");p.history(-1);want(p.section=="liked" && p.query.isEmpty,"back from a link: \(p.section) \(p.query)")
    want(p.follow("spotify:playlist:\(id)"),"playlist link");rest();want(p.section=="playlist" && p.playlist?.title=="Found it" && asked("about")==["about "+id],"a playlist link learns its name: \(p.playlist?.title ?? "-")")
    want(!p.follow("spotify:track:\(id)") && !p.follow("hello"),"songs and words stay in the search");p.navigate("liked")
    p.copyLink(Song(song(id,"Tidal"))!);want(clipboard.string(forType:.string)=="https://open.spotify.com/track/\(id)" && p.message=="Link copied" && (!hidden || clipboard != NSPasteboard.general),"copied \(clipboard.string(forType:.string) ?? "-")")
    want(SongLink(Song(["id":"liked","name":"L","kind":"liked"])!)==nil,"Liked Songs has no link")
    fresh();p.message="";e.lookAfter=0.25;e.settle=1;p.transport=old;p.canEdit=false;p.navigate("recent");p.back=[];p.forwardStack=[]
    check(bad.isEmpty,"sort, find and links\n - "+bad.joined(separator:"\n - "))
}

/// --bench-sort: 10,000 made-up songs, the same in every run. How long from the click until the rows are in order,
/// and until the window has drawn them. Hidden, no network, no account.
func benchSort(_ view:NSView){
    let p=player,o=p.order,w=delegate.w!,count=ProcessInfo.processInfo.environment["SONGS"].flatMap(Int.init) ?? 10_000,runs=40
    var seed:UInt64=20261230
    func random(_ n:Int)->Int {seed=seed&*6364136223846793005&+1442695040888963407;return Int((seed>>33)%UInt64(n))}
    let words=["Night","the","River","Glass","Été","Slow","Aurora","Mono","Heart","of","Gold","Blue","Señor","Tidal","Run","Away","Love","Fire","Dream","City"]
    func name(_ n:Int)->String {(0..<n).map{_ in words[random(words.count)]}.joined(separator:" ")}
    let songs:[Object]=(0..<count).map{i in
        ["id":"b\(i)","name":name(1+random(4)),"kind":"track","position":i,"artists":[["name":name(2)+" \(random(900))"]],"album":["name":name(2)+" \(random(2500))"],"duration_ms":90000+random(300000),"added_at":"20\(10+random(16))-0\(1+random(9))-1\(random(10))T10:00:0\(random(10))Z"]
    }
    p.transport={
        let m=try! JSONSerialization.jsonObject(with:$0) as! Object,op=m["op"] as! String,at=Int((m["value"] as! String).split(separator:":").last ?? "") ?? 0
        p.receive(["id":m["id"]!,"data":op=="playlist" ? ["more":at+50<count,"total":count,"items":Array(songs[at..<min(count,at+50)])] as Object:[Object]()])
    }
    func ms(_ t:UInt64)->Double {Double(DispatchTime.now().uptimeNanoseconds-t)/1e6}
    func draw(){view.layoutSubtreeIfNeeded();w.displayIfNeeded();CATransaction.flush()}
    func line(_ what:String,_ t:[Double]){let s=t.sorted();print(what.padding(toLength:34,withPad:" ",startingAt:0)+String(format:"%7.2f %7.2f %7.2f",s[s.count/2],s[Int(Double(s.count-1)*0.95)],s.last!))}
    func rest(_ s:Double){RunLoop.main.run(until:Date()+s)}
    Timer.scheduledTimer(withTimeInterval:0.5,repeats:false){_ in
        p.receive(["event":"ready"]);p.navigate("playlist",Song(["id":"bench","name":"Ten thousand songs","kind":"playlist"])!)
        o.press(.title);rest(0.5)
        precondition(p.rows.count==count && o.sure)
        print("\(count) songs, \(runs) runs each, milliseconds\n"+"".padding(toLength:34,withPad:" ",startingAt:0)+" median     95%     max")
        let all=p.rows
        line("prepare, once per list",(0..<runs).map{_ in let t=DispatchTime.now().uptimeNanoseconds;var f=Folded();f.add(all);precondition(f.count==count);return ms(t)})
        var every=[Double](),drawn=[Double]()
        for by in Order.By.allCases {
            var a=[Double](),b=[Double]()
            for i in 0..<runs {
                o.choose(Order.Sort(by == .title ? .length:.title));draw();rest(0.02)   // from some other order each time
                let to=Order.Sort(by,i%2==0),before=SongRow.drawn,t=DispatchTime.now().uptimeNanoseconds
                o.choose(to);a.append(ms(t));draw();b.append(ms(t))
                precondition(p.rows.count==count && SongRow.drawn>before,"the new order was not drawn")
            }
            line("sort by \(by.name): rows",a);line("sort by \(by.name): on screen",b);every+=a;drawn+=b
        }
        line("all sorts: rows",every);line("all sorts: on screen",drawn)
        o.choose(nil);p.load();o.openFind();rest(0.2)
        var a=[Double](),b=[Double]()
        for i in 0..<runs {
            o.search("river gold");draw();rest(0.02);let t=DispatchTime.now().uptimeNanoseconds
            o.search(["r","aur","été m","love city"][i%4]);a.append(ms(t));draw();b.append(ms(t));precondition(!p.rows.isEmpty)
        }
        line("find, one more letter: rows",a);line("find: on screen",b)
        fflush(stdout);NSApp.terminate(nil)
    }
}
