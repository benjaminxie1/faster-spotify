import SwiftUI
import AppKit
import AVFoundation
import AudioToolbox
import Combine
import ImageIO
import UniformTypeIdentifiers

// The listener's own music files. Nothing about them leaves this Mac.
//
// Tags      reads one file. Index: what is known about all of them, kept between launches.
// Shelf     the index as songs, albums and artists.
// Files     the pages, and playing. Player asks it first about every command, and it takes those that are for a file.
// FileOut   the only part that makes sound. Tests use a silent one.
//
// Nothing here runs before a page of files, a search or a file is asked for.

struct FileTrack:Codable,Equatable {
    var path:String,size:Int,changed:Double   // a file with the same three is not read again
    var title="",artist="",album="",band="",seconds=0.0,disc=0,number=0,art=false,ok=false
    var bare=false   // the title is only the name of the file
    var tries=0      // how often reading it failed
}
enum Tags {
    static func read(_ path:String,_ size:Int,_ changed:Double) async->FileTrack {
        var t=FileTrack(path:path,size:size,changed:changed)
        let url=URL(fileURLWithPath:path),a=AVURLAsset(url:url)
        guard let (length,all,common,plays,locked)=try? await a.load(.duration,.metadata,.commonMetadata,.isPlayable,.hasProtectedContent),plays,!locked,length.seconds.isFinite,length.seconds>0 else{
            // One that can’t even be opened may be fine the next time, and trying costs nothing: it is never taken for known.
            if (try? FileHandle(forReadingFrom:url).close())==nil {t.size = -1}
            return t
        }
        func item(_ ids:[AVMetadataIdentifier])->AVMetadataItem? {ids.lazy.compactMap{AVMetadataItem.metadataItems(from:common+all,filteredByIdentifier:$0).first}.first}
        func text(_ ids:AVMetadataIdentifier...) async->String {
            guard let i=item(ids) else{return ""}
            return ((try? await i.load(.stringValue)) ?? "").trimmingCharacters(in:.whitespacesAndNewlines)
        }
        /// "3/12" in one kind of file, eight bytes with the number in the fourth in the other.
        func count(_ id3:AVMetadataIdentifier,_ itunes:AVMetadataIdentifier) async->Int {
            if let i=item([itunes]),let d=try? await i.load(.dataValue),d.count>=4 {return Int(d[d.startIndex+2])<<8+Int(d[d.startIndex+3])}
            return first(await text(id3))
        }
        t.ok=true;t.seconds=length.seconds
        t.title=await text(.commonIdentifierTitle);t.artist=await text(.commonIdentifierArtist);t.album=await text(.commonIdentifierAlbumName)
        t.band=await text(.iTunesMetadataAlbumArtist,.id3MetadataBand)
        t.number=await count(.id3MetadataTrackNumber,.iTunesMetadataTrackNumber);t.disc=await count(.id3MetadataPartOfASet,.iTunesMetadataDiscNumber)
        t.art=item([.commonIdentifierArtwork]) != nil
        if t.title.isEmpty || t.artist.isEmpty || (t.number==0 && url.pathExtension.lowercased()=="flac") {   // what AVFoundation leaves out
            let d=info(url),get={(k:String) in (d[k] as? String ?? "").trimmingCharacters(in:.whitespacesAndNewlines)}
            if t.title.isEmpty {t.title=get("title")};if t.artist.isEmpty {t.artist=get("artist")};if t.album.isEmpty {t.album=get("album")}
            if t.band.isEmpty {t.band=get("album artist")};if t.number==0 {t.number=first(get("track number"))}
        }
        if t.title.isEmpty {t.title=url.deletingPathExtension().lastPathComponent;t.bare=true}
        return t
    }
    private static func first(_ s:String)->Int {Int(s.prefix{$0.isNumber}) ?? 0}
    private static func info(_ url:URL)->[String:Any] {
        var id:AudioFileID?,size=UInt32(MemoryLayout<Unmanaged<CFDictionary>?>.size),d:Unmanaged<CFDictionary>?
        guard AudioFileOpenURL(url as CFURL,.readPermission,0,&id)==noErr,let id else{return [:]}
        defer{AudioFileClose(id)}
        guard AudioFileGetProperty(id,kAudioFilePropertyInfoDictionary,&size,&d)==noErr else{return [:]}
        return d?.takeRetainedValue() as? [String:Any] ?? [:]
    }
    /// The picture inside a file, no larger than asked.
    static func art(_ url:URL,_ pixels:Int) async->CGImage? {
        guard let common=try? await AVURLAsset(url:url).load(.commonMetadata),let i=AVMetadataItem.metadataItems(from:common,filteredByIdentifier:.commonIdentifierArtwork).first,
              let d=try? await i.load(.dataValue),let s=CGImageSourceCreateWithData(d as CFData,nil) else{return nil}
        return CGImageSourceCreateThumbnailAtIndex(s,0,[kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceThumbnailMaxPixelSize:pixels] as CFDictionary)
    }
}
enum Index {
    private static func list(_ folder:String)->[(String,Int,Double)] {
        let keys:Set<URLResourceKey>=[.isRegularFileKey,.fileSizeKey,.contentModificationDateKey]
        guard let all=FileManager.default.enumerator(at:URL(fileURLWithPath:folder),includingPropertiesForKeys:Array(keys),options:[.skipsHiddenFiles,.skipsPackageDescendants]) else{return []}
        var out=[(String,Int,Double)](),sound=[String:Bool]()   // by the end of the name: asking about each file takes ten times longer
        for case let u as URL in all {
            autoreleasepool {
                let end=u.pathExtension.lowercased(),known=sound[end] ?? (UTType(filenameExtension:end)?.conforms(to:.audio)==true);sound[end]=known
                guard known,let v=try? u.resourceValues(forKeys:keys),v.isRegularFile==true else{return}
                out.append((u.path,v.fileSize ?? 0,v.contentModificationDate?.timeIntervalSince1970 ?? 0))
            }
        }
        return out
    }
    /// Reading such a file would download it.
    private static func cloudOnly(_ path:String)->Bool {(try? URL(fileURLWithPath:path).resourceValues(forKeys:[.ubiquitousItemDownloadingStatusKey]))?.ubiquitousItemDownloadingStatus.map{$0 != .current} ?? false}
    /// Looks through the folders and reads only what is new or changed. What an unplugged disk holds is kept.
    static func scan(_ folders:[String],_ old:[FileTrack],_ progress:@escaping (Int,Int)->Void) async->[FileTrack] {
        let known=Dictionary(old.map{($0.path,$0)}){a,_ in a}
        var seen=Set<String>(),keep=[FileTrack](),read=[(String,Int,Double)]()
        for f in folders {
            if !FileManager.default.fileExists(atPath:f) {for t in old where t.path.hasPrefix(f+"/") && seen.insert(t.path).inserted {keep.append(t)};continue}
            for x in list(f) where seen.insert(x.0).inserted {
                if let t=known[x.0],t.size==x.1,t.changed==x.2,t.ok || t.tries>=3 {keep.append(t)}   // three times is enough for what can’t be played
                 else if !cloudOnly(x.0) {read.append(x)}
            }
        }
        let total=read.count;var next=0,done=0
        await withTaskGroup(of:FileTrack.self){g in
            func more(){if next<total && !Task.isCancelled {let x=read[next];next+=1;let tried=known[x.0].flatMap{$0.size==x.1 && $0.changed==x.2 ? $0.tries:nil} ?? 0;g.addTask{var t=await Tags.read(x.0,x.1,x.2);if !t.ok && t.size>=0 {t.tries=tried+1};return t}}}
            for _ in 0..<4 {more()}
            for await t in g {keep.append(t);done+=1;if done%50==0 {progress(done,total)};more()}
        }
        return keep.sorted{$0.path<$1.path}
    }
}
/// Rows for the pages. `kind` "file" is a song, "fileset" an album or artist.
struct Shelf {
    var tracks=[FileTrack](),songs=[Song](),albums=[Song](),artists=[Song](),sets=[String:[Song]](),paths=[String:String](),words=[String]()
    /// The same in every launch, unlike Swift's own hash.
    static func key(_ s:String)->String {String(s.utf8.reduce(UInt64(0xcbf29ce484222325)){($0^UInt64($1)) &* 0x100000001b3},radix:36)}
    static func fold(_ s:String)->String {s.folding(options:[.caseInsensitive,.diacriticInsensitive,.widthInsensitive],locale:nil)}
    init(){}
    init(_ all:[FileTrack]){
        tracks=all
        func before(_ a:String,_ b:String)->Bool? {let o=a.localizedStandardCompare(b);return o == .orderedSame ? nil:o == .orderedAscending}
        func album(_ t:FileTrack)->String {t.album.isEmpty ? "":"b"+Self.key(Self.fold(t.album)+"\n"+(t.band.isEmpty ? (t.path as NSString).deletingLastPathComponent:Self.fold(t.band)))}
        let good=all.filter{$0.ok}.sorted{a,b in before(a.title,b.title) ?? (a.path<b.path)}
        var cover=[String:String](),members=[String:[(FileTrack,Song)]](),order=[String]()
        for t in good where t.art {let k=album(t);if !k.isEmpty,cover[k]==nil {cover[k]=URL(fileURLWithPath:t.path).absoluteString}}   // one picture for a whole album
        for t in good {
            let k="f"+Self.key(t.path),b=album(t),r=t.artist.isEmpty ? "":"r"+Self.key(Self.fold(t.artist))
            var record:Object=["name":t.album,"id":b];record["artwork"]=cover[b] ?? (t.art ? URL(fileURLWithPath:t.path).absoluteString:nil)
            var s=Song(["id":k,"name":t.title,"kind":"file","artists":t.artist.isEmpty ? []:[["name":t.artist,"id":r]],"album":record,"duration_ms":Int(t.seconds*1000)] as Object)!;s.bare=t.bare
            songs.append(s);paths[k]=t.path;words.append(Self.fold(t.title+"\n"+t.artist+"\n"+t.album))
            for g in [b,r] where !g.isEmpty {if members[g]==nil {order.append(g)};members[g,default:[]].append((t,s))}
        }
        for g in order {
            let m=members[g]!.sorted{x,y in
                let (a,b)=(x.0,y.0)
                if g.hasPrefix("r"),let o=before(a.album,b.album) {return o}
                return (a.disc,a.number)==(b.disc,b.number) ? before(a.title,b.title) ?? (a.path<b.path):(a.disc,a.number)<(b.disc,b.number)
            }
            sets[g]=m.map{$0.1}
            let t=m[0].0,s=m[0].1,isAlbum=g.hasPrefix("b"),names=Set(m.map{Self.fold($0.0.artist)}),n=Set(m.map{$0.1.albumID}.filter{!$0.isEmpty}).count
            var o:Object=["id":g,"name":isAlbum ? t.album:t.artist,"kind":"fileset","owner":[isAlbum ? (!t.band.isEmpty ? t.band:names.count==1 ? t.artist:tr("Various artists")):n==0 ? tr("%lld songs",m.count):tr("%lld albums",n)]]
            o["artwork"]=m.lazy.compactMap{$0.1.cover}.first ?? s.cover
            let row=Song(o)!;if isAlbum {albums.append(row)} else {artists.append(row)}
        }
        albums.sort{before($0.title,$1.title) ?? ($0.key<$1.key)};artists.sort{before($0.title,$1.title) ?? ($0.key<$1.key)}
    }
    func find(_ text:String)->[Song] {
        let ask=Self.fold(text).split(whereSeparator:\.isWhitespace)
        return ask.isEmpty ? []:Array(songs.indices.lazy.filter{i in ask.allSatisfy{words[i].contains($0)}}.prefix(20).map{songs[$0]})
    }
}
protocol FileOut:AnyObject {
    var ended:((Bool)->Void)? {get set}   // false: broke off
    var level:Float {get set}
    var at:Double {get}
    /// Answers later, on the main thread, with the length, or nil when it can't be played. A newer load or a stop silences the answer.
    func load(_ url:URL,_ done:@escaping (Double?)->Void)
    func play()->Bool
    func pause()
    func seek(_ s:Double)
    func stop()
}
final class FileSound:NSObject,FileOut,AVAudioPlayerDelegate {
    var ended:((Bool)->Void)?
    var level:Float=0 {didSet{a?.volume=level}}
    var at:Double {a?.currentTime ?? 0}
    private var a:AVAudioPlayer?,turn=0
    private let work=DispatchQueue(label:"files",qos:.userInitiated)   // a sleeping disk can take seconds
    func load(_ url:URL,_ done:@escaping (Double?)->Void){
        stop();let mine=turn
        work.async{
            let new=try? AVAudioPlayer(contentsOf:url)
            DispatchQueue.main.async{
                guard mine==self.turn else{return}
                self.a=new;new?.delegate=self;new?.volume=self.level
                done(new.flatMap{$0.duration>0 ? $0.duration:nil})
            }
        }
    }
    func play()->Bool {a?.play() ?? false}
    func pause(){a?.pause()}
    func seek(_ s:Double){a?.currentTime=s}
    func stop(){turn+=1;a?.delegate=nil;a?.stop();a=nil}
    func audioPlayerDidFinishPlaying(_ p:AVAudioPlayer,successfully ok:Bool){DispatchQueue.main.async{if p===self.a {self.ended?(ok)}}}
    func audioPlayerDecodeErrorDidOccur(_ p:AVAudioPlayer,error:Error?){DispatchQueue.main.async{if p===self.a {self.ended?(false)}}}
}
let filePages=["files","filealbums","fileartists"]

final class Files:ObservableObject,@unchecked Sendable {   // used on the main thread only
    unowned let p:Player
    @Published private(set) var folders:[String]
    @Published private(set) var reading:(done:Int,of:Int)?
    private(set) var shelf=Shelf()
    private let defaults:UserDefaults?,store:URL?
    lazy var out:FileOut=FileSound()
    init(_ p:Player,defaults:UserDefaults?,store:URL?){
        self.p=p;self.defaults=defaults;self.store=store;folders=defaults?.stringArray(forKey:"fileFolders") ?? []
    }

    // MARK: the index
    private var loaded=false,waiting=[()->Void](),looked = -1e9,scanning=false,again=false
    private func ready(_ f:@escaping ()->Void){
        if loaded {f();return}
        waiting.append(f);guard waiting.count==1 else{return}
        let store=store
        DispatchQueue.global(qos:.userInitiated).async{
            let s=Shelf(store.flatMap{try? Data(contentsOf:$0)}.flatMap{try? PropertyListDecoder().decode([FileTrack].self,from:$0)} ?? [])
            DispatchQueue.main.async{self.shelf=s;self.loaded=true;let w=self.waiting;self.waiting=[];w.forEach{$0()}}
        }
    }
    var idle:Bool {loaded && !scanning}
    /// Looks for changed files, at most twice a minute unless asked.
    func scan(_ now:Bool=false){
        let time=ProcessInfo.processInfo.systemUptime
        guard now || (time-looked>30 && !folders.isEmpty) else{return}
        if scanning {again=again || now;return}
        looked=time;scanning=true
        ready{[self] in
            let old=shelf.tracks,folders=folders,store=store
            Task.detached(priority:.utility){
                let new=await Index.scan(folders,old){n,of in DispatchQueue.main.async{if self.scanning {self.reading=(n,of)}}}
                let s=new==old ? nil:Shelf(new)
                if s != nil,let store,let d=try? {let e=PropertyListEncoder();e.outputFormat = .binary;return try e.encode(new)}() {try? d.write(to:store,options:.atomic)}
                await MainActor.run{
                    self.scanning=false;self.reading=nil
                    if let s {
                        self.shelf=s;self.p.forget("file")
                        if self.p.section.hasPrefix("file") {self.p.load(quiet:true)}
                    }
                    if self.again {self.again=false;self.scan(true)}
                }
            }
        }
    }
    func add(_ new:[String]){
        // By its real path, which is what looking through it reports: the start of a file's path tells where it is from.
        let fresh=new.map{(try? URL(fileURLWithPath:$0).resourceValues(forKeys:[.canonicalPathKey]))?.canonicalPath ?? $0}.filter{!folders.contains($0)};if fresh.isEmpty {return}
        folders+=fresh;defaults?.set(folders,forKey:"fileFolders");scan(true)
    }
    func remove(_ folder:String){folders.removeAll{$0==folder};defaults?.set(folders,forKey:"fileFolders");scan(true)}
    func choose(){
        guard !hidden else{return}
        let panel=NSOpenPanel();panel.canChooseDirectories=true;panel.canChooseFiles=false;panel.allowsMultipleSelection=true
        panel.message=tr("Choose folders with music");panel.prompt=tr("Add")
        panel.begin{if $0 == .OK {self.add(panel.urls.map{$0.path})}}
    }

    /// For tests: an index that was not read from anywhere.
    func put(_ all:[FileTrack]){shelf=Shelf(all);loaded=true}

    // MARK: commands
    /// True when the command was for the files. Starting anything on Spotify ends the file first.
    func takes(_ op:String,_ value:String,_ done:@escaping (Object)->Void)->Bool {
        let good={done(["data":NSNull()])}
        switch op {
        case "files","filealbums","fileartists","fileset":
            ready{[self] in
                done(["data":["more":false,"items":op=="files" ? shelf.songs:op=="filealbums" ? shelf.albums:op=="fileartists" ? shelf.artists:shelf.sets[value] ?? []] as Object]);scan()
            }
            return true
        case "search":
            guard !folders.isEmpty else{return false}
            p.helper(op,value){r in self.ready{
                let found=self.shelf.find(value);if found.isEmpty {done(r);return}
                var d=r["data"] as? Object ?? ["songs":r["data"] ?? []];d["files"]=found
                done(["data":d,"partial":r["error"] != nil]);if let err=r["error"] as? String {self.p.say(err)}
            }}
            return true
        case "track","list","episode":leave();begun=ProcessInfo.processInfo.systemUptime;return false
        case "resume" where !on:begun=ProcessInfo.processInfo.systemUptime;return false
        default:break
        }
        guard on else{return false}
        switch op {
        case "pause":want=false;out.pause();show();good()
        case "resume":good();want=true;skipped=0;if !loading {go()}
        case "next","previous":
            good();skipped=0;want=true
            if op=="previous" && opened && out.at>3 {out.seek(0);go()} else {step(op=="next" ? 1:-1)}
        case "seek":good();if opened {out.seek(max(0,min((Double(value) ?? 0)/1000,length-0.05)))};show()
        case "volume":   // the player on this Mac moves along, so that nothing jumps when it goes on
            if p.thisMac && p.engine == .ready {kept=nil;return p.playHere(op,value,done)}
            defaults?.set(Int(value) ?? 70,forKey:"volume")
            good()
        case "shuffle":shuffle=value=="true";arrange();show();good();if p.showQueue {p.reloadQueue()}
        case "repeat":mode=value;show();good()
        case "queue":done(["data":["queue":order[min(at+1,order.count)...].prefix(50).map{list[$0].song}] as Object])
        default:return false
        }
        return true
    }

    // MARK: playing
    private(set) var on=false      // a file is what plays, or what is paused
    var last:Object? {didSet{newer=true;begun = -1e9}}   // Spotify's latest state, for when it is shown again
    private var newer=false        // it came after the file took over
    private var list=[(song:Song,path:String)](),order=[Int](),at=0
    private var want=false,quiet=false,settled=false,loading=false,opened=false,length=0.0
    private var session=0,turn=0,skipped=0,shuffle=false,mode="off",before=0,level:AnyCancellable?,still:(()->Void)?,begun = -1e9,since=0.0
    var kept:Int?   // the volume Spotify’s player has, for when it is shown again. While a file is on, only the listener moves the volume.
    var enough=5.0  // seconds of playing that make a file count as one that works
    var patience=6.0
    /// The same curve as the slider has for Spotify's player.
    static func gain(_ volume:Int)->Float {Float(pow(Double(max(0,min(100,volume)))/100,3))}

    func play(_ i:Int)->Bool {
        let s=p.rows[i]
        if s.kind=="fileset" {
            ready{[self] in guard let all=shelf.sets[s.key] else{return};start(all,p.shuffle ? Int.random(in:0..<all.count):0,"fileset:"+s.key)};return true
        }
        guard s.kind=="file" else{return false}
        let range=p.parts.first{$0.range.contains(i)}?.range ?? p.rows.indices
        start(Array(p.rows[range]),i-range.lowerBound,p.section=="fileset" ? p.spot:"files");return true
    }
    private func start(_ songs:[Song],_ i:Int,_ from:String){
        list=songs.map{($0,shelf.paths[$0.key] ?? "")};order=[i];at=0;want=true;skipped=0
        let fresh = !on
        if fresh {enter()}
        arrange();if p.source != from {p.source=from}
        if fresh {hush(p.playing);if !quiet {show()}} else {go(new:true)}
        if p.showQueue {p.reloadQueue()}
    }
    /// What comes after the song that is on.
    private func arrange(){
        let now=order[at],rest=list.indices.filter{$0 != now}
        if shuffle {order=[now]+rest.shuffled();at=0} else {order=Array(list.indices);at=now}
    }
    private func enter(){
        on=true;newer=false;before=p.elapsed;shuffle=p.shuffle;mode=p.mode;kept=nil
        out.ended={[weak self] ok in guard let self,self.on,self.opened else{return};if ok {self.skipped=0;self.step(1,auto:true)} else {self.miss()}}
        if !(p.thisMac && p.engine == .ready) {kept=p.volume;p.resetVolume();p.volume=defaults?.object(forKey:"volume") as? Int ?? 70}   // another device's level says nothing about this Mac
        level=p.$volume.sink{[weak self] in self?.out.level=Self.gain($0)}
        p.local=true
    }
    /// Spotify must be silent before a file sounds: the chosen device, and the player on this Mac, which a phone may have started.
    /// Whatever does not answer, this ends after `patience`: the file starts, or the listener is told why not.
    private func hush(_ was:Bool){
        session+=1;quiet=false;settled=false;still=nil
        let mine=session,sure=ProcessInfo.processInfo.systemUptime-begun<10   // a song just asked for may not be reported yet
        let here=p.engine == .ready && (p.thisMac || p.soloPlays),there = !p.thisMac && !p.targetID.isEmpty || was && !here
        let asked=was || p.soloPlays || p.listStarting || sure
        var left=(here ? 1:0)+(there ? 1:0)
        func end(_ ok:Bool){
            guard mine==session,!quiet else{return}
            if !ok {giveUp();return}
            quiet=true;still=nil;settled=p.thisMac
            if sounds {let was=newer;last?["is_playing"]=false;newer=was}   // from here on, true means it was heard after the pause
            DispatchQueue.main.asyncAfter(deadline:.now()+patience){[self] in   // by now no report is from before the pause
                guard mine==session,quiet else{return}
                if want && sounds {giveUp()} else {settled=true}
            }
            go()
        }
        func one(_ ok:Bool){if !ok {end(false)} else {left-=1;if left==0 {end(true)}}}
        func giveUp(){leave(true);look();p.say("Spotify didn’t pause, so the file was not started.")}
        DispatchQueue.main.asyncAfter(deadline:.now()+patience){end(!asked)}
        if left==0 {end(true);return}
        // Its answer to a command only says that it was passed on, so its own report counts. Pausing what is already paused may be refused.
        if here {
            var told=false;func heard(_ ok:Bool){if !told {told=true;one(ok)}}
            if p.soloPlays && !p.listStarting {still={heard(true)}}   // a list that is still starting may sound after this pause
            _=p.playHere("pause",""){[self] r in
                guard mine==session,!told else{return}
                if p.soloPlays {still={heard(true)};p.soloist.command("get_state")} else {heard(r["error"]==nil || !sure)}
            }
        }
        if there {p.helper("pause",""){[self] r in
            guard mine==session else{return}
            if r["error"]==nil || !asked {one(true);return}
            if sure {one(false);return}
            p.helper("refresh",""){[self] r in guard mine==session else{return};if let d=r["data"] as? Object {last=d};one(r["error"]==nil && (r["data"] as? Object)?["is_playing"] as? Bool != true)}
        }}
    }
    /// The player on this Mac reported that it is silent.
    func soloQuiet(){if let f=still {still=nil;f()}}
    /// Spotify's player on this Mac was heard from. When it starts again, by a phone for example, the file ends.
    func heard(_ playing:Bool){if !playing {settled=true} else if quiet && settled {leave()}}
    /// Another device was heard from. What it reports first may be from before the pause.
    func polled(_ playing:Bool){if !playing {settled=true} else if quiet && settled {joined()}}
    /// Spotify started somewhere else while a file sounds: that ends the file. A paused file stays, and asks for silence when it goes on.
    func joined(){if on && quiet && want {leave(true);look()}}
    private var sounds:Bool {p.soloPlays || last?["is_playing"] as? Bool==true}
    /// The one way to sound: only while Spotify is silent. `new`: another file than the one that is open.
    private func go(new:Bool=false){
        if new {turn+=1;loading=false;opened=false}
        guard quiet else{show();return}   // still waiting for Spotify to pause
        if want && sounds {if new {out.stop()} else {out.pause()};hush(true);show();return}
        if opened && (!want || out.play()) {show()} else {load()}
    }
    private func load(){
        guard order.indices.contains(at) else{return}
        turn+=1;loading=true;opened=false;length=Double(list[order[at]].song.seconds);show()
        let mine=turn
        out.load(URL(fileURLWithPath:list[order[at]].path)){[weak self] s in
            guard let self,self.on,mine==self.turn else{return}
            self.loading=false
            guard let s,!self.want || self.sounds || self.out.play() else{self.miss();return}
            self.opened=true;self.length=s;self.list[self.order[self.at]].song.seconds=Int(s);self.since=ProcessInfo.processInfo.systemUptime
            if self.want && self.sounds {self.go()} else {self.show()}
        }
    }
    private func miss(){
        if opened && ProcessInfo.processInfo.systemUptime-since>=enough {skipped=0}
        opened=false;skipped+=1
        let name=list[order[at]].song.title
        if skipped>=list.count {want=false;show()} else {step(1)}
        p.say(skipped==1 ? tr("Skipped “%@”. The file is missing or can’t be read.",name):tr("Skipped %lld files that are missing or can’t be read.",skipped),for:5)
    }
    private func step(_ by:Int,auto:Bool=false){
        if !(auto && mode=="track") {
            at+=by
            if at<0 {at=0}
            else if at>=order.count {at=0;if mode=="off" {want=false} else if shuffle {order.shuffle()}}   // the end: back to the first, waiting
        }
        go(new:true)
    }
    private func show(){
        guard on,order.indices.contains(at) else{return}
        p.receive(["event":"state","data":["is_playing":want && opened,"progress_ms":Int((opened ? out.at:0)*1000),"shuffle_state":shuffle,"repeat_state":mode] as Object],local:list[order[at]].song)
    }
    /// Gives the player bar back to Spotify, paused where it was. `asItIs`: it was not paused.
    func leave(_ asItIs:Bool=false){
        guard on else{return}
        quit()
        if p.source.hasPrefix("file") {p.source=""}
        if let kept,!p.thisMac {p.resetVolume();p.volume=kept}   // on this Mac the slider stays where the listener has it
        var d=last ?? [:];if !asItIs {d["is_playing"]=false};if !newer {d["progress_ms"]=before*1000}
        p.receive(["event":"state","data":d],engine:true)
    }
    func quit(){guard on else{return};on=false;still=nil;session+=1;turn+=1;want=false;quiet=false;opened=false;level=nil;out.stop();list=[];order=[];at=0;p.local=false}
    func back(){leave();look()}
    /// Asks what Spotify really does.
    private func look(){if p.thisMac {if p.engine == .ready {p.soloist.command("get_state")}} else {p.syncPlayback()}}
}

/// Above the pages of files: which of them, and where the files come from.
struct FilesHead:View {
    let p:Player
    @ObservedObject var f:Files
    let section:String
    func pick(_ tight:Bool=false)->some View {
        HStack(spacing:tight ? 4:8){ForEach([("files","Songs"),("filealbums","Albums"),("fileartists","Artists")],id:\.0){id,title in Chip(title:title,on:section==id,tight:tight){p.navigate(id)}}}.fixedSize()
    }
    var from:some View {
        HStack(spacing:8){
            if let r=f.reading {Text("Reading \(r.done.formatted()) of \(r.of.formatted())").font(Face.second).monospacedDigit().foregroundStyle(soft)}
            if !f.folders.isEmpty {
                Menu{
                    ForEach(f.folders,id:\.self){x in Button("Remove “\((x as NSString).lastPathComponent)”"){f.remove(x)}.help(x)}
                }label:{Text(tr("%lld folders",f.folders.count)).font(Face.label)}.menuStyle(.borderlessButton).help("The music itself is never changed")
            }
            Chip(title:"Add folder…",on:false){f.choose()}
        }.fixedSize()
    }
    var body:some View {
        ViewThatFits(in:.horizontal){
            HStack(spacing:8){pick();Spacer(minLength:8);from}
            VStack(alignment:.leading,spacing:8){pick();from}   // beside an open queue
            VStack(alignment:.leading,spacing:8){pick(true);from}
        }.frame(maxWidth:.infinity,alignment:.leading).padding(.horizontal,Size.page).padding(.bottom,14)
    }
}
extension Cover {
    /// A picture inside a music file. The part after # keeps the sizes apart in the cache.
    static func inside(_ url:URL,_ size:CGFloat) async->CGImage? {
        var c=URLComponents(url:url,resolvingAgainstBaseURL:false);c?.fragment=nil
        guard let file=c?.url else{return nil}
        return await Task.detached(priority:.userInitiated){await Tags.art(file,Int(max(56,size)*2))}.value
    }
}
