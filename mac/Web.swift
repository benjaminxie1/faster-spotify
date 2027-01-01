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
    /// Likes and playlist changes. Asked for on top while `editing` is on.
    static let editScopes=["user-library-modify","playlist-modify-public","playlist-modify-private"]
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
    var editing=true                       // whether the next sign-in asks for `editScopes` too
    var warn:(String)->Void={_ in}
    private(set) var target:String?        // the device that commands go to
    private var epoch=0, change=0, edits=0
    private var account=0, unsaved=false   // account changes on sign-out, so a late token of the old one is dropped
    private var userID:String?             // whose playlists may be changed; asked once per sign-in
    private var token:Object?, refreshing:Task<String,Error>?
    private var pausedUntil=Date.distantPast, quotaUntil=Date.distantPast
    private var reads=[String:Task<Parsed,Error>](), lastWrite:Task<Void,Never>?, lastEdit:Task<Void,Never>?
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
    /// Whether this sign-in may like songs and change playlists.
    var canEdit:Bool {Set((saved()?["scope"] as? String ?? "").split(separator:" ").map(String.init)).isSuperset(of:Self.editScopes)}
    /// A sign-in from 0.5 used a client ID that was not the user's own; a new one needs theirs.
    var needsOwnID:Bool {ownID==nil && builtIn.id==nil}
    static func clientID(_ text:String)->String? {
        let id=text.trimmingCharacters(in:.whitespacesAndNewlines).lowercased()
        return id.count==32 && id.allSatisfy({$0.isASCII && $0.isHexDigit}) ? id:nil
    }
    func useClientID(_ text:String)->Bool {
        guard let id=Self.clientID(text) else{return false}
        account+=1;refreshing=nil;unsaved=false;token=nil;defaults.set(id,forKey:"clientID");return true
    }
    /// Drops everything under way except a token refresh: Spotify may already have replaced the old token. The saved sign-in stays.
    func stop(){
        epoch+=1;change+=1;if !unsaved {token=nil}
        reads=[:];lastWrite=nil;lastEdit=nil;userID=nil;people=[:];target=nil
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
    /// A new client ID is kept only once Spotify has said yes; until then the saved sign-in stays the one in use.
    func signIn(as new:String?=nil,_ done:@escaping (String?)->Void){
        guard let id=new ?? clientID else{done("Add your client ID first.");return}
        closeListener()
        let mine=epoch,verifier=random(64),state=random(24),path=new==nil ? backPath:"/login",back="http://127.0.0.1:\(port)"+path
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
                page.queryItems=[("client_id",id),("response_type","code"),("redirect_uri",back),("state",state),("scope",(Self.scopes+(self.editing ? Self.editScopes:[])).joined(separator:" ")),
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
                        self.account+=1;self.refreshing=nil;self.userID=nil   // a late token of the sign-in this replaces is dropped
                        if let new {self.unsaved=false;self.token=nil;self.defaults.set(new,forKey:"clientID")}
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
        let page="<!doctype html><meta charset=utf-8><title>Faster Spotify</title><body style='font:18px system-ui;padding:3em'>"+tr(text)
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
        try await read(path,query,quiet:quiet).value as? Object ?? [:]
    }
    @MainActor private func read(_ path:String,_ query:[String:String]=[:],quiet:Bool=false) async throws->Parsed {
        let mine=epoch
        // What plays is asked for again after a command, and everything after an edit: an answer from before it would be old.
        let key=path+"?"+query.sorted{$0.key<$1.key}.map{$0.key+"="+$0.value}.joined(separator:"&")+"#\(path.hasPrefix("me/player") ? change:0).\(edits)"+(quiet ? "~":"")
        let job=reads[key] ?? Task{@MainActor in
            defer{if mine==self.epoch {self.reads[key]=nil}}
            return try await self.call("GET",path,query,quiet:quiet)
        }
        reads[key]=job
        return try await job.value
    }

    // MARK: Operations. Same names and replies as the helper this replaced.
    private static let writes:Set=["track","episode","list","resume","pause","next","previous","volume","shuffle","repeat","seek","add","addOn","output"]
    private static let changes:Set=["like","unlike","plAdd","plRemove","plMove","plCreate","plRename","plEdit","follow","unfollow"]   // in order too, but never in the way of the player
    func ask(_ op:String,_ value:String,_ done:@escaping (Object)->Void){
        let mine=epoch,library=Self.changes.contains(op),write=library || Self.writes.contains(op),before=library ? lastEdit:lastWrite
        let job=Task{@MainActor in
            if write {await before?.value}   // commands arrive in the order they were given; reads do not wait for them
            guard mine==self.epoch else{return}
            var reply:Object
            do {reply=["data":try await self.run(op,value)]}
            catch let e as WebError {reply=["error":e.text]}
            catch {reply=["error":Self.failed]}
            guard mine==self.epoch else{return}
            if library {self.edits+=1}   // after a failure too: it may have worked all the same
            done(reply)
        }
        if library {lastEdit=job} else if write {lastWrite=job}
    }
    @MainActor private func run(_ op:String,_ value:String) async throws->Any {
        switch op {
        case "search":
            if let l=SongLink(value),l.kind=="track" {return [try await get("tracks/"+l.id)].compactMap(Self.track)}
            let r=try await get("search",["q":value.trimmingCharacters(in:.whitespacesAndNewlines),"type":"track,show,episode","limit":"10"])
            func found(_ k:String)->[Any] {(r[k] as? Object)?["items"] as? [Any] ?? []}
            let songs=found("tracks").compactMap(Self.track),shows=found("shows").compactMap{Self.row($0,"show")},episodes=found("episodes").compactMap{Self.episode($0)}
            return shows.isEmpty && episodes.isEmpty ? songs:["songs":songs,"shows":shows,"episodes":episodes] as Object
        case "find":   // "kind:words": the best match, for the faster-spotify command
            let part=value.split(separator:":",maxSplits:1).map(String.init);guard part.count==2,["track","album","artist","playlist"].contains(part[0]) else{throw WebError(text:Self.failed)}
            let all=Self.list((try await get("search",["q":part[1],"type":part[0],"limit":"5"])[part[0]+"s"] as? Object)?["items"])
            return Array(all.compactMap{part[0]=="track" ? Self.track($0):part[0]=="playlist" ? playlist($0):Self.row($0,part[0])}.prefix(1))
        case "recent":
            let r=try await get("me/player/recently-played",["limit":"50"])
            var names=Set<String>()
            return Self.list(r["items"]).compactMap{Self.track($0["track"])}.filter{names.insert($0["name"] as? String ?? "").inserted}
        case "contexts":   // when which list last played, as far as Spotify tells
            var last=[String:Int]()
            for o in Self.list(try await get("me/player/recently-played",["limit":"50"])["items"]) {
                let at=when(o["played_at"] as? String),album=((o["track"] as? Object)?["album"] as? Object)?["id"] as? String
                for k in [((o["context"] as? Object)?["uri"] as? String)?.split(separator:":").suffix(2).joined(separator:":"),album.map{"album:"+$0}] {if let k {last[k]=max(last[k] ?? 0,at)}}
            }
            return last
        case "news":return try await news()
        case "liked":
            let r=try await get("me/tracks",["limit":"50","offset":value])
            return Self.whole(r,Self.list(r["items"]).compactMap{o in var t=Self.track(o["track"]);t?["added_at"]=o["added_at"];return t})
        case "playlist":
            let part=value.split(separator:":"),id=try Self.id(part.first)
            do {
                let r=try await get("playlists/\(id)/items",["limit":"50","offset":part.count>1 ? String(part[1]):"0"])
                let from=part.count>1 ? Int(part[1]) ?? 0:0
                let songs=(r["items"] as? [Any] ?? []).enumerated().compactMap{i,any->Object? in
                    guard let o=any as? Object,var t=Self.track(o["item"] ?? o["track"]) else{return nil}
                    t["position"]=from+i;t["added_at"]=o["added_at"]
                    if let id=(o["added_by"] as? Object)?["id"] as? String,!id.isEmpty {t["added_by"]=people[id] ?? id}
                    return t   // what is left out still counts
                }
                return Self.whole(r,songs)
            }catch let e as WebError where (e.status==403 || e.status==404) {
                throw WebError(text:"Spotify won’t list the songs of this playlist here. You can still play it.",status:e.status)
            }
        case "lists":
            let me=Task{@MainActor in await self.user()},all=try await playlists(),id=await me.value
            return all.map{owned($0,id)}
        case "about":
            let id=try Self.id(value[...])
            guard let row=playlist(try await get("playlists/"+id,["fields":"id,name,description,public,images,collaborative,owner(id,display_name)"])) else{throw WebError(text:Self.failed)}
            return owned(row,await user())
        case "albums":
            let r=try await get("me/albums",["limit":"50","offset":value])
            return ["more":r["next"] is String,"items":Self.list(r["items"]).compactMap{Self.saved($0,"album")}] as Object
        case "album":return try await album(value)
        case "shows":
            let r=try await get("me/shows",["limit":"50","offset":value])
            return ["more":r["next"] is String,"items":Self.list(r["items"]).compactMap{Self.saved($0,"show")}] as Object
        case "show":return try await show(value)
        case "artist":return try await artist(Self.id(value[...]))
        case "saved":return ["saved":try await liked(value.split(separator:",").map{try Self.id($0)})] as Object
        case _ where Self.changes.contains(op):return try await change(op,value)
        case "queue":
            let r=try await get("me/player/queue")
            return ["queue":(r["queue"] as? [Any] ?? []).compactMap(Self.item)] as Object
        case "devices":
            let all=try await devices(playing:value=="playing")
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
        return pages.keys.sorted().flatMap{pages[$0]!}.compactMap(playlist)
    }
    private func playlist(_ p:Object)->Object? {
        guard let id=p["id"] as? String,let name=p["name"] as? String else{return nil}
        let owner=p["owner"] as? Object,who=owner?["display_name"] as? String ?? ""
        var o:Object=["id":id,"name":name,"kind":"playlist","owner":[who]]
        o["detail"]=p["description"] as? String;o["public"]=p["public"] as? Bool
        o["by"]=owner?["id"] as? String;o["shared"]=p["collaborative"] as? Bool
        if let by=o["by"] as? String,!who.isEmpty {people[by]=who}
        o["artwork"]=Self.picture(p["images"]);return o
    }
    private var people=[String:String]()   // names by user ID. Spotify gives only the ID of who added a song.
    private func owned(_ p:Object,_ id:String?)->Object {
        let mine=id != nil && p["by"] as? String==id
        return canEdit && (mine || p["shared"] as? Bool==true) ? p.merging(["own":true,"mine":mine]){$1}:p
    }
    private static func whole(_ r:Object,_ songs:[Object])->Object {
        var o:Object=["more":r["next"] is String,"items":songs];o["total"]=(r["total"] as? NSNumber)?.intValue;return o
    }
    /// nil when unknown: then only shared playlists count as yours, until the next try.
    @MainActor private func user() async->String? {
        guard canEdit else{return nil}
        if userID==nil {userID=(try? await get("me"))?["id"] as? String}
        return userID
    }
    @MainActor private func album(_ value:String) async throws->Object {
        let part=value.split(separator:":"),id=try Self.id(part.first),from=part.count>1 ? String(part[1]):"0"
        func page() async throws->Object {try await get("albums/\(id)/tracks",["limit":"50","offset":from])}
        let later=from=="0" ? nil:Task{@MainActor in Parsed(value:try await page())}
        let about=try await get("albums/\(id)")
        guard let row=Self.row(about,"album") else{throw WebError(text:Self.failed)}
        // The album brings its first songs along. Ask again only if those are not a full page.
        var r=try await later?.value.value as? Object ?? about["tracks"] as? Object ?? [:]
        if later==nil,r["items"]==nil || r["next"] is String && (r["items"] as? [Any])?.count != 50 {r=try await page()}
        let record:Object=["id":id,"name":row["name"]!,"images":about["images"] ?? NSNull()]   // songs in here do not name their album
        return ["more":r["next"] is String,"album":row,"items":Self.list(r["items"]).compactMap{Self.track($0.merging(["album":record]){$1})}]
    }
    /// A podcast and 50 of its episodes. Spotify sends the newest first but does not promise it, so each page is put in order.
    @MainActor private func show(_ value:String) async throws->Object {
        let part=value.split(separator:":"),id=try Self.id(part.first),from=part.count>1 ? String(part[1]):"0"
        let list=Task{@MainActor in Parsed(value:try await get("shows/\(id)/episodes",["limit":"50","offset":from]))}
        guard let row=Self.row(try await get("shows/\(id)"),"show") else{throw WebError(text:Self.failed)}
        let r=try await list.value.value as? Object ?? [:],day={(o:Object) in o["date"] as? String ?? ""}
        let all=Self.list(r["items"]).compactMap{Self.episode($0,of:row)}.enumerated()
        return ["more":r["next"] is String,"show":row,"items":all.sorted{day($0.element)==day($1.element) ? $0.offset<$1.offset:day($0.element)>day($1.element)}.map{$0.element}]
    }
    /// The newest episodes of the podcasts saved last. One podcast that fails does not take the others along.
    @MainActor private func news(now:Date=Date()) async throws->[Object] {
        let shows=Self.list(try await get("me/shows",["limit":"8","offset":"0"])["items"]).compactMap{Self.row($0["show"],"show")}
        let jobs=shows.map{s in (s,Task{@MainActor in Parsed(value:try await get("shows/\(Self.id((s["id"] as? String).map{$0[...]}))/episodes",["limit":"3","offset":"0"]))})}
        let since=ISO8601DateFormatter().string(from:now-30*86400).prefix(10);var all=[Object]()
        for (s,j) in jobs {all+=Self.list((try? await j.value.value as? Object)?["items"]).compactMap{Self.episode($0,of:s)}.filter{($0["date"] as? String ?? "")>=since}}
        return Array(all.enumerated().sorted{let a=$0.element["date"] as? String ?? "",b=$1.element["date"] as? String ?? "";return a==b ? $0.offset<$1.offset:a>b}.map{$0.element}.prefix(12))
    }
    @MainActor private func artist(_ id:String) async throws->Object {
        func page(_ n:Int)->Task<Parsed,Error> {Task{@MainActor in Parsed(value:try await get("artists/\(id)/albums",["include_groups":"album,single","limit":"10","offset":String(n*10)]))}}
        let start=page(0)
        guard let row=Self.row(try await get("artists/\(id)"),"artist"),let name=row["name"] as? String else{throw WebError(text:Self.failed)}
        // Spotify has no list of an artist's songs any more, so search by name and keep the ones that are really theirs.
        let search=Task{@MainActor in Parsed(value:try await get("search",["q":"artist:\""+name.replacingOccurrences(of:"\"",with:"")+"\"","type":"track","limit":"10"])["tracks"])}
        let first=try await start.value.value as? Object ?? [:],total=(first["total"] as? NSNumber)?.intValue ?? 30
        let rest=first["next"] is String ? (1..<max(1,min(3,(total+9)/10))).map(page):[]
        var albums=Self.list(first["items"]),names=Set<String>()
        for p in rest {albums+=Self.list((try await p.value.value as? Object)?["items"])}
        let songs=Self.list((try await search.value.value as? Object)?["items"]).filter{Self.list($0["artists"]).contains{$0["id"] as? String==id}}
        return ["artist":row,"songs":songs.compactMap(Self.track),
            "albums":albums.compactMap{Self.row($0,"album")}.filter{names.insert(($0["name"] as? String ?? "").lowercased()).inserted}]
    }
    /// Which of these songs are liked, in the same order.
    @MainActor private func liked(_ ids:[String]) async throws->[Bool] {
        let parts=stride(from:0,to:ids.count,by:40).map{Array(ids[$0..<min($0+40,ids.count)])}
        let jobs=parts.map{part in Task{@MainActor in try await read("me/library/contains",["uris":part.map{"spotify:track:"+$0}.joined(separator:",")])}}
        var all=[Bool]()
        for j in jobs {all+=try await j.value.value as? [Bool] ?? []}
        guard all.count==ids.count else{throw WebError(text:Self.failed)}
        return all
    }
    @MainActor private func change(_ op:String,_ value:String) async throws->Any {
        guard canEdit else{throw WebError(text:"This sign-in can’t change your library.",status:403)}
        let part=value.split(separator:":",maxSplits:op=="plRename" || op=="plEdit" ? 1:op=="plMove" ? 3:2,omittingEmptySubsequences:false)
        func name(_ s:Substring?) throws->String {
            let n=(s ?? "").trimmingCharacters(in:.whitespacesAndNewlines)
            guard !n.isEmpty else{throw WebError(text:"Give the playlist a name.")}
            return n
        }
        if op=="plCreate" {
            let p=try await call("POST","me/playlists",[:],["name":name(value[...]),"public":false]).value as? Object
            guard var row=Self.row(p,"playlist") else{throw WebError(text:Self.failed)}
            row["owner"]=[(p?["owner"] as? Object)?["display_name"] as? String ?? ""];row["own"]=true;row["mine"]=true
            return row
        }
        /// One ID, or several with commas between them, up to what one request takes.
        func ids(_ text:Substring?,_ most:Int) throws->[String] {
            let all=try (text ?? "").split(separator:",",omittingEmptySubsequences:false).map{try Self.id($0)}
            guard all.count<=most else{throw WebError(text:Self.failed)}
            return all
        }
        if op=="like" || op=="unlike" {
            guard part.count==1 else{throw WebError(text:Self.failed)}
            _=try await call(op=="like" ? "PUT":"DELETE","me/library",["uris":try ids(part.first,40).map{"spotify:track:"+$0}.joined(separator:",")]);return NSNull()
        }
        let id=try Self.id(part.first),items="playlists/\(id)/items"
        func songs() throws->[String] {try ids(part.count==2 || op=="plAdd" && part.count==3 ? part[1]:nil,100).map{"spotify:track:"+$0}}
        switch op {
        case "follow","unfollow":_=try await call(op=="follow" ? "PUT":"DELETE","me/library",["uris":"spotify:playlist:"+id])
        case "plEdit":   // only what changed is sent
            guard part.count==2,var new=(try? JSONSerialization.jsonObject(with:Data(part[1].utf8))) as? Object else{throw WebError(text:Self.failed)}
            if let n=new["name"] as? String {new["name"]=try name(n[...])}
            _=try await call("PUT","playlists/\(id)",[:],new)
        case "plAdd":
            var body:Object=["uris":try songs()]
            if part.count==3 {
                guard let at=Int(part[2]),at>=0 else{throw WebError(text:Self.failed)}
                body["position"]=at
            }
            _=try await call("POST",items,[:],body)
        case "plRemove":_=try await call("DELETE",items,[:],["items":songs().map{["uri":$0]}])
        case "plRename":_=try await call("PUT","playlists/\(id)",[:],["name":name(part.count>1 ? part[1]:nil)])
        default:
            guard part.count==3 || part.count==4,let from=Int(part[1]),let to=Int(part[2]),from>=0,to>=0 else{throw WebError(text:Self.failed)}
            let moved=part.count==4 ? try ids(part[3],50):[""]   // songs that stand together move as one
            if part.count==4 {   // positions are only right while nobody else has changed the playlist
                func right() async throws->Bool {
                    let r=try await get(items,["limit":String(moved.count),"offset":"\(from)"])
                    return Self.list(r["items"]).map{Self.track($0["item"] ?? $0["track"])?["id"] as? String}==moved
                }
                var ok=try await right()
                if !ok {try await Task.sleep(nanoseconds:600_000_000);ok=try await right()}   // Spotify may still answer with the order from before our last change
                guard ok else{throw WebError(text:"This playlist was changed somewhere else, so nothing was moved. Try again.")}
            }
            _=try await call("PUT",items,[:],["range_start":from,"insert_before":to,"range_length":moved.count])
        }
        return NSNull()
    }
    /// Whether Spotify takes commands for a device from other apps.
    private static func free(_ d:Object)->Bool {d["is_restricted"] as? Bool != true && (d["id"] as? String)?.isEmpty==false}
    /// Devices that take commands first, then the ones that can only be named.
    /// `playing`: when none of ours is active, also ask what plays. Spotify leaves such a speaker out of the list, or gives it no ID.
    @MainActor private func devices(playing:Bool=false) async throws->[Object] {
        let was=epoch
        var found=Self.list(try await get("me/player/devices")["devices"])
        if playing,!found.contains(where:{Self.free($0) && $0["is_active"] as? Bool==true}),
           let now=try? await get("me/player",["additional_types":"track,episode"],quiet:true),var d=now["device"] as? Object,!Self.free(d) {
            d["is_playing"]=now["is_playing"]
            let id=d["id"] as? String,i=found.firstIndex{id==nil ? $0["name"] as? String==d["name"] as? String:$0["id"] as? String==id}
            if let i {if id != nil || !Self.free(found[i]) {found[i].merge(d){$1}}} else {found.append(d)}
        }
        guard was==epoch else{throw CancellationError()}
        let mine:Set=["Needle","Faster Spotify","Faster Spotify Test"]   // names the old helper used
        found.removeAll{mine.contains($0["name"] as? String ?? "")}
        let all=found.filter(Self.free)
        if !all.contains(where:{$0["id"] as? String==target && target != nil}) {
            let web=all.filter{($0["name"] as? String ?? "").lowercased().contains("web player")}
            target=(web.first{$0["is_active"] as? Bool==true} ?? web.first)?["id"] as? String
        }
        return all+found.filter{!Self.free($0)}
    }
    /// What the chosen device plays, or nil when Spotify is playing elsewhere or not at all.
    @MainActor private func playing(quiet:Bool) async throws->Object? {
        guard let target else{return nil}
        var r=try await get("me/player",["additional_types":"track,episode"],quiet:quiet)
        guard let d=r["device"] as? Object,d["id"] as? String==target else{return nil}
        guard Self.free(d) else{self.target=nil;return nil}   // Spotify stopped taking commands for it
        r["item"]=Self.item(r["item"]);return r
    }
    @MainActor private func command(_ op:String,_ value:String) async throws {
        if op=="addOn" {   // "device entry": the queue of a device that need not be the chosen one
            let part=value.split(separator:" ").map(String.init);guard part.count==2 else{throw WebError(text:Self.failed)}
            _=try await call("POST","me/player/queue",["device_id":part[0],"uri":Song.uri(part[1])]);edits+=1;return
        }
        if op=="output" {
            do {_=try await call("PUT","me/player",[:],["device_ids":[value],"play":false])}
            catch let e as WebError where e.status==404 {target=nil;throw WebError(text:Self.noDevice,status:404)}
            target=value;follow();return
        }
        if target==nil && ["track","episode","list","resume","add","volume"].contains(op) {_=try await devices()}
        guard let device=target else{throw WebError(text:Self.noDevice)}
        let on=["device_id":device]
        func with(_ k:String,_ v:String)->[String:String] {on.merging([k:v]){$1}}
        do {
            switch op {
            case "track":_=try await call("PUT","me/player/play",on,["uris":value.split(separator:",").map{"spotify:track:"+$0}])
            case "episode":_=try await call("PUT","me/player/play",on,["uris":["spotify:episode:"+value]])
            case "list":_=try await call("PUT","me/player/play",on,["context_uri":Song.context(value)])
            case "resume":_=try await call("PUT","me/player/play",on)
            case "pause":_=try await call("PUT","me/player/pause",on)
            case "next","previous":_=try await call("POST","me/player/"+op,on)
            case "seek":_=try await call("PUT","me/player/seek",with("position_ms",value))
            case "volume":_=try await call("PUT","me/player/volume",with("volume_percent",value))
            case "shuffle":_=try await call("PUT","me/player/shuffle",with("state",value))
            case "repeat":_=try await call("PUT","me/player/repeat",with("state",value))
            case "add":_=try await call("POST","me/player/queue",with("uri",Song.uri(value)));edits+=1;return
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
    /// An album, artist or playlist as a row.
    private static func row(_ any:Any?,_ kind:String)->Object? {
        guard let o=any as? Object,let id=o["id"] as? String,let name=o["name"] as? String else{return nil}
        var r:Object=["id":id,"name":name,"kind":kind]
        r["artwork"]=picture(o["images"])
        if kind=="show" {
            r["detail"]=o["description"] as? String
            if let n=(o["total_episodes"] as? NSNumber)?.intValue {r["owner"]=[tr("%lld episodes",n)]}
        }
        if kind=="album" {r["date"]=o["release_date"] as? String;r["artists"]=list(o["artists"]).map{["name":$0["name"] as? String ?? "","id":$0["id"] as? String ?? ""]}}
        return r
    }
    private static func saved(_ o:Object,_ kind:String)->Object? {
        guard var r=row(o[kind],kind) else{return nil}
        r["added_at"]=o["added_at"] as? String;return r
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
    /// An episode that can be played. In lists it names no podcast, so the caller does.
    private static func episode(_ any:Any?,of show:Object?=nil)->Object? {
        guard var t=any as? Object,t["is_playable"] as? Bool != false else{return nil}
        if let show {t["show"]=["name":show["name"]!,"id":show["id"]!] as Object;if picture(t["images"])==nil {t["images"]=[["url":show["artwork"] ?? ""]]}}
        guard var e=item(t) else{return nil}
        e["kind"]="episode";e["date"]=t["release_date"] as? String;e["detail"]=(t["description"] as? String)?.split(whereSeparator:\.isWhitespace).joined(separator:" ");return e
    }
    private static func item(_ any:Any?)->Object? {
        guard let t=any as? Object,let name=t["name"] as? String,let id=(t["linked_from"] as? Object)?["id"] as? String ?? t["id"] as? String else{return nil}
        let show=t["show"] as? Object,album=t["album"] as? Object
        var record:Object=["name":album?["name"] as? String ?? show?["name"] as? String ?? ""]
        record["id"]=(album ?? show)?["id"] as? String
        record["artwork"]=picture(album?["images"] ?? t["images"] ?? show?["images"])
        let artists=(t["artists"]==nil ? show.map{[$0]} ?? []:list(t["artists"])).map{["name":$0["name"] as? String ?? "","id":show==nil ? $0["id"] as? String ?? "":""] as Object}
        return ["id":id,"name":name,"kind":show==nil ? "track":"episode","artists":artists,"album":record,"duration_ms":(t["duration_ms"] as? NSNumber)?.intValue ?? 0]
    }
}
