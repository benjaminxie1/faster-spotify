import SwiftUI
import AppKit
/// Podcasts: the sidebar, a show, search, playing, queueing and the 15 second jumps. Hidden, with replies released by hand.
func testPodcasts(_ p:Player,_ shot:(String)->Void){
    let old=p.transport,mac=p.thisMac,song0=p.now,side=p.library;var bad=[String](),held=[(id:Any,op:String,value:String)]()
    func want(_ ok:Bool,_ why:@autoclosure ()->String){if !ok {bad.append(why())}}
    p.transport={let m=try! JSONSerialization.jsonObject(with:$0) as! Object;held.append((m["id"]!,m["op"] as! String,m["value"] as! String))}
    func answer(_ op:String,_ data:Any?){
        guard let i=held.firstIndex(where:{$0.op==op}) else{bad.append("nothing asked for \(op): \(held.map{$0.op})");return}
        let h=held.remove(at:i);p.receive(data.map{["id":h.id,"data":$0]} ?? ["id":h.id,"error":"offline"])
    }
    func turn(_ t:Double=0.3){RunLoop.main.run(until:Date()+t)}
    func last()->String {held.last.map{$0.op+" "+$0.value} ?? "nothing"}
    p.pages=[:];p.back=[];p.forwardStack=[];p.query="";p.tab="recent";p.playlist=nil;p.showQueue=false;p.message="";p.now=nil
    for (i,hue) in [0.08,0.55,0.8].enumerated() {
        let art=NSImage(size:NSSize(width:64,height:64));art.lockFocus();NSGradient(starting:NSColor(hue:hue,saturation:0.7,brightness:0.85,alpha:1),ending:NSColor(hue:hue+0.1,saturation:0.6,brightness:0.35,alpha:1))!.draw(in:NSRect(x:0,y:0,width:64,height:64),angle:50);art.unlockFocus()
        Cover.cache.setObject(art,forKey:"https://i.scdn.co/image/show\(i)" as NSString,cost:16384)
    }
    let about="Two friends walk through a city at night and talk to the people who keep it running. Bakers, tram drivers, nurses and the person who winds the clock on the town hall. Each episode is one shift, from the first coffee to the last train, recorded on the street with whatever happens left in."
    func show(_ i:Int)->Object {["id":"sh\(i)","name":["Night Shift","Small Machines","Letters to a Lighthouse"][i%3],"kind":"show","artwork":"https://i.scdn.co/image/show\(i%3)","owner":["\(120+i) episodes"],"detail":i==1 ? about+" "+about:about]}
    func episode(_ i:Int,named:Bool=true)->Object {
        ["id":"ep\(i)","name":["The baker","Last tram home","Forty clocks","A quiet ward"][i%4],"kind":"episode","date":["2026-12-24","2026-12-17","2026-12-10","2019"][i%4],"detail":"We meet at two in the morning, when the ovens are already warm and the street is empty, and stay until the shop opens.",
         "duration_ms":[2700000,3900000,3600000,20000][i%4],"artists":[["name":named ? show(i)["name"]!:"","id":""]],"album":["name":named ? show(0)["name"]!:"","id":named ? "sh0":"","artwork":"https://i.scdn.co/image/show0"] as Object]
    }
    let episodes=(0..<8).map{episode($0)}
    want([0,20,2700,3600,3900].map(Song.length)==["","1 min","45 min","1 hr","1 hr 5 min"],"lengths: \([0,20,2700,3600,3900].map(Song.length))")
    want(Song(episode(3))!.facts=="2019 • 1 min" && Song(episode(0))!.facts.contains("2026") && Song(episode(0))!.facts.hasSuffix(" • 45 min") && !Song(episode(0))!.facts.contains("12-24"),"date and length: \(Song(episode(0))!.facts), \(Song(episode(3))!.facts)")

    // The sidebar's filter, its full page, and opening a show
    p.navigate("recent");answer("recent",[] as [Object]);side.clear();side.filter="shows";want(last()=="shows 0","the Podcasts filter asked \(last())")
    answer("shows",["items":(0..<3).map(show),"more":true] as Object);turn();want(side.rows["shows"]!.count==3,"\(side.rows["shows"]!.count) podcasts in the sidebar")
    side.reachedEnd();want(last()=="shows 3","the end of the podcasts asked \(last())");answer("shows",["items":[] as [Object],"more":false] as Object)
    held=[];p.navigate("shows");want(held.isEmpty && p.rows.count==3 && !p.isSong(0) && !p.canQueue(0) && p.playPage==nil,"the page of podcasts: \(p.rows.count) rows, asked \(last())");turn();shot("podcasts")
    p.play(0);want(p.section=="show" && last()=="show sh0:0","playing a podcast must open it, not \(last())");turn();shot("show-loading")
    answer("show",["items":episodes,"more":true,"show":show(0)] as Object);turn();shot("show")
    want(Panel(p:p).pages && p.more,"older episodes cannot be reached");want(!About.cut,"Show more is offered with nothing hidden")
    want(p.about?.artist=="120 episodes" && p.rows.count==8 && p.isSong(0) && p.canQueue(0),"the show page: \(p.about?.artist ?? "-"), \(p.rows.count) rows")
    p.playPage?();want(last()=="episode ep0" && p.source=="show:sh0" && p.spot==p.source,"the page's play button sent \(last()), from \(p.source)")
    p.selected=2;p.enter();want(last()=="episode ep2","Return on an episode sent \(last())")
    answer("episode",nil);answer("episode",nil);want(p.source.isEmpty && p.message=="offline","an episode that would not play stays marked")
    delegate.addSelected();want(last()=="add episode:ep2","⌘Return on an episode sent \(last())");answer("add",[:] as Object);want(p.message=="Added to queue","no word about the queue")
    p.offset=50;p.load();want(last()=="show sh0:50","older episodes asked \(last())");p.history(-1);want(p.section=="shows","Back from a show went to \(p.section)")
    held=[];p.open(Song(show(1))!);answer("show",nil);want(p.message=="offline" && p.about?.title=="Small Machines","a show without a connection");p.load();answer("show",["items":[] as [Object],"more":false,"show":show(1)] as Object);turn();want(About.cut,"a long description cannot be opened");shot("show-empty")

    // Search: songs stay first, a podcast opens, an episode plays; only songs is a plain list as before
    let songs=(0..<3).map{["id":"x\($0)","name":"Night song \($0)","artists":[["name":"Ann","id":"a"]],"album":["name":"Album","id":"al"],"duration_ms":200000] as Object}
    held=[];p.search("night");p.load();answer("search",songs);want(p.parts.isEmpty && p.rows.count==3,"a search with only songs has parts")
    p.search("nights");p.load();answer("search",["songs":songs,"shows":[show(0),show(1)],"episodes":[episode(0,named:false),episode(1)]] as Object);turn();shot("search-podcasts")
    want(p.parts.map{$0.title}==["Songs","Podcasts","Episodes"] && p.rows.map{$0.kind}==["track","track","track","show","show","episode","episode"],"search shows \(p.parts.map{$0.title})")
    p.play(1);want(last()=="track x1","a song in search sent \(last())");p.play(6);want(last()=="episode ep1","an episode in search sent \(last())")
    p.selected=3;p.enter();want(p.section=="show" && p.playlist?.key=="sh0","Return on a podcast in search opened \(p.section)");p.history(-1)
    p.search("only talk");p.load();answer("search",["songs":[],"shows":[show(2)],"episodes":[]] as Object);p.play(0);want(p.section=="show","⌘ Play on a lone podcast sent \(last())")

    p.search("one talk");p.load();answer("search",["songs":[],"shows":[],"episodes":[episode(0,named:false),episode(1)]] as Object);turn();shot("search-episodes")
    // While an episode plays: 15 seconds each way, in the bar and the menu; the name leads to the show. For songs all is as before.
    func plays(_ s:Object,_ at:Int){p.receive(["event":"state","data":["item":s,"is_playing":true,"progress_ms":at] as Object]);held=[]}
    plays(episode(1),600000);p.navigate("shows");turn();shot("episode-playing")
    let back=NSApp.mainMenu!.items.flatMap{$0.submenu?.items ?? []}.first{$0.action==#selector(Delegate.seekBack)}!
    _=delegate.validateMenuItem(back);want(back.title=="Back 15 Seconds","the menu says \(back.title)")
    delegate.seekOn();want(last()=="seek 615000","forward sent \(last())");delegate.seekBack();delegate.seekBack();want(last()=="seek 585000","twice back sent \(last())")
    want(p.now?.record?.kind=="show" && p.now?.record?.key=="sh0","a playing episode does not know its podcast")
    plays(songs[0],60000);_=delegate.validateMenuItem(back);want(p.leap==10 && back.title=="Back 10 Seconds","a song after an episode: \(back.title)");delegate.seekOn();want(last()=="seek 70000","a song's jump sent \(last())")
    // What the player on this Mac reports
    let name={(n:String) in ["identity":["name":n]] as Object}
    let heard=Song(Engine.track(["uri":"spotify:episode:e9","decorations":["identity":["name":"Talk"],"parent":["entity":["uri":"spotify:show:sh9","decorations":name("Night Shift")]],"playback":["duration_ms":60000]] as Object]))!
    want(heard.kind=="episode" && heard.artist=="Night Shift" && heard.record?.key=="sh9" && heard.record?.kind=="show","Soloist's episode reads as \(heard)")

    p.now=song0;p.source="";side.clear();p.query="";p.tab="recent";p.playlist=nil;p.pages=[:];p.back=[];p.forwardStack=[];p.offset=0;p.message="";p.transport=old;p.thisMac=mac;p.load()
    check(bad.isEmpty,"podcasts\n - "+bad.joined(separator:"\n - "))
}
