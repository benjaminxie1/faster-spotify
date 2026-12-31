import AppKit
import CryptoKit
import Network

struct WebError:Error {let text:String;var status=0;var ended=false}   // ended: the saved sign-in is no good any more
/// JSON handed between threads once and never changed.
struct Parsed:@unchecked Sendable {let value:Any?}

/// Spotify's Web API: sign-in, search, library, other devices, and starting several songs at once.
/// Use from the main thread only. Replies come back there, and never after `stop()`.
final class Web {
    static let scopes=["user-read-playback-state","user-modify-playback-state","user-read-currently-playing",
        "playlist-read-private","playlist-read-collaborative","user-read-recently-played","user-library-read"]
    static let failed="Spotify request failed. Check your connection and retry."
    static let noDevice="Open Spotify Web Player or select a device."
    let folder:URL,defaults:UserDefaults
    var api=URL(string:"https://api.spotify.com/v1/")!, accounts=URL(string:"https://accounts.spotify.com/")!
    var port:UInt16=8989
    /// A client ID built into a private copy, with its registered address (see ui.sh). Empty in the public source.
    var builtIn=(id:Bundle.main.object(forInfoDictionaryKey:"BuiltInClientID") as? String,path:Bundle.main.object(forInfoDictionaryKey:"BuiltInClientPath") as? String ?? "/login")
    var openPage:(URL)->Void={NSWorkspace.shared.open($0)}
    var changed:(Object)->Void={_ in}      // what the chosen device plays, a moment after a command
    var watching:()->Bool={true}           // whether anyone needs `changed`
    var expired:()->Void={}
    var warn:(String)->Void={_ in}
    private(set) var target:String?        // the device that commands go to
    private var epoch=0, change=0, edits=0
    private var account=0, unsaved=false   // account changes on sign-out, so a late token of the old one is dropped
    private var token:Object?, refreshing:Task<String,Error>?
    private var pausedUntil=Date.distantPast, quotaUntil=Date.distantPast
    private var reads=[String:Task<Parsed,Error>](), lastWrite:Task<Void,Never>?
    private var listener:NWListener?, visitors=[NWConnection]()
    private var open:URLSession?
    private var session:URLSession {
        if let open {return open}
        let c=URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest=12;c.timeoutIntervalForResource=20;c.urlCache=nil;c.httpShouldSetCookies=false
        let s=URLSession(configuration:c);open=s;return s
    }
    init(folder:URL,defaults:UserDefaults = .standard){self.folder=folder;self.defaults=defaults}

    // MARK: Sign-in
    var clientID:String? {ownID ?? builtIn.id ?? earlierID}
    var ownID:String? {defaults.string(forKey:"clientID")}
    /// Version 0.5 and older kept the ID only in the name of the sign-in file. That sign-in goes on until Sign Out.
    private var earlierID:String? {
        (try? FileManager.default.contentsOfDirectory(atPath:folder.path))?.first{$0.hasSuffix("_token.json")}.map{String($0.dropLast(11))}
    }
    private var backPath:String {ownID==nil && builtIn.id != nil ? builtIn.path:"/login"}
    var redirect:String {"http://127.0.0.1:\(port)"+backPath}
    private var file:URL {folder.appendingPathComponent((clientID ?? "none")+"_token.json")}
    var signedIn:Bool {saved()?["refresh_token"] is String}
    func useClientID(_ text:String)->Bool {
        let id=text.trimmingCharacters(in:.whitespacesAndNewlines).lowercased()
        guard id.count==32,id.allSatisfy({$0.isASCII && $0.isHexDigit}) else{return false}
        account+=1;refreshing=nil;unsaved=false;token=nil;defaults.set(id,forKey:"clientID");return true
    }
    /// Drops everything under way except a token refresh: Spotify may already have replaced the old token. The saved sign-in stays.
    func stop(){
        epoch+=1;change+=1;if !unsaved {token=nil}
        reads=[:];lastWrite=nil;target=nil
        pausedUntil = .distantPast;quotaUntil = .distantPast
        open?.invalidateAndCancel();open=nil
        closeListener()
    }
    /// Before quitting: a refresh under way gets a moment to save its token.
    func finish(_ done:@escaping ()->Void){
        guard let job=refreshing else{done();return}
        var over=false
        func end(){if !over {over=true;done()}}
        Task{@MainActor in _=try? await job.value;end()}
        DispatchQueue.main.asyncAfter(deadline:.now()+3,execute:end)
    }
    var refreshingNow:Bool {refreshing != nil}
    func signOut() throws {
        account+=1;refreshing=nil;unsaved=false
        stop()
        for f in try FileManager.default.contentsOfDirectory(at:folder,includingPropertiesForKeys:nil) where f.lastPathComponent.hasSuffix("_token.json") || f.lastPathComponent=="credentials.json" {
            try FileManager.default.removeItem(at:f)
        }
    }
    private func closeListener(){
        listener?.cancel();listener=nil
        for v in visitors {v.cancel()}
        visitors=[]
    }
    private func random(_ bytes:Int)->String {
        var g=SystemRandomNumberGenerator()
        return Self.plain(Data((0..<bytes).map{_ in UInt8.random(in:0...255,using:&g)}))
    }
    private static func plain(_ d:Data)->String {
        d.base64EncodedString().replacingOccurrences(of:"+",with:"-").replacingOccurrences(of:"/",with:"_").replacingOccurrences(of:"=",with:"")
    }
    /// Opens Spotify's page in the browser and waits for it to come back to this Mac.
    func signIn(_ done:@escaping (String?)->Void){
        guard let id=clientID else{done("Add your client ID first.");return}
        closeListener()
        let mine=epoch,verifier=random(64),state=random(24),back=redirect,path=backPath
        func finish(_ error:String?){if mine==epoch {closeListener();done(error)}}
        let net=NWParameters.tcp
        net.allowLocalEndpointReuse=true
        net.requiredLocalEndpoint = .hostPort(host:"127.0.0.1",port:NWEndpoint.Port(rawValue:port)!)
        guard let l=try? NWListener(using:net) else{done("Another app is in the way of the sign-in. Close it and try again.");return}
        listener=l
        l.stateUpdateHandler={[weak self] s in
            guard let self,self.listener===l else{return}
            switch s {
            case .ready:
                var page=URLComponents(url:self.accounts.appendingPathComponent("authorize"),resolvingAgainstBaseURL:false)!
                page.queryItems=[("client_id",id),("response_type","code"),("redirect_uri",back),("state",state),("scope",Self.scopes.joined(separator:" ")),
                    ("code_challenge_method","S256"),("code_challenge",Self.plain(Data(SHA256.hash(data:Data(verifier.utf8)))))].map{URLQueryItem(name:$0.0,value:$0.1)}
                self.openPage(page.url!)
            case .failed:finish("Another app is in the way of the sign-in. Close it and try again.")
            default:break
            }
        }
        // Browsers open spare connections and ask for icons, so every visitor is served on its own and only the right one counts.
        l.newConnectionHandler={[weak self] c in
            guard let self,self.listener===l else{c.cancel();return}
            self.visitors.append(c);c.start(queue:.main)
            self.firstLine(c,Data()){line in
                guard self.listener===l else{return}
                let words=line.split(separator:" ")
                let url=words.count>1 && words[0]=="GET" ? URLComponents(string:"http://127.0.0.1"+words[1]):nil
                func value(_ n:String)->String? {url?.queryItems?.first{$0.name==n}?.value}
                guard url?.path==path,value("state")==state,value("code") != nil || value("error") != nil else{self.answer(c,"404 Not Found","Not found.");return}
                guard let code=value("code") else{
                    self.answer(c,"200 OK","Sign-in cancelled. You can close this tab.");self.listener?.cancel();self.listener=nil
                    if mine==self.epoch {done("Sign-in was cancelled.")}
                    return
                }
                self.answer(c,"200 OK","You are signed in. Close this tab and return to Faster Spotify.")
                self.listener?.cancel();self.listener=nil
                Task{@MainActor in
                    do {
                        let t=try await self.tokens(["grant_type":"authorization_code","code":code,"redirect_uri":back,"client_id":id,"code_verifier":verifier])
                        guard mine==self.epoch else{return}
                        try self.save(t,after:nil);finish(nil)
                    }catch{finish((error as? WebError)?.text ?? Self.failed)}
                }
            }
        }
        l.start(queue:.main)
        DispatchQueue.main.asyncAfter(deadline:.now()+300){[weak self] in if self?.listener===l {finish("Sign-in took too long. Try again.")}}
    }
    private func firstLine(_ c:NWConnection,_ sofar:Data,_ done:@escaping (String)->Void){
        c.receive(minimumIncompleteLength:1,maximumLength:4096){[weak self] data,_,ended,error in
            let all=sofar+(data ?? Data())
            if let end=all.firstIndex(of:13) {done(String(decoding:all[..<end],as:UTF8.self))}
            else if ended || error != nil || all.count>16_384 {c.cancel()}
            else {self?.firstLine(c,all,done)}
        }
    }
    private func answer(_ c:NWConnection,_ status:String,_ text:String){
        visitors.removeAll{$0===c}
        let page="<!doctype html><meta charset=utf-8><title>Faster Spotify</title><body style='font:18px system-ui;padding:3em'>"+text
        c.send(content:Data("HTTP/1.1 \(status)\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(page.utf8.count)\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n\(page)".utf8),completion:.contentProcessed{_ in c.cancel()})
    }

    // MARK: Tokens. Same file as the old helper, so going back to an older version keeps the sign-in too.
    private func saved()->Object? {
        if token==nil,let d=try? Data(contentsOf:file) {token=try? JSONSerialization.jsonObject(with:d) as? Object}
        return token
    }
    private func fresh(_ t:Object)->Bool {
        guard let text=t["expires_at"] as? String,let end=ISO8601DateFormatter().date(from:text.prefix(19)+"Z") else{return false}
        return end.timeIntervalSinceNow>30
    }
    private func save(_ new:Object,after old:Object?) throws {
        guard let access=new["access_token"] as? String else{throw WebError(text:Self.failed)}
        let life=(new["expires_in"] as? NSNumber)?.intValue ?? 3600
        var t:Object=["access_token":access,"expires_in":life,"expires_at":ISO8601DateFormatter().string(from:Date()+Double(life))]
        t["refresh_token"]=new["refresh_token"] as? String ?? old?["refresh_token"]   // Spotify may leave it out: the old one still counts
        t["scope"]=new["scope"] as? String ?? old?["scope"] ?? ""
        token=t;unsaved=true
        try write()
    }
    private func write() throws {
        guard let t=token else{return}
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        let part=folder.appendingPathComponent("."+UUID().uuidString)
        guard FileManager.default.createFile(atPath:part.path,contents:try JSONSerialization.data(withJSONObject:t),attributes:[.posixPermissions:0o600]),
              rename(part.path,file.path)==0 else{try? FileManager.default.removeItem(at:part);throw WebError(text:"Couldn’t save your sign-in. Is the disk full?")}
        unsaved=false
    }
    @MainActor private func tokens(_ fields:[String:String]) async throws->Object {
        var r=URLRequest(url:accounts.appendingPathComponent("api/token"));r.httpMethod="POST"
        var form=URLComponents();form.queryItems=fields.map{URLQueryItem(name:$0.key,value:$0.value)}
        r.httpBody=Data(Self.strict(form.percentEncodedQuery ?? "").utf8)
        r.setValue("application/x-www-form-urlencoded",forHTTPHeaderField:"Content-Type")
        let own=URLSession(configuration:session.configuration)   // its own, so stop() cannot cut it off
        defer{own.finishTasksAndInvalidate()}
        let (code,head,data)=try await fetch(r,own)
        let body=(try? JSONSerialization.jsonObject(with:data)) as? Object ?? [:]
        if code==200 {return body}
        if code==429 {pausedUntil=max(pausedUntil,Date()+wait(head,1));throw WebError(text:"Spotify rate limit reached. Try again later.",status:429)}
        switch body["error"] as? String {
        case "invalid_grant":throw WebError(text:"Your Spotify sign-in expired. Connect again.",status:400,ended:true)
        case "invalid_client":throw WebError(text:"Spotify doesn’t know this client ID. Check it on Spotify’s site.",status:401)
        default:throw WebError(text:Self.failed,status:code)
        }
    }
    /// A usable access token. Everyone who needs a new one waits for the same request.
    @MainActor private func access(not bad:String?) async throws->String {
        guard let t=saved() else{throw WebError(text:"Sign in again from the Faster Spotify menu.",status:401)}
        if unsaved {try? write()}
        if let a=t["access_token"] as? String,a != bad,fresh(t) {return a}
        if let refreshing {return try await refreshing.value}
        let mine=epoch,who=account
        let job=Task{@MainActor in
            defer{if who==self.account {self.refreshing=nil}}
            do {
                guard let r=t["refresh_token"] as? String else{throw WebError(text:"Your Spotify sign-in expired. Connect again.",ended:true)}
                let new=try await self.tokens(["grant_type":"refresh_token","refresh_token":r,"client_id":self.clientID ?? ""])
                guard who==self.account else{throw CancellationError()}   // signed out meanwhile: do not bring the sign-in back
                do {try self.save(new,after:t)} catch let e as WebError {self.warn(e.text)} catch {self.warn("Couldn’t save your sign-in. Is the disk full?")}
                guard let a=new["access_token"] as? String else{throw WebError(text:Self.failed)}
                return a
            }catch let e as WebError where e.ended && who==self.account {
                try? FileManager.default.removeItem(at:self.file);self.token=nil;self.unsaved=false
                if mine==self.epoch {self.expired()}
                throw e
            }
        }
        refreshing=job
        return try await job.value
    }

    // MARK: Requests
    /// Spotify reads a bare + as a space.
    private static func strict(_ query:String)->String {query.replacingOccurrences(of:"+",with:"%2B")}
    private func wait(_ head:HTTPURLResponse,_ usual:Double)->Double {max(0,head.value(forHTTPHeaderField:"Retry-After").flatMap(Double.init) ?? usual)}
    @MainActor private func fetch(_ r:URLRequest,_ own:URLSession?=nil) async throws->(Int,HTTPURLResponse,Data) {
        let mine=epoch,from=own ?? session
        do {
            // Not data(for:), which starts the request a moment later on another thread: if stop() came in between, the app would crash.
            let (data,head):(Data,URLResponse)=try await withCheckedThrowingContinuation{c in
                from.dataTask(with:r){d,h,e in
                    if let d,let h {c.resume(returning:(d,h))} else {c.resume(throwing:e ?? URLError(.badServerResponse))}
                }.resume()
            }
            guard own != nil || mine==epoch else{throw CancellationError()}
            guard let head=head as? HTTPURLResponse else{throw WebError(text:Self.failed)}
            return (head.statusCode,head,data)
        }catch let e as URLError {
            guard own != nil || mine==epoch else{throw CancellationError()}
            throw WebError(text:e.code == .timedOut ? "Spotify timed out. Please retry.":Self.failed)
        }
    }
    private static func parse(_ d:Data) async->Parsed {Parsed(value:try? JSONSerialization.jsonObject(with:d))}   // off the main thread
    private func pause(_ s:Double) async throws {try await Task.sleep(for:.seconds(s))}
    /// `quiet` requests are ours, not the user's: they never wait or retry, so they cannot hold anything up.
    @MainActor private func call(_ method:String,_ path:String,_ query:[String:String]=[:],_ body:Object?=nil,quiet:Bool=false) async throws->Parsed {
        let mine=epoch
        var url=URLComponents(url:api.appendingPathComponent(path),resolvingAgainstBaseURL:false)!
        if !query.isEmpty {
            url.queryItems=query.sorted{$0.key<$1.key}.map{URLQueryItem(name:$0.key,value:$0.value)}
            url.percentEncodedQuery=Self.strict(url.percentEncodedQuery ?? "")
        }
        var r=URLRequest(url:url.url!);r.httpMethod=method
        if let body {r.httpBody=try JSONSerialization.data(withJSONObject:body);r.setValue("application/json",forHTTPHeaderField:"Content-Type")}
        else if method != "GET" {r.httpBody=Data()}
        let limit=WebError(text:"Spotify rate limit reached. Try again later.",status:429)
        let quota=WebError(text:"Spotify’s request limit for this app is used up. Try again later.",status:429)
        var bad:String?,again=false
        while true {
            guard mine==epoch else{throw CancellationError()}
            if quotaUntil>Date() {throw quota}
            let left=pausedUntil.timeIntervalSinceNow
            if left>0 {
                if quiet || left>(method=="GET" ? 8:2) {throw limit}   // a command that lands much later does more harm than an error
                try await pause(left+Double.random(in:0.05...0.4));continue
            }
            let key=try await access(not:bad)
            guard mine==epoch else{throw CancellationError()}
            r.setValue("Bearer "+key,forHTTPHeaderField:"Authorization")
            let (code,head,data)=try await fetch(r)
            switch code {
            case 200..<300:
                let p=data.isEmpty ? Parsed(value:nil):await Self.parse(data)
                guard mine==epoch else{throw CancellationError()}
                return p
            case 401 where bad==nil:bad=key
            case 401:throw WebError(text:"Sign in again from the Faster Spotify menu.",status:401)
            case 429:
                if String(decoding:data,as:UTF8.self).contains("QUOTA_EXCEEDED") {quotaUntil=Date()+wait(head,300);throw quota}
                pausedUntil=max(pausedUntil,Date()+wait(head,1))
                if again || quiet {throw limit}
                again=true
            case 500... where method=="GET" && !again && !quiet:again=true;try await pause(Double.random(in:0.3...0.7))
            case 403:throw WebError(text:"Spotify denied this action.",status:403)
            default:throw WebError(text:Self.failed,status:code)
            }
        }
    }
    /// Reads of the same thing at the same time share one request.
    @MainActor private func get(_ path:String,_ query:[String:String]=[:],quiet:Bool=false) async throws->Object {
        let mine=epoch
        // What plays is asked for again after a command: an answer from before it would be old.
        let key=path+"?"+query.sorted{$0.key<$1.key}.map{$0.key+"="+$0.value}.joined(separator:"&")+(path.hasPrefix("me/player") ? "#\(change).\(edits)":"")+(quiet ? "~":"")
        let job=reads[key] ?? Task{@MainActor in
            defer{if mine==self.epoch {self.reads[key]=nil}}
            return try await self.call("GET",path,query,quiet:quiet)
        }
        reads[key]=job
        return try await job.value.value as? Object ?? [:]
    }

    // MARK: Operations. Same names and replies as the helper this replaced.
    private static let writes:Set=["track","list","resume","pause","next","previous","volume","shuffle","repeat","seek","add","output"]
    func ask(_ op:String,_ value:String,_ done:@escaping (Object)->Void){
        let mine=epoch,write=Self.writes.contains(op),before=lastWrite
        let job=Task{@MainActor in
            if write {await before?.value}   // commands arrive in the order they were given; reads do not wait for them
            guard mine==self.epoch else{return}
            var reply:Object
            do {reply=["data":try await self.run(op,value)]}
            catch let e as WebError {reply=["error":e.text]}
            catch {reply=["error":Self.failed]}
            if mine==self.epoch {done(reply)}
        }
        if write {lastWrite=job}
    }
    @MainActor private func run(_ op:String,_ value:String) async throws->Any {
        switch op {
        case "search":
            let r=try await get("search",["q":value.trimmingCharacters(in:.whitespacesAndNewlines),"type":"track","limit":"10"])
            return ((r["tracks"] as? Object)?["items"] as? [Any] ?? []).compactMap(Self.track)
        case "recent":
            let r=try await get("me/player/recently-played",["limit":"50"])
            var names=Set<String>()
            return Self.list(r["items"]).compactMap{Self.track($0["track"])}.filter{names.insert($0["name"] as? String ?? "").inserted}
        case "liked":
            let r=try await get("me/tracks",["limit":"50","offset":value])
            return ["more":r["next"] is String,"items":Self.list(r["items"]).compactMap{Self.track($0["track"])}] as Object
        case "playlist":
            let part=value.split(separator:":"),id=try Self.id(part.first)
            do {
                let r=try await get("playlists/\(id)/items",["limit":"50","offset":part.count>1 ? String(part[1]):"0"])
                return ["more":r["next"] is String,"items":Self.list(r["items"]).compactMap{Self.track($0["item"] ?? $0["track"])}] as Object
            }catch let e as WebError where (e.status==403 || e.status==404) {
                throw WebError(text:"Spotify won’t list the songs of this playlist here. You can still play it.",status:e.status)
            }
        case "lists":return try await playlists()
        case "queue":
            let r=try await get("me/player/queue")
            return ["queue":(r["queue"] as? [Any] ?? []).compactMap(Self.item)] as Object
        case "devices":
            let all=try await devices()
            return ["local":"","selected":target as Any? ?? NSNull(),"devices":all] as Object
        case "refresh":return try await playing(quiet:true) as Any? ?? NSNull()
        default:try await command(op,value);return NSNull()
        }
    }
    @MainActor private func playlists() async throws->[Object] {
        func page(_ n:Int) async throws->Object {try await get("me/playlists",["limit":"50","offset":String(n*50)])}
        let first=try await page(0)
        let count=(first["total"] as? NSNumber)?.intValue ?? 0
        var pages=[0:Self.list(first["items"])]
        for start in stride(from:1,to:max(1,(count+49)/50),by:4) {   // four at a time
            let jobs=(start..<min(start+4,(count+49)/50)).map{n in (n,Task{@MainActor in Parsed(value:try await page(n)["items"])})}
            for (n,j) in jobs {pages[n]=Self.list(try await j.value.value)}
        }
        return pages.keys.sorted().flatMap{pages[$0]!}.compactMap{p in
            guard let id=p["id"] as? String,let name=p["name"] as? String else{return nil}
            var o:Object=["id":id,"name":name,"kind":"playlist","owner":[(p["owner"] as? Object)?["display_name"] as? String ?? ""]]
            o["artwork"]=Self.picture(p["images"]);return o
        }
    }
    @MainActor private func devices() async throws->[Object] {
        let r=try await get("me/player/devices")
        let mine:Set=["Needle","Faster Spotify","Faster Spotify Test"]   // names the old helper used
        let all=Self.list(r["devices"]).filter{$0["is_restricted"] as? Bool != true && !mine.contains($0["name"] as? String ?? "")}
        if !all.contains(where:{$0["id"] as? String==target && target != nil}) {
            let web=all.filter{($0["name"] as? String ?? "").lowercased().contains("web player")}
            target=(web.first{$0["is_active"] as? Bool==true} ?? web.first)?["id"] as? String
        }
        return all
    }
    /// What the chosen device plays, or nil when Spotify is playing elsewhere or not at all.
    @MainActor private func playing(quiet:Bool) async throws->Object? {
        guard let target else{return nil}
        var r=try await get("me/player",["additional_types":"track,episode"],quiet:quiet)
        guard (r["device"] as? Object)?["id"] as? String==target else{return nil}
        r["item"]=Self.item(r["item"]);return r
    }
    @MainActor private func command(_ op:String,_ value:String) async throws {
        if op=="output" {
            do {_=try await call("PUT","me/player",[:],["device_ids":[value],"play":false])}
            catch let e as WebError where e.status==404 {target=nil;throw WebError(text:Self.noDevice,status:404)}
            target=value;follow();return
        }
        if target==nil && ["track","list","resume","add","volume"].contains(op) {_=try await devices()}
        guard let device=target else{throw WebError(text:Self.noDevice)}
        let on=["device_id":device]
        func with(_ k:String,_ v:String)->[String:String] {on.merging([k:v]){$1}}
        do {
            switch op {
            case "track":_=try await call("PUT","me/player/play",on,["uris":value.split(separator:",").map{"spotify:track:"+$0}])
            case "list":_=try await call("PUT","me/player/play",on,["context_uri":Song.context(value)])
            case "resume":_=try await call("PUT","me/player/play",on)
            case "pause":_=try await call("PUT","me/player/pause",on)
            case "next","previous":_=try await call("POST","me/player/"+op,on)
            case "seek":_=try await call("PUT","me/player/seek",with("position_ms",value))
            case "volume":_=try await call("PUT","me/player/volume",with("volume_percent",value))
            case "shuffle":_=try await call("PUT","me/player/shuffle",with("state",value))
            case "repeat":_=try await call("PUT","me/player/repeat",with("state",value))
            case "add":_=try await call("POST","me/player/queue",with("uri","spotify:track:"+value));edits+=1;return
            default:throw WebError(text:Self.failed)
            }
        }catch let e as WebError where e.status==404 {
            if target==device {target=nil}
            throw WebError(text:Self.noDevice,status:404)
        }
        follow()
    }
    /// Spotify needs a moment before it reports a change, so look twice. A newer command starts over.
    private func follow(){
        change+=1
        let mine=change
        Task{@MainActor in
            for s in [0.32,1.6] {
                try? await self.pause(s)
                guard mine==self.change,self.watching() else{return}
                do {
                    let state=try await self.playing(quiet:true)
                    if mine==self.change {self.changed(state ?? [:])}   // empty: nothing plays there any more
                }catch{}
            }
        }
    }

    // MARK: Reading replies
    /// Skips empty entries. A plain cast would drop the whole list for one of them.
    private static func list(_ any:Any?)->[Object] {(any as? [Any] ?? []).compactMap{$0 as? Object}}
    private static func id(_ s:Substring?) throws->String {
        guard let s,!s.isEmpty,s.allSatisfy({$0.isASCII && ($0.isLetter || $0.isNumber)}) else{throw WebError(text:failed)}
        return String(s)
    }
    /// The smallest picture that is still sharp in a row.
    private static func picture(_ images:Any?)->String? {
        let all=list(images)
        let width={(o:Object) in (o["width"] as? NSNumber)?.intValue ?? 0}
        return (all.filter{width($0)>=60}.min{width($0)<width($1)} ?? all.last)?["url"] as? String
    }
    /// A song that can be played. Local files, removed songs and podcasts give nil.
    private static func track(_ any:Any?)->Object? {
        guard let t=any as? Object,t["is_playable"] as? Bool != false,t["type"] as? String != "episode" else{return nil}
        return item(t)
    }
    private static func item(_ any:Any?)->Object? {
        guard let t=any as? Object,let name=t["name"] as? String,let id=(t["linked_from"] as? Object)?["id"] as? String ?? t["id"] as? String else{return nil}
        let show=t["show"] as? Object,album=t["album"] as? Object
        var record:Object=["name":album?["name"] as? String ?? show?["name"] as? String ?? ""]
        record["id"]=album?["id"] as? String
        record["artwork"]=picture(album?["images"] ?? t["images"] ?? show?["images"])
        let artists=(t["artists"]==nil ? show.map{[$0]} ?? []:list(t["artists"])).map{["name":$0["name"] as? String ?? "","id":show==nil ? $0["id"] as? String ?? "":""] as Object}
        return ["id":id,"name":name,"artists":artists,"album":record,"duration_ms":(t["duration_ms"] as? NSNumber)?.intValue ?? 0]
    }
}
