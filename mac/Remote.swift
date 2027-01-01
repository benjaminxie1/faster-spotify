// The commands and the fields of `now-playing --raw` follow Spotifast, MIT, see THIRD_PARTY.md.
import AppKit
import Combine
import Darwin

// Control from outside the app: the faster-spotify command (remote.c) through a socket, and spotify: addresses.

/// A socket only this user can open: mode 0600 in a folder of mode 0700, and whoever connects must be the same user.
/// It carries the commands of `Player.remote` and nothing else. It sleeps until somebody connects.
final class Remote {
    static let longest=4096
    let folder:URL
    var run:([String],@escaping (Bool,String)->Void)->Void
    var friend:(Int32)->Bool={fd in var u=uid_t(),g=gid_t();return getpeereid(fd,&u,&g)==0 && u==getuid()}
    var patience=12.0   // seconds for an answer from Spotify
    private let q=DispatchQueue(label:"remote",qos:.userInitiated)
    private var source:DispatchSourceRead?
    var path:String {folder.appendingPathComponent("socket").path}
    var open:Bool {source != nil}
    init(_ folder:URL,_ run:@escaping ([String],@escaping (Bool,String)->Void)->Void){self.folder=folder;self.run=run}
    private func address<T>(_ use:(UnsafePointer<sockaddr>,socklen_t)->T)->T? {
        var a=sockaddr_un();a.sun_family=sa_family_t(AF_UNIX)
        let bytes=Array(path.utf8);guard bytes.count<MemoryLayout.size(ofValue:a.sun_path) else{return nil}
        withUnsafeMutableBytes(of:&a.sun_path){$0.copyBytes(from:bytes)}
        return withUnsafePointer(to:&a){$0.withMemoryRebound(to:sockaddr.self,capacity:1){use($0,socklen_t(MemoryLayout<sockaddr_un>.size))}}
    }
    @discardableResult func start()->Bool {
        guard source==nil else{return true}
        try? FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        var s=stat()
        guard lstat(folder.path,&s)==0,s.st_mode & S_IFMT==S_IFDIR,s.st_uid==getuid(),chmod(folder.path,0o700)==0 else{return false}   // not a link to somewhere else
        // Another copy of the app that runs keeps its socket; one left by a crash goes.
        let probe=socket(AF_UNIX,SOCK_STREAM,0);defer{close(probe)}
        guard let there=address({connect(probe,$0,$1)}),there != 0 else{return false}
        unlink(path)
        let fd=socket(AF_UNIX,SOCK_STREAM,0);guard fd>=0 else{return false}
        // Nobody can connect before listen(), and by then only the owner may.
        guard address({bind(fd,$0,$1)})==0,chmod(path,0o600)==0,fcntl(fd,F_SETFL,O_NONBLOCK)==0,fcntl(fd,F_SETFD,FD_CLOEXEC)==0,listen(fd,8)==0 else{close(fd);unlink(path);return false}
        let r=DispatchSource.makeReadSource(fileDescriptor:fd,queue:q)
        r.setEventHandler{[weak self] in while case let c=accept(fd,nil,nil),c>=0 {if let self {self.serve(c)} else {close(c)}}}
        r.setCancelHandler{close(fd)}
        source=r;r.resume();return true
    }
    func stop(){guard let s=source else{return};source=nil;unlink(path);s.cancel()}
    /// On `q`, one visitor at a time. A visitor gets two seconds to say what it wants.
    private func serve(_ c:Int32){
        var on:Int32=1,limit=timeval(tv_sec:1,tv_usec:0)
        _=fcntl(c,F_SETFD,FD_CLOEXEC);_=fcntl(c,F_SETFL,0)
        setsockopt(c,SOL_SOCKET,SO_NOSIGPIPE,&on,socklen_t(MemoryLayout<Int32>.size))
        for o in [SO_RCVTIMEO,SO_SNDTIMEO] {setsockopt(c,SOL_SOCKET,o,&limit,socklen_t(MemoryLayout<timeval>.size))}
        guard friend(c) else{close(c);return}
        var all=[UInt8](),b=[UInt8](repeating:0,count:Self.longest+1),whole=false;let end=ProcessInfo.processInfo.systemUptime+2
        while all.count<=Self.longest,ProcessInfo.processInfo.systemUptime<end {
            let n=read(c,&b,b.count)
            if n==0 {whole=true;break}
            if n<0 {break}
            all+=b[..<n]
        }
        guard whole,all.count<=Self.longest,all.last==0,let text=String(bytes:all.dropLast(),encoding:.utf8) else{close(c);return}
        let words=text.split(separator:"\0",omittingEmptySubsequences:false).map(String.init)
        DispatchQueue.main.async{
            var over=false
            let answer={(ok:Bool,text:String) in
                guard !over else{return}
                over=true
                self.q.async{
                    let out=Array(((ok ? "y":"n")+text).utf8);var at=0
                    while at<out.count {let n=out[at...].withUnsafeBytes{write(c,$0.baseAddress,$0.count)};if n<=0 {break};at+=n}
                    close(c)
                }
            }
            DispatchQueue.main.asyncAfter(deadline:.now()+self.patience){answer(false,"no answer from Spotify")}
            self.run(words,answer)
        }
    }
}
let remote=Remote(player.folder.appendingPathComponent("control")){player.remote($0,$1)}

extension Player {
    /// Everything the faster-spotify command can do. What is not here is refused.
    func remote(_ words:[String],_ done:@escaping (Bool,String)->Void){
        guard let verb=words.first else{done(false,"no command");return}
        var rest=Array(words.dropFirst());if rest.first=="--" {rest.removeFirst()}
        let ok={done(true,"")},no={(why:String) in done(false,why)},one=rest.count==1 ? rest[0]:nil
        let odd={no("\(verb) does not take that. See faster-spotify --help")}
        let reply:(Object)->Void={r in if let e=r["error"] as? String {no(tr(e))} else {ok()}}
        func plain(_ act:()->Void){if rest.isEmpty {act()} else {odd()}}
        let known:Set=["play-pause","play","pause","next","previous","seek","volume","mute","shuffle","repeat","like","now-playing","devices","play-uri","play-search","show"]
        guard known.contains(verb) else{no("unknown command. See faster-spotify --help");return}
        if verb=="show" {plain{delegate.show();ok()};return}
        guard ready else{no("not signed in to Spotify");return}
        switch verb {
        case "play-pause":plain{toggle();ok()}
        case "play":plain{if !playing && (!listStarting || local) {toggle()};ok()}
        case "pause":plain{if playing || listStarting || local {send("pause",done:reply)} else {ok()}}
        case "next","previous":plain{send(verb,done:reply)}
        case "mute":plain{changeVolume(volume==0 ? lastVolume:0);ok()}
        case "seek":
            guard let t=one else{odd();return}
            guard let s=now,s.seconds>0 else{no("nothing is playing");return}
            if let m=t.wholeMatch(of:#/([0-9]{1,3}):([0-5][0-9])/#) {nudgeSeek(Int(m.1)!*60+Int(m.2)!-elapsed);ok()}
            else if let by=Int(t),abs(by)<=86400 {nudgeSeek(by);ok()} else {odd()}
        case "volume":
            guard let t=one,let n=Int(t),abs(n)<=100 else{odd();return}
            if "+-".contains(t.first!) {nudgeVolume(n)} else {changeVolume(n)};ok()
        case "shuffle":
            guard rest.isEmpty || one=="on" || one=="off" else{odd();return}
            send("shuffle",String(one.map{$0=="on"} ?? !shuffle),done:reply)
        case "repeat":
            guard rest.isEmpty || ["off","context","track"].contains(one ?? "") else{odd();return}
            send("repeat",one ?? (mode=="off" ? "context":mode=="context" ? "track":"off"),done:reply)
        case "like":
            plain{
                guard let s=now,s.kind=="track" else{no("no song is playing");return}
                guard let edit else{no("this sign-in cannot like songs");return}
                edit.like(s);ok()
            }
        case "now-playing":
            guard rest.isEmpty || one=="--raw" else{odd();return}
            done(true,one==nil ? playingLine:playingFields)
        case "devices":
            guard rest.isEmpty || one=="--raw" else{odd();return}
            askDevices{[self] in done(true,deviceList(one != nil))}
        case "play-uri":
            guard let l=one.flatMap({SongLink($0,kinds:["track","album","artist","playlist","episode"])}) else{no("not a Spotify address that can be played");return}
            start(l.kind,l.id,reply)
        default:   // play-search
            var kind="track"
            if rest.first=="--kind" {guard rest.count>1,["track","album","artist","playlist"].contains(rest[1]) else{odd();return};kind=rest[1];rest.removeFirst(2)}
            let text=rest.joined(separator:" ").trimmingCharacters(in:.whitespacesAndNewlines)
            guard !text.isEmpty else{odd();return}
            helper("find",kind+":"+text){[self] r in
                if let e=r["error"] as? String {no(tr(e));return}
                guard let hit=(r["data"] as? [Object])?.first.flatMap(Song.init) else{no("nothing found for “\(text)”");return}
                start(kind,hit.key,reply)
            }
        }
    }
    private func start(_ kind:String,_ id:String,_ done:@escaping (Object)->Void){
        if kind=="track" || kind=="episode" {source="";send(kind,id,done:done)}
        else {send("list",(kind=="playlist" ? "":kind+":")+id){r in if r["error"] != nil {self.source=""};done(r)}}
    }
    private func askDevices(_ done:@escaping ()->Void){
        var wait:AnyCancellable?
        wait=$listing.dropFirst().filter{!$0}.first().receive(on:DispatchQueue.main).sink{_ in done();wait?.cancel();wait=nil}
        listDevices()
    }
    private var playingLine:String {
        guard let s=now else{return tr("Nothing playing")}
        return s.title+(s.artist.isEmpty ? "":" · "+s.artist)+"  "+stamp(elapsed)+" / "+stamp(s.seconds)+(playing ? "":"  (paused)")
    }
    /// New fields go at the end, so that scripts keep working.
    private var playingFields:String {
        let s=now,saved=s.flatMap{s in edit.flatMap{$0.known[s.key]}}
        return [s==nil ? "stopped":playing ? "playing":"paused",s?.title ?? "",s?.artist ?? "",s?.album ?? "",String(elapsed*1000),String((s?.seconds ?? 0)*1000),String(volume),
            shuffle ? "on":"off",mode,s?.cover ?? "",saved.map{$0 ? "yes":"no"} ?? "unknown",outputName]
            .map{$0.replacing(#/[\t\n\r]/#,with:" ")}.joined(separator:"\t")
    }
    private func deviceList(_ raw:Bool)->String {
        let all=outputs.map{d in ["id":d.locked ? "":d.id,"name":d.name,"type":d.kind,"active":d.id==targetID,"volume":d.volume] as Object}
        if raw {return (try? JSONSerialization.data(withJSONObject:all,options:[.sortedKeys,.withoutEscapingSlashes])).map{String(decoding:$0,as:UTF8.self)} ?? "[]"}
        return outputs.map{d in (d.id==targetID ? "* ":"  ")+(d.locked ? "-":d.id)+"  "+d.name.replacing(#/[\t\n\r]/#,with:" ")}.joined(separator:"\n")
    }

    // MARK: addresses
    /// Opens the page of a spotify: address. It starts no music: a web page can send one too.
    func openAddress(_ text:String)->Bool {
        let low=text.lowercased()
        if low.hasPrefix("spotify:search:") {
            guard let words=String(text.dropFirst(15)).replacingOccurrences(of:"+",with:" ").removingPercentEncoding,!words.isEmpty,words.count<300 else{return false}
            turned?();search(words);load();return true
        }
        guard let l=SongLink(text,kinds:["track","album","artist","playlist","show"]) else{return false}
        turned?()
        switch l.kind {
        case "track":search("spotify:track:"+l.id);load()   // search shows that one song
        case "show":open(Song(["id":l.id,"name":place("show").title,"kind":"show"])!)
        default:return follow(text)
        }
        return true
    }
}
/// An address that came before the app was ready waits here; only the last one counts.
private var given:(text:String,watch:AnyCancellable)?
extension Delegate {
    func application(_ application:NSApplication,open urls:[URL]){
        guard let text=urls.last(where:{$0.scheme?.lowercased()=="spotify"})?.absoluteString,text.count<1000 else{return}
        show()
        if player.ready {given=nil;_=player.openAddress(text);return}
        given=(text,player.$ready.filter{$0}.first().receive(on:DispatchQueue.main).sink{_ in let t=given?.text;given=nil;if let t,player.ready {_=player.openAddress(t)}})
    }
}
