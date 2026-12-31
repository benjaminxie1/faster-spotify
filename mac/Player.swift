import AppKit
import SwiftUI
import MediaPlayer

typealias Object = [String:Any]
struct Song:Equatable {
    var key:String, title:String, artist:String, seconds:Int
    var album:String, cover:String?
    var kind="track"                 // "track", "playlist", "album" or "artist"
    var albumID="", artistID=""      // empty when unknown, as for songs reported by the player on this Mac
    var own=false                    // a playlist the user may change
    init?(_ obj:Object) {
        guard let id=obj["id"] as? String, let title=obj["name"] as? String else {return nil}
        self.key=String(id.split(separator:":").last ?? "")
        self.title=title
        let record=obj["album"] as? Object ?? obj
        album=(obj["album"] as? Object)?["name"] as? String ?? ""
        cover=record["artwork"] as? String ?? (record["images"] as? [Object])?.last?["url"] as? String
        artist=(obj["artists"] as? [Object])?.compactMap{$0["name"] as? String}.joined(separator:", ") ?? (obj["owner"] as? [String])?.first ?? ""
        seconds=(obj["duration"] as? Object)?["secs"] as? Int ?? (obj["duration_ms"] as? Int ?? 0)/1000
        kind=obj["kind"] as? String ?? "track";own=obj["own"] as? Bool ?? false
        albumID=(obj["album"] as? Object)?["id"] as? String ?? ""
        artistID=(obj["artists"] as? [Object])?.first?["id"] as? String ?? ""
    }
    /// What the "list" command takes: a bare key is a playlist, "album:key" an album.
    static func context(_ value:String)->String {"spotify:"+(value.contains(":") ? value:"playlist:"+value)}
}
func stamp(_ seconds:Int)->String {String(format:"%d:%02d",seconds/60,seconds%60)}
struct Route {
    let tab:String,query:String,playlist:Song?,offset:Int,selected:Int
}
/// A list that was already loaded. Shown at once on return, and refreshed quietly when it is no longer fresh.
struct Page {
    let rows:[Song],more:Bool,at:Date
}
struct Output:Identifiable {
    let id:String,name:String,volume:Int
    init?(_ d:Object) {
        guard let key=d["id"] as? String,d["is_restricted"] as? Bool != true else{return nil}
        id=key;name=d["name"] as? String ?? "Spotify";volume=d["volume_percent"] as? Int ?? 0
    }
}
/// Playback position lives apart from Player, so the once-a-second tick redraws only the progress controls.
final class Clock:ObservableObject {
    @Published var seconds=0
}
/// Calls back with each line. The loop never returns while the pipe is open, so it must drain its own autorelease pool.
func readLines(_ file:FileHandle,_ line:(Data)->Void){
    var pending=Data(),open=true
    while open {
        autoreleasepool {
            let chunk=file.availableData
            if chunk.isEmpty {open=false;return}
            pending.append(chunk)
            while let end=pending.firstIndex(of:10) {
                let one=Data(pending[..<end])
                pending=Data(pending[(end+1)...])
                line(one)
            }
        }
    }
}
final class Player:ObservableObject {
    @Published var back=[Route]()
    @Published var forwardStack=[Route]()
    @Published var playlist:Song?
    @Published var queue=[Song]()
    @Published var showQueue=false
    @Published var outputs=[Output]()
    @Published var outputName="This Mac"
    @Published var volume=70
    @Published var queueLoading=false
    @Published var listing=false     // waiting for the device list
    @Published var engine=Engine.Phase.missing
    @Published var thisMac=true      // play here with Soloist, not on a remote Connect device
    @Published var showSetup=false
    @Published var askID=false       // the sign-in screen asks for a client ID
    @Published var mini=UserDefaults.standard.object(forKey:"mini") as? Bool ?? true {didSet{if !mock {UserDefaults.standard.set(mini,forKey:"mini")}}}
    @Published var slim=UserDefaults.standard.bool(forKey:"slim") {didSet{if !mock {UserDefaults.standard.set(slim,forKey:"slim")}}}   // library closed to icons
    @Published var opened=0          // counts lists put on screen, so each starts at its selected row and not where the last was scrolled
    @Published var stale=false       // rows are the last search's results, waiting for the new ones
    var pages=[String:Page](), shown=""
    var freshFor:[String:Double]=["recent":15]   // seconds; other pages 60
    var helperTarget=""              // device the Web API currently points at
    lazy var soloist:Engine={
        let e=Engine(folder:folder);attach(e);return e
    }()
    func attach(_ e:Engine){
        e.changed={[weak self] in self?.engineChanged($0)}
        e.event={[weak self] in self?.engineEvent($0)}
    }
    @Published var localID=""
    @Published var targetID=""
    var lastVolume=70
    /// @Published redraws everything even when the value is the same, so skip those writes.
    private func set<T:Equatable>(_ key:ReferenceWritableKeyPath<Player,T>,_ value:T){if self[keyPath:key] != value {self[keyPath:key]=value}}
    var refresh:Timer?
    var location:Route {Route(tab:tab,query:query,playlist:playlist,offset:offset,selected:selected)}
    func remember(){
        back.append(location)
        if back.count>50 {back.removeFirst()}
        forwardStack=[]
    }
    /// Back must always go somewhere else, so the page already on screen is not kept in its lists.
    private func here(_ r:Route)->Bool {
        let a=r.query.trimmingCharacters(in:.whitespacesAndNewlines),b=query.trimmingCharacters(in:.whitespacesAndNewlines)
        return a==b && (!a.isEmpty || (r.tab==tab && r.playlist?.key==playlist?.key && r.offset==offset))
    }
    private func forgetHere(){while let r=back.last,here(r) {back.removeLast()}}
    func navigate(_ page:String,_ item:Song?=nil){
        remember();query="";tab=page;playlist=item;offset=0;forgetHere();load()
    }
    /// The search text changed. The caller loads.
    func search(_ text:String){
        if section != "search" && !text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty {remember()}
        query=text;if section != "search" {forgetHere()}
    }
    func history(_ direction:Int){
        let dest:Route
        if direction<0 {guard let r=back.popLast() else{return};forwardStack.append(location);dest=r}
        else {guard let r=forwardStack.popLast() else{return};back.append(location);dest=r}
        tab=dest.tab;query=dest.query;playlist=dest.playlist;offset=dest.offset;load(select:dest.selected)
    }
    func enter(){
        if section=="lists",rows.indices.contains(selected) {navigate("playlist",rows[selected])}
        else {play(selected)}
    }
    func canQueue(_ i:Int)->Bool {section != "lists" && !stale && rows.indices.contains(i)}
    func openQueue(){
        showQueue.toggle();if showQueue {reloadQueue()}
    }
    private var queueAsk=0
    func reloadQueue(){
        queueLoading=true;queueAsk+=1
        let mine=queueAsk
        send("queue"){r in
            guard mine==self.queueAsk else{return}   // replies can arrive out of order
            self.queueLoading=false
            self.queue=((r["data"] as? Object)?["queue"] as? [Object] ?? []).compactMap(Song.init)
            if let err=r["error"] as? String {self.say(err)}
        }
    }
    func syncPlayback(){
        guard ready && !targetID.isEmpty && !mock && !thisMac else{return}
        let mine=choice
        send("refresh"){[weak self] r in
            if r["error"]==nil,self?.choice==mine {self?.receive(["event":"state","data":r["data"] ?? NSNull()])}
        }
    }
    func startUpdates(){
        guard !mock && !thisMac else{return}
        refresh?.invalidate()
        syncPlayback()
        refresh=Timer.scheduledTimer(withTimeInterval:10,repeats:true){[weak self] _ in self?.syncPlayback()}
        refresh?.tolerance=1
    }
    func listDevices(){
        listing=ready
        let mine=choice
        send("devices"){r in
            self.listing=false
            guard let d=r["data"] as? Object else {self.say(r["error"] as? String ?? "Device list unavailable");return}
            var found=(d["devices"] as? [Object] ?? []).compactMap(Output.init)
            self.localID=d["local"] as? String ?? ""
            if let here=found.first(where:{$0.name==Engine.deviceName}) {self.localID=here.id}
            else if self.engine == .ready,let here=Output(["id":"this-mac","name":Engine.deviceName]) {self.localID=here.id;found.insert(here,at:0)}
            self.outputs=found
            guard mine==self.choice else{return}   // a device was picked meanwhile: this answer is older
            if self.thisMac {self.targetID=self.localID;self.outputName="This Mac";return}
            self.targetID=d["selected"] as? String ?? ""
            if let active=found.first(where:{$0.id==self.targetID}) {
                self.heardVolume(active.volume);self.outputName=active.name;self.startUpdates()
            }else{self.outputName="Choose device";self.refresh?.invalidate()}
        }
    }
    private var choice=0   // counts device picks, so a late reply cannot undo a newer one
    func output(_ device:Output){
        choice+=1;dropStart()
        let mine=choice
        if engine == .ready && device.id==localID {
            thisMac=true;refresh?.invalidate();refresh=nil
            resetVolume();targetID=device.id;outputName="This Mac";message=pageError
            soloist.command("activate"){err in if let err {self.message=err}}
            soloist.command("get_state");return
        }
        helper("output",device.id){[self] r in
            guard mine==choice else{
                // Spotify may have moved playback away after this Mac was picked again: take it back.
                if thisMac && r["error"]==nil {helperTarget="";soloist.command("activate")}
                return
            }
            if let err=r["error"] as? String {self.say(err);return}
            self.thisMac=false;self.helperTarget=device.id
            self.resetVolume();self.targetID=device.id;self.volume=device.volume;self.message=self.pageError
            self.outputName=device.name
            self.startUpdates()
        }
    }

    // MARK: playback on this Mac
    var needsSetup:Bool {
        switch engine {case .missing,.needsKey,.needsPairing,.failed:return true;default:return false}
    }
    func startEngine(){
        guard !mock else{return}
        soloist.start(volume:soloist.defaults.object(forKey:"volume") as? Int ?? 70)
        engine=soloist.phase
    }
    func installEngine(){soloist.install{err in if err==nil {self.startEngine()}}}
    func saveEngineKey(_ key:String,_ done:@escaping (String?)->Void){
        soloist.saveKey(key){err in done(err);if err==nil {self.startEngine()}}
    }
    func engineChanged(_ phase:Engine.Phase){
        engine=phase
        if phase == .ready {message=pageError;if ready && !outputs.isEmpty {listDevices()}}   // the list is fetched when it is opened
        else {dropStart()}
        if phase != .ready && thisMac {playing=false;tick?.invalidate();helperTarget=""}
        if ready && thisMac && (phase == .needsPairing || phase == .needsKey || phase == .missing) {showSetup=true}
    }
    func engineEvent(_ m:Object){
        guard thisMac else{return}
        switch m["type"] as? String {
        case "playback_state":
            let pos=m["position"] as? Object ?? [:], opts=m["options"] as? Object ?? [:]
            let status=m["status"] as? String ?? "idle"
            if let v=(m["volume"] as? NSNumber)?.intValue {heardVolume(v)}
            var state:Object=["is_playing":status=="playing" || status=="buffering","progress_ms":position(pos),
                "shuffle_state":opts["shuffle"] as? Bool ?? false,"repeat_state":opts["repeat"] as? String ?? "off"]
            if let item=m["item"] as? Object,item["uri"] as? String != "" {state["item"]=Engine.track(item)}
            receive(["event":"state","data":state],engine:true)
            if let s=starting,s.sent,playing,let key=now?.key,key != s.before || (s.ids.contains(key) && elapsed<3) {starting?.seen=true;landed()}
        case "position_sync":elapsed=position(m["position"] as? Object ?? [:])/1000;publishPosition()
        case "volume_changed":if let v=(m["volume"] as? NSNumber)?.intValue {heardVolume(v)}
        case "options_changed":
            let o=m["options"] as? Object ?? [:]
            set(\.shuffle,o["shuffle"] as? Bool ?? shuffle);set(\.mode,o["repeat"] as? String ?? mode)
        case "queue":queue=(m["items"] as? [Object] ?? []).compactMap(Song.init)
        default:break
        }
    }
    private func position(_ p:Object)->Int {
        let at=(p["position_ms"] as? NSNumber)?.doubleValue ?? 0, stamp=(p["timestamp_ms"] as? NSNumber)?.doubleValue ?? 0
        let speed=(p["speed"] as? NSNumber)?.doubleValue ?? 0
        return Int(max(0,at+(stamp>0 ? max(0,Date().timeIntervalSince1970*1000-stamp)*speed : 0)))
    }
    private func publishPosition(){
        guard !mock else{return}
        MPNowPlayingInfoCenter.default().nowPlayingInfo?[MPNowPlayingInfoPropertyElapsedPlaybackTime]=elapsed
    }
    /// Handles playback requests on this Mac. Returns false for requests the Web API helper should serve.
    func playHere(_ op:String,_ value:String,_ done:@escaping (Object)->Void)->Bool {
        let result:(String?)->Void={err in done(err.map{["error":$0]} ?? ["data":NSNull()])}
        let simple=["resume":"play","pause":"pause","next":"skip_next","previous":"skip_prev"]
        let known=simple.keys.contains(op) || ["track","list","seek","volume","shuffle","repeat","add","queue"].contains(op)
        guard known else{return false}
        guard engine == .ready else{
            if op=="queue" {done(["data":["queue":[]] as Object]);return true}
            if needsSetup {showSetup=true}
            result(engine == .starting ? "The player is still starting. Try again in a moment.":"Finish setting up playback on this Mac.")
            return true
        }
        if starting != nil && (simple.keys.contains(op) || op=="track" || op=="list") {hold(op,value,done);return true}
        if let name=simple[op] {soloist.command(name,[:],result);return true}
        switch op {
        case "list":soloist.command("play",["uri":Song.context(value)],result)
        case "track":
            let ids=value.split(separator:",").map(String.init)
            if ids.count==1 {soloist.command("play",["uri":"spotify:track:"+value],result)}else{playMany(ids,result)}
        case "seek":soloist.command("seek",["position_ms":Int(value) ?? 0],result)
        case "volume":
            soloist.defaults.set(Int(value) ?? 70,forKey:"volume")
            soloist.command("set_volume",["volume":Int(value) ?? 70],result)
        case "shuffle":soloist.command("set_shuffle",["enabled":value=="true"],result)
        case "repeat":
            let first=value=="track" ? "set_repeat_context":"set_repeat_track", second=value=="track" ? "set_repeat_track":"set_repeat_context"
            soloist.command(first,["enabled":false])
            soloist.command(second,["enabled":value != "off"],result)
        case "add":soloist.command("add_to_queue",["uri":"spotify:track:"+value],result)
        default:soloist.queue{list in done(["data":["queue":list] as Object])}
        }
        return true
    }
    // Soloist plays one URI at a time, so a run of tracks goes through the Web API, aimed at this Mac.
    // That start reaches the player late, after its reply. Anything pressed meanwhile is held until it lands,
    // or the list would undo it.
    private struct Start {let ids:[String],before:String?;var sent=false,replied=false,seen=false,abandoned=false}
    private var starting:Start?
    private var startToken=0
    private var held=[(op:String,value:String,done:(Object)->Void)]()
    private func hold(_ op:String,_ value:String,_ done:@escaping (Object)->Void){
        if op=="track" || op=="list" {
            for h in held {h.done(["data":NSNull()])}
            held=[];starting?.abandoned=true
        }
        if op=="pause" && playing {soloist.command("pause")}   // quiet now, and again once the list lands
        held.append((op,value,done))
    }
    private func finishStart(){
        startToken+=1;starting=nil
        let run=held;held=[]
        for h in run where !playHere(h.op,h.value,h.done) {h.done(["data":NSNull()])}
    }
    private func dropStart(){startToken+=1;starting=nil;held=[]}
    private func landed(){if let s=starting,s.replied && s.seen {finishStart()}}
    private func playMany(_ ids:[String],_ done:@escaping (String?)->Void){
        startToken+=1
        let mine=startToken
        starting=Start(ids:ids,before:now?.key)
        func expire(_ seconds:Double){
            DispatchQueue.main.asyncAfter(deadline:.now()+seconds){if mine==self.startToken {self.finishStart()}}
        }
        // Runs a step unless the start was replaced or gave up waiting.
        func alive()->Bool {
            guard mine==startToken else{done(nil);return false}
            if starting?.abandoned==true && starting?.sent==false {done(nil);finishStart();return false}
            return true
        }
        func replied(){starting?.replied=true;expire(2);landed()}
        func fallback(){
            helperTarget="";starting?.sent=true
            soloist.command("play",["uri":"spotify:track:"+ids[0]]){err in
                done(err);if mine==self.startToken {replied()}
            }
        }
        func go(){
            starting?.sent=true
            helper("track",ids.joined(separator:",")){r in
                guard mine==self.startToken else{done(nil);return}
                if r["error"]==nil {done(nil);replied()}
                else if self.starting?.abandoned==true {done(nil);self.finishStart()}
                else {fallback()}
            }
        }
        expire(3)
        if !helperTarget.isEmpty && helperTarget==localID {go();return}
        helper("devices",""){r in
            guard alive() else{return}
            let all=((r["data"] as? Object)?["devices"] as? [Object] ?? []).compactMap(Output.init)
            guard let here=all.first(where:{$0.name==Engine.deviceName}) else{fallback();return}
            self.localID=here.id;self.targetID=here.id
            self.helper("output",here.id){r in
                guard alive() else{return}
                guard r["error"]==nil else{fallback();return}
                self.helperTarget=here.id;go()
            }
        }
    }
    func nudgeVolume(_ by:Int){changeVolume(max(0,min(100,volume+by)))}
    func nudgeSeek(_ by:Int){
        guard let total=now?.seconds,total>0 else{return}
        elapsed=max(0,min(total,elapsed+by));send("seek",String(elapsed*1000))
    }
    // One volume request at a time, then the newest level. Late reports of earlier steps are ignored until it settles.
    private var goodVolume=70,nextVolume:Int?,lateVolume:Int?,volumeSent:TimeInterval?,volumeQuiet=0.0,volumeToken=0
    private var now0:TimeInterval {ProcessInfo.processInfo.systemUptime}
    private var volumeBusy:Bool {volumeSent.map{now0-$0<volumeLimit} ?? false}   // a lost reply must not block volume for good
    var volumeLimit=5.0, volumeRest=2.0   // seconds
    func resetVolume(){volumeToken+=1;volumeSent=nil;nextVolume=nil;lateVolume=nil;volumeQuiet=0}
    func heardVolume(_ v:Int){
        if volumeBusy {return}
        let wait=volumeQuiet-now0
        if wait<=0 {set(\.volume,v);return}
        guard thisMac else{return}   // another device is asked again soon
        lateVolume=v
        let mine=volumeToken
        Timer.scheduledTimer(withTimeInterval:wait+0.05,repeats:false){_ in
            if mine==self.volumeToken,let v=self.lateVolume {self.lateVolume=nil;self.set(\.volume,v)}
        }
    }
    func changeVolume(_ level:Int){
        guard ready && level != volume else{return}
        if volume>0 {lastVolume=volume}
        if volumeBusy {volume=level;nextVolume=level;return}
        goodVolume=volume;volume=level;sendVolume(level)
    }
    private func sendVolume(_ level:Int){
        volumeToken+=1;volumeSent=now0;nextVolume=nil;lateVolume=nil
        let mine=volumeToken
        send("volume",String(level)){r in
            guard mine==self.volumeToken else{return}
            self.volumeSent=nil
            let err=r["error"] as? String
            if err==nil {self.goodVolume=level;self.volumeQuiet=self.now0+self.volumeRest}
            if let next=self.nextVolume,next != self.goodVolume {self.sendVolume(next)}
            else if let err {self.nextVolume=nil;self.volume=self.goodVolume;self.say(err)}
            else {self.set(\.volume,level)}   // a report that came while the reply was late may have moved it
        }
    }
    @Published var status="Sign in to Spotify"
    @Published var ready=false
    @Published var connecting=false
    @Published var busy=false
    @Published var more=false
    @Published var playing=false
    @Published var shuffle=false
    @Published var query=""
    @Published var tab="recent"
    @Published var message="" {didSet{passing=false;if !message.isEmpty {notice+=1}}}
    private var passing=false, pageError=""   // the message is about a command; what is wrong with the page itself
    @Published var notice=0   // counts messages, so VoiceOver also speaks a repeated one
    @Published var mode="off"
    @Published var rows=[Song]()
    @Published var selected=0
    @Published var now:Song?
    let clock=Clock()
    var elapsed:Int {get{clock.seconds} set{if clock.seconds != newValue {clock.seconds=newValue}}}
    var playAfterSearch=false
    var offset=0, serial=0, generation=0, epoch=0
    var deferred:DispatchWorkItem?
    var replies=[Int:(Object)->Void]()
    let folder=FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("Needle")
    var transport:((Data)->Void)?
    var mock=false
    var startup:((Bool)->Bool)?
    var tick:Timer?
    lazy var web=Web(folder:folder)
    /// Goes straight in with a saved sign-in; otherwise asks for the client ID once, then for the user's OK in the browser.
    func start(){
        if connecting || ready {stop()}
        connecting=true;askID=false
        status="Connecting to Spotify…"
        let mine=epoch
        web.changed={[weak self] in self?.receive(["event":"state","data":$0])}
        web.watching={[weak self] in self.map{!$0.thisMac} ?? false}
        web.warn={[weak self] in self?.say($0)}
        web.expired={[weak self] in self?.stop();self?.web.defaults.removeObject(forKey:"connected");self?.status="Your Spotify sign-in expired. Connect again."}
        func go(){startEngine();receive(["event":"ready"])}
        if web.signedIn {DispatchQueue.main.async{if mine==self.epoch {go()}};return}
        _ = startup?(false)
        guard web.clientID != nil else{connecting=false;askID=true;status="Sign in to Spotify";return}
        status="Allow Spotify access in your browser"
        web.signIn{err in
            guard mine==self.epoch else{return}
            if let err {self.stop();self.status=err} else {go()}
        }
    }
    func stop(){
        epoch+=1;generation+=1;choice+=1;deferred?.cancel()
        if !mock {soloist.stop();web.stop()}
        resetVolume();dropStart();helperTarget="";thisMac=true;showSetup=false
        replies.removeAll();connecting=false;ready=false;busy=false
        rows=[];now=nil;playing=false;query="";tab="recent";offset=0;message="";status="Sign in to Spotify"
        pages=[:];shown="";stale=false;more=false;queueLoading=false
        tick?.invalidate();tick=nil
        refresh?.invalidate();refresh=nil;outputs=[];back=[];forwardStack=[];playlist=nil
        listing=false;queue=[];showQueue=false;outputName="This Mac";targetID="";localID=""
        if !mock {MPNowPlayingInfoCenter.default().nowPlayingInfo=nil}
    }
    func signOut(){
        stop()
        web.defaults.removeObject(forKey:"connected")
        do {try web.signOut()} catch {status="Couldn’t remove saved sign-in. Check Application Support/Needle."}
    }
    func receive(_ m:Object,engine:Bool=false){
        if let id=m["id"] as? Int {replies.removeValue(forKey:id)?(m);return}
        switch m["event"] as? String {
        case "ready":
            ready=true;connecting=false
            if !mock {web.defaults.set(true,forKey:"connected")}
            let playNow=startup?(true) ?? false
            load()
            if !mock && needsSetup {showSetup=true}
            if playNow {play(0)}
        case "state":
            // While playing here, only the player on this Mac knows the state; the Web API's copy is late.
            if thisMac && !engine && !mock {return}
            let d=m["data"] as? Object ?? [:]
            let previous=now?.key
            if let device=d["device"] as? Object,let active=Output(device) {
                if targetID != active.id {resetVolume()}
                heardVolume(active.volume);set(\.outputName,active.name)
                if targetID != active.id {targetID=active.id;if !mock && refresh==nil {startUpdates()}}
            }
            set(\.now,Song(d["item"] as? Object ?? [:]))
            if previous != now?.key && showQueue {reloadQueue()}
            set(\.playing,d["is_playing"] as? Bool ?? false)
            set(\.shuffle,d["shuffle_state"] as? Bool ?? false)
            set(\.mode,d["repeat_state"] as? String ?? "off")
            elapsed=(d["progress_ms"] as? Int ?? 0)/1000
            if mock {return}
            tick?.invalidate()
            if playing {
                tick=Timer.scheduledTimer(withTimeInterval:1,repeats:true){ [weak self] _ in
                    guard let self,let s=self.now,self.elapsed<s.seconds else{return}
                    self.elapsed+=1
                }
                tick?.tolerance=0.2
            }
            let info=MPNowPlayingInfoCenter.default()
            if let song=now {
                info.nowPlayingInfo=[MPMediaItemPropertyTitle:song.title,MPMediaItemPropertyArtist:song.artist,MPMediaItemPropertyPlaybackDuration:song.seconds,MPNowPlayingInfoPropertyElapsedPlaybackTime:elapsed,MPNowPlayingInfoPropertyPlaybackRate:playing ? 1.0 : 0.0]
                info.playbackState=playing ? .playing : .paused
            }else{info.nowPlayingInfo=nil;info.playbackState = .stopped}
        default:break
        }
    }
    /// Shows a message about a command. The page's own error comes back when it is over.
    private func say(_ text:String,for seconds:Double?=nil){
        message=text;passing=true
        guard let seconds else{return}
        let mine=notice
        Timer.scheduledTimer(withTimeInterval:seconds,repeats:false){_ in if mine==self.notice && self.passing {self.message=self.pageError}}
    }
    func dismiss(){pageError="";message=""}
    func send(_ op:String,_ value:String="",done:((Object)->Void)?=nil){
        guard ready else{return}
        let finish=done ?? {r in
            if let err=r["error"] as? String {self.say(err)}
            else if op=="add" {self.say("Added to queue",for:2.5)}
            else if self.passing {self.message=self.pageError}
            if op=="add" && self.showQueue {self.reloadQueue()}
        }
        if thisMac && (!mock || engine != .missing) && playHere(op,value,finish) {return}
        helper(op,value,finish)
    }
    func helper(_ op:String,_ value:String,_ done:@escaping (Object)->Void){
        guard ready else{return}
        guard let transport else{web.ask(op,value,done);return}
        serial+=1   // tests answer in place of Spotify
        replies[serial]=done
        transport(try! JSONSerialization.data(withJSONObject:["op":op,"value":value,"id":serial]))
    }
    var section:String { query.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty ? tab : "search" }
    /// Shows the current page. A saved page appears at once; while typing, old results stay (dimmed) until new ones arrive.
    func load(_ delay:Double=0,force:Bool=false,select:Int=0){
        if mock {print("load",section,delay)}
        playAfterSearch=false;generation+=1;deferred?.cancel();pageError="";message=""
        let g=generation, op=section
        let arg=op=="playlist" ? (playlist?.key ?? "")+":"+String(offset) : op=="search" ? query : String(offset)
        let key=op+":"+arg.trimmingCharacters(in:.whitespaces), saved=force || op=="queue" ? nil:pages[key]
        let typing=op=="search" && shown=="search" && !rows.isEmpty
        shown=op;stale=false
        if let saved {rows=saved.rows;more=saved.more}
        else if typing && ready {stale=true}
        else {rows=[];more=false}
        func place(_ i:Int)->Int {max(0,min(rows.count-1,i))}
        selected=stale ? 0:place(select);if !stale {opened+=1}
        guard ready else{return}
        busy=saved==nil
        if let saved,Date().timeIntervalSince(saved.at)<(freshFor[op] ?? 60) {return}
        let work=DispatchWorkItem {
            guard g==self.generation else{return}
            self.send(op,arg){r in
                let page=r["data"] as? Object, err=r["error"] as? String
                let list=(r["data"] as? [Object]) ?? (page?["items"] as? [Object]) ?? (page?["queue"] as? [Object]) ?? []
                let new=Page(rows:list.compactMap(Song.init),more:page?["more"] as? Bool ?? false,at:Date())
                if err==nil && op != "queue" {self.keep(new,key)}
                guard g==self.generation else{return}
                let first=self.stale;self.busy=false;self.stale=false;self.pageError=err ?? "";self.message=self.pageError
                if err != nil && saved != nil {return}   // a failed refresh leaves the page as it was
                self.more=new.more
                if self.rows != new.rows {
                    let at=self.selected,picked=saved != nil && self.rows.indices.contains(at) ? self.rows[at].key:nil
                    self.rows=new.rows
                    self.selected=picked.flatMap{k in new.rows.indices.filter{new.rows[$0].key==k}.min{abs($0-at)<abs($1-at)}} ?? place(saved==nil ? select:0)
                }
                if first {self.opened+=1}
                if self.playAfterSearch {self.playAfterSearch=false;self.play(0)}
                if self.mock {print("received",op,list.count,self.rows.count)}
            }
        }
        deferred=work; if delay == 0 {work.perform()} else {DispatchQueue.main.asyncAfter(deadline:.now()+delay,execute:work)}
    }
    private func keep(_ page:Page,_ key:String){
        pages[key]=page
        if pages.count>12,let oldest=pages.min(by:{$0.value.at<$1.value.at}) {pages[oldest.key]=nil}
    }
    func play(_ i:Int){
        if busy && section=="search" {playAfterSearch=true;return}
        guard rows.indices.contains(i) else{return}
        selected=i
        let playlist=section=="lists"
        let ids=section=="liked" || section=="recent" ? rows[i...].map{$0.key}.joined(separator:",") : rows[i].key
        send(playlist ? "list":"track",section=="playlist" ? rows[i...].map{$0.key}.joined(separator:",") : ids)
    }
    func toggle(){
        // While a list is starting, go by what was asked for last, not by the song it is replacing.
        if starting != nil {send(held.last(where:{["pause","resume","track","list"].contains($0.op)})?.op=="pause" ? "resume":"pause");return}
        if now != nil {send(playing ? "pause":"resume")}else{play(selected)}
    }
    func media(){
        let c=MPRemoteCommandCenter.shared()
        for (command,op) in [(c.togglePlayPauseCommand,"toggle"),(c.playCommand,"resume"),(c.pauseCommand,"pause"),(c.nextTrackCommand,"next"),(c.previousTrackCommand,"previous")] {
            command.addTarget { _ in DispatchQueue.main.async {op=="toggle" ? self.toggle() : self.send(op)};return .success }
        }
    }
}
