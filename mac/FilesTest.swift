import SwiftUI
import AppKit
/// Small silent MP3 files with tags, made here.
enum Made {
    static func mp3(_ tags:[(String,String)],art:Data?=nil,frames:Int=80)->Data {   // 38 frames a second
        func be(_ n:Int)->[UInt8] {[24,16,8,0].map{UInt8(n>>$0&255)}}
        var b=[UInt8]()
        for (k,v) in tags {let d=[3]+Array(v.utf8);b+=Array(k.utf8)+be(d.count)+[0,0]+d}
        if let art {let d=[0]+Array("image/png".utf8)+[0,3,0]+Array(art);b+=Array("APIC".utf8)+be(d.count)+[0,0]+d}
        var o=Array("ID3".utf8)+[3,0,0]+[21,14,7,0].map{UInt8(b.count>>$0&127)}+b
        let frame=[0xFF,0xFB,0x90,0x00]+[UInt8](repeating:0,count:413);o.reserveCapacity(o.count+frames*417)
        for _ in 0..<frames {o+=frame}
        return Data(o)
    }
    static func picture(_ hue:CGFloat)->Data {
        let g=CGContext(data:nil,width:320,height:320,bitsPerComponent:8,bytesPerRow:0,space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue)!
        g.setFillColor(NSColor(hue:hue,saturation:0.6,brightness:0.7,alpha:1).cgColor);g.fill(CGRect(x:0,y:0,width:320,height:320))
        g.setFillColor(NSColor(hue:hue+0.1,saturation:0.7,brightness:0.4,alpha:1).cgColor);g.fillEllipse(in:CGRect(x:70,y:70,width:180,height:180))
        return NSBitmapImageRep(cgImage:g.makeImage()!).representation(using:.png,properties:[:])!
    }
}
/// Makes no sound; keeps a list of what it was told.
final class FakeOut:FileOut {
    var ended:((Bool)->Void)?,level:Float=0,at=0.0,log=[String](),sounding=false,turn=0,slow=0.0,breaks=false,onPlay={}
    func load(_ url:URL,_ done:@escaping (Double?)->Void){
        stop();let mine=turn;log.append("load "+url.lastPathComponent)
        DispatchQueue.main.asyncAfter(deadline:.now()+slow){if mine==self.turn {done(FileManager.default.fileExists(atPath:url.path) ? 200:nil)}}
    }
    func play()->Bool {
        sounding=true;log.append("play");onPlay()
        if breaks {let mine=turn;DispatchQueue.main.asyncAfter(deadline:.now()+0.01){if mine==self.turn {self.sounding=false;self.ended?(false)}}}
        return true
    }
    func pause(){sounding=false;log.append("pause")}
    func seek(_ s:Double){at=s;log.append("seek \(s)")}
    func stop(){turn+=1;sounding=false;at=0}
}
func waitFiles(_ s:Double=6,_ ok:()->Bool)->Bool {
    let end=Date()+s;while !ok() && Date()<end {RunLoop.main.run(until:Date()+0.02)};return ok()
}
func testFiles(_ p:Player,_ shot:(String)->Void){
    var bad=[String]();func want(_ ok:Bool,_ why:@autoclosure ()->String){if !ok {bad.append(why())}}
    let fm=FileManager.default,temp=fm.temporaryDirectory.appendingPathComponent("files-test-"+UUID().uuidString),music=temp.appendingPathComponent("My music"),store=temp.appendingPathComponent("files.plist")
    let suite="local.benjaminx.Needle.files.\(getpid())",defaults=UserDefaults(suiteName:suite)!
    defer{try? fm.removeItem(at:temp);UserDefaults().removePersistentDomain(forName:suite)}
    func put(_ name:String,_ d:Data){let u=music.appendingPathComponent(name);try! fm.createDirectory(at:u.deletingLastPathComponent(),withIntermediateDirectories:true);try! d.write(to:u)}
    let a=Made.picture(0.08),b=Made.picture(0.55)
    put("Low/2.mp3",Made.mp3([("TIT2","Tide"),("TPE1","Ann Lee"),("TALB","Low Water"),("TRCK","2/3")]))
    put("Low/1.mp3",Made.mp3([("TIT2","Ämber"),("TPE1","Ann Lee"),("TALB","Low Water"),("TRCK","1/3")],art:a))
    put("Low/10.mp3",Made.mp3([("TIT2","Before"),("TPE1","Bo"),("TALB","Low Water"),("TRCK","10")]))
    put("Mix/x.mp3",Made.mp3([("TIT2","Quarry"),("TPE1","Ann Lee"),("TPE2","Mixers"),("TALB","Roads"),("TRCK","1")],art:b))
    put("plain name.mp3",Made.mp3([]));put("broken.mp3",Data("no music".utf8));put("notes.txt",Data("x".utf8));put(".hidden.mp3",Made.mp3([]))

    // Reading. The index is kept, so a second look reads nothing; a changed, new or removed file is noticed, and an unplugged disk is not.
    p.pages=[:];p.back=[];p.forwardStack=[];p.query="";p.playlist=nil;p.showQueue=false;p.now=nil;p.message="";p.source=""
    let old=p.transport,mac=p.thisMac,oldFiles=p.files,volume=p.volume
    var asked=[String](),refuse=false,mute=false
    p.transport={let m=try! JSONSerialization.jsonObject(with:$0) as! Object,op=m["op"] as! String;asked.append(op+":"+(m["value"] as! String))
        if mute {return}
        p.receive(refuse ? ["id":m["id"]!,"error":"offline"]:["id":m["id"]!,"data":[["id":"net","name":"Net song"]]])}
    let out=FakeOut();func fresh()->Files {let f=Files(p,defaults:defaults,store:store);f.out=out;p.files=f;return f}
    var f=fresh()
    p.navigate("files");want(waitFiles{!p.busy} && p.rows.isEmpty,"a page without folders");shot("files-none")
    f.add([music.path,music.appendingPathComponent("Low").path])
    want(waitFiles{p.rows.count==5},"5 songs, not \(p.rows.count)")
    want(p.rows.map{$0.title}==["Ämber","Before","plain name","Quarry","Tide"],"songs: \(p.rows.map{$0.title})")
    want(p.rows[0].kind=="file" && p.rows[0].seconds==2 && p.rows[0].artist=="Ann Lee" && p.rows[0].cover?.hasSuffix("/Low/1.mp3")==true && p.rows[4].cover==p.rows[0].cover,"tags and one cover for an album: \(p.rows[0])")
    want(p.isSong(0) && !p.canQueue(0) && p.rows[0].record?.kind=="fileset","what a file can do")
    RunLoop.main.run(until:Date()+0.4);shot("files")
    p.navigate("filealbums");want(waitFiles{p.rows.count==2} && p.rows.map{$0.title+"/"+$0.artist}==["Low Water/Various artists","Roads/Mixers"],"albums: \(p.rows.map{$0.title+"/"+$0.artist})")
    let low=p.rows[0];p.open(low);want(waitFiles{p.rows.count==3} && p.section=="fileset" && p.rows.map{$0.title}==["Ämber","Tide","Before"],"an album in its order: \(p.rows.map{$0.title})");want(Panel(p:p).pageTitle=="Low Water","the page is called \(Panel(p:p).pageTitle)");RunLoop.main.run(until:Date()+0.5);shot("files-album")
    p.navigate("fileartists");want(waitFiles{p.rows.count==2} && p.rows.map{$0.title+"/"+$0.artist}==["Ann Lee/2 albums","Bo/1 album"],"artists: \(p.rows.map{$0.title+"/"+$0.artist})")
    let first=try! Data(contentsOf:store);f=fresh();p.navigate("files");want(waitFiles{p.rows.count==5},"the index was not kept")
    want(waitFiles{f.reading==nil},"");RunLoop.main.run(until:Date()+0.3);want((try! Data(contentsOf:store))==first,"an unchanged folder was written again")
    put("Low/2.mp3",Made.mp3([("TIT2","Tide II"),("TPE1","Ann Lee"),("TALB","Low Water"),("TRCK","2/3")],frames:120));try! fm.removeItem(at:music.appendingPathComponent("plain name.mp3"));f.scan(true)
    want(waitFiles{p.rows.map{$0.title}==["Ämber","Before","Quarry","Tide II"]},"after changes: \(p.rows.map{$0.title})")
    let away=temp.appendingPathComponent("away");try! fm.moveItem(at:music,to:away);var looks=0;f.scan(true);want(waitFiles(1.5){looks+=1;return false}==false && p.rows.count==4,"an unplugged disk lost its songs");try! fm.moveItem(at:away,to:music)

    // Search: Spotify's songs first; the files also without a connection
    p.search("LEE amb");p.load();want(waitFiles{p.parts.count==2} && p.parts.map{$0.title}==["Songs","Local files"] && p.rows.map{$0.title}==["Net song","Ämber"],"search: \(p.rows.map{$0.title})");shot("files-search")
    refuse=true;p.search("tide");p.load();want(waitFiles{p.rows.map{$0.title}==["Tide II"]} && p.message=="offline","search without a connection: \(p.rows.map{$0.title}), \(p.message)");refuse=false

    // Playing. Spotify is paused first, and the file waits for that.
    func spotify(_ on:Bool,_ at:Int=60000){p.receive(["event":"state","data":["item":["id":"sp","name":"Spotify song"],"is_playing":on,"progress_ms":at] as Object])}
    p.search("");p.navigate("files");want(waitFiles{p.rows.count==4},"files again");p.thisMac=true;p.volume=50;defaults.set(50,forKey:"volume");p.shuffle=false;p.mode="off"
    spotify(true);mute=true;asked=[];p.play(1)
    want(asked==["pause:"] && waitFiles(0.2){out.sounding}==false && p.now?.title=="Before" && !p.playing,"a file must wait for Spotify's pause: \(asked), \(out.log)")
    p.receive(["id":p.serial,"data":NSNull()]);want(waitFiles{out.sounding && p.playing} && p.now?.kind=="file" && p.now?.seconds==200 && p.local && p.source=="files","the file did not start: \(out.log)")
    want(abs(out.level-0.125)<0.001 && p.volume==50,"volume moved: \(out.level), \(p.volume)");shot("files-playing");mute=false
    spotify(false,61000);want(p.now?.title=="Before" && p.playing,"Spotify's late state took the bar")
    asked=[];p.toggle();want(!out.sounding && !p.playing,"pause");p.toggle();want(out.sounding && p.playing,"play")
    p.send("seek","90000");want(out.at==90 && p.elapsed==90,"seek");p.nudgeSeek(-10);want(out.at==80,"10 seconds back")
    p.changeVolume(20);want(abs(out.level-0.008)<0.0001 && p.volume==20,"volume \(out.level)");p.changeVolume(0);want(out.level==0,"mute");p.changeVolume(50)
    want(asked.isEmpty,"Spotify was asked: \(asked)")
    p.send("previous");want(out.at==0 && p.now?.title=="Before","previous after 3 seconds starts over");p.send("previous");want(waitFiles{out.sounding} && p.now?.title=="Ämber","previous")
    p.openQueue();want(p.queue.map{$0.title}==["Before","Quarry","Tide II"],"coming files: \(p.queue.map{$0.title})");RunLoop.main.run(until:Date()+0.3);shot("files-queue");p.showQueue=false
    out.ended?(true);want(waitFiles{out.sounding} && p.now?.title=="Before","the next file follows")
    p.send("repeat","track");want(p.mode=="track","repeat");out.ended?(true);want(waitFiles{out.sounding} && p.now?.title=="Before","repeat one")
    p.send("repeat","off");p.send("shuffle","true");p.openQueue();want(p.shuffle && Set(p.queue.map{$0.title})==["Ämber","Quarry","Tide II"] && p.now?.title=="Before","shuffle: \(p.queue.map{$0.title})");p.showQueue=false;p.send("shuffle","false")
    // Missing files are passed over, with one message, and never for ever
    try! fm.moveItem(at:music.appendingPathComponent("Mix/x.mp3"),to:temp.appendingPathComponent("x.mp3"))
    p.send("next");want(waitFiles{out.sounding && p.now?.title=="Tide II"} && p.message.contains("Quarry"),"a missing file: \(p.now?.title ?? "-"), \(p.message)")
    p.send("previous");want(waitFiles{out.sounding && p.now?.title=="Tide II"},"back over a missing file came to \(p.now?.title ?? "-")")
    out.ended?(true);want(waitFiles{p.now?.title=="Ämber" && !p.playing && !out.sounding},"the end of the list goes back to its start: \(p.now?.title ?? "-") \(p.playing)")
    p.toggle();want(waitFiles{out.sounding && p.playing},"and plays from there")
    try! fm.moveItem(at:music,to:away);out.log=[];p.send("repeat","context");p.send("next");want(waitFiles{p.message.contains("4 files")} && !p.playing && out.log.count==4,"all missing: \(p.message), \(out.log)");try! fm.moveItem(at:away,to:music)
    p.play(0);want(waitFiles{out.sounding},"plays after that")
    // The sleep timer
    sleeper.set(.minutes(0));want(!out.sounding && !p.playing && p.local,"the sleep timer left the file playing");sleeper.set(.off);p.toggle()

    // Starting Spotify ends the file; going back shows Spotify's song where it was
    asked=[];p.send("track","sp2");want(!out.sounding && !p.local && asked==["track:sp2"] && p.now?.key=="sp" && !p.playing && p.elapsed==61 && p.volume==50,"Spotify after a file: \(asked), \(p.elapsed)")
    p.play(0);want(waitFiles{out.sounding},"a file again");spotify(true);out.log=[]
    p.files.back();want(!out.sounding && !p.local && p.now?.key=="sp" && !p.playing && p.source.isEmpty,"Back to Spotify")
    // No answer to the pause: no file over the music
    spotify(true);mute=true;f.patience=0.2;p.play(0);want(waitFiles{!p.local} && !out.sounding && p.message.contains("didn’t pause") && p.now?.key=="sp","two at a time: \(p.message)");mute=false;spotify(false)
    p.play(0);want(waitFiles{out.sounding},"once more");p.output(Output(["id":"phone","name":"Phone","volume_percent":9])!);want(!out.sounding && !p.local,"another device was picked and the file went on");p.thisMac=true
    // An album from its row, and the real reader of files, which here only opens one
    p.navigate("filealbums");want(waitFiles{p.rows.count==2},"albums");p.play(0);want(waitFiles{out.sounding} && p.now?.title=="Ämber" && p.source=="fileset:"+low.key,"an album's row: \(p.source)")
    let real=FileSound();var length=[Double?]();real.load(music.appendingPathComponent("Low/1.mp3")){length.append($0)};want(waitFiles{length.count==1} && (length[0] ?? 0)>1.5,"a real file opens: \(length)")
    real.load(music.appendingPathComponent("broken.mp3")){length.append($0)};want(waitFiles{length.count==2} && length[1]==nil,"a broken file opens");real.stop()
    f.remove(f.folders[0]);want(waitFiles{f.reading==nil && f.shelf.songs.count==3},"a removed folder: \(f.shelf.songs.count)")

    p.files.quit();p.files=oldFiles;p.transport=old;p.thisMac=mac;p.volume=volume;p.resetVolume();p.now=nil;p.playing=false;p.shuffle=false;p.mode="off";p.source="";p.pages=[:];p.back=[];p.forwardStack=[];p.query="";p.playlist=nil;p.tab="recent";p.message="";p.load()
    check(bad.isEmpty,"local files\n - "+bad.joined(separator:"\n - "))
}
/// Where files meet the rest of the app: other devices, their volume, the sleep timer, lyrics, the visualizer.
func testFileMeets(_ p:Player){
    var bad=[String]();func want(_ ok:Bool,_ why:@autoclosure ()->String){if !ok {bad.append(why())}}
    let fm=FileManager.default,temp=fm.temporaryDirectory.appendingPathComponent("files-meet-"+UUID().uuidString),music=temp.appendingPathComponent("m")
    let suite="local.benjaminx.Needle.meet.\(getpid())",defaults=UserDefaults(suiteName:suite)!
    defer{try? fm.removeItem(at:temp);UserDefaults().removePersistentDomain(forName:suite)}
    try! fm.createDirectory(at:music,withIntermediateDirectories:true)
    for (n,t) in [("a","Alpha"),("b","Beta"),("c","Gamma")] {try! Made.mp3([("TIT2",t),("TPE1","Ann")]).write(to:music.appendingPathComponent(n+".mp3"))}
    try! Made.mp3([("TPE1","Ann")]).write(to:music.appendingPathComponent("secret name.mp3"));try! Data("no music".utf8).write(to:music.appendingPathComponent("not music.mp3"))
    let locked=music.appendingPathComponent("c.mp3");try! fm.setAttributes([.posixPermissions:0],ofItemAtPath:locked.path)
    let old=p.transport,mac=p.thisMac,oldFiles=p.files,volume=p.volume,target=p.targetID
    var asked=[String](),refuse=Set<String>(),mute=Set<String>(),phone:Object=["is_playing":false]
    p.transport={let m=try! JSONSerialization.jsonObject(with:$0) as! Object,op=m["op"] as! String;asked.append(op+":"+(m["value"] as! String))
        if mute.contains(op) {return}
        if op=="pause" && !refuse.contains(op) {phone["is_playing"]=false}
        if refuse.contains(op) {p.receive(["id":m["id"]!,"error":"offline"]);return}
        p.receive(["id":m["id"]!,"data":op=="devices" ? ["selected":"phone","devices":[["id":"phone","name":"Phone","volume_percent":100]]] as Object:op=="refresh" ? phone:[["id":"net","name":"Net song"]]])}
    p.pages=[:];p.back=[];p.forwardStack=[];p.query="";p.playlist=nil;p.now=nil;p.playing=false;p.message="";p.source="";p.shuffle=false;p.mode="off"
    defaults.set(20,forKey:"volume")
    let out=FakeOut(),store=temp.appendingPathComponent("i.plist"),f=Files(p,defaults:defaults,store:store);f.out=out;p.files=f
    p.navigate("files");f.add([music.path]);want(waitFiles{p.rows.count==3 && f.idle},"rows: \(p.rows.map{$0.title})")
    // One that could not be opened comes back; one that is no music is tried three times, not for ever
    try! fm.setAttributes([.posixPermissions:0o644],ofItemAtPath:locked.path);f.scan(true);want(waitFiles(2){p.rows.contains{$0.title=="Gamma"}},"a file that could not be read once stays away")
    for _ in 0..<3 {f.scan(true);_=waitFiles{f.idle}}
    let index=try! Data(contentsOf:store);f.scan(true);_=waitFiles{f.idle};want((try! Data(contentsOf:store))==index,"what is no music is read at every look")
    // A search without a connection is not kept
    refuse=["search"];p.search("alpha");p.load();want(waitFiles{p.rows.map{$0.title}==["Alpha"]},"the file is not found offline");refuse=[]
    p.search("zz");p.load();asked=[];p.search("alpha");p.load();want(asked==["search:alpha"] && p.rows.count==2,"an offline search is kept: \(asked)")
    p.search("");p.navigate("files");want(waitFiles{p.rows.count==4},"files")

    // Another device was just told to play and has not reported it
    func spotify(_ on:Bool){p.receive(["event":"state","data":["item":["id":"sp","name":"S"],"is_playing":on,"progress_ms":60000] as Object])}
    p.thisMac=false;p.targetID="phone";p.volume=90;spotify(false)
    asked=[];p.send("track","sp2");p.play(0);want(waitFiles{out.sounding} && asked==["track:sp2","pause:"],"the phone was not paused: \(asked)")
    // No device's volume reaches the file
    want(p.volume==20 && abs(out.level-0.008)<0.0001,"the phone's volume: \(p.volume)");p.listDevices();want(p.volume==20 && abs(out.level-0.008)<0.0001,"a late device list made it \(p.volume)")
    p.files.leave();want(p.volume==100 && !out.sounding,"the phone's own volume is back: \(p.volume)")
    mute=["output"];p.output(Output(["id":"phone","name":"Phone","volume_percent":100])!);let id=p.serial;p.play(0);want(waitFiles{out.sounding},"a file while a device is being picked");asked=[]
    p.receive(["id":id,"data":NSNull()]);want(p.volume==20 && abs(out.level-0.008)<0.0001,"a device picked before made it \(p.volume)");want(asked.contains("pause:"),"and may play along: \(asked)");mute=[]
    p.files.leave()
    // The pause was refused: the bar shows what the phone really does
    spotify(true);refuse=["pause"];phone=["item":["id":"sp3","name":"Still on"],"is_playing":true];asked=[];p.play(0);want(waitFiles(1){!p.local} && !out.sounding && p.playing && p.now?.key=="sp3" && p.message.contains("didn’t pause"),"after a refused pause: \(p.playing), \(p.now?.key ?? "-"), \(asked)")
    spotify(false);p.play(0);want(waitFiles{out.sounding},"a paused phone may refuse to pause");refuse=[]

    // The phone was started by hand. Whatever makes a file sound pauses it first, and the two never play together.
    var both=false;out.onPlay={if phone["is_playing"] as? Bool==true {both=true}}
    func poll(_ on:Bool){phone=["item":["id":"sp4","name":"By hand"],"is_playing":on,"progress_ms":60000];p.receive(["event":"state","data":phone])}
    let ways:[(String,()->Void)]=[("Play",{p.toggle()}),("a media key's play",{p.send("resume")}),("Next",{p.send("next")}),("Previous",{p.send("previous")}),("another file",{p.play(2)})]
    for (name,go) in ways {
        poll(false);p.play(1);_=waitFiles{out.sounding && p.playing};out.at=2;poll(false);p.send("pause");poll(true)
        want(p.local && !p.playing,"a paused file left the bar");asked=[];both=false;go()
        want(waitFiles(2){out.sounding && p.playing} && asked.filter{$0=="pause:"}.count==1 && !both,"\(name) with the phone playing: sounding \(out.sounding), both \(both), \(asked)")
        if name=="Play" {want(out.at==2,"the file starts over")}
    }
    p.files.leave();poll(false);p.play(0);_=waitFiles{out.sounding};poll(true);want(p.local && out.sounding,"a report from before the pause ended the file") // the first one may be old
    asked=[];both=false;out.sounding=false;out.ended?(true);want(waitFiles(2){out.sounding && p.playing} && asked==["pause:"] && !both,"the next file with the phone playing: both \(both), \(asked)")
    poll(false);poll(true);want(!p.local && !out.sounding && p.playing && p.now?.key=="sp4","the phone was started while a file played: both go on")
    p.play(0);_=waitFiles{out.sounding};poll(false);p.send("pause");poll(true);refuse=["pause"];phone["is_playing"]=false;p.toggle();want(waitFiles(2){out.sounding} && p.local,"it was already paused, so the refusal means nothing");refuse=[]
    f.patience=0.3;p.files.leave();poll(false);p.play(0);_=waitFiles{out.sounding};poll(true);want(waitFiles(2){!out.sounding && !p.local},"a pause that did nothing leaves both on")
    // A paused phone refused to pause and is started by hand later: its first report counts
    p.files.leave();poll(false);refuse=["pause"];p.play(0);_=waitFiles{out.sounding};_=waitFiles(0.5){false};poll(true);want(!out.sounding && !p.local,"a phone started long after the pause plays along");refuse=[];f.patience=6
    out.onPlay={};poll(false);p.play(0);_=waitFiles{out.sounding}

    // The sleep timer runs out while the next file opens
    var t=Date(),work=[DispatchWorkItem]();let now=sleeper.now,later=sleeper.later;sleeper.now={t};sleeper.later={work.append($1)}
    sleeper.set(.minutes(15));out.slow=0.2;p.send("next");t+=901;work.last?.perform();want(!waitFiles(0.6){out.sounding} && sleeper.plan == .off,"the timer did not stop the next file")
    out.slow=0;p.toggle();want(waitFiles{out.sounding && p.playing},"on again");sleeper.set(.song);t+=200;out.ended?(true);want(!waitFiles(0.4){out.sounding},"End of This Song let the next one start")
    sleeper.set(.off);sleeper.now=now;sleeper.later=later

    // Files that open and break off at once: not round and round
    p.play(0);_=waitFiles{out.sounding};p.send("repeat","context");out.breaks=true;out.log=[];p.send("next");want(waitFiles(2){!p.playing && !out.sounding && out.log.filter{$0=="play"}.count==4},"it never gives up: \(out.log.filter{$0=="play"}.count) starts");_=waitFiles(0.2){false}
    want(out.log.filter{$0=="play"}.count==4,"it goes on: \(out.log.count)");out.breaks=false
    f.enough=0;p.play(0);_=waitFiles{out.sounding};for _ in 0..<5 {out.ended?(false);want(waitFiles{out.sounding} && p.message.hasPrefix("Skipped “"),"one that broke off after a while counts from the start: \(p.message)")}
    p.send("repeat","off")

    // The name of a file goes nowhere
    let l=Lyrics(p,defaults:nil);l.seen={true};l.turn(true);p.showLyrics=true
    if let i=p.rows.firstIndex(where:{$0.title=="secret name"}) {p.play(i)};want(waitFiles{p.now?.title=="secret name"},"the untitled file");l.sync();want(l.page == .missing,"its name is looked up: \(l.page)")
    p.showLyrics=false;l.turn(false);p.files.quit()
#if SOUND
    // Pages opened by their keys and from the palette are not left behind the visualizer
    let v=visual,w=delegate.w!,lists=p.library.rows
    func key(_ s:String,_ c:UInt16,_ flags:NSEvent.ModifierFlags = .command){
        let e=NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:flags,timestamp:0,windowNumber:w.windowNumber,context:nil,characters:s,charactersIgnoringModifiers:s,isARepeat:false,keyCode:c)!
        if !v.key(e) {_=NSApp.mainMenu!.performKeyEquivalent(with:e)}
    }
    for (s,c,flags,page) in [("6",22,.command,"shows"),("7",26,.command,"files"),("a",0,[.command,.option],"artist"),("b",11,[.command,.option],"album")] as [(String,UInt16,NSEvent.ModifierFlags,String)] {
        p.navigate("recent");p.rows=[Song(["id":"x","name":"X","artists":[["name":"A","id":"arx"]],"album":["name":"B","id":"alx"]])!];p.selected=0
        v.show();want(v.open,"no visualizer");key(s,c,flags);want(!v.open && p.section==page,"\(page) opened behind the visualizer: \(v.open), \(p.section)");v.close()
    }
    p.library.rows["lists"]=[Song(["id":"p0","name":"Gymx","kind":"playlist"])!];v.show();delegate.togglePalette()
    if let q=Palette.open {q.field.stringValue="gymx";q.controlTextDidChange(Notification(name:NSControl.textDidChangeNotification));_=q.control(q.field,textView:NSTextView(),doCommandBy:#selector(NSResponder.insertNewline(_:)))}
    want(!v.open && p.section=="playlist","a playlist from the palette opened behind the visualizer");v.close();p.library.rows=lists
#endif
    p.files.quit();p.files=oldFiles;p.transport=old;p.thisMac=mac;p.targetID=target;p.volume=volume;p.resetVolume();p.outputs=[];p.outputName="This Mac";p.now=nil;p.playing=false;p.shuffle=false;p.mode="off";p.source="";p.pages=[:];p.back=[];p.forwardStack=[];p.query="";p.playlist=nil;p.tab="recent";p.message="";p.load()
    check(bad.isEmpty,"local files and the rest\n - "+bad.joined(separator:"\n - "))
}
/// --bench-files: what 5,000 made-up files cost. Hidden, silent, in a temporary folder. The first run reads them, the next is a later launch and tidies up.
func benchFiles(){
    let n=5000,temp=FileManager.default.temporaryDirectory.appendingPathComponent("faster-files-bench"),p=player,store=temp.appendingPathComponent("files.plist")
    let art=Made.picture(0.3),later=FileManager.default.fileExists(atPath:store.path)
    if !later {for i in 0..<n {
        let d=temp.appendingPathComponent("music/Artist \(i/40)/Album \(i/10)");try! FileManager.default.createDirectory(at:d,withIntermediateDirectories:true)
        try! Made.mp3([("TIT2","Song number \(i*7919%n)"),("TPE1","Artist \(i/40)"),("TALB","Album \(i/10)"),("TRCK","\(i%10+1)")],art:i%10==0 ? art:nil,frames:10).write(to:d.appendingPathComponent("\(i%10+1).mp3"))
    }}
    let suite="local.benjaminx.Needle.bench.\(getpid())",defaults=UserDefaults(suiteName:suite)!
    p.transport={let m=try! JSONSerialization.jsonObject(with:$0) as! Object;p.receive(["id":m["id"]!,"data":[Object]()])}
    p.receive(["event":"ready"]);RunLoop.main.run(until:Date()+0.6)
    func cost(_ what:String,_ rest:Double=0.6,_ f:()->Void,_ ok:()->Bool={true}){
        let a=used(),t=Date();f();let done=waitFiles(600,ok),s=Date().timeIntervalSince(t);RunLoop.main.run(until:Date()+rest);let b=used()
        print(String(format:"%@\t%.3f s\t%.1f M instructions\t%.1f MB%@",what,s,b.work-a.work,b.mb,done ? "":"  DID NOT FINISH"));fflush(stdout)
    }
    let next=Files(p,defaults:defaults,store:store);next.out=FakeOut();p.files=next
    cost("nothing",0.6,{})
    if !later {
        cost("first read",1,{p.navigate("files");next.add([temp.appendingPathComponent("music").path])}){p.rows.count==n}
        print("index",(try? Data(contentsOf:store).count) ?? 0,"bytes");UserDefaults().removePersistentDomain(forName:suite);NSApp.terminate(nil);return
    }
    cost("open the page after a launch",0,{p.navigate("files")}){p.rows.count==n}
    cost("look for changes, none",0.6,{next.add([temp.appendingPathComponent("music").path])}){next.idle}
    cost("open the page again",0.6,{p.navigate("home");p.navigate("files")}){p.rows.count==n}
    cost("move the selection, 20 times",0.6,{for i in 0..<20 {p.selected=i%8;RunLoop.main.run(until:Date()+0.05)}})
    cost("play one",0.6,{p.play(3)}){p.playing}
    cost("next, 10 times",0.6,{for _ in 0..<10 {p.send("next");RunLoop.main.run(until:Date()+0.05)}})
    cost("search",0.6,{p.search("album 77");p.load()}){p.rows.count>5 && p.rows.count<100}
    cost("albums",0.6,{p.search("");p.navigate("filealbums")}){p.rows.count==n/10}
    p.files.quit();try? FileManager.default.removeItem(at:temp);UserDefaults().removePersistentDomain(forName:suite);NSApp.terminate(nil)
}
