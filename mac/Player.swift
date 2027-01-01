import AppKit
import SwiftUI
import MediaPlayer
import Combine

typealias Object = [String:Any]
struct Song:Equatable {
    var key:String, title:String, artist:String, seconds:Int
    var album:String, cover:String?
    var kind="track"                 // "track", "episode", "playlist", "album", "artist", "show", or "file" and "fileset", see Files.swift
    var credits=[Credit]()           // every artist, each with its own page
    var albumID="", artistID=""      // empty when unknown, as for songs reported by the player on this Mac
    var lead=""                      // the first artist, whose name may hold a comma
    var date="", detail=""           // an episode's day, and what it or its podcast says about itself
    var own=false, mine=false        // a playlist the user may change; one they own, so may rename
    var bare=false                   // a music file without a title, named after the file: nothing to look up elsewhere
    var added=0, by=""               // when it was put in the list, in seconds since 1970, and who did
    var visible:Bool?                // whether a playlist is public; nil when unknown
    var place:Int?                   // position in the whole playlist; rows leave out what can't be played
    init?(_ obj:Object) {
        guard let id=obj["id"] as? String, let title=obj["name"] as? String else {return nil}
        self.key=String(id.split(separator:":").last ?? "")
        self.title=title
        let record=obj["album"] as? Object ?? obj
        album=(obj["album"] as? Object)?["name"] as? String ?? ""
        cover=record["artwork"] as? String ?? (record["images"] as? [Object])?.last?["url"] as? String
        artist=(obj["artists"] as? [Object])?.compactMap{$0["name"] as? String}.joined(separator:", ") ?? (obj["owner"] as? [String])?.first ?? ""
        seconds=(obj["duration"] as? Object)?["secs"] as? Int ?? (obj["duration_ms"] as? Int ?? 0)/1000
        kind=obj["kind"] as? String ?? (id.hasPrefix("spotify:episode:") ? "episode":"track");own=obj["own"] as? Bool ?? false;mine=obj["mine"] as? Bool ?? false;place=obj["position"] as? Int
        added=when(obj["added_at"] as? String);visible=obj["public"] as? Bool;by=obj["added_by"] as? String ?? ""
        date=obj["date"] as? String ?? "";detail=obj["detail"] as? String ?? ""
        albumID=(obj["album"] as? Object)?["id"] as? String ?? ""
        credits=(obj["artists"] as? [Object] ?? []).map{Credit(name:$0["name"] as? String ?? "",id:$0["id"] as? String ?? "")}
        artistID=credits.first?.id ?? ""
        lead=(obj["artists"] as? [Object])?.first?["name"] as? String ?? artist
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
    var parts=[Part](),about:Song?   // see Pages.swift
}
struct Output:Identifiable {
    let id:String,name:String,volume:Int,kind:String
    let locked:Bool,playing:Bool   // locked: Spotify takes no commands for it from other apps
    init?(_ d:Object) {
        let key=d["id"] as? String ?? "";locked=key.isEmpty || d["is_restricted"] as? Bool==true;playing=d["is_playing"] as? Bool==true
        guard !key.isEmpty || d["name"] is String else{return nil}
        id=locked ? "locked:"+key+":"+(d["name"] as? String ?? ""):key   // never a real ID, so no command can reach it
        name=d["name"] as? String ?? "Spotify";volume=d["volume_percent"] as? Int ?? 0;kind=(d["type"] as? String ?? "").lowercased()
    }
}
/// Playback position lives apart from Player, so the once-a-second tick redraws only the progress controls.
final class Clock:ObservableObject {
    @Published var seconds=0
    /// The last exact place the player gave, and when. The tick leaves it alone.
    private(set) var exact=0.0,at=0.0
    var time={ProcessInfo.processInfo.systemUptime}
    let moved=PassthroughSubject<Void,Never>()
    func set(_ s:Double){exact=s;at=time();if seconds != Int(s) {seconds=Int(s)};moved.send()}
    func place(_ playing:Bool)->Double {playing ? exact+time()-at:exact}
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
    @Published var showQueue=false {didSet{if showQueue && showLyrics {showLyrics=false}}}   // one side panel at a time
    @Published var showLyrics=false {didSet{if showLyrics && showQueue {showQueue=false}}}
    var sidePane:Bool {showQueue || showLyrics}
    @Published var outputs=[Output]()
    @Published var sought=false   // the listener pressed Refresh, so something may be missing
    var hintGoogle:Bool {sought && !listing && !outputs.contains{$0.kind.contains("cast")}}
    @Published var outputName="This Mac"
    @Published var volume=70 {didSet{if volume>0 {lastVolume=volume}}}
    @Published var queueLoading=false
    @Published var listing=false     // waiting for the device list
    @Published var engine=Engine.Phase.missing
    @Published var thisMac=true      // play here with Soloist, not on a remote Connect device
    @Published var showSetup=false
    var typedID=""                    // so a cancelled sign-in does not ask for it again
    @Published var askID=false       // the sign-in screen asks for a client ID
    @Published var mini=UserDefaults.standard.object(forKey:"mini") as? Bool ?? true {didSet{if !mock {UserDefaults.standard.set(mini,forKey:"mini")}}}
    @Published var island=Island.saved {didSet{if !mock {Island.saved=island}}}
    @Published var slim=UserDefaults.standard.bool(forKey:"slim") {didSet{if !mock {UserDefaults.standard.set(slim,forKey:"slim")}}}   // library closed to icons
    @Published var opened=0          // counts lists put on screen, so each starts at its selected row and not where the last was scrolled
    @Published var stale=false       // rows are the last search's results, waiting for the new ones
    @Published var parts=[Part]()    // titled runs of rows, on pages that have them
    lazy var files=Files(self,defaults:mock ? nil:.standard,store:mock ? nil:folder.appendingPathComponent("files.plist"))
    @Published var local=false       // a music file has the player, not Spotify
    lazy var library=Library(self)   // the sidebar, see Library.swift
    @Published var source=""         // where the music was started from: "liked", "playlist:key", "album:key" or empty
    lazy var picks=Picks(self)       // several selected songs, see Picks.swift
    lazy var carry=Carry(self)       // what is being dragged, see Carry.swift
    lazy var diary=Diary(self,file:mock ? nil:folder.appendingPathComponent("history.jsonl"),defaults:mock ? nil:.standard)   // see Diary.swift
    @Published var bigCover:Song?    // the cover shown large, see Details.swift
    @Published var editing:Song?     // the playlist whose details are being changed
    lazy var order=Order(self)       // sorting and searching whole lists, see Order.swift
    var columns=1, pickColumns=2, lastFilled:Song?  // covers in a row of the grid, and of quick picks; the last song `filled` completed
    var pages=[String:Page](), shown="", edits=0
    /// Drops saved pages that a change made wrong, and any still on their way.
    func forget(_ prefix:String){
        edits+=1;for k in pages.keys where k.hasPrefix(prefix) {pages[k]=nil}
        if prefix=="lists:" {library.changed()}
    }
    var canEdit=false {didSet{if !canEdit {editor?.end();editor=nil}}}
    @Published var offerEdit=false   // this sign-in is from before likes and edits
    private var editor:Edit?
    var edit:Edit? {
        guard canEdit else{return nil}
        if editor==nil {editor=Edit(self)}
        return editor
    }
    var freshFor:[String:Double]=["recent":15,"history":0,"news":1800]   // seconds; other pages 60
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
    static let softVolume=20
    var lastVolume=softVolume   // what Unmute goes back to; quiet when this device was never heard at another level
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
    var turned:(()->Void)?   // closes what covers the pages, when a page is opened
    func navigate(_ page:String,_ item:Song?=nil){
        turned?()
        remember();query="";tab=page;playlist=item;offset=0;forgetHere();load()
    }
    /// The search text changed. The caller loads.
    func search(_ text:String){
        if section != "search" && !text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty {remember()}
        query=text;if section != "search" {forgetHere()}
    }
    func history(_ direction:Int){
        turned?()
        let dest:Route
        if direction<0 {guard let r=back.popLast() else{return};forwardStack.append(location);dest=r}
        else {guard let r=forwardStack.popLast() else{return};back.append(location);dest=r}
        tab=dest.tab;query=dest.query;playlist=dest.playlist;offset=dest.offset;load(select:dest.selected)
    }
    func enter(){
        if rows.indices.contains(selected) && !isSong(selected) {open(rows[selected])}
        else {play(selected)}
    }
    func canQueue(_ i:Int)->Bool {!stale && isSong(i) && rows[i].queues}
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
            let list=(r["data"] as? Object)?["queue"];self.queue=list as? [Song] ?? (list as? [Object] ?? []).compactMap(Song.init)
            if let err=r["error"] as? String {self.say(err)}
        }
    }
    func syncPlayback(){
        guard ready && !targetID.isEmpty && !thisMac else{return}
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
    func listDevices(again:Bool=false){
        listing=ready;sought=again
        let mine=choice
        send("devices","playing"){r in
            self.listing=false
            guard let d=r["data"] as? Object else {self.say(r["error"] as? String ?? "Device list unavailable");return}
            var found=(d["devices"] as? [Object] ?? []).compactMap(Output.init)
            self.localID=d["local"] as? String ?? ""
            var seen=Set<String>();found=found.filter{!($0.locked && $0.name==Engine.deviceName) && seen.insert($0.id).inserted}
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
        guard !device.locked else{return}
        files.leave();choice+=1;dropStart();dropMatch()
        let mine=choice
        if engine == .ready && device.id==localID {
            thisMac=true;refresh?.invalidate();refresh=nil
            resetVolume();volume=savedVolume;targetID=device.id;outputName="This Mac";message=pageError
            solo=nil   // it may still be as loud as it was before the other device; becoming active can start the music
            match(false,tell:true){[self] in
                soloist.command("activate"){err in if let err {self.message=err}}
                soloist.command("get_state")
            }
            return
        }
        helper("output",device.id){[self] r in
            guard mine==choice else{
                // Spotify may have moved playback away after this Mac was picked again: take it back.
                if thisMac && r["error"]==nil {helperTarget="";match(false){self.soloist.command("activate")}}
                return
            }
            if let err=r["error"] as? String {self.say(err);return}
            self.thisMac=false;self.helperTarget=device.id
            self.resetVolume();self.targetID=device.id;self.heardVolume(device.volume);self.message=self.pageError
            self.outputName=device.name
            self.startUpdates()
            if self.local {self.helper("pause",""){_ in}}   // a file was started meanwhile
        }
    }

    // MARK: playback on this Mac
    var needsSetup:Bool {
        switch engine {case .missing,.needsKey,.needsPairing,.failed:return true;default:return false}
    }
    // Nothing starts on this Mac while its player is louder than the slider. Its answer to a command only says that it was
    // passed on, so what counts is the volume it reports itself.
    private(set) var soloPlays=false
    private var solo:Int?,matching=[(start:Bool,go:()->Void)](),matchTurn=0,matchTold=false
    var matchLimit=1.5   // seconds
    private var matched:Bool {matching.isEmpty && (solo ?? 101)<=volume+1}   // it may round
    /// `tell`: sends the slider's volume even if the player may be quieter. `go` runs once, after `matchLimit` at the latest, and is not held again.
    private func match(_ start:Bool,tell:Bool=false,_ go:@escaping ()->Void){
        if matched && !tell {go();return}
        matching.append((start,go));guard matching.count==1 else{return}
        matchTurn+=1
        let mine=matchTurn
        matchTold=false
        if solo==nil && !tell {soloist.command("get_state")} else {tellVolume()}   // just started: most often it is right
        DispatchQueue.main.asyncAfter(deadline:.now()+matchLimit){
            guard mine==self.matchTurn else{return}
            if !self.matchTold {self.tellVolume()}
            if let v=self.solo {if v>self.volume {self.heardVolume(v)}} else {self.solo=self.volume}   // it keeps its own: the slider tells the truth, once the listener has let go of it. Or it never says: then it was told
            self.openMatch()
        }
    }
    private func tellVolume(){
        let mine=matchTurn;matchTold=true
        soloist.command("set_volume",["volume":volume]){_ in if mine==self.matchTurn {self.soloist.command("get_state")}}
    }
    private func openMatch(){matchTurn+=1;let run=matching;matching=[];for r in run {r.go()}}
    private func dropMatch(){matchTurn+=1;matching=[]}
    /// The player on this Mac told its volume.
    private func soloVolume(_ v:Int){
        solo=v
        if matching.isEmpty {heardVolume(v)} else if v<=volume+1 {openMatch()} else if !matchTold {tellVolume()}
    }
    private var savedVolume:Int {soloist.defaults.object(forKey:"volume") as? Int ?? 70}
    func startEngine(){
        guard !mock else{return}
        soloist.start(volume:savedVolume);if thisMac && !local {volume=savedVolume}   // not what a phone had before
        engine=soloist.phase
    }
    func installEngine(){soloist.install{err in if err==nil {self.startEngine()}}}
    func saveEngineKey(_ key:String,_ done:@escaping (String?)->Void){
        soloist.saveKey(key){err in done(err);if err==nil {self.startEngine()}}
    }
    func engineChanged(_ phase:Engine.Phase){
        engine=phase
        if phase == .ready {message=pageError;if ready && !outputs.isEmpty {listDevices()}}   // the list is fetched when it is opened
        else {dropStart();dropMatch();solo=nil;soloPlays=false}
        if phase != .ready && thisMac {if !local {playing=false;tick?.invalidate()};helperTarget=""}
        if ready && thisMac && (phase == .needsPairing || phase == .needsKey || phase == .missing) {showSetup=true}
    }
    func engineEvent(_ m:Object){
        let level=(m["volume"] as? NSNumber)?.intValue
        guard thisMac else{
            if let level {solo=level}
            if m["type"] as? String=="playback_state" {   // a phone may start it while another device is chosen here
                let was=soloPlays;soloPlays=["playing","buffering"].contains(m["status"] as? String ?? "")
                if soloPlays && !was {files.joined()}
            }
            if !soloPlays {files.soloQuiet()}
            return
        }
        switch m["type"] as? String {
        case "volume_changed":if let level {soloVolume(level)}
        case "playback_state":
            let pos=m["position"] as? Object ?? [:], opts=m["options"] as? Object ?? [:]
            let status=m["status"] as? String ?? "idle",sounds=status=="playing" || status=="buffering"
            var state:Object=["is_playing":sounds,"progress_ms":position(pos),
                "shuffle_state":opts["shuffle"] as? Bool ?? false,"repeat_state":opts["repeat"] as? String ?? "off"]
            if let item=m["item"] as? Object,item["uri"] as? String != "" {state["item"]=Engine.track(item)}
            soloPlays=sounds
            files.heard(sounds)
            if let level {soloVolume(level)}   // after that: when the file ends, the slider is Spotify’s again
            receive(["event":"state","data":state],engine:true)
            if !sounds {files.soloQuiet()}
            if let s=starting,s.sent,sounds,let key=Song(state["item"] as? Object ?? [:])?.key,key != s.before || (s.ids.contains(key) && position(pos)<3000) {starting?.seen=true;landed()}
        case _ where local:break   // the rest is about what Spotify would play
        case "position_sync":clock.set(Double(position(m["position"] as? Object ?? [:]))/1000);publishPosition()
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
    func playHere(_ op:String,_ value:String,_ done:@escaping (Object)->Void,matched ok:Bool=false)->Bool {
        let result:(String?)->Void={err in done(err.map{["error":$0]} ?? ["data":NSNull()])}
        let simple=["resume":"play","pause":"pause","next":"skip_next","previous":"skip_prev"]
        let known=simple.keys.contains(op) || ["track","episode","list","seek","volume","shuffle","repeat","add","queue"].contains(op)
        guard known else{return false}
        guard engine == .ready else{
            if op=="queue" {done(["data":["queue":[]] as Object]);return true}
            if needsSetup {showSetup=true}
            result(engine == .starting ? "The player is still starting. Try again in a moment.":"Finish setting up playback on this Mac.")
            return true
        }
        if starting != nil && (simple.keys.contains(op) || ["track","list","episode"].contains(op)) {hold(op,value,done);return true}
        if op=="pause" && !matching.isEmpty {   // what waits to start won't; and once more after a change of device, which may start the music
            matching.removeAll{$0.start}
            if !matching.isEmpty {soloist.command("pause");match(false){self.soloist.command("pause",[:],result)};return true}
            dropMatch()
        }
        if ["resume","next","previous","track","list","episode"].contains(op) && !ok && !matched {
            match(true){if !self.playHere(op,value,done,matched:true) {done(["data":NSNull()])}};return true
        }
        if let name=simple[op] {soloist.command(name,[:],result);return true}
        switch op {
        case "list":soloist.command("play",["uri":Song.context(value)],result)
        case "track":
            let ids=value.split(separator:",").map(String.init)
            if ids.count==1 {soloist.command("play",["uri":"spotify:track:"+value],result)}else{playMany(ids,result)}
        case "episode":soloist.command("play",["uri":"spotify:episode:"+value],result)
        case "seek":soloist.command("seek",["position_ms":Int(value) ?? 0],result)
        case "volume":
            soloist.defaults.set(Int(value) ?? 70,forKey:"volume")
            soloist.command("set_volume",["volume":Int(value) ?? 70],result)
        case "shuffle":soloist.command("set_shuffle",["enabled":value=="true"],result)
        case "repeat":
            let first=value=="track" ? "set_repeat_context":"set_repeat_track", second=value=="track" ? "set_repeat_track":"set_repeat_context"
            soloist.command(first,["enabled":false])
            soloist.command(second,["enabled":value != "off"],result)
        case "add":
            if value.hasPrefix("episode:") {queueHere(value,result)} else {soloist.command("add_to_queue",["uri":Song.uri(value)],result)}
        default:soloist.queue{list in done(["data":["queue":list] as Object])}
        }
        return true
    }
    // Soloist plays one URI at a time, so a run of tracks goes through the Web API, aimed at this Mac.
    // That start reaches the player late, after its reply. Anything pressed meanwhile is held until it lands,
    // or the list would undo it.
    private struct Start {let ids:[String],before:String?;var sent=false,replied=false,seen=false,abandoned=false}
    private var starting:Start?
    var listStarting:Bool {starting != nil || matching.contains{$0.start}}
    private var startToken=0
    private var held=[(op:String,value:String,done:(Object)->Void)]()
    private func hold(_ op:String,_ value:String,_ done:@escaping (Object)->Void){
        if ["track","list","episode"].contains(op) {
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
            guard mine==startToken,starting?.sent==false else{done(nil);return false}
            if starting?.abandoned==true && starting?.sent==false {done(nil);finishStart();return false}
            return true
        }
        func replied(){starting?.replied=true;expire(2);landed()}
        func fallback(){
            helperTarget="";starting?.sent=true;expire(2)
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
        DispatchQueue.main.asyncAfter(deadline:.now()+3){   // no answer yet: the first song alone is better than nothing
            guard mine==self.startToken else{return}
            if let s=self.starting,!s.sent,!s.abandoned,!self.held.contains(where:{$0.op=="pause"}) {fallback()} else {self.finishStart()}
        }
        if !helperTarget.isEmpty && helperTarget==localID {go();return}
        helper("devices",""){r in
            guard alive() else{return}
            let all=((r["data"] as? Object)?["devices"] as? [Object] ?? []).compactMap(Output.init)
            guard let here=all.first(where:{$0.name==Engine.deviceName && !$0.locked}) else{fallback();return}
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
    func resetVolume(){volumeToken+=1;volumeSent=nil;nextVolume=nil;lateVolume=nil;volumeQuiet=0;lastVolume=Self.softVolume}
    func heardVolume(_ v:Int){
        if local {files.kept=v;return}
        if volumeBusy {return}
        let wait=volumeQuiet-now0
        if wait<=0 {set(\.volume,v);return}
        guard thisMac else{return}   // another device is asked again soon
        lateVolume=v
        let mine=volumeToken
        Timer.scheduledTimer(withTimeInterval:wait+0.05,repeats:false){_ in
            if mine==self.volumeToken,let v=self.lateVolume {self.lateVolume=nil;self.heardVolume(v)}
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
    private var passing=false
    var pageError=""   // the message is about a command; what is wrong with the page itself
    @Published var notice=0   // counts messages, so VoiceOver also speaks a repeated one
    @Published var mode="off"
    @Published var rows=[Song]()
    @Published var selected=0
    @Published var now:Song?
    let clock=Clock()
    var elapsed:Int {get{clock.seconds} set{clock.set(Double(newValue))}}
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
    func start(as new:String?=nil){
        if connecting || ready {stop()}
        connecting=true;askID=false
        status="Connecting to Spotify…"
        let mine=epoch
        web.changed={[weak self] in self?.receive(["event":"state","data":$0])}
        web.watching={[weak self] in self.map{!$0.thisMac} ?? false}
        web.warn={[weak self] in self?.say($0)}
        web.expired={[weak self] in self?.stop();self?.web.defaults.removeObject(forKey:"connected");self?.status="Your Spotify sign-in expired. Connect again."}
        func go(){startEngine();receive(["event":"ready"])}
        if new==nil && web.signedIn {DispatchQueue.main.async{if mine==self.epoch {go()}};return}
        _ = startup?(false)
        guard new != nil || web.clientID != nil else{connecting=false;askID=true;status="Sign in to Spotify";return}
        status="Allow Spotify access in your browser"
        web.signIn(as:new){err in
            guard mine==self.epoch else{return}
            if let err {self.stop();self.status=err} else {go()}
        }
    }
    func stop(){
        files.quit();files.last=nil
        epoch+=1;generation+=1;choice+=1;deferred?.cancel();canEdit=false;offerEdit=false;bigCover=nil;editing=nil
        if !mock {soloist.stop();web.stop()}
        resetVolume();dropStart();dropMatch();helperTarget="";thisMac=true;showSetup=false
        replies.removeAll();connecting=false;ready=false;busy=false
        rows=[];parts=[];lastFilled=nil;source="";library.clear();order.clear();now=nil;playing=false;query="";tab="recent";offset=0;message="";status="Sign in to Spotify"
        pages=[:];shown="";stale=false;more=false;queueLoading=false
        tick?.invalidate();tick=nil
        refresh?.invalidate();refresh=nil;outputs=[];back=[];forwardStack=[];playlist=nil
        listing=false;sought=false;queue=[];showQueue=false;showLyrics=false;outputName="This Mac";targetID="";localID=""
        if !mock {MPNowPlayingInfoCenter.default().nowPlayingInfo=nil}
    }
    func signOut(){
        stop();order.forgetAll();library.order.forget()
        web.defaults.removeObject(forKey:"connected")
        do {try web.signOut()} catch {status="Couldn’t remove saved sign-in. Check Application Support/Needle."}
    }
    /// `file`: the state is that of a music file, not Spotify's.
    func receive(_ m:Object,engine:Bool=false,local file:Song?=nil){
        if let id=m["id"] as? Int {replies.removeValue(forKey:id)?(m);return}
        switch m["event"] as? String {
        case "ready":
            ready=true;connecting=false
            if !mock {web.defaults.set(true,forKey:"connected");checkEdit()}
            let playNow=startup?(true) ?? false
            load()
            if !mock && needsSetup {showSetup=true}
            if playNow {play(0)}
        case "state":
            // While playing here, only the player on this Mac knows the state; the Web API's copy is late.
            if thisMac && !engine && !mock && file==nil {return}
            var d=m["data"] as? Object ?? [:]
            let active=(d["device"] as? Object).flatMap(Output.init)
            if active?.locked==true {d=[:]}   // its music is not ours to show or control
            if file==nil {files.last=d;if files.on {if !thisMac {files.polled(d["is_playing"] as? Bool==true)};return}}   // kept for later
            let previous=now?.key
            if let active,!active.locked {
                if targetID != active.id {resetVolume()}
                heardVolume(active.volume);set(\.outputName,active.name)
                if targetID != active.id {targetID=active.id;if !mock && refresh==nil {startUpdates()}}
            }
            set(\.now,file ?? Song(d["item"] as? Object ?? [:]))
            if previous != now?.key && showQueue {reloadQueue()}
            if previous != now?.key && !mock {mediaSkips()}
            if previous != now?.key {diary.heard()}
            if let from=(d["context"] as? Object)?["uri"] as? String {set(\.source,from.hasSuffix(":collection") ? "liked":from.split(separator:":").suffix(2).joined(separator:":"))}
            set(\.playing,d["is_playing"] as? Bool ?? false)
            set(\.shuffle,d["shuffle_state"] as? Bool ?? false)
            set(\.mode,d["repeat_state"] as? String ?? "off")
            clock.set(Double(d["progress_ms"] as? Int ?? 0)/1000)
            if mock {return}
            tick?.invalidate()
            if playing {
                tick=Timer.scheduledTimer(withTimeInterval:1,repeats:true){ [weak self] _ in
                    guard let self,let s=self.now,self.elapsed<s.seconds else{return}
                    self.clock.seconds+=1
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
    func say(_ text:String,for seconds:Double?=nil){
        message=text;passing=true
        guard let seconds else{return}
        let mine=notice
        Timer.scheduledTimer(withTimeInterval:seconds,repeats:false){_ in if mine==self.notice && self.passing {self.message=self.pageError}}
    }
    func dismiss(){pageError="";message=""}
    func send(_ op:String,_ value:String="",done:((Object)->Void)?=nil){
        guard ready else{return}
        let finish=done ?? {r in
            if let err=r["error"] as? String {self.say(err);if ["list","track","episode"].contains(op) {self.source=""}}
            else if op=="add" {self.say("Added to queue",for:2.5)}
            else if self.passing {self.message=self.pageError}
            if op=="add" && self.showQueue {self.reloadQueue()}
        }
        if diary.takes(op,value,finish) || files.takes(op,value,finish) {return}
        if op=="list" {set(\.source,value.contains(":") ? value:"playlist:"+value)}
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
    /// `quiet` reads the page on screen again and leaves its rows, place and message alone until then.
    func load(_ delay:Double=0,force:Bool=false,select:Int=0,quiet:Bool=false){
        if mock {print("load",section,delay)}
        playAfterSearch=false;generation+=1;deferred?.cancel();if !quiet {pageError="";message=""}
        let g=generation, op=section, before=edits
        let arg=["playlist","album","show"].contains(op) ? (playlist?.key ?? "")+":"+String(offset) : op=="artist" || op=="fileset" ? playlist?.key ?? "" : op=="search" ? query : String(offset)
        let key=op+":"+arg.trimmingCharacters(in:.whitespaces), saved=quiet ? Page(rows:rows,more:more,at:.distantPast):force || op=="queue" ? nil:pages[key]
        let typing=op=="search" && shown=="search" && !rows.isEmpty
        shown=op;stale=false
        let whole=order.takes(op)
        if op=="home" {openHome(select:select,force:force);return}
        if whole {order.open(select:select,force:force,quiet:quiet);return}
        if quiet {} else if let saved {rows=saved.rows;more=saved.more;set(\.parts,saved.parts);learn(saved)}
        else if typing && ready {stale=true}
        else {rows=[];more=false;set(\.parts,[])}
        func place(_ i:Int)->Int {max(0,min(rows.count-1,i))}
        selected=stale ? 0:place(select);if !stale && !quiet {opened+=1}
        guard ready else{return}
        busy=saved==nil
        if let saved,Date().timeIntervalSince(saved.at)<(freshFor[op] ?? 60) {return}
        let work=DispatchWorkItem {
            guard g==self.generation else{return}
            self.send(op,arg){r in
                let err=r["error"] as? String, new=Page(r["data"],op)
                if err==nil && r["partial"] as? Bool != true && op != "queue" && before==self.edits {self.keep(new,key)}
                guard g==self.generation else{return}
                let first=self.stale;self.busy=false;self.stale=false;if !quiet {self.pageError=err ?? "";if err != nil || !self.passing {self.message=self.pageError}}
                if err != nil && saved != nil {return}   // a failed refresh leaves the page as it was
                self.more=new.more;self.set(\.parts,new.parts);self.learn(new)
                if self.rows != new.rows {
                    let at=self.selected,picked=saved != nil && self.rows.indices.contains(at) ? self.rows[at].key:nil
                    self.rows=new.rows
                    self.selected=picked.flatMap{k in new.rows.indices.filter{new.rows[$0].key==k}.min{abs($0-at)<abs($1-at)}} ?? place(saved==nil ? select:0)
                }
                if first {self.opened+=1}
                if self.playAfterSearch {self.playAfterSearch=false;self.play(0)}
                if self.mock {print("received",op,new.rows.count,self.rows.count)}
            }
        }
        deferred=work; if delay == 0 {work.perform()} else {DispatchQueue.main.asyncAfter(deadline:.now()+delay,execute:work)}
    }
    /// The page knows more about its album or artist than the row or name that led to it.
    private func learn(_ page:Page){if let a=page.about,a.key==playlist?.key {set(\.playlist,a)}}
    func keep(_ page:Page,_ key:String){
        pages[key]=page;library.learn(page,key)
        if pages.count>12,let oldest=pages.min(by:{$0.value.at<$1.value.at}) {pages[oldest.key]=nil}
    }
    func play(_ i:Int){
        if busy && section=="search" {playAfterSearch=true;return}
        guard rows.indices.contains(i) else{return}
        selected=i
        if ["show","liked"].contains(rows[i].kind) {open(rows[i]);return}   // no command starts one as a whole
        if files.play(i) {return}
        guard isSong(i) else{send("list",(rows[i].kind=="album" ? "album:":"")+rows[i].key);return}
        if rows[i].kind=="episode" {set(\.source,rows[i].albumID.isEmpty ? "":"show:"+rows[i].albumID);send("episode",rows[i].key);return}
        set(\.source,["playlist","album","liked","recent"].contains(section) ? spot:"")
        send("track",section=="search" || section=="queue" ? rows[i].key : rest(i).map{$0.key}.joined(separator:","))
    }
    func toggle(){
        // While a list is starting, go by what was asked for last, not by the song it is replacing.
        if listStarting && !local {send(held.last(where:{["pause","resume","track","list","episode"].contains($0.op)})?.op=="pause" ? "resume":"pause");return}
        if now != nil {send(playing ? "pause":"resume")}else{play(selected)}
    }
    func media(){
        let c=MPRemoteCommandCenter.shared()
        for (command,op) in [(c.togglePlayPauseCommand,"toggle"),(c.playCommand,"resume"),(c.pauseCommand,"pause"),(c.nextTrackCommand,"next"),(c.previousTrackCommand,"previous")] {
            command.addTarget { _ in DispatchQueue.main.async {op=="toggle" ? self.toggle() : self.send(op)};return .success }
        }
    }
}
