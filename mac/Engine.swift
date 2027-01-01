import Foundation
import Darwin

// Plays audio on this Mac with Spotify Soloist, Spotify's official headless player.
// The app owns the process, and controls it over a loopback WebSocket.
// Docs: https://developer.spotify.com/documentation/soloist
final class Engine {
    enum Phase:Equatable {case missing,installing,needsKey,starting,needsPairing,ready,failed(String)}
    static let deviceName="Faster Spotify Player"
    static let archive=URL(string:"https://soloist-builds.spotifycdn.com/soloist_release_osx_arm64.tar.gz")!
    var binary:URL, data:URL, cache:URL
    var changed:((Phase)->Void)?, event:((Object)->Void)?
    var pairingGrace=4.0;private var doubt:(run:Int,turn:Int)?,doubts=0
    private(set) var phase:Phase = .missing {didSet{if phase != oldValue {changed?(phase)}}}
    var pid:pid_t? {process.flatMap{$0.isRunning ? $0.processIdentifier:nil}}
    private var process:Process?, socket:URLSessionWebSocketTask?
    private var token=0, retriedUpdate=false
    private var life=0   // changes on sign-out, so an install or key save that finishes later does not start the player again
    private var waiting=[(name:String,done:(String?)->Void)]()
    private var queueWaiting=[([Object])->Void]()
    private let session=URLSession(configuration:.ephemeral)
    let defaults:UserDefaults
    init(folder:URL,defaults:UserDefaults = .standard){
        self.defaults=defaults
        binary=folder.appendingPathComponent("bin/soloist")
        data=folder.appendingPathComponent("soloist")
        cache=FileManager.default.urls(for:.cachesDirectory,in:.userDomainMask)[0].appendingPathComponent("Faster Spotify")
    }
    var hasKey:Bool {
        get{defaults.bool(forKey:"soloistKey")}
        set{defaults.set(newValue,forKey:"soloistKey")}
    }

    // MARK: process
    func start(volume:Int){
        halt()
        guard FileManager.default.isExecutableFile(atPath:binary.path) else{phase = .missing;return}
        guard hasKey else{phase = .needsKey;return}
        phase = .starting
        let mine=token, proc=Process(), port=data.appendingPathComponent("ws.port")
        do {
            for dir in [data,cache] {try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])}
            clearOrphan()
            try? FileManager.default.removeItem(at:port)
            proc.executableURL=binary
            proc.arguments=["--device-name",Self.deviceName,"--data-dir",data.path,"--cache-dir",cache.path,"--cache-size","512","--initial-volume",String(volume),"--ws","127.0.0.1:0"]
            proc.environment=ProcessInfo.processInfo.environment.merging(["MallocSpaceEfficient":"1"]){$1}   // as in Info.plist: less memory for a little more work
            proc.standardInput=FileHandle.nullDevice
            proc.standardOutput=FileHandle.nullDevice
            proc.standardError=FileHandle.nullDevice
            proc.terminationHandler={p in
                let code=p.terminationStatus
                DispatchQueue.main.async{self.exited(mine,code,volume)}
            }
            try proc.run()
            process=proc
            findPort(port,mine,60)
        }catch{phase = .failed(tr("Couldn’t start the player: %@",error.localizedDescription))}
        // Builds expire after 90 days. Fetch a new one early; it is used from the next launch.
        let installed=defaults.object(forKey:"soloistInstalled") as? Date ?? .distantPast
        if Date().timeIntervalSince(installed)>45*86400 {fetch{_ in}}
    }
    private func halt(){
        token+=1
        socket?.cancel(with:.goingAway,reason:nil);socket=nil
        if let p=process,p.isRunning {p.terminate()}
        process=nil
        let old=waiting,asked=queueWaiting;waiting=[];queueWaiting=[]
        for w in old {w.done("The player stopped.")}
        for done in asked {done([])}
    }
    func stop(){life+=1;halt();phase=FileManager.default.isExecutableFile(atPath:binary.path) ? (hasKey ? .starting:.needsKey) : .missing}
    private func exited(_ mine:Int,_ code:Int32,_ volume:Int){
        guard mine==token else{return}
        halt()
        if code==10 && !retriedUpdate {
            retriedUpdate=true
            install{err in if err==nil {self.start(volume:volume)}}
        }else{phase = .failed(code==10 ? "This player build has expired and couldn’t be updated." : tr("The player quit unexpectedly (code %lld).",Int(code)))}
    }
    // If the app crashed, its old player may still hold the data folder.
    private func clearOrphan(){
        guard let text=try? String(contentsOf:data.appendingPathComponent("soloist.pid"),encoding:.utf8),
              let pid=Int32(text.trimmingCharacters(in:.whitespacesAndNewlines)),pid>1 else{return}
        var buf=[CChar](repeating:0,count:4096)
        guard proc_pidpath(pid,&buf,4096)>0,String(cString:buf)==binary.resolvingSymlinksInPath().path else{return}
        kill(pid,SIGTERM)
        for _ in 0..<20 where kill(pid,0)==0 {usleep(50_000)}
    }
    private func findPort(_ file:URL,_ mine:Int,_ tries:Int){
        guard mine==token else{return}
        if let text=try? String(contentsOf:file,encoding:.utf8),let port=UInt16(text.trimmingCharacters(in:.whitespacesAndNewlines)),port>0 {
            let s=session.webSocketTask(with:URL(string:"ws://127.0.0.1:\(port)")!)
            s.maximumMessageSize=8<<20
            socket=s;s.resume();listen(s,mine);return
        }
        guard tries>0 else{halt();phase = .failed("The player didn’t open its control port.");return}
        DispatchQueue.main.asyncAfter(deadline:.now()+0.1){self.findPort(file,mine,tries-1)}
    }

    // MARK: messages
    private func listen(_ s:URLSessionWebSocketTask,_ mine:Int){
        s.receive{result in DispatchQueue.main.async{
            guard mine==self.token else{return}
            switch result {
            case .success(let frame):
                var bytes:Data?
                if case .string(let t)=frame {bytes=Data(t.utf8)} else if case .data(let d)=frame {bytes=d}
                if let bytes,let m=try? JSONSerialization.jsonObject(with:bytes) as? Object {self.receive(m)}
                self.listen(s,mine)
            case .failure:
                // A real exit is reported by the termination handler, which knows the exit code.
                DispatchQueue.main.asyncAfter(deadline:.now()+1){
                    guard mine==self.token else{return}
                    self.halt();self.phase = .failed("Lost contact with the player.")
                }
            }
        }}
    }
    private func receive(_ m:Object){
        switch m["type"] as? String {
        case "auth_state":
            if m["logged_in"] as? Bool ?? false {doubt=nil;phase = .ready}
            else if phase != .needsPairing && doubt?.run != token {   // a paired player says this too, for a moment, until it has reached Spotify
                doubts+=1;doubt=(token,doubts);phase = .starting;let mine=doubts
                DispatchQueue.main.asyncAfter(deadline:.now()+pairingGrace){guard self.doubt?.turn==mine,self.doubt?.run==self.token else{return};self.doubt=nil;self.phase = .needsPairing}
            }
        case "command_result":
            if let i=waiting.firstIndex(where:{$0.name==m["command"] as? String}) {waiting.remove(at:i).done(nil)}
        case "error":
            if !waiting.isEmpty {waiting.removeFirst().done(m["message"] as? String ?? "The player rejected that.")}
        case "queue_changed":
            let list=(m["upcoming"] as? [Object] ?? []).compactMap{$0["item"] as? Object}.map(Self.track)
            let ask=queueWaiting;queueWaiting=[]
            for done in ask {done(list)}
            event?(["type":"queue","items":list])
        default:break
        }
        event?(m)
    }
    func command(_ name:String,_ fields:Object=[:],_ done:@escaping (String?)->Void={_ in}){
        guard phase == .ready,let socket else{done("Playback on this Mac isn’t ready yet.");return}
        var m=fields;m["type"]="command";m["command"]=name
        if !name.hasPrefix("get_") {
            if waiting.count>=32 {waiting.removeFirst().done(nil)}   // never answered; don’t let these pile up
            waiting.append((name,done))
        }
        socket.send(.string(String(decoding:try! JSONSerialization.data(withJSONObject:m),as:UTF8.self))){_ in}
    }
    func queue(_ done:@escaping ([Object])->Void){
        guard phase == .ready else{done([]);return}
        queueWaiting.append(done);command("get_queue",["limit":50])
    }
    // Soloist entity -> the Web API shape Song already understands
    static func track(_ e:Object)->Object {
        let d=e["decorations"] as? Object ?? [:]
        func name(_ x:Object?)->String {((x?["decorations"] as? Object)?["identity"] as? Object)?["name"] as? String ?? ""}
        let covers=(d["visual_identity"] as? Object)?["cover"] as? [Object] ?? []
        let cover=(covers.first{$0["size"] as? String=="default"} ?? covers.first)?["url"] as? String
        func id(_ x:Object?)->String {(x?["uri"] as? String ?? "").split(separator:":").last.map(String.init) ?? ""}   // may be missing
        let parent=(d["parent"] as? Object)?["entity"] as? Object   // a song's album, an episode's podcast
        let made=(d["creators"] as? [Object] ?? []).map{["name":name($0["entity"] as? Object),"id":id($0["entity"] as? Object)]}
        var album:Object=["name":name(parent),"id":id(parent)]
        if let cover {album["images"]=[["url":cover]]}
        return ["id":e["uri"] as? String ?? "","name":name(e),"album":album,
                "artists":(e["uri"] as? String ?? "").hasPrefix("spotify:episode:") ? [["name":name(parent),"id":""]]:made,
                "duration_ms":((d["playback"] as? Object)?["duration_ms"] as? NSNumber)?.intValue ?? 0]
    }

    // MARK: setup
    /// Hands the key to `soloist setup-api-key` over stdin, so it never appears in arguments or logs.
    func saveKey(_ key:String,_ done:@escaping (String?)->Void){
        let key=key.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !key.isEmpty,key.utf8.count<=4096,key.utf8.allSatisfy({$0>32 && $0<127}) else{done("That doesn’t look like a Soloist API key.");return}
        halt()
        let mine=life,proc=Process(),pipe=Pipe()
        do{
            try FileManager.default.createDirectory(at:data,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
            clearOrphan()
            proc.executableURL=binary;proc.arguments=["setup-api-key","--data-dir",data.path]
            proc.standardInput=pipe;proc.standardOutput=FileHandle.nullDevice;proc.standardError=FileHandle.nullDevice
            proc.terminationHandler={p in let ok=p.terminationStatus==0;DispatchQueue.main.async{
                if ok {self.hasKey=true}
                done(mine != self.life ? "Signed out.":ok ? nil:"Soloist couldn’t save the key.")
            }}
            try proc.run()
            try pipe.fileHandleForWriting.write(contentsOf:Data((key+"\n").utf8))
            try pipe.fileHandleForWriting.close()
        }catch{done(tr("Couldn’t run Soloist: %@",error.localizedDescription))}
    }
    func forgetKey(){halt();hasKey=false;phase = .needsKey}
    func install(_ done:@escaping (String?)->Void){
        phase = .installing
        let mine=life
        fetch{err in
            guard mine==self.life else{done("Signed out.");return}
            if let err {self.phase = .failed(err)}
            done(err)
        }
    }
    /// Downloads Spotify's official build and swaps it in.
    private func fetch(_ done:@escaping (String?)->Void){
        let target=binary
        func finish(_ e:String?){DispatchQueue.main.async{
            if e==nil {self.defaults.set(Date(),forKey:"soloistInstalled")}
            done(e)
        }}
        session.downloadTask(with:Self.archive){file,response,error in
            guard let file,(response as? HTTPURLResponse)?.statusCode==200 else{finish(tr("Couldn’t download Soloist from Spotify. %@",error?.localizedDescription ?? ""));return}
            let fm=FileManager.default
            let temp=fm.temporaryDirectory.appendingPathComponent("soloist-"+UUID().uuidString)
            defer{try? fm.removeItem(at:temp)}
            do{
                try fm.createDirectory(at:temp,withIntermediateDirectories:true)
                let tar=Process();tar.executableURL=URL(fileURLWithPath:"/usr/bin/tar")
                tar.arguments=["-xzf",file.path,"-C",temp.path]
                try tar.run();tar.waitUntilExit()
                let fresh=temp.appendingPathComponent("soloist")
                guard tar.terminationStatus==0,fm.isExecutableFile(atPath:fresh.path) else{finish("The Soloist download was incomplete.");return}
                // Only ever run a build signed by Spotify's Apple developer team.
                let check=Process();check.executableURL=URL(fileURLWithPath:"/usr/bin/codesign")
                check.arguments=["--verify","--strict","-R=anchor apple generic and certificate leaf[subject.OU] = \"2FNC3A47ZF\" and identifier \"com.spotify.soloist\"",fresh.path]
                check.standardError=FileHandle.nullDevice
                try check.run();check.waitUntilExit()
                guard check.terminationStatus==0 else{finish("The download wasn’t signed by Spotify, so it wasn’t installed.");return}
                try fm.createDirectory(at:target.deletingLastPathComponent(),withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
                if fm.fileExists(atPath:target.path) {_=try fm.replaceItemAt(target,withItemAt:fresh)}else{try fm.moveItem(at:fresh,to:target)}
                finish(nil)
            }catch{finish(tr("Couldn’t install Soloist: %@",error.localizedDescription))}
        }.resume()
    }
}
