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
    func list()->NSScrollView? {views(delegate.w.contentView!).compactMap{$0 as? NSScrollView}.filter{$0.frame.width>300}.max{($0.documentView?.frame.height ?? 0)<($1.documentView?.frame.height ?? 0)}}
    func scroll(){turn();if let l=list() {l.contentView.scroll(to:NSPoint(x:0,y:1500));l.reflectScrolledClipView(l.contentView)};turn();want((list()?.contentView.bounds.minY ?? 0)>1000,"the test could not scroll")}
    p.navigate("lists");answer("lists",long);p.navigate("liked");answer("liked",long);scroll();p.navigate("lists");turn()
    want((list()?.contentView.bounds.minY ?? -1)<60,"a saved page opened scrolled down to \(list()?.contentView.bounds.minY ?? -1)")
    p.selected=40;turn();p.navigate("liked");turn();p.history(-1);turn();want((list()?.contentView.bounds.minY ?? -1)>1000,"coming back to row 40 did not scroll to it")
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
/// A hidden window is never the key one, and views ignore a click on a window that is not.
final class Clickable<V:View>:NSHostingView<V> {override func acceptsFirstMouse(for event:NSEvent?)->Bool {true}}
/// Home, albums, artists and the names that lead to them, with replies released by hand. Takes a picture of each page.
func testPlaces(_ p:Player,_ shot:(String)->Void){
    let old=p.transport,mac=p.thisMac,song0=p.now,w=delegate.w!;var bad=[String](),held=[(id:Any,op:String,value:String)]()
    func want(_ ok:Bool,_ why:@autoclosure ()->String){if !ok {bad.append(why())}}
    var news=[Object](),newsAsked=0   // Home asks for new episodes when the rest of it is there
    p.transport={
        let m=try! JSONSerialization.jsonObject(with:$0) as! Object
        if m["op"] as! String=="news" {newsAsked+=1;p.receive(["id":m["id"]!,"data":news]);return}
        held.append((m["id"]!,m["op"] as! String,m["value"] as! String))
    }
    func answer(_ op:String,_ data:Any?){
        guard let i=held.firstIndex(where:{$0.op==op}) else{bad.append("nothing asked for \(op): \(held.map{$0.op})");return}
        let h=held.remove(at:i);p.receive(data.map{["id":h.id,"data":$0]} ?? ["id":h.id,"error":"offline"])
    }
    func turn(_ t:Double=0.3){RunLoop.main.run(until:Date()+t)}
    func fresh(){held=[];p.pages=[:];p.back=[];p.forwardStack=[];p.query="";p.tab="recent";p.playlist=nil;p.showQueue=false;p.message=""}
    let names=["June Hollow","Meridian","Ellis Park"]
    // Covers that are in the cache need no network.
    for i in 0..<5 {
        let art=NSImage(size:NSSize(width:64,height:64));art.lockFocus();NSGradient(starting:NSColor(hue:CGFloat(i)*0.21+0.02,saturation:0.75,brightness:0.85,alpha:1),ending:NSColor(hue:CGFloat(i)*0.21+0.12,saturation:0.6,brightness:0.35,alpha:1))!.draw(in:NSRect(x:0,y:0,width:64,height:64),angle:50);art.unlockFocus()
        Cover.cache.setObject(art,forKey:"https://i.scdn.co/image/cover\(i)" as NSString,cost:16384)
    }
    want(NSImage(size:NSSize(width:8,height:8),flipped:false){NSColor(red:0.9,green:0.1,blue:0.1,alpha:1).setFill();$0.fill();return true}.cgImage(forProposedRect:nil,context:nil,hints:nil).flatMap(Tints.accent) != nil,"no wash from a plain cover")
    func album(_ i:Int)->Object {["artwork":"https://i.scdn.co/image/cover\(i%5)","id":"al\(i)","name":["First Light","After Hours","Side B","Northern Rooms and Other Quiet Places","Paper Lanterns"][i%5],"kind":"album","artists":[["name":names[i%3],"id":"ar\(i%3)"]]]}
    func song(_ i:Int,both:Bool=false)->Object {
        ["id":"s\(i)","name":["Night Crossing","Blue Hour","Slow Motion","Tidal","Equinox","Open Roads"][i%6],"duration_ms":190000+i*7000,"album":album(i%5),
         "artists":[["name":names[i%3],"id":"ar\(i%3)"]]+(both ? [["name":"Orla Finch","id":"ar9"]]:[])]
    }
    let songs=(0..<8).map{song($0,both:$0==2)},albums=(0..<14).map(album),lists=(0..<5).map{["id":"pl\($0)","name":["Morning","Long drive","Focus","Rainy day","Kitchen"][$0],"kind":"playlist","owner":["Sam"]] as Object}
    // Home: parts arrive in any order, keep their place, and what is saved shows at once
    fresh();p.navigate("home");want(held.map{$0.op}==["recent","albums","lists"] && p.busy,"Home asked for \(held.map{$0.op})");shot("home-loading")
    answer("lists",lists);want(!p.busy && p.parts.map{$0.title}==["Your playlists"],"Home waits for every part")
    answer("recent",songs);answer("albums",["items":albums,"more":true] as Object)
    want(newsAsked==1,"Home asked for new episodes \(newsAsked) times")
    want(p.parts.map{$0.title}==["Recently played","Your albums","Your playlists"] && p.parts.map{$0.count}==[8,12,5] && p.rows[5].kind=="liked" && p.rows[1].title=="After Hours" && p.selected==0,"Home shows \(p.parts)")
    turn();shot("home")
    p.navigate("albums");want(held.isEmpty && p.rows.count==14 && p.more,"Albums did not use what Home had loaded");turn();shot("albums")
    p.history(-1);want(held.isEmpty && p.parts.count==3 && !p.busy,"Back to Home was not instant: asked for \(held.map{$0.op})")
    // Arrows on covers
    func at(_ i:Int,_ why:String){want(p.selected==i,"\(why) went to \(p.selected), not \(i)")}
    _=p.move(1,0);_=p.move(1,0);at(2,"right twice");for _ in 0..<2 {_=p.move(0,1)};at(6,"down twice");_=p.move(0,1);at(8,"down to the albums");_=p.move(1,0);_=p.move(1,0);_=p.move(0,1);at(22,"down to the playlists");_=p.move(0,1);at(22,"down at the end");_=p.move(-1,0);_=p.move(0,-1);at(9,"up")
    p.enter();want(p.section=="album" && p.playlist?.key=="al1" && held.first?.value=="al1:0","Return on an album cover opened \(p.section)")
    answer("album",["items":songs,"more":false,"album":album(1)] as Object);p.history(-1);at(9,"Back to Home");turn()
    p.pages=[:];p.navigate("liked");held=[];p.history(-1);want(p.section=="home","Back went to \(p.section)");held=[]
    fresh();p.navigate("home");answer("albums",["items":albums,"more":false] as Object);_=p.move(1,0);answer("recent",songs);want(p.selected==7 && p.rows[7].key=="al1","a part that came late moved the selection to \(p.selected)")
    p.play(7);want(held.last?.op=="list" && held.last?.value=="album:al1","playing an album cover sent \(held.last!)")
    p.play(2);want(held.last?.op=="list" && held.last?.value=="album:al2","playing a quick pick sent \(held.last!)")
    let plain=(0..<12).map{i in Song(["id":"n\(i%10)","name":"N"])!};want(p.quickPicks(plain).count==8 && p.quickPicks(plain)[0].kind=="track","songs without an album are their own quick pick")
    p.open(Song(["id":"liked","name":"Liked Songs","kind":"liked"])!);want(p.section=="liked","the Liked Songs tile opened \(p.section)")
    fresh();p.now=nil;p.navigate("home");p.rows=[Song(["id":"liked","name":"Liked Songs","kind":"liked"])!];p.selected=0;held=[];p.toggle();want(p.section=="liked" && !held.contains{$0.op=="list"},"Play on the Liked Songs tile sent \(held.map{$0.op})")
    want([4,5,11,12,17,18,23].map{greeting($0)}==["Good evening","Good morning","Good morning","Good afternoon","Good afternoon","Good evening","Good evening"],"greetings")
    // New episodes, last on the page, and only after the rest
    news=(0..<5).map{["id":"ep\($0)","name":["The baker","Last tram home"][$0%2],"kind":"episode","date":"2026-12-2\($0)","duration_ms":1800000,"artists":[["name":"Night Shift","id":""]],"album":["name":"Night Shift","id":"sh0","artwork":"https://i.scdn.co/image/cover2"] as Object]};newsAsked=0
    fresh();p.navigate("home");answer("lists",lists);answer("recent",songs);want(newsAsked==0,"new episodes made Home wait");answer("albums",["items":albums,"more":false] as Object)
    want(p.parts.last==Part(title:"New episodes",start:25,count:5,look:.shelf,all:"shows") && p.rows[25].kind=="episode","Home's last part is \(String(describing:p.parts.last))");p.play(26);want(held.last?.op=="episode" && held.last?.value=="ep1","an episode on Home sent \(held.last!)")
    p.selected=25;turn();shot("home-news");p.navigate("liked");p.history(-1);want(newsAsked==1,"asked for new episodes again within minutes");news=[]
    // Home: errors, nothing there, and leaving before the replies
    fresh();p.navigate("home");let said=p.notice;for op in ["recent","albums","lists"] {answer(op,nil)}
    want(p.message=="offline" && p.notice==said+1 && !p.busy && p.rows.isEmpty,"Home without a connection says '\(p.message)' \(p.notice-said) times");turn();shot("home-error")
    fresh();p.navigate("home");answer("recent",[] as [Object]);answer("albums",["items":[],"more":false] as Object);answer("lists",[] as [Object]);want(p.rows.isEmpty && !p.busy && p.message.isEmpty,"an empty Home is not calm");turn();shot("home-empty")
    fresh();p.navigate("home");p.navigate("liked");answer("recent",songs);answer("albums",nil);want(p.section=="liked" && p.rows.isEmpty && p.parts.isEmpty && p.message.isEmpty && p.busy,"a late Home reply changed another page")
    // Album: from a song, with its page row, played from the top and from the middle
    fresh();p.navigate("liked");answer("liked",["items":songs,"more":false] as Object);p.selected=3
    p.open(p.rows[3].record!);want(p.section=="album" && p.playlist?.title=="Northern Rooms and Other Quiet Places" && held.last?.value=="al3:0","Go to album asked \(held.last!)");turn();shot("album-loading")
    answer("album",["items":songs,"more":true,"album":album(3)] as Object);want(p.playlist?.artist=="June Hollow","the album page does not know its artist");turn();shot("album");want(Tints.shared.found["https://i.scdn.co/image/cover3"] != nil,"the album's cover gave its page no colour")
    p.playPage?();want(held.last?.op=="list" && held.last?.value=="album:al3","the album's play button sent \(held.last!)")
    p.play(5);want(held.last?.op=="track" && held.last?.value=="s5,s6,s7","song 6 of an album sent \(held.last!)")
    p.offset=50;p.load();want(held.last?.value=="al3:50","the album's next page asked for \(held.last!.value)")
    p.history(-1);want(p.section=="liked" && p.selected==3,"Back from an album went to \(p.section) row \(p.selected)")
    p.history(1);want(p.section=="album" && p.playlist?.key=="al3","Forward went to \(p.section)")
    // Artist
    fresh();p.navigate("liked");answer("liked",["items":songs,"more":false] as Object);p.open(p.rows[2].known[1]);want((p.playlist?.title ?? "")=="Orla Finch" && held.last?.value=="ar9","Go to artist asked \(held.last!)")
    let artist=["artist":["id":"ar9","name":"Orla Finch","kind":"artist"],"songs":songs.prefix(3).map{$0},"albums":albums] as Object
    p.history(-1);answer("artist",artist);want(p.section=="liked" && p.rows.count==8 && p.parts.isEmpty && p.playlist==nil,"a late artist reply changed another page")
    p.history(1);want(!p.busy && p.parts.map{$0.title}==["Songs","Albums"] && p.rows.count==17,"the late reply was not kept");turn();shot("artist")
    p.play(1);want(held.last?.op=="track" && held.last?.value=="s1,s2","an artist's song sent \(held.last!)")
    let c=p.columns;want(c>=3 && c<=5,"\(c) covers in a row");p.selected=2;_=p.move(0,1);at(3,"down from the songs");_=p.move(0,1);at(3+c,"down a row of covers");p.selected=3+c-1;_=p.move(0,-1);at(2,"up to the songs")
    p.selected=3+(13/c-1)*c+c-1;_=p.move(0,1);at(16,"down to a shorter row");want(!p.canQueue(16) && p.canQueue(1),"albums can be queued as songs")
    p.enter();want(p.section=="album" && p.playlist?.key=="al13","Return on an artist's album");p.history(-1);turn();shot("artist-albums")
    func views(_ v:NSView)->[NSView] {[v]+v.subviews.flatMap(views)}
    func top()->CGFloat {views(w.contentView!).compactMap{$0 as? NSScrollView}.filter{$0.frame.width>300}.max{($0.documentView?.frame.height ?? 0)<($1.documentView?.frame.height ?? 0)}?.contentView.bounds.minY ?? -1}
    want(top()>200,"coming back to the last album did not scroll to it: \(top())");p.navigate("artist",Song(["id":"ar9","name":"Orla Finch","kind":"artist"]));turn();want(top()<5,"an artist page opened scrolled down to \(top())")
    fresh();p.navigate("artist",Song(["id":"ar1","name":"Meridian","kind":"artist"]));answer("artist",nil);want(p.message=="offline" && (p.playlist?.title ?? "")=="Meridian" && !p.busy,"an artist page without a connection");turn();shot("artist-error")
    p.load();answer("artist",["artist":["id":"ar1","name":"Meridian","kind":"artist"],"songs":[],"albums":[]] as Object);want(p.rows.isEmpty && p.message.isEmpty,"an empty artist page");turn();shot("artist-empty")
    fresh();p.navigate("albums");answer("albums",["items":[],"more":false] as Object);turn();shot("albums-empty")
    // The player on this Mac may not know the ids: a list that was opened does
    fresh();p.navigate("liked");answer("liked",["items":songs,"more":false] as Object);p.navigate("lists");p.lastFilled=nil
    let bare=Song(["id":"spotify:track:s4","name":"Equinox","artists":[["name":"Meridian"]],"album":["name":"Paper Lanterns"]])!
    want(bare.record==nil && bare.known.isEmpty && p.filled(bare).record?.key=="al4" && p.filled(bare).known.first?.key=="ar1","the playing song did not find its album and artist")
    // Real clicks on names: in the player bar, and in a row under the mouse. The mouse itself is not faked, so that row is laid over the list.
    fresh();p.receive(["event":"state","data":["item":song(1),"is_playing":true,"progress_ms":56000] as Object])
    p.navigate("liked");answer("liked",["items":songs,"more":false] as Object)
    let bar=w.contentView!.bounds.height
    func click(_ x:CGFloat,_ y:CGFloat){
        turn()
        for type in [NSEvent.EventType.leftMouseDown,.leftMouseUp] {
            w.sendEvent(NSEvent.mouseEvent(with:type,location:NSPoint(x:x,y:bar-y),modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:w.windowNumber,context:nil,eventNumber:0,clickCount:1,pressure:type == .leftMouseDown ? 1:0)!);turn(0.05)
        }
        turn(0.4)   // long enough that the next click is not a double one
    }
    click(105,bar-34);want(p.section=="artist" && p.playlist?.key=="ar1","a click on the artist in the player bar opened \(p.section) \(p.playlist?.key ?? "-")")
    p.navigate("liked");click(105,bar-54);want(p.section=="album" && p.playlist?.key=="al1","a click on the title in the player bar opened \(p.section)")
    p.navigate("liked")
    let over=Clickable(rootView:SongRow(p:p,i:2,s:p.rows[2],number:3,current:false,playing:false,selected:false,hovered:true,lists:false,fit:Columns(622),still:true,edit:nil,hover:.constant(2),unfocus:{}).background(ground).environment(\.colorScheme,.dark))
    over.frame=NSRect(x:264,y:w.contentView!.isFlipped ? 242:bar-298,width:622,height:56);w.contentView!.addSubview(over);turn();shot("rows")
    for (x,y,page,key) in [(376,280,"artist","ar2"),(450,280,"artist","ar9"),(585,270,"album","al2")] as [(CGFloat,CGFloat,String,String)] {
        p.navigate("liked");p.selected=0;click(x,y);want(p.section==page && p.playlist?.key==key && p.selected==0,"a click on a name in a row opened \(p.section) \(p.playlist?.key ?? "-"), not \(key)")
        p.history(-1);want(p.section=="liked" && p.selected==2,"Back did not return to the row that was clicked, but \(p.section) \(p.selected)")
    }
    p.selected=0;click(500,270);want(p.section=="liked" && p.selected==2,"a click beside the names went to \(p.section) row \(p.selected)")
    over.removeFromSuperview()
    // The library in the sidebar
    let side=p.library;fresh();p.now=nil;side.clear();p.navigate("recent");answer("recent",songs);side.load();side.load(force:true)
    want(held.map{$0.op}==["lists","lists"],"the library asked for \(held.map{$0.op})");answer("lists",nil);want(side.failed=="offline" && p.message.isEmpty,"a library that failed says '\(side.failed)', the page '\(p.message)'");turn();shot("library-error")
    answer("lists",lists);want(side.rows["lists"]!.count==5,"\(side.rows["lists"]!.count) playlists");side.load();want(side.failed.isEmpty && held.isEmpty,"the library asked twice")
    p.receive(["event":"state","data":["item":song(1),"is_playing":true,"progress_ms":56000] as Object])
    p.open(side.rows["lists"]![1]);answer("playlist",["items":songs,"more":false] as Object);p.play(3);want(p.source=="playlist:pl1" && p.spot==p.source,"playing from a playlist is marked as \(p.source)");turn();shot("library-side")
    side.filter="albums";want(held.last?.op=="albums","the Albums filter asked for \(held.map{$0.op})");held.removeAll{$0.op=="track"}
    let many=(0..<50).map{album($0)};answer("albums",["items":many,"more":true] as Object);turn();shot("library-albums")
    held=[];side.reachedEnd();side.reachedEnd();want(held.map{$0.value}==["50"],"the end of the albums asked for \(held.map{$0.value})");answer("albums",["items":(48..<60).map{album($0)},"more":false] as Object)
    want(side.rows["albums"]!.count==60,"\(side.rows["albums"]!.count) albums after the second page");p.keep(Page(["items":many,"more":true] as Object,"albums"),"albums:0");want(side.rows["albums"]!.count==60,"opening Albums dropped the later ones")
    p.play(0);p.send("list","album:al3");want(p.source=="album:al3","an album is marked as \(p.source)");held.removeAll{$0.op=="track"};answer("list",nil);want(p.source.isEmpty,"a list that failed stays marked")
    for (uri,mark) in [("spotify:playlist:pl2","playlist:pl2"),("spotify:user:me:collection","liked"),("spotify:album:al1","album:al1")] {
        p.receive(["event":"state","data":["item":song(1),"context":["uri":uri],"is_playing":true] as Object]);want(p.source==mark,"\(uri) is marked as \(p.source)")
    }
    p.slim=true;turn(0.5);shot("library-slim");p.slim=false;side.clear();want(side.rows["lists"]!.isEmpty && side.filter=="lists","signing out keeps the library")
    // 500 playlists: only what can be seen is built
    p.source="";LibraryRows.built=0;side.learn(Page((0..<500).map{["id":"many\($0)","name":"List \($0)","owner":["Sam"]] as Object},"lists"),"lists:0");turn()
    want(LibraryRows.built>5 && LibraryRows.built<60,"\(LibraryRows.built) of 500 rows were built")
    // The next song redraws the row it left and the row it reached, and nothing in the sidebar
    fresh();p.now=nil;p.source="liked";p.navigate("liked");answer("liked",["items":songs] as Object)
    func plays(_ i:Int){p.receive(["event":"state","data":["item":songs[i],"is_playing":true,"progress_ms":1000] as Object]);turn()}
    plays(0);p.source="liked";turn();SongRow.drawn=0;LibrarySide.drawn=0;LibraryRows.built=0;plays(1)
    want(p.now?.key=="s1" && (1...2).contains(SongRow.drawn) && LibrarySide.drawn==0 && LibraryRows.built==0,"the next song redrew \(SongRow.drawn) rows, the sidebar \(LibrarySide.drawn) times and \(LibraryRows.built) of its rows")
    p.source="playlist:many1";turn();want(LibrarySide.drawn>0,"the sidebar missed what is playing")
    side.clear()
    fresh();p.source="";p.now=song0;p.transport=old;p.thisMac=mac;p.load()
    check(bad.isEmpty,"places\n - "+bad.joined(separator:"\n - "))
}
/// Likes and playlist changes against a small Spotify that can hold its answers or refuse. What counts is what it ends up with.
func testEditing(_ p:Player,_ songs:[Object],_ capture:(String)->Void){
    let old=p.transport;var bad=[String]()
    func want(_ ok:Bool,_ why:@autoclosure ()->String){if !ok {bad.append(why())}}
    let titles=songs.map{$0["name"] as! String}
    func song(_ k:String)->Object {
        let n=Int(k.filter(\.isNumber)) ?? 0;var o=songs[n%songs.count];o["id"]=k;o["name"]=titles[n%titles.count]+(n<titles.count ? "":" \(n)");return o
    }
    func row(_ id:String,_ name:String,own:Bool)->Object {["id":id,"name":name,"kind":"playlist","owner":[own ? "Me":"Else"],"own":own,"mine":own && id != "shared"]}
    var names=["mine":"Road trip","long":"Everything","theirs":"Their mix"],saved=Set<String>(),lists=[String:[String]](),log=[String](),refuse=Set<String>()
    var hold=false,waiting=[(id:Any,op:String,value:String)]()
    func serve(_ id:Any,_ op:String,_ value:String){
        let v=value.split(separator:":",maxSplits:op=="plRename" ? 1:9).map(String.init)
        func say(_ d:Any){p.receive(["id":id,"data":d])}
        if refuse.contains(op) {p.receive(["id":id,"error":"Spotify said no"]);return}
        switch op {
        case "saved":let ids=value.split(separator:",").map(String.init);want(ids.count<=40,"asked about \(ids.count) songs at once");say(["saved":ids.map{saved.contains($0)}] as Object)
        case "like":saved.insert(value);say(NSNull())
        case "unlike":saved.remove(value);say(NSNull())
        case "lists":say(["mine","long","theirs"].map{row($0,names[$0]!,own:$0 != "theirs")}+names.keys.filter{$0.hasPrefix("new")}.map{row($0,names[$0]!,own:true)})
        case "playlist","liked":
            let all=op=="liked" ? saved.sorted():lists[v[0]]!,at=Int(v.last!)!
            say(["more":all.count>at+50,"total":all.count,"items":all.enumerated().dropFirst(at).prefix(50).filter{!$1.hasPrefix("x")}.map{song($1).merging(["position":$0]){$1}}] as Object)
        case "plAdd":let some=v[1].split(separator:",").map(String.init);if v.count>2 {lists[v[0]]!.insert(contentsOf:some,at:Int(v[2])!)} else {lists[v[0]]!+=some};say(NSNull())
        case "plRemove":lists[v[0]]!.removeAll{$0==v[1]};say(NSNull())
        case "plMove":
            let from=Int(v[1])!,to=Int(v[2])!
            if v.count>3,lists[v[0]]![from] != v[3] {p.receive(["id":id,"error":"changed elsewhere"]);return}   // as Web does
            let s=lists[v[0]]!.remove(at:from);lists[v[0]]!.insert(s,at:to>from ? to-1:to);say(NSNull())
        case "plCreate":names["new1"]=value;lists["new1"]=[];say(row("new1",value,own:true))
        case "plRename":names[v[0]]=v[1];say(NSNull())
        default:say(songs)
        }
    }
    p.transport={
        let m=try! JSONSerialization.jsonObject(with:$0) as! Object,op=m["op"] as! String,value=m["value"] as! String
        log.append(op+" "+value)
        if hold {waiting.append((m["id"]!,op,value))} else {serve(m["id"]!,op,value)}
    }
    func release(_ n:Int=1000){for _ in 0..<n where !waiting.isEmpty {let w=waiting.removeFirst();serve(w.id,w.op,w.value)}}
    func rest(_ t:Double=0.12){RunLoop.main.run(until:Date()+t)}
    func ops(_ prefix:String)->[String] {log.filter{$0.hasPrefix(prefix)}}
    func keys()->[String] {p.rows.map{$0.key}}
    names["shared"]="Ours"
    let mine=(0..<8).map{"test\($0)"},long=(0..<120).map{"s\($0)"}
    func open(_ id:String,at offset:Int=0,own:Bool=true){
        hold=false;release();rest(0.05);refuse=[]
        lists=["mine":mine,"long":long,"theirs":mine,"shared":mine];p.pages=[:];p.query="";p.showQueue=false
        p.navigate("playlist",Song(row(id,names[id]!,own:own)));p.offset=offset;p.load();log=[]
    }
    // Nothing without permission
    p.canEdit=false;open("mine");rest()
    want(p.edit==nil && log.isEmpty && !NSApp.mainMenu!.items.contains{$0.title=="Song"},"something of editing is there without permission: \(log)")
    capture("edit-off")
    p.canEdit=true;let e=p.edit!;e.lookAfter=0;e.settle=0.02;rest(0.4)

    // Which songs are saved: asked once, 40 at a time
    saved=["s1","s45","test1"];open("long");rest()
    want(ops("saved").count==2 && e.liked("s1") && e.liked("s45") && !e.liked("s2"),"saved: \(ops("saved").count) requests")
    p.navigate("lists");p.navigate("playlist",Song(row("long","Everything",own:true)));rest();want(ops("saved").count==2,"a page was asked about twice")
    // Likes: at once, back when refused, and the last press wins
    let s2=Song(song("s2"))!
    log=[];hold=true;e.like(s2);want(e.liked("s2"),"a like must show at once");release();want(saved.contains("s2"),"not liked at Spotify")
    refuse=["unlike"];e.like(s2);want(!e.liked("s2"),"an unlike must show at once");release();want(e.liked("s2") && p.message=="Spotify said no","a refused unlike stayed: \(p.message)")
    refuse=[];log=[];for _ in 0..<5 {e.like(s2)};want(log==["unlike s2"],"sent \(log)");release();want(!e.liked("s2") && !saved.contains("s2") && ops("like").isEmpty,"five presses ended wrong: \(log)")
    log=[];for _ in 0..<4 {e.like(s2)};release();want(!e.liked("s2") && !saved.contains("s2"),"four presses ended wrong: \(log)")
    refuse=["like"];for _ in 0..<3 {e.like(s2)};release();want(!e.liked("s2") && !saved.contains("s2"),"three refused presses ended wrong")
    hold=false;refuse=[];open("mine");p.navigate("liked");want(p.pages["liked:0"] != nil,"Liked Songs was not kept");p.navigate("recent");e.like(Song(song("test5"))!);want(p.pages["liked:0"]==nil,"Liked Songs would be shown stale")
    p.navigate("liked");rest();want(keys().contains("test5"),"Liked Songs misses the new song");e.like(p.rows[keys().firstIndex(of:"test5")!]);rest();want(!keys().contains("test5"),"Liked Songs still shows it")
    p.navigate("lists");log=[];rest();want(ops("saved").isEmpty,"playlists were asked about as songs: \(log)")

    // Moving: positions, held keys, refusal
    open("mine");p.selected=1;e.move(1,to:4);want(keys()==["test0","test2","test3","test1","test4","test5","test6","test7"] && p.selected==3,"moved to \(keys())")
    want(log.contains("plMove mine:1:4:test1"),"sent \(log)");for _ in 0..<20 where keys() != lists["mine"]! || ops("playlist").count<1 {rest()};want(keys()==lists["mine"]! && ops("playlist").count==1,"after a move the page is not Spotify's: \(log)")
    open("mine");hold=true;for i in 1..<6 {e.nudge(i,1)};want(ops("plMove")==["plMove mine:1:3:test1"],"held key sent \(ops("plMove"))");release();hold=false;release();rest()
    want(lists["mine"]!.firstIndex(of:"test1")==6 && keys()==lists["mine"]! && ops("plMove").count==2,"a held key ended at \(lists["mine"]!)")
    open("mine");hold=true;e.move(0,to:3);e.move(5,to:0);refuse=["plMove"];release();want(keys()==mine && p.message=="Spotify said no","refused moves left \(keys())");want(ops("plMove").count==1,"the second move was sent after a refusal");hold=false;rest()
    // Changed on a phone after it was read
    open("mine");lists["mine"]!.insert("phone",at:0);let phone=lists["mine"]!;e.move(1,to:4);want(lists["mine"]!==phone && p.message=="changed elsewhere","moved the wrong song: \(lists["mine"]!)");rest();want(keys()==phone,"the page was not read again: \(keys())")
    open("mine");lists["mine"]!.insert("phone",at:0);e.remove(5);let less=lists["mine"]!;e.move(1,to:4);want(lists["mine"]!==less && p.message=="changed elsewhere","right after a removal the wrong song moved: \(lists["mine"]!)");rest()
    // Page 2, and over its edge
    open("long",at:50);e.move(3,to:0);want(log.contains("plMove long:53:50:s53"),"page 2 sent \(ops("pl"))");rest();want(Array(lists["long"]![50..<100])==keys(),"page 2 differs")
    e.nudge(0,-1);rest();want(p.offset==0 && p.selected==49 && p.rows[49].key=="s53" && lists["long"]![49]=="s53","over the edge: offset \(p.offset) row \(p.selected)")
    e.nudge(49,1);rest();want(p.offset==50 && p.selected==0 && p.rows.first?.key=="s53","back over the edge: offset \(p.offset) row \(p.selected)")

    // Podcasts and songs that can't be played (x…) are not shown, but they count
    open("long");var gaps=long;gaps.insert("x1",at:2);gaps.insert("x2",at:49);gaps.insert("x3",at:52);lists["long"]=gaps;p.pages=[:];p.load();log=[]
    e.move(1,to:3);want(log.contains("plMove long:1:4:s1"),"over a hidden song: \(ops("plMove"))");e.move(4,to:0);rest();want(keys()==lists["long"]![0..<50].filter{!$0.hasPrefix("x")},"with hidden songs the page differs")
    lists["long"]=gaps;p.offset=50;p.pages=[:];p.load();let edge=p.rows[0].key;e.nudge(0,-1);rest();want(p.offset==0 && p.rows[p.selected].key==edge,"over the edge with hidden songs: row \(p.selected) is \(p.rows[p.selected].key), not \(edge)")
    lists["long"]=gaps;p.offset=0;p.pages=[:];p.load();e.remove(4);rest();e.undoRemove();rest();want(lists["long"]!==gaps,"undo with hidden songs")

    // Removing, with copies on other pages, and undo
    open("mine");p.selected=2;e.remove(2);want(!keys().contains("test2") && lists["mine"]!.count==7 && p.message=="Removed “\(titles[2])”" && e.canUndo,"remove: \(p.message)")
    want(ops("playlist").isEmpty,"a short playlist needs no counting");rest();want(e.canUndo,"the quiet refresh took Undo away");capture("edit-undo")
    e.undoRemove();want(keys()==mine && lists["mine"]!==mine && log.contains("plAdd mine:test2:2") && !e.canUndo,"undo gave \(lists["mine"]!)");rest();want(keys()==mine,"after undo \(keys())")
    open("long",at:50);var twice=long;twice.insert("s60",at:5);twice.insert("s60",at:110);twice.insert("s60",at:63);lists["long"]=twice;p.pages=[:];p.load()
    hold=true;e.remove(keys().firstIndex(of:"s60")!);e.move(0,to:2)   // the move is worked out before the copy on page 1 is known
    hold=false;release();rest();var after=twice.filter{$0 != "s60"};let first=after.remove(at:50-1);after.insert(first,at:51-1);want(lists["long"]!==after,"a move after a removal hit the wrong song");want(keys()==Array(after[50..<100]),"page 2 after both")
    lists["long"]=twice;p.pages=[:];p.load();e.remove(keys().firstIndex(of:"s60")!);want(p.message.hasPrefix("Removed all 4 copies of"),"copies: \(p.message)")
    let gone=lists["long"]!;want(!gone.contains("s60"),"copies left");e.undoRemove();rest();want(lists["long"]!==twice,"undo put copies in the wrong places");want(keys()==Array(twice[50..<100]),"page after undo")
    open("mine");refuse=["plRemove"];e.remove(0);want(keys()==mine && !e.canUndo && p.message=="Spotify said no","a refused removal: \(p.message)")
    open("long");hold=true;e.remove(3);want(!log.contains{$0.hasPrefix("plRemove")},"removed before counting");e.undoRemove();release();hold=false;rest();want(ops("plRemove").isEmpty && keys()==Array(long[0..<50]),"undo before sending: \(log)")
    let huge=(0..<5000).map{"s\($0)"}
    open("long");lists["long"]=huge;p.offset=2000;p.pages=[:];p.load();log=[];e.remove(3);let reads=log.prefix{!$0.hasPrefix("plRemove")}.filter{$0.hasPrefix("playlist")}.count;want(reads<=6 && ops("playlist").count<=reads+1 && !lists["long"]!.contains("s2003"),"a very long playlist: \(reads) reads before removing, \(ops("playlist").count) in all");e.undoRemove();rest();want(lists["long"]!==huge,"undo in a very long playlist")
    lists["long"]=huge;p.offset=0;p.pages=[:];p.load();lists["long"]!.insert("phone",at:0);e.remove(3);e.remove(8);e.undoRemove();rest();want(lists["long"]!.filter{$0=="s9"}.count==1,"undo put a song back \(lists["long"]!.filter{$0=="s9"}.count) times")
    open("mine");want(!e.saving,"saving with nothing to save");hold=true;e.remove(0);want(e.saving,"Quit would not wait for a removal");hold=false;release();want(!e.saving,"Quit would wait for nothing")
    open("mine");hold=true;e.remove(1);e.undoRemove();e.move(0,to:2);release();hold=false;release();rest();want(lists["mine"]!==["test1","test0"]+mine.dropFirst(2) && keys()==lists["mine"]!,"undo while sending, then a move: \(lists["mine"]!)")
    open("mine");e.remove(0);e.remove(0);e.undoRemove();rest();want(lists["mine"]!==Array(mine.dropFirst()) && keys()==lists["mine"]!,"two removals, one undo: \(lists["mine"]!)")
    open("mine");p.freshFor["playlist"]=0;hold=true;p.load();e.remove(0);release();hold=false;release();want(!keys().contains("test0"),"a page read before the change brought the song back");p.freshFor["playlist"]=nil;rest()

    // Leaving in the middle
    open("mine");hold=true;e.move(0,to:3);e.move(4,to:0);p.navigate("lists");hold=false;release();let shown=keys();rest()
    want(ops("plMove").count==1,"a move was sent for a page that was left: \(ops("plMove"))");want(p.section=="lists" && shown==["mine","long","theirs"],"a late reply changed the new page: \(shown)");want(p.message.contains("not saved"),"no word about the lost change: \(p.message)")
    p.history(-1);rest();want(keys()==lists["mine"]!,"back shows an old order")
    open("long");hold=true;e.remove(3);p.navigate("lists");release();hold=false;release();rest();want(ops("plRemove").isEmpty && lists["long"]!==long,"removed after leaving")
    open("mine");hold=true;e.move(0,to:3);refuse=["plMove"];p.navigate("playlist",Song(row("long","Everything",own:true)))
    waiting.reverse();release();want(keys()==Array(long[0..<50]),"a late refusal changed another page");want(p.message.contains("was not changed"),"no word about the refused change: \(p.message)");hold=false;rest()

    // Names and new playlists
    open("mine");p.navigate("lists");p.history(-1);log=[]
    hold=true;e.startRename();want(e.renaming,"no name field");rest();capture("edit-rename");e.rename("  A: B ");want(p.playlist?.title=="A: B" && !e.renaming && log.last=="plRename mine:A: B","rename sent \(log)")
    e.startRename();e.rename("C");release();release();want(names["mine"]=="C" && p.playlist?.title=="C","two names ended as \(names["mine"]!)")
    refuse=["plRename"];e.startRename();e.rename("D");release();want(p.playlist?.title=="C" && p.message=="Spotify said no","a refused name stayed: \(p.playlist?.title ?? "-")");refuse=[]
    hold=false;release();e.startRename();e.rename("Road trip");p.navigate("lists");want(p.rows.first?.title=="Road trip","the list shows an old name")
    want(e.lists?.map{$0.key}==["mine","long"],"own playlists: \(e.lists?.map{$0.key} ?? [])")
    open("long");e.add(p.rows[4],to:e.lists![0]);want(lists["mine"]!.last=="s4" && p.message=="Added to “Road trip”","add: \(p.message)")
    refuse=["plAdd"];e.add(p.rows[4],to:e.lists![0]);want(p.message=="Spotify said no","refused add: \(p.message)");refuse=[]
    open("mine");e.add(Song(song("s9"))!,to:e.lists![0]);rest();want(keys().last=="s9","the open playlist misses the added song")
    e.create("x");want(ops("plCreate").isEmpty,"made a playlist nobody asked for")
    // A sheet would be a real window, so the name dialog is only drawn.
    let v=NSHostingView(rootView:NewList(e:e).background(Color(white:0.12)));v.frame=NSRect(origin:.zero,size:v.fittingSize);v.appearance=NSAppearance(named:.darkAqua);v.layoutSubtreeIfNeeded()
    let rep=v.bitmapImageRepForCachingDisplay(in:v.bounds)!;v.cacheDisplay(in:v.bounds,to:rep);try! rep.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:FileManager.default.currentDirectoryPath+"/edit-new.png"))
    e.creating=Song(song("s9"))!;e.create(" Fresh ");want(names["new1"]=="Fresh" && lists["new1"]==["s9"] && e.lists?.first?.key=="new1","new playlist: \(lists["new1"] ?? [])")

    // A shared playlist: its songs may be changed, its name not
    open("shared");p.playlist=Song(row("shared","Ours",own:true));e.startRename();want(!e.renaming,"a shared playlist can be renamed");e.move(0,to:2);want(ops("plMove").count==1,"a shared playlist can't be changed")

    // Someone else's playlist
    open("theirs",own:false);e.move(0,to:3);e.remove(0);e.startRename();want(ops("pl").filter{!$0.hasPrefix("playlist")}.isEmpty && keys()==mine && !e.renaming,"changed someone else's playlist")

    // The menu and its keys, and a real drag
    let w=delegate.w!,menu=NSApp.mainMenu!
    func key(_ code:Int,_ flags:NSEvent.ModifierFlags,again:Bool=false)->NSEvent {
        let t=String(UnicodeScalar(code)!),k=NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:flags,timestamp:0,windowNumber:w.windowNumber,context:nil,characters:t,charactersIgnoringModifiers:t,isARepeat:again,keyCode:0)!
        NSApp.postEvent(k,atStart:true);return NSApp.nextEvent(matching:.keyDown,until:Date()+1,inMode:.default,dequeue:true)!
    }
    let up:NSEvent.ModifierFlags=[.command,.option,.function,.numericPad]
    open("mine");rest();p.selected=1
    want(menu.performKeyEquivalent(with:key(NSDownArrowFunctionKey,up)) && lists["mine"]![2]=="test1" && p.selected==2,"⌥⌘↓: \(lists["mine"]!)")
    want(menu.performKeyEquivalent(with:key(NSUpArrowFunctionKey,up)) && lists["mine"]!==mine,"⌥⌘↑")
    want(menu.performKeyEquivalent(with:key(100,.command)) && !saved.contains("test1") && !e.liked("test1"),"⌘D");_=menu.performKeyEquivalent(with:key(100,.command,again:true));want(!saved.contains("test1"),"a held ⌘D repeats")
    want(menu.performKeyEquivalent(with:key(8,.command)) && !lists["mine"]!.contains("test1"),"⌘⌫");rest()
    want(w.performKeyEquivalent(with:key(122,.command)) && lists["mine"]!==mine,"⌘Z: \(lists["mine"]!)");rest()
    want(menu.performKeyEquivalent(with:key(82,[.command,.shift])) && e.renaming,"⇧⌘R");rest();want(!menu.performKeyEquivalent(with:key(8,.command)) || lists["mine"]!==mine,"⌘⌫ in the name field removed a song")
    e.stopRename();rest();p.navigate("liked");_=menu.performKeyEquivalent(with:key(8,.command));want(ops("plRemove").count==1,"⌘⌫ outside a playlist")
    let text=NSTextView(),del=NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:.command,timestamp:0,windowNumber:w.windowNumber,context:nil,characters:"\u{7f}",charactersIgnoringModifiers:"\u{7f}",isARepeat:false,keyCode:51)!
    text.string="abc";want(e.deleteText(del,text) && text.string.isEmpty,"⌘⌫ in a text field did not delete the text")
    open("mine");text.string="";want(e.deleteText(del,text) && lists["mine"]!==mine,"⌘⌫ in an empty field reached the playlist");text.isEditable=false;want(!e.deleteText(del,text),"⌘⌫ no longer removes the song");rest(0.3);log=[]
    func views(_ v:NSView)->[NSView] {[v]+v.subviews.flatMap(views)}
    let list=views(w.contentView!).compactMap{$0 as? NSScrollView}.filter{$0.frame.width>300}.max{($0.documentView?.frame.height ?? 0)<($1.documentView?.frame.height ?? 0)}!
    list.contentView.scroll(to:.zero);rest()
    let doc=list.documentView!
    var top:CGFloat=0   // where the rows start, under the playlist's header
    func toRows(){top=doc.frame.height-CGFloat(p.rows.count)*Edit.rowHeight-Size.page;list.contentView.scroll(to:NSPoint(x:0,y:top));list.reflectScrolledClipView(list.contentView);rest()}
    toRows()
    func mouse(_ type:NSEvent.EventType,_ y:CGFloat){
        let at=doc.convert(NSPoint(x:200,y:top+y),to:nil)
        // With ⌘, or a window that is not in front takes the press as "come to the front".
        w.sendEvent(NSEvent.mouseEvent(with:type,location:at,modifierFlags:.command,timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:w.windowNumber,context:nil,eventNumber:0,clickCount:1,pressure:1)!);rest(0.05)
    }
    mouse(.leftMouseDown,28);for y in stride(from:40,to:200,by:20) {mouse(.leftMouseDragged,CGFloat(y))};mouse(.leftMouseDragged,170)
    want(e.drag.from==0 && e.drag.to==3,"dragging: \(String(describing:e.drag.from)) to \(e.drag.to)");capture("edit-drag");mouse(.leftMouseUp,170);rest()
    want(ops("plMove")==["plMove mine:0:3:test0"] && keys()==lists["mine"]! && e.drag.from==nil,"the drag sent \(ops("plMove"))")
    open("theirs",own:false);rest(0.3);toRows();mouse(.leftMouseDown,28);mouse(.leftMouseDragged,60);mouse(.leftMouseDragged,120);mouse(.leftMouseUp,120);want(ops("plMove").isEmpty && keys()==mine,"dragged in someone else's playlist")
    open("mine");rest(0.3);toRows();mouse(.leftMouseDown,84);mouse(.leftMouseUp,84);want(p.selected==1,"a plain click no longer selects: \(p.selected)")
    // Pictures: a liked song under the pointer, and in the player bar
    saved=["test1","test3"];e.forgetLikes();open("mine");p.message="";p.selected=3;p.receive(["event":"state","data":["item":song("test1"),"is_playing":true,"progress_ms":56000] as Object]);rest(0.3);capture("edit-liked")

    // A sign-in from before likes and edits
    p.canEdit=false;p.offerEdit=true;p.receive(["event":"state","data":["item":song("test1"),"is_playing":true,"progress_ms":56000] as Object]);rest(0.3);capture("edit-again")
    let app=menu.items[0].submenu!,again=app.items.first{$0.title==Player.again}!
    app.update();want(!again.isHidden,"the menu has no way to sign in again");p.noEdit();app.update();want(again.isHidden && !p.offerEdit,"the offer stayed")
    p.canEdit=true;_=p.edit;rest()

    // Signing out takes it all away
    p.canEdit=false;rest();want(p.edit==nil && !menu.items.contains{$0.title=="Song"},"the Song menu stayed")
    p.transport=old;p.pages=[:];p.back=[];p.forwardStack=[];p.playlist=nil;p.tab="recent";p.offset=0;p.load()
    check(bad.isEmpty,"editing\n - "+bad.joined(separator:"\n - "))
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
    p.resetVolume();p.heardVolume(33);check(p.volume==33)
    p.heardVolume(0);check(p.lastVolume==33,"unmute after a phone muted: \(p.lastVolume)");p.resetVolume();check(p.lastVolume==Player.softVolume,"unmute on a new device is loud: \(p.lastVolume)");p.heardVolume(33);p.message="";p.transport=old
    check(press(ascii("3"),.command) && p.section=="lists");expect(["lists"],"⌘3")
    _=press(13,.command);expect([],"⌘Return on a playlist")
    check(press(ascii("["),.command) && p.section=="recent" && press(ascii("]"),.command) && p.section=="lists");expect([],"⌘[ and ⌘]")
    check(press(ascii("4"),.command) && p.section=="albums" && press(ascii("5"),.command) && p.section=="home");n=sent().count
    p.navigate("recent");let where0=p.rows;p.rows=[Song(["id":"x","name":"X","artists":[["name":"A","id":"arx"]],"album":["name":"B","id":"alx"]])!];p.selected=0
    check(press(ascii("a"),[.command,.option]) && p.section=="artist" && p.playlist?.key=="arx","⌥⌘A");p.history(-1)
    p.rows=[Song(["id":"x","name":"X","artists":[["name":"A","id":"arx"]],"album":["name":"B","id":"alx"]])!];p.selected=0
    check(press(ascii("b"),[.command,.option]) && p.section=="album" && p.playlist?.key=="alx","⌥⌘B");p.history(-1)
    p.rows=where0;_=press(ascii("b"),[.command,.option]);check(p.section=="recent","⌥⌘B without a known album");p.navigate("recent");n=sent().count
    p.ready=false;_=press(ascii("p"),.command);_=press(ascii("1"),.command);expect([],"shortcuts while signed out");p.ready=true

    typealias Item=(el:AXUIElement,role:String,name:String,value:String,actions:[String])
    func get(_ e:AXUIElement,_ k:String)->AnyObject? {var v:AnyObject?;return AXUIElementCopyAttributeValue(e,k as CFString,&v) == .success ? v:nil}
    func read()->[Item]{
        var all=[Item]()
        func walk(_ e:AXUIElement){
            if get(e,"AXRole") as? String=="AXApplication" {return}   // something that just went away answers as the app, and that would go round for ever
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
        // What only shows an icon says what it does under the pointer.
        let mute=seen.filter{["AXButton","AXMenuButton","AXPopUpButton"].contains($0.role) && !$0.name.isEmpty && (get($0.el,"AXHelp") as? String ?? "").isEmpty}
        // Rows, tabs and pages show their name already.
        let silent=mute.map{$0.name}.filter{!$0.contains(", ") && !["Home","Search","Playlists","Albums","Podcasts","Last 50","On this Mac"].contains($0)}
        check(silent.isEmpty,"icons without a label under the pointer: \(silent)")
        let row=find("Slow Motion, Ellis Park, Side B, 3:27")
        let editing=["Like","Unlike","Remove","Rename","Move","playlist"]
        // The library's rows can be moved without one: their order is this Mac's own.
        check(!seen.contains{i in i.name != "Liked Songs, Playlist" && i.name != "Playlists" && editing.contains{w in i.name.contains(w) || !(w=="Move" && i.name.contains(", Playlist, ")) && i.actions.contains{$0.contains(w)}}},"an edit control is there without permission")
        act(row,"Add to queue");main{expect(["add"],"row: add to queue")}
        act(find("Night Crossing, June Hollow, First Light, 3:14"),"AXPress");main{expect(["track"],"row: play")}
        check(find("Night Crossing, June Hollow, First Light, 3:14")?.value=="Now playing","row says \(find("Night Crossing, June Hollow, First Light, 3:14")?.value ?? "-")")
        check(find("Position")?.value=="0:56 of 3:14" && find("Pause") != nil,"position \(find("Position")?.value ?? "-")")
        for n in ["Position","Volume"] {check(find(n)?.role=="AXSlider","\(n) is \(find(n)?.role ?? "missing")")}
        act(find("Position"),"AXIncrement");main{check(p.elapsed==61,"elapsed \(p.elapsed)");expect(["seek"],"position")}
        main{p.volume=50;n=sent().count};act(find("Volume"),"AXDecrement");main{check(p.volume==40,"volume \(p.volume)");expect(["volume"],"volume")}
        // Leaving the search field, as a click on a page or row does, must leave no control holding Return and Space.
        let w=delegate.w!
        act(find("Liked Songs, Playlist"),"AXPress");settle(0.3)
        check(w.firstResponder===w && !w.contentView!.acceptsFirstResponder,"leaving search left \(type(of:w.firstResponder!)) focused")
        main{p.navigate("lists");n=sent().count};seen=read()
        for _ in 0..<20 where find("Tidal, Meridian")==nil {settle(0.15);seen=read()}   // a busy Mac answers with the page before
        act(find("Tidal, Meridian"),"Play");main{expect(["list"],"playlist: play")}
        act(find("Tidal, Meridian"),"AXPress");main{check(p.section=="playlist" && p.playlist?.title=="Tidal");expect(["playlist"],"playlist: open")}
        main{p.playlist?.own=true;p.playlist?.mine=true;p.canEdit=true;n=sent().count};settle(0.4);seen=read()
        for _ in 0..<20 where find("Like current song")==nil {settle(0.15);seen=read()}
        check(find("Like current song") != nil && find("Rename playlist") != nil,"no heart or no rename for VoiceOver")
        for name in ["Like","Move up","Move down","Remove from this playlist"] {check(find("Slow Motion, Ellis Park, Side B, 3:27")?.actions.contains{$0.hasPrefix("Name:"+name+"\n")}==true,"the row has no action \(name)")}
        main{p.canEdit=false}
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
#if SOUND
    if let status=costVisual() {exit(status)}
    #if MILK
    if let status=playMilk(capture) {exit(status)}
    #endif
    testSound()
#endif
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
        testWelcome(p,capture)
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
                                    // From a timer: inside a block on the main queue, other blocks on it would never run.
                                    Timer.scheduledTimer(withTimeInterval:0,repeats:false){_ in
                                    testPlaces(p,capture);testPodcasts(p,capture);testFiles(p,capture);testFileMeets(p);testDesign(p,view,songs,capture)
                                    testEditing(p,songs,capture);testOrder(p,view,capture);testLists(p,view,capture)
#if SOUND
                                    if ProcessInfo.processInfo.environment["VISUAL"] != "skip" {testVisual(capture)}
#endif
                                    testControls(p,songs,{commands}){RunLoop.main.perform{
                                    testKeys(p,songs,capture);testPalette(p,songs);testIsland(p,songs);testSystem(p,songs)
                                    print("PASS",commands)
                                    if CommandLine.arguments.contains("--hold") {
                                        p.showQueue=false;p.query="";p.tab="recent";p.load()
                                        p.receive(["event":"state","data":["item":songs[1],"is_playing":true,"progress_ms":56000] as Object])
                                        print("windows",delegate.w.windowNumber,mini.windowNumber,mini.frame)
                                    }else{NSApp.terminate(nil)}
                                    }}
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
