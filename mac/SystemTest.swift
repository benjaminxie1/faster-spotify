import SwiftUI
import AppKit
import Network

/// What this Mac would keep, pretended. `wall`: macOS wants the listener's permission first.
final class FakeLogin:LoginPort {
    var on=Set<Bool>(),wall=false,fails=false,log=[String](),opened=0
    func state(_ quiet:Bool)->LoginState {on.contains(quiet) ? (wall ? .waiting:.on):.off}
    func set(_ quiet:Bool,_ to:Bool) throws {
        log.append((to ? "+":"-")+(quiet ? "agent":"app"))
        if fails {throw NSError(domain:"login",code:1,userInfo:[NSLocalizedDescriptionKey:"macOS said no"])}
        if to {on.insert(quiet)} else {on.remove(quiet)}
        if to && wall {throw WebError(text:"Operation not permitted")}   // as macOS does
    }
    func openSettings(){opened+=1}
}
final class FakeLinks:LinkPort {
    let me=URL(fileURLWithPath:"/me.app");var now:URL?,other:URL?=URL(fileURLWithPath:"/other.app"),fails:String?
    var ours:Bool {now==me}
    func give(_ app:URL,_ done:@escaping (String?)->Void){if fails==nil {now=app};done(fails)}
}
/// A stand-in for GitHub on this Mac. Keeps what was asked.
private final class FakeGitHub {
    var status="200 OK",body="{}",asked=[String]()
    var port:UInt16 {line.port?.rawValue ?? 0}
    private let line=try! NWListener(using:{let p=NWParameters.tcp;p.requiredLocalEndpoint = .hostPort(host:"127.0.0.1",port:.any);return p}())
    init(){
        line.newConnectionHandler={[weak self] c in
            c.start(queue:.main)
            c.receive(minimumIncompleteLength:1,maximumLength:65536){d,_,_,_ in
                guard let self else{return}
                self.asked.append(String(decoding:d ?? Data(),as:UTF8.self))
                c.send(content:Data("HTTP/1.1 \(self.status)\r\nContent-Length: \(self.body.utf8.count)\r\nConnection: close\r\n\r\n\(self.body)".utf8),completion:.contentProcessed{_ in c.cancel()})
            }
        }
        line.start(queue:.main)
    }
    func stop(){line.cancel()}
}
/// Settings, the menu-bar item, login, storage, the command from outside, addresses and updates. Hidden, with pretend ports: nothing on this Mac changes.
func testSystem(_ p:Player,_ songs:[Object]){
    var bad=0,sent=[String](),answer:(String,String)->Any?={_,_ in nil}
    func want(_ ok:Bool,_ why:String,_ got:@autoclosure ()->Any=""){if ok {print("ok",why)} else {bad+=1;print("FAIL",why,"-",got())}}
    func settle(_ t:Double){RunLoop.main.run(until:Date()+t)}
    @discardableResult func wait(_ s:Double=5,_ ok:()->Bool)->Bool {let end=Date()+s;while !ok() && Date()<end {settle(0.01)};return ok()}
    let old=p.transport,mac=p.thisMac,w=delegate.w!,fm=FileManager.default,here=fm.currentDirectoryPath
    let temp=URL(fileURLWithPath:"/private/tmp/fs-\(getpid())");try! fm.createDirectory(at:temp,withIntermediateDirectories:true)
    p.transport={
        let m=try! JSONSerialization.jsonObject(with:$0) as! Object,op=m["op"] as! String,v=m["value"] as! String
        sent.append(v.isEmpty ? op:op+" "+v)
        if let a=answer(op,v) {p.receive(a is String ? ["id":m["id"]!,"error":a]:["id":m["id"]!,"data":a])} else {p.receive(["id":m["id"]!,"data":op=="queue" ? ["queue":songs] as Object:op=="saved" ? ["saved":[false]] as Object:songs as Any])}
    }
    func state(_ i:Int?,_ at:Double=50,_ playing:Bool=true,shuffle:Bool=false,mode:String="off"){
        var d:Object=["is_playing":playing,"progress_ms":Int(at*1000),"shuffle_state":shuffle,"repeat_state":mode];if let i {d["item"]=songs[i]}
        p.receive(["event":"state","data":d])
    }
    p.thisMac=false;p.query="";p.navigate("recent");p.resetVolume();state(1)

    // The ports that tests get, and the choices
    want(Bin.all.isEmpty && updates.address.host=="127.0.0.1" && !startsHidden && desk.menu==nil,"tests get no real folder, address or menu-bar item")
    let suite="local.needle.desktest.\(getpid())",box=UserDefaults(suiteName:suite)!,login=FakeLogin(),link=FakeLinks()
    var policies=[NSApplication.ActivationPolicy](),d=Desk(box,login,link);d.policy={policies.append($0)};d.begin()
    want(d.dock && d.barItem && d.menu != nil && d.start == .off,"starts in the Dock and the menu bar, and not at login")
    d.setBar(false);want(!d.barItem && d.menu==nil,"the item goes when turned off")
    d.setDock(false);want(policies==[.accessory] && d.barItem && d.menu != nil,"out of the Dock: the item comes by itself",policies)
    d.setBar(false);want(d.barItem && d.menu != nil,"and can't be turned off")
    want({let e=Desk(box,login,link);e.begin();return !e.dock && e.menu != nil}(),"the choice is kept")
    d.setDock(true);want(policies==[.accessory,.regular] && !d.barItem && d.menu==nil,"back in the Dock it is as it was",policies)
    d.choose(.window);want(login.log==["+app"] && d.start == .window && !d.barItem,"start at login",login.log)
    login.log=[];d.choose(.menu);want(login.log==["-app","+agent"] && d.start == .menu && d.barItem,"in the menu bar: the other entry, and the item",login.log)
    login.log=[];d.setBar(false);want(login.log==["-agent","+app"] && d.start == .window,"no item: starts with the window again",login.log)
    login.on=[];d.sync();want(d.start == .off,"turned off in System Settings shows here")
    login.wall=true;d.choose(.window);want(d.waiting && d.loginError.isEmpty && d.start == .window,"waiting for permission is no error",d.loginError);d.allow();want(login.opened==1,"and the way to it")
    login.wall=false;login.on=[];login.fails=true;d.choose(.window);want(d.start == .off && d.loginError=="macOS said no","an error is told, and the choice stays true",d.loginError);login.fails=false
    d.choose(.off);want(d.loginError.isEmpty && login.on.isEmpty,"off")
    want(!d.links,"Spotify links are left alone");d.setLinks(true);want(d.links && link.now==link.me,"until chosen")
    d.setLinks(false);want(!d.links && link.now==link.other,"and go back to the other app")
    link.fails="No";d.setLinks(true);want(!d.links && d.linkError=="No","a refusal is told");link.fails=nil;d.setLinks(true);link.other=nil;d.setLinks(false);want(d.links && !d.linkError.isEmpty,"nobody else opens them: says so");link.now=nil;d=Desk(nil,login,link)
    UserDefaults().removePersistentDomain(forName:suite)

    // The item's menu
    desk.begin();desk.setBar(true)
    func bar()->[NSMenuItem] {desk.menu.map{desk.menuNeedsUpdate($0);return $0.items} ?? []}
    func pick(_ t:String)->[String] {sent=[];if let m=desk.menu {desk.menuNeedsUpdate(m);let i=m.indexOfItem(withTitle:t);if i>=0 {m.performActionForItem(at:i)}};return sent}
    want(bar().map{$0.title}==["Night Crossing · June Hollow","","Pause","Next","Previous","","Hide Faster Spotify","Settings…","","Quit Faster Spotify"],"the menu",bar().map{$0.title})
    want(pick("Pause")==["pause"] && pick("Next")==["next"] && pick("Previous")==["previous"],"controls the music",sent)
    want(bar().first?.isEnabled==false,"the song is not a button")
    _=pick("Hide Faster Spotify");want(!w.isVisible && bar()[6].title=="Show Faster Spotify","hides the window",bar()[6].title);_=pick("Show Faster Spotify");want(w.isVisible,"and shows it")
    state(nil,0,false);want(bar()[0].title=="Nothing playing" && bar()[2].title=="Play" && bar()[2].isEnabled && !bar()[3].isEnabled,"nothing playing")
    p.ready=false;want(!bar()[2].isEnabled && bar()[6].isEnabled && bar()[9].isEnabled,"signed out: window and Quit still work");p.ready=true;state(1)
    want(Desk.sign.isTemplate && Desk.sign.size==NSSize(width:18,height:18),"its picture takes the menu bar's colour")
    desk.setBar(false)

    // Settings
    want(NSApp.mainMenu!.items[0].submenu!.items.contains{$0.title=="Settings…" && keySign($0)=="⌘,"} && SettingsWindow.open==nil,"⌘, is in the menu, and nothing is made before it")
    delegate.openSettings();let sw=SettingsWindow.open;want(sw?.isVisible==true && sw?.alphaValue==0,"opens, hidden in tests")
    let titles=Settings.groups.flatMap{$0.rows()}.map{$0.title};want(Set(titles).count==titles.count && titles.count>17,"every setting has one home",titles)
    let m=SettingsWindow.model
    want(Settings.find("").count==Settings.groups.count,"no search: all of it")
    want(Settings.find("DOCK").flatMap{$0.rows}.contains{$0.title=="Show in Dock"} && Settings.find("login").flatMap{$0.rows}.map{$0.title}.contains("Start at Login"),"finds by title")
    want(Settings.find("lrclib").flatMap{$0.rows}.map{$0.title}==["Lyrics"] && Settings.find("storage covers").flatMap{$0.rows}.map{$0.title}==["Covers"],"by note, and by section and title",Settings.find("lrclib"))
    want(Settings.find("zzz").isEmpty,"and says when there is nothing")
    func key()->NSEvent {NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[],timestamp:0,windowNumber:sw?.windowNumber ?? 0,context:nil,characters:"\u{1b}",charactersIgnoringModifiers:"\u{1b}",isARepeat:false,keyCode:53)!}
    m.find="dock";settle(0.2);sw?.sendEvent(key());want(m.find.isEmpty && SettingsWindow.open != nil,"Escape clears the search first");sw?.sendEvent(key());want(SettingsWindow.open==nil,"and then closes")
    delegate.openSettings();want(SettingsWindow.open != nil && SettingsWindow.open !== sw,"opens again")
    let mini=p.mini;func row(_ t:String)->Setting? {Settings.groups.flatMap{$0.rows()}.first{$0.title==t}}
    want(row("Show in Menu Bar") != nil && row("Mini Player") != nil && p.mini==mini,"reading the rows changes nothing")
    let choices=delegate.choices();want(choices.contains{$0.title=="Show in Dock" && $0.detail=="Settings"} && choices.filter{$0.title=="Keyboard Shortcuts"}.count==1,"the palette has each setting, and nothing twice")
    SettingsWindow.open?.close();choices.first{$0.title=="Show in Dock"}?.act();want(m.find=="Show in Dock" && SettingsWindow.open != nil,"and opens its row");m.find=""
    want(Settings.command.hasPrefix("sudo ") && Settings.command.contains("/Contents/Helpers/faster-spotify' "),"the line for Terminal",Settings.command)

    // Storage
    let bin=temp.appendingPathComponent("cache"),far=temp.appendingPathComponent("far");for f in [bin.appendingPathComponent("a/b"),far] {try! fm.createDirectory(at:f,withIntermediateDirectories:true)}
    try! Data(count:300_000).write(to:bin.appendingPathComponent("a/b/one"));try! Data(count:900_000).write(to:far.appendingPathComponent("keep"))
    try! fm.createSymbolicLink(at:bin.appendingPathComponent("link"),withDestinationURL:far)
    let size=Bin.size(bin);want(size>=300_000 && size<340_000,"counts files in folders, not behind links",size);want(Bin.size(temp.appendingPathComponent("none"))==0,"no folder: 0")
    var stop:String?
    Bin.all=[Bin(title:"Music Cache",note:"What Spotify’s player keeps so that songs start sooner. 512 MB at most.",button:"Clear",folder:bin,blocked:{stop}){done in Bin.empty(bin);done()}]
    m.measure();want(wait{m.sizes["Music Cache"]==size},"the size is shown",m.sizes)
    func picture(_ name:String,_ side:NSAppearance.Name,_ high:CGFloat=640){
        let v=NSHostingView(rootView:SettingsView(m:m).frame(height:high)),n=NSPanel(contentRect:NSRect(x:0,y:0,width:SettingsView.width,height:high),styleMask:[.titled,.fullSizeContentView],backing:.buffered,defer:true)
        n.isReleasedWhenClosed=false;n.appearance=NSAppearance(named:side);n.contentView=v;conceal(n);n.orderFront(nil);settle(0.3)
        let r=v.bitmapImageRepForCachingDisplay(in:v.bounds)!;v.cacheDisplay(in:v.bounds,to:r);try! r.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:here+"/"+name+".png"));n.close()
    }
    picture("settings",.darkAqua,1900);picture("light-settings",.aqua,1900);m.find="menu bar";picture("settings-find",.darkAqua);m.find="zzz";picture("settings-none",.aqua);m.find=""
    stop="Not now";want(row("Music Cache")?.note=="Not now" && fm.fileExists(atPath:bin.appendingPathComponent("a/b/one").path),"says why it can't be cleared now");stop=nil
    m.clear(Bin.all[0]);want(wait{m.sizes["Music Cache"]==0} && fm.fileExists(atPath:bin.path) && fm.fileExists(atPath:far.appendingPathComponent("keep").path),"clearing empties the folder and nothing else",m.sizes)
    let sly=temp.appendingPathComponent("sly");try! fm.createSymbolicLink(at:sly,withDestinationURL:far);Bin.empty(sly);want(fm.fileExists(atPath:far.appendingPathComponent("keep").path),"a folder that is a link is left alone")
    Bin.all=[];SettingsWindow.open?.close();want(m.sizes.isEmpty,"closed: nothing is kept")

    // The command from outside, with the real program
    let r=Remote(temp.appendingPathComponent("control")){p.remote($0,$1)};r.patience=1.5
    let tool=Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/faster-spotify")
    func cli(_ a:String...)->(code:Int32,out:String,err:String) {
        let c=Process(),o=Pipe(),e=Pipe();c.executableURL=tool;c.arguments=a;c.environment=["FASTER_SPOTIFY_CONTROL":r.path];c.standardOutput=o;c.standardError=e;sent=[]
        do {try c.run()}catch{return (-1,"","\(error)")}
        wait(8){!c.isRunning};if c.isRunning {c.terminate()}
        func text(_ p:Pipe)->String {String(decoding:p.fileHandleForReading.readDataToEndOfFile(),as:UTF8.self)}
        return (c.terminationStatus,text(o),text(e))
    }
    want(cli("play").code==1 && cli("play").err.contains("not running"),"not running: says so");want(cli().code==2 && cli("--help").out.contains("now-playing"),"its help")
    want(r.start() && r.open,"the channel opens")
    func mode(_ s:String)->mode_t {var x=stat();return lstat(s,&x)==0 ? x.st_mode & 0o777:0}
    want(mode(r.path)==0o600 && mode(r.folder.path)==0o700,"only this user can open it",(mode(r.path),mode(r.folder.path)))
    let twin=Remote(r.folder){p.remote($0,$1)};want(!twin.start() && fm.fileExists(atPath:r.path),"a second copy of the app does not take it over")
    state(1)
    let quiet=cli("next");want(quiet==(0,"","") && sent==["next"],"next, and no words",(quiet,sent))
    want(cli("previous").code==0 && sent==["previous"],"previous",sent);want(cli("play-pause").code==0 && sent==["pause"],"play-pause",sent)
    want(cli("play").code==0 && sent.isEmpty,"play while playing does nothing",sent);state(1,50,false);want(cli("play").code==0 && sent==["resume"],"play",sent);want(cli("pause").code==0 && sent.isEmpty,"pause while paused",sent)
    state(1);want(cli("pause").code==0 && sent==["pause"],"pause",sent)
    want(cli("seek","15").code==0 && sent==["seek 65000"],"seek on",sent);want(cli("seek","-15").code==0 && sent==["seek 50000"],"and back",sent);want(cli("seek","--","-10").code==0 && sent==["seek 40000"],"as Spotifast writes it",sent);want(cli("seek","1:30").code==0 && sent==["seek 90000"],"and to a place",sent)
    want(cli("volume","40").code==0 && sent==["volume 40"] && p.volume==40,"volume",sent);want(cli("volume","+10").code==0 && p.volume==50,"louder",p.volume);want(cli("volume","-20").code==0 && p.volume==30,"quieter",p.volume)
    want(cli("mute").code==0 && p.volume==0 && cli("mute").code==0 && p.volume==30,"mute and back",p.volume)
    want(cli("shuffle").code==0 && sent==["shuffle true"] && cli("shuffle","off").code==0 && sent==["shuffle false"],"shuffle",sent);want(cli("repeat").code==0 && sent==["repeat context"] && cli("repeat","track").code==0 && sent==["repeat track"],"repeat",sent)
    state(1);let line=cli("now-playing").out;want(line=="Night Crossing · June Hollow  0:50 / 3:14\n","now-playing",line)
    let raw=cli("now-playing","--raw").out.dropLast().components(separatedBy:"\t");want(raw.count==12 && raw[0]=="playing" && raw[1]=="Night Crossing" && raw[2]=="June Hollow" && raw[3]=="First Light" && raw[4]=="50000" && raw[5]=="194000" && raw[7]=="off" && raw[10]=="unknown","now-playing --raw",raw)
    want(cli("like").code==1,"a sign-in that can't like says so");p.canEdit=true;_=p.edit;want(cli("like").code==0 && wait{sent.contains{$0.hasPrefix("like ")}},"like",sent);p.canEdit=false
    answer={op,_ in op=="devices" ? ["local":"","selected":"k","devices":[["id":"k","name":"Kitchen\tone","type":"Speaker","volume_percent":30],["id":NSNull(),"name":"TV","is_restricted":true]]] as Object:nil}
    let list=cli("devices").out;want(list=="* k  Kitchen one\n  -  TV\n","devices",list)
    let json=(try? JSONSerialization.jsonObject(with:Data(cli("devices","--raw").out.utf8))) as? [Object];want(json?.count==2 && json?[0]["id"] as? String=="k" && json?[0]["active"] as? Bool==true && json?[1]["id"] as? String=="","devices --raw",json as Any);answer={_,_ in nil}
    let id="4uLU6hMCjMI75M1A2tKUQC"
    for (a,o) in [("spotify:track:"+id,"track "+id),("spotify:album:"+id,"list album:"+id),("https://open.spotify.com/playlist/\(id)?si=1","list "+id),("spotify:artist:"+id,"list artist:"+id),("spotify:episode:"+id,"episode "+id)] {let c=cli("play-uri",a);want(c.code==0 && sent==[o],"play-uri "+a,(c,sent))}
    answer={op,_ in op=="find" ? [["id":"hit","name":"Hit","kind":"album"]] as [Object]:nil}
    want(cli("play-search","blue","hour").code==0 && sent==["find track:blue hour","track hit"],"play-search",sent);want(cli("play-search","--kind","album","x").code==0 && sent==["find album:x","list album:hit"],"and of a kind",sent)
    answer={op,_ in op=="find" ? [Object]():nil};let none=cli("play-search","nothing");want(none.code==1 && none.err.contains("nothing found"),"nothing found",none)
    answer={_,_ in "Spotify said no"};let no=cli("next");want(no.code==1 && no.err.contains("Spotify said no") && no.out.isEmpty,"an error is told",no);answer={_,_ in nil}
    w.orderOut(nil);want(cli("show").code==0 && w.isVisible,"show")
    for a in [["signout"],["output","x"],["like","x"],["volume","400"],["volume","4x"],["volume"],["seek"],["seek","99999999999999999999"],["shuffle","maybe"],["play-uri","file:///etc/passwd"],["play-uri","spotify:user:me"],["play-search"],["play-search","--kind","user","x"],["now-playing","--all"],["next","next"],[""],["plCreate","x"]] {
        let c=Process(),e=Pipe();c.executableURL=tool;c.arguments=a;c.environment=["FASTER_SPOTIFY_CONTROL":r.path];c.standardError=e;c.standardOutput=Pipe();sent=[];try! c.run();wait(8){!c.isRunning}
        want(c.terminationStatus==1 && sent.isEmpty,"refused: "+a.joined(separator:" "),sent)
    }
    p.ready=false;want(cli("next").code==1 && sent.isEmpty,"signed out: refused");p.ready=true
    let quick=p.transport;p.transport={_ in};let slow=cli("next");want(slow.code==1 && slow.err.contains("no answer"),"Spotify never answers: gives up",slow);p.transport=quick
    // Visitors that behave badly
    func visit(_ bytes:[UInt8],hang:Bool=false)->[UInt8] {
        let s=socket(AF_UNIX,SOCK_STREAM,0);defer{close(s)};var a=sockaddr_un();a.sun_family=sa_family_t(AF_UNIX);withUnsafeMutableBytes(of:&a.sun_path){$0.copyBytes(from:Array(r.path.utf8))}
        guard withUnsafePointer(to:&a,{$0.withMemoryRebound(to:sockaddr.self,capacity:1){connect(s,$0,socklen_t(MemoryLayout<sockaddr_un>.size))}})==0 else{return [0]}
        var on:Int32=1;setsockopt(s,SOL_SOCKET,SO_NOSIGPIPE,&on,4);_=write(s,bytes,bytes.count);if !hang {shutdown(s,SHUT_WR)}
        _=fcntl(s,F_SETFL,O_NONBLOCK);var got=[UInt8](),b=[UInt8](repeating:0,count:256),over=false
        wait(4){let n=read(s,&b,256);if n>0 {got+=b[..<n]} else if n==0 || errno != EAGAIN {over=true};return over};return over ? got:[1]
    }
    sent=[];want(visit(Array("next".utf8)).isEmpty && visit([0xff,0xfe,0]).isEmpty && visit([]).isEmpty && visit([UInt8](repeating:65,count:9000)+[0]).isEmpty && sent.isEmpty,"half a command, no text, nothing and far too much: no answer",sent)
    want(visit(Array("next\0".utf8),hang:true).isEmpty && sent.isEmpty,"one that never finishes is dropped",sent)
    want(visit(Array("next\0".utf8))==Array("y".utf8) && sent==["next"],"and the next one is served",sent)
    let friend=r.friend;r.friend={_ in false};sent=[];want(visit(Array("next\0".utf8)).isEmpty && sent.isEmpty,"another user is not served",sent);r.friend=friend
    r.stop();want(!fm.fileExists(atPath:r.path) && !r.open,"closing takes the socket away")
    fm.createFile(atPath:r.path,contents:nil);want(r.start() && cli("next").code==0,"what a crash left is replaced");r.stop()
    try? fm.removeItem(at:r.folder);try! fm.createSymbolicLink(at:r.folder,withDestinationURL:far);want(!r.start(),"a folder that is a link is refused")
    let deep=Remote(URL(fileURLWithPath:"/private/tmp/"+String(repeating:"x",count:120))){_,_ in};want(!deep.start(),"a path that is too long too");try? fm.removeItem(atPath:"/private/tmp/"+String(repeating:"x",count:120))

    // Addresses given to the app
    func give(_ s:String){sent=[];delegate.application(NSApp,open:[URL(string:s)!]);settle(0.15)}
    give("spotify:album:"+id);want(p.section=="album" && p.playlist?.key==id && !sent.contains{$0.hasPrefix("list") || $0.hasPrefix("track")},"an album's address opens its page and plays nothing",(p.section,sent))
    give("spotify:show:"+id);want(p.section=="show" && p.playlist?.key==id,"a podcast's",p.section);give("spotify:track:"+id);want(p.section=="search" && sent==["search spotify:track:"+id],"a song's finds it",sent)
    give("spotify:search:blue%20hour");want(p.query=="blue hour","a search",p.query);let before=(p.section,p.query)
    for s in ["https://example.com/","spotify:user:me","spotify:album:../../x","file:///etc/passwd"] {give(s);want(sent.isEmpty && p.query==before.1,"left alone: "+s,sent)}
    p.ready=false;give("spotify:album:"+id);give("spotify:artist:"+id);want(sent.isEmpty,"waits for the sign-in");p.ready=true;settle(0.2);want(p.section=="artist","and then opens the last one",p.section);p.ready=false;p.ready=true;settle(0.1);p.query="";p.navigate("recent")

    // Updates
    for (a,b,newer) in [("0.9","0.10",true),("0.8","v0.9",true),("0.9","0.9.0",false),("1.0","0.99",false),("0.9","0.9.1",true),("0.9","1.0-beta",false),("0.9","../../evil",false),("0.9","",false)] {
        want((Updates.parts(b).map{Updates.parts(a)!.lexicographicallyPrecedes($0)} ?? false)==newer,"\(b) \(newer ? "is":"is not") newer than \(a)")
    }
    let hub=FakeGitHub(),us="local.needle.updatetest.\(getpid())",ud=UserDefaults(suiteName:us)!;wait{hub.port>0}
    var day=Date(timeIntervalSince1970:2_000_000_000),went=[String]()
    func made()->Updates {let u=Updates(ud);u.address=URL(string:"http://127.0.0.1:\(hub.port)/latest")!;u.current="0.9";u.now={day};u.open={went.append($0.absoluteString)};return u}
    var u=made();want(u.on && u.found==nil && hub.asked.isEmpty,"asks nothing by itself")
    hub.body=#"{"tag_name":"v0.10","html_url":"https://evil.example/"}"#;u.daily();want(wait{!u.asking && u.found=="v0.10"} && u.version=="0.10" && u.fresh,"finds a newer version",u.found as Any)
    let heads=hub.asked.first?.lowercased().components(separatedBy:"\r\n").filter{!$0.isEmpty} ?? []
    want(heads.first=="get /latest http/1.1" && Set(heads.dropFirst().map{String($0.prefix{$0 != ":"})}).isSubset(of:["host","accept","user-agent","accept-language","accept-encoding","connection","priority"]) && heads.contains("user-agent: faster spotify") && heads.contains("accept-language: en"),"says nothing about the listener",heads)
    for _ in 0..<5 {u.daily()};day+=86000;u.daily();settle(0.2);want(hub.asked.count==1,"once a day",hub.asked.count)
    u=made();u.daily();settle(0.2);want(hub.asked.count==1,"also after starting again",hub.asked.count);day+=500;u.daily();want(wait{hub.asked.count==2 && !u.asking},"and again the next day",hub.asked.count)
    let badge=NSHostingView(rootView:UpdateBadge(u:u,wide:true));want(badge.fittingSize.width>100,"the top bar says so",badge.fittingSize)
    u.show();want(went==["https://github.com/benjaminxie1/faster-spotify/releases/tag/v0.10"] && !u.fresh && u.found != nil,"opens our page, whatever the answer said, and the top bar is quiet again",went);want(!made().fresh,"and stays so")
    hub.body=#"{"tag_name":"v0.11"}"#;day+=90000;u.daily();want(wait{u.found=="v0.11"} && u.fresh,"a later one is told again")
    hub.body=#"{"tag_name":"v0.9"}"#;u.ask();want(wait{!u.asking} && u.found==nil && !u.failed,"up to date")
    hub.body="<html>";u.ask();want(wait{!u.asking} && u.failed && u.found==nil,"an answer that makes no sense");hub.status="500 No";u.ask();want(wait{!u.asking} && u.failed,"an error")
    hub.status="404 Not Found";hub.body="{}";u.ask();want(wait{!u.asking} && !u.failed && u.found==nil,"nothing released yet is no error")
    hub.status="200 OK";hub.body=#"{"tag_name":"v2"}"#;u.ask();u.turnOn(false);settle(0.3);want(u.found==nil && !u.asking,"turned off while asking: forgets");let n=hub.asked.count;day+=900000;u.daily();settle(0.2);want(hub.asked.count==n && !made().on,"off: asks nothing, and stays off",hub.asked.count)
    hub.stop();UserDefaults().removePersistentDomain(forName:us)
    want(NSApp.windows.allSatisfy{$0.alphaValue==0 || !$0.isVisible} && !NSApp.isActive,"nothing was shown by the system part")
    p.transport=old;p.thisMac=mac;try? fm.removeItem(at:temp)
    check(bad==0,"\(bad) system checks")
}
