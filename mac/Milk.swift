import SwiftUI
import AppKit
import Combine
import Compression
import CryptoKit
import IOSurface
import QuartzCore

// MilkDrop presets, drawn by libprojectM in a helper process (milk-helper.c). The library comes with the app if ui.sh found one; without it
// nothing of this is offered. The presets are other people's and come from their own page, once the listener has said yes.
// To leave it out, delete Milk.swift, MilkTest.swift, milk-helper.c, fake-projectm.c and their lines in ui.sh. It needs Visual.swift.
//
// Zip, MilkShelf   the presets and their pictures: fetched, checked, kept, read
// Presets      which one is next: list, search, favourites, random, back
// Helper       the process, one request and one answer at a time
// Milk         when to draw. `Milk.others` is all that the visualizer needs.

// MARK: downloads

/// One download. Its address and what must be in it are part of the app, so nobody on the way can swap it.
struct Parcel:Equatable {
    let file:String,url:URL,bytes:Int,tree:String   // bytes: about. tree: the git ID of the contents, since GitHub may pack the same files differently one day
    static let from="github.com/projectM-visualizer",credit="Cream of the Crop pack curated by ISOSCELES",page=URL(string:"https://www.patreon.com/posts/pack-nestdrop-91682111")!
    static let presets=Parcel(file:"presets.zip",url:URL(string:"https://codeload.github.com/projectM-visualizer/presets-cream-of-the-crop/zip/0180df21f5e0bd39b9060cc5de420ed2f1f9e509")!,
        bytes:32_781_927,tree:"5f0a0150f048493193f885a3c414e6297ac96429")
    static let textures=Parcel(file:"textures.zip",url:URL(string:"https://codeload.github.com/projectM-visualizer/presets-milkdrop-texture-pack/zip/6368812f27bc747b517218fbf89d21d59afce4d9")!,
        bytes:3_490_286,tree:"9970de94195efe30a7bcc5c4bcd8cc650cbe7701")
    static let all=[presets,textures]
}
enum MilkError:Error {case damaged}

/// Reads a zip without unpacking it. Every number in it is somebody else's, so every one is checked.
struct Zip {
    struct Entry {let name:String;let mode:String;fileprivate let method:Int,packed:Int,size:Int,at:Int}
    static let most=16_000_000   // bytes of one file, against zips that swell
    let data:Data,entries:[Entry]
    private static func n(_ d:Data,_ at:Int,_ bytes:Int)->Int? {
        guard at>=0,at<=d.count-bytes else{return nil}
        return (0..<bytes).reduce(0){$0 | Int(d[d.startIndex+at+$1])<<(8*$1)}
    }
    init(_ url:URL) throws {try self.init(Data(contentsOf:url,options:.mappedIfSafe))}
    init(_ d:Data) throws {
        let broken=MilkError.damaged,lowest=max(0,d.count-65557)
        guard d.count>=22,let end=stride(from:d.count-22,through:lowest,by:-1).first(where:{Self.n(d,$0,4)==0x06054b50}),
              let many=Self.n(d,end+10,2),var at=Self.n(d,end+16,4) else{throw broken}
        var list=[Entry]();list.reserveCapacity(many)
        for _ in 0..<many {
            guard Self.n(d,at,4)==0x02014b50,let method=Self.n(d,at+10,2),let packed=Self.n(d,at+20,4),let size=Self.n(d,at+24,4),let long=Self.n(d,at+28,2),
                  let extra=Self.n(d,at+30,2),let note=Self.n(d,at+32,2),let mode=Self.n(d,at+38,4),let start=Self.n(d,at+42,4),at+46+long<=d.count,
                  let name=String(data:d[(d.startIndex+at+46)..<(d.startIndex+at+46+long)],encoding:.utf8) else{throw broken}
            if !name.hasSuffix("/") {list.append(Entry(name:name,mode:(mode>>16) & 0o170000==0o120000 ? "120000":(mode>>16) & 0o111 != 0 ? "100755":"100644",method:method,packed:packed,size:size,at:start))}
            at+=46+long+extra+note
        }
        data=d;entries=list
    }
    func read(_ e:Entry) throws->Data {
        let broken=MilkError.damaged
        guard e.size<=Self.most,Self.n(data,e.at,4)==0x04034b50,let long=Self.n(data,e.at+26,2),let extra=Self.n(data,e.at+28,2) else{throw broken}
        let from=data.startIndex+e.at+30+long+extra
        guard e.packed<=data.endIndex-from else{throw broken}
        let body=data[from..<(from+e.packed)]
        if e.method==0 {guard e.packed==e.size else{throw broken};return Data(body)}
        guard e.method==8 else{throw broken}
        if e.size==0 {return Data()}
        var out=Data(count:e.size+1)   // one more, so a longer file shows
        let got=out.withUnsafeMutableBytes{o in body.withUnsafeBytes{i in
            compression_decode_buffer(o.bindMemory(to:UInt8.self).baseAddress!,e.size+1,i.bindMemory(to:UInt8.self).baseAddress!,i.count,nil,COMPRESSION_ZLIB)
        }}
        guard got==e.size else{throw broken}
        return out.prefix(e.size)
    }
    /// The ID git gives these files, without the folder that GitHub puts around them.
    func tree() throws->String {
        final class Folder {var files=[(name:String,mode:String,id:Data)](),folders=[String:Folder]()}
        let top=Folder()
        for e in entries {
            let parts=e.name.split(separator:"/",omittingEmptySubsequences:false).dropFirst().map(String.init)
            guard let last=parts.last,!parts.contains("") else{throw MilkError.damaged}
            let hash=try autoreleasepool{()->Insecure.SHA1 in
                let body=try read(e);var hash=Insecure.SHA1();hash.update(data:Data("blob \(body.count)\0".utf8));hash.update(data:body);return hash
            }
            var f=top;for p in parts.dropLast() {if f.folders[p]==nil {f.folders[p]=Folder()};f=f.folders[p]!}
            f.files.append((last,e.mode,Data(hash.finalize())))
        }
        func id(_ f:Folder)->Data {
            // git sorts by bytes, and a folder as if its name ended in a slash
            let all=(f.files.map{(Array($0.name.utf8),$0)}+f.folders.map{(Array(($0.key+"/").utf8),(name:$0.key,mode:"40000",id:id($0.value)))}).sorted{$0.0.lexicographicallyPrecedes($1.0)}
            var body=Data();for (_,e) in all {body.append(Data("\(e.mode) \(e.name)\0".utf8));body.append(e.id)}
            return Data(Insecure.SHA1.hash(data:Data("tree \(body.count)\0".utf8)+body))
        }
        return id(top).map{String(format:"%02x",$0)}.joined()
    }
}

/// The downloads on disk. Nothing is fetched except by `fetch`, and `fetch` is only called from the button that says what and how much.
final class MilkShelf:NSObject,ObservableObject,URLSessionDownloadDelegate {
    enum State:Equatable {case missing,fetching(Double),checking,ready,failed(String)}
    @Published private(set) var state=State.missing
    let folder:URL,parcels:[Parcel]
    var done:()->Void={}
    private let q=DispatchQueue(label:"milk.shelf",qos:.userInitiated)
    private var session:URLSession?,now:Parcel?,left=[Parcel](),got=0,turn=0
    init(_ folder:URL,_ parcels:[Parcel]){
        self.folder=folder;self.parcels=parcels;super.init();look()
    }
    var presets:URL {folder.appendingPathComponent(Parcel.presets.file)}
    var textures:URL {folder.appendingPathComponent("textures")}
    var total:Int {parcels.reduce(0){$0+$1.bytes}}
    private func note(_ p:Parcel)->URL {folder.appendingPathComponent(p.file+".ok")}
    /// Checked when it arrives and not again.
    private func has(_ p:Parcel)->Bool {
        (try? String(contentsOf:note(p),encoding:.utf8))==p.tree && FileManager.default.fileExists(atPath:folder.appendingPathComponent(p.file).path)
    }
    func look(){state = !parcels.isEmpty && parcels.allSatisfy(has) ? .ready:.missing}
    func fetch(){
        switch state {case .fetching,.checking,.ready:return;default:break}
        guard !parcels.isEmpty else{return}
        left=parcels.filter{!has($0)};got=parcels.filter(has).reduce(0){$0+$1.bytes};turn+=1
        let c=URLSessionConfiguration.ephemeral;c.httpCookieStorage=nil;c.urlCache=nil;c.timeoutIntervalForRequest=30
        session=URLSession(configuration:c,delegate:self,delegateQueue:.main)
        next()
    }
    func cancel(){guard state != .ready else{return};finish(.missing)}
    /// Gives the disk space back.
    func remove(){finish(.missing);let f=folder;q.async{try? FileManager.default.removeItem(at:f)}}   // in line, after a check that still runs
    private func finish(_ s:State){turn+=1;session?.invalidateAndCancel();session=nil;now=nil;left=[];state=s}
    private func next(){
        guard let p=left.first else{finish(.ready);done();return}
        now=p;state = .fetching(Double(got)/Double(max(1,total)))
        session?.downloadTask(with:p.url).resume()
    }
    func urlSession(_ s:URLSession,downloadTask t:URLSessionDownloadTask,didWriteData:Int64,totalBytesWritten n:Int64,totalBytesExpectedToWrite:Int64){
        guard s===session,let p=now else{return}
        if n>Int64(p.bytes)*2 {finish(.failed(Self.wrong));return}
        let part=(Double(got)+min(Double(p.bytes),Double(n)))/Double(max(1,total))
        if case .fetching(let old)=state,part-old<0.005 {return}   // no need to redraw for every packet
        state = .fetching(part)
    }
    func urlSession(_ s:URLSession,downloadTask t:URLSessionDownloadTask,didFinishDownloadingTo file:URL){
        guard s===session,let p=now else{return}
        if let r=t.response as? HTTPURLResponse,r.statusCode != 200 {finish(.failed(tr("The server answered %lld.",r.statusCode)));return}
        let mine=turn,part=folder.appendingPathComponent(p.file+".part")
        do{   // the file is gone when this method returns
            try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
            try? FileManager.default.removeItem(at:part);try FileManager.default.moveItem(at:file,to:part)
        }catch{finish(.failed(Self.unsaved));return}
        state = .checking
        q.async{
            var bad:String?
            if (try? Zip(part).tree()) != p.tree {bad=Self.wrong} else {do{try self.place(part,p)}catch{bad=Self.unsaved}}
            if bad != nil {try? FileManager.default.removeItem(at:part)}
            DispatchQueue.main.async{
                guard mine==self.turn else{return}   // cancelled meanwhile
                if let bad {self.finish(.failed(bad));return}
                self.got+=p.bytes;self.left.removeFirst();self.next()
            }
        }
    }
    func urlSession(_ s:URLSession,task:URLSessionTask,didCompleteWithError e:Error?){
        guard let e,s===session,now != nil else{return}
        finish(.failed(e.localizedDescription))
    }
    private static let wrong=tr("What arrived is not what was expected, so it was deleted."),unsaved=tr("The download could not be saved.")
    private func place(_ part:URL,_ p:Parcel) throws {
        let f=FileManager.default,to=folder.appendingPathComponent(p.file)
        if p.file==Parcel.textures.file {   // the library can only read pictures from a folder
            try? f.removeItem(at:textures);try f.createDirectory(at:textures,withIntermediateDirectories:true)
            let zip=try Zip(part)
            for e in zip.entries {
                let name=(e.name as NSString).lastPathComponent
                guard ["jpg","jpeg","png","bmp","tga","dds"].contains((name as NSString).pathExtension.lowercased()),!name.hasPrefix(".") else{continue}
                try autoreleasepool{try zip.read(e).write(to:textures.appendingPathComponent(name))}
            }
        }
        try? f.removeItem(at:to)
        if p.file==Parcel.textures.file {try f.removeItem(at:part);try Data().write(to:to)} else {try f.moveItem(at:part,to:to)}   // unpacked, so not kept twice
        try Data(p.tree.utf8).write(to:note(p))
    }
}

// MARK: which preset

/// The list and the way through it. Knows nothing about drawing.
final class Presets:ObservableObject {
    struct Item:Equatable {   // there are 9,795, so what can be worked out is not kept
        let path:String;fileprivate let key:[UInt8],poor:Bool
        var name:String {String((path.split(separator:"/").last ?? "").dropLast(5))}
        var group:String {path.split(separator:"/").dropLast().joined(separator:" › ")}
    }
    private(set) var items=[Item]()
    private(set) var now:Int?
    @Published private(set) var stars:Set<String>
    @Published var starsOnly=false {didSet{search(query)}}
    @Published private(set) var query=""
    @Published private(set) var found=[Int]()   // what the list shows
    @Published private(set) var at=0            // the row that the arrows have reached
    private(set) var broken:Set<String>          // stopped the helper or could not be drawn: not chosen for the listener again
    private var past=[Int](),zip:Zip?
    private let defaults:UserDefaults
    init(_ defaults:UserDefaults = .standard){
        self.defaults=defaults
        stars=Set(defaults.stringArray(forKey:"milkStars") ?? []);broken=Set(defaults.stringArray(forKey:"milkBroken") ?? [])
    }
    /// FNV-1a. The names of these presets are not ours either, so the app holds only this.
    static func mark(_ path:String)->UInt32 {path.utf8.reduce(2166136261){($0 ^ UInt32($1)) &* 16777619}}
    static let poor=Set(poorMarks.split(whereSeparator:\.isWhitespace).compactMap{UInt32($0,radix:16)})
    static func fold(_ s:String)->[UInt8] {Array(s.folding(options:[.caseInsensitive,.diacriticInsensitive],locale:nil).utf8)}
    /// Names only. The presets stay packed until they are played.
    /// The pools: a quarter of a million comparisons leave strings behind, which would otherwise all wait for the end.
    static func list(_ z:Zip)->[(Item,Zip.Entry)] {
        z.entries.compactMap{e in autoreleasepool{
            guard e.name.lowercased().hasSuffix(".milk") else{return (Item,Zip.Entry)?.none}
            let path=e.name.split(separator:"/").dropFirst().joined(separator:"/"),bare=Item(path:path,key:[],poor:false)
            return (Item(path:path,key:fold(bare.group+" "+bare.name),poor:poor.contains(mark(path))),Zip.Entry(name:"",mode:"",method:e.method,packed:e.packed,size:e.size,at:e.at))
        }}.sorted{a,b in autoreleasepool{a.0.path.localizedStandardCompare(b.0.path) == .orderedAscending}}
    }
    private var entries=[Zip.Entry]()
    func fill(_ z:Zip,_ list:[(Item,Zip.Entry)]){zip=z;items=list.map(\.0);entries=list.map(\.1);now=nil;past=[];search(query)}
    func empty(){zip=nil;items=[];entries=[];now=nil;past=[];found=[]}
    func text(_ i:Int)->Data? {guard entries.indices.contains(i) else{return nil};return try? zip?.read(entries[i])}
    /// Every word must be somewhere in the folder's or the preset's name.
    func search(_ q:String){
        query=q;at=0
        let words=q.split(separator:" ").map{Self.fold(String($0))}
        found=items.indices.filter{i in
            (!starsOnly || stars.contains(items[i].path)) && words.allSatisfy{w in
                items[i].key.withUnsafeBytes{k in w.withUnsafeBytes{memmem(k.baseAddress!,k.count,$0.baseAddress!,$0.count) != nil}}
            }
        }
    }
    func point(_ by:Int){at=max(0,min(found.count-1,at+by))}
    func star(_ i:Int){
        let path=items[i].path
        if stars.remove(path)==nil {stars.insert(path)}
        defaults.set(stars.sorted(),forKey:"milkStars")
        if starsOnly {search(query)}
    }
    func blame(_ i:Int){broken.insert(items[i].path)}
    /// Only once another preset has run well, so a fault of this Mac is not put on a preset for good.
    func remember(_ i:Int){defaults.set(((defaults.stringArray(forKey:"milkBroken") ?? [])+[items[i].path]).sorted(),forKey:"milkBroken")}
    /// What next, previous and random choose from: the favourites if only those are shown, else everything. A search does not narrow it.
    private func open(_ i:Int)->Bool {!items[i].poor && !broken.contains(items[i].path) && (!starsOnly || stars.contains(items[i].path))}
    func go(_ i:Int){
        guard items.indices.contains(i) else{return}
        if let now,now != i {past.append(now);if past.count>200 {past.removeFirst()}}
        now=i
    }
    func step(_ by:Int)->Int? {
        let n=items.count;guard n>0 else{return nil}
        let from=now ?? (by>0 ? -1:0)
        return (1...n).lazy.map{((from+by*$0)%n+n)%n}.first(where:open)
    }
    func random()->Int? {
        let from=items.indices.filter{open($0) && $0 != now}
        return from.randomElement() ?? now.flatMap{open($0) ? $0:nil}
    }
    func back()->Int? {
        while let i=past.popLast() {if items.indices.contains(i),!broken.contains(items[i].path) {return i}}
        return nil
    }
    func arrive(_ i:Int){now=i}   // by going back, which is not a step forward
}

// MARK: the helper

/// One helper process. `ask` once, wait for `answer`, ask again. Waiting happens on its own queue, never on the main thread.
final class MilkHelper {
    struct Ask {var width=0,height=0,fps=60,preset:Data?,smooth=true,trial=false,sound=[Float]()}   // trial: only measure this preset, small
    struct Answer {let surface:IOSurfaceRef?,failed:Bool,micros:Int,small:Int}   // small, micros: of a trial, at Trial.small and Trial.large pixels
    enum End:Equatable {case hung,crashed,refused(String)}   // refused: no other preset would help
    static let most=8192   // samples in one request
    var answer:(Answer)->Void={_ in},ended:(End)->Void={_ in}   // on the main thread; after `ended` or `stop` neither is called
    private(set) var busy=false
    private let p=Process(),input=Pipe(),output=Pipe(),q=DispatchQueue(label:"milk.helper",qos:.userInteractive)
    private var over=false,number=0,seen=[UInt32:IOSurfaceRef]()
    var pid:pid_t {p.processIdentifier}
    var bytes:Int {
        var u=rusage_info_v4()
        let e=withUnsafeMutablePointer(to:&u){$0.withMemoryRebound(to:rusage_info_t?.self,capacity:1){proc_pid_rusage(pid,RUSAGE_INFO_V4,$0)}}
        return e==0 ? Int(u.ri_phys_footprint):0
    }
    static let program=Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/Visuals")
    init(_ library:URL,_ textures:URL,program:URL=MilkHelper.program,environment:[String:String]=[:]) throws {
        p.executableURL=program;p.arguments=[library.path,textures.path];p.environment=environment   // nothing of ours goes along
        p.currentDirectoryURL=URL(fileURLWithPath:"/")
        p.standardInput=input;p.standardOutput=output;p.standardError=FileHandle.nullDevice
        _=fcntl(input.fileHandleForWriting.fileDescriptor,F_SETNOSIGPIPE,1)
        p.terminationHandler={[weak self] p in DispatchQueue.main.async{self?.end(p.terminationReason == .uncaughtSignal ? .crashed:Self.why(p.terminationStatus))}}
        try p.run()
        try? output.fileHandleForWriting.close();try? input.fileHandleForReading.close()   // the helper's ends: kept here, a dead helper would look alive
    }
    static func why(_ code:Int32)->End {   // see the exit codes in milk-helper.c
        switch code {
        case 5,7:return .refused(tr("This Mac’s graphics can’t draw MilkDrop."))
        case 2,3,4,6,8:return .refused(tr("MilkDrop could not be started (%lld).",Int(code)))
        default:return .crashed
        }
    }
    private func end(_ why:End){guard !over else{return};over=true;busy=false;seen=[:];ended(why)}
    /// `patience`: seconds without an answer before it counts as hung.
    func ask(_ a:Ask,patience:Double){
        guard !over,!busy else{return}
        busy=true;number+=1
        let mine=number,text=a.preset ?? Data(),sound=a.sound.suffix(Self.most)
        var d=Data()
        for n in [0x4b4c494d,a.width,a.height,a.fps,text.count,(a.smooth ? 1:0)+(a.trial ? 2:0),sound.count] {withUnsafeBytes(of:UInt32(n)){d.append(contentsOf:$0)}}
        d.append(text);sound.withUnsafeBytes{d.append(contentsOf:$0)}
        let to=input.fileHandleForWriting,from=output.fileHandleForReading.fileDescriptor
        DispatchQueue.main.asyncAfter(deadline:.now()+patience){[weak self] in
            guard let self,self.busy,self.number==mine,!self.over else{return}
            kill(self.p.processIdentifier,SIGKILL);self.end(.hung)
        }
        q.async{[weak self] in
            guard (try? to.write(contentsOf:d)) != nil else{return}   // it has ended, and the handler above says so
            var n=[UInt32](repeating:0,count:4)
            let ok=n.withUnsafeMutableBytes{b in
                var at=0
                while at<16 {let k=read(from,b.baseAddress!+at,16-at);if k<=0 {return false};at+=k}
                return true
            }
            guard ok,n[0]==0x57455244 else{return}
            DispatchQueue.main.async{
                guard let self,!self.over,self.number==mine else{return}
                self.busy=false
                if a.trial {self.answer(Answer(surface:nil,failed:n[2] != 0,micros:Int(n[3]),small:Int(n[1])));return}
                guard let s=self.seen[n[1]] ?? IOSurfaceLookup(n[1]),IOSurfaceGetWidth(s)==a.width,IOSurfaceGetHeight(s)==a.height else{self.stop();self.ended(.crashed);return}
                if self.seen.count>6 {self.seen=[:]}   // the window was resized
                self.seen[n[1]]=s
                self.answer(Answer(surface:s,failed:n[2] != 0,micros:Int(n[3]),small:0))
            }
        }
    }
    func stop(){
        guard !over else{return}
        over=true;busy=false;seen=[:]
        kill(p.processIdentifier,SIGKILL)   // it holds nothing worth saving, and may be deep in a preset
    }
    deinit{if !over {kill(p.processIdentifier,SIGKILL)}}
}

// MARK: when to draw

/// The whole of it. The visualizer opens and closes it and says when music plays; the view on screen gives the size and the clock.
final class Milk:ObservableObject {
    enum State:Equatable {case ask,opening,ready,failed(String)}   // ask: nothing is downloaded yet
    @Published private(set) var state=State.ask
    @Published private(set) var name=""
    @Published private(set) var note=""
    @Published private(set) var locked=false
    @Published var listing=false {didSet{if oldValue && !listing {unfocus();presets.search("")}}}
    let shelf:MilkShelf,presets:Presets,library:URL
    /// The newest sound after sample number `since`, as one channel, and the number of the last one.
    var hear:(_ since:Int)->(end:Int,sound:[Float])={($0,[])}
    var unfocus:()->Void={}
    /// Can be seen, and music plays. False stops every frame; half a minute later the helper goes too.
    var going=false {didSet{if going != oldValue {update()}}}
    var size=CGSize.zero                                         // in pixels
    var seconds=20.0                                             // each preset
    var saving={ProcessInfo.processInfo.isLowPowerModeEnabled}
    var fps:Int {let set=defaults.integer(forKey:"milkFPS");return saving() ? min(30,set==0 ? 60:set):set==0 ? 60:max(10,min(120,set))}
    var steady=60   // pictures without trouble before a helper counts as sound
    var most=400_000_000   // bytes. Each preset leaves about half a megabyte behind in the library or OpenGL, so above this the helper starts afresh
    var mostPixels=2_300_000.0   // a full HD screen. MilkDrop's soft shapes gain nothing above it
    var linger=30.0,patience=6.0
    var show:(IOSurfaceRef?)->Void={_ in},run:(Bool)->Void={_ in}   // the view on screen
    private(set) var helper:MilkHelper?,drawn=0,micros=0,share=1.0,slow=0   // share: of the pixels; less when the GPU can’t keep up
    private(set) var picture:IOSurfaceRef?
    private let defaults:UserDefaults
    private var next:(i:Int,text:Data,smooth:Bool)?,asked:Int?,trying=false,tried:Int?,last = -1.0,since=0.0,heard=0,deaths=0,fails=0,good=0,suspects=[Int](),rest:DispatchWorkItem?,opened=0,watch:AnyCancellable?
    static let library=MilkHelper.program.deletingLastPathComponent().appendingPathComponent("libprojectM-4.dylib")
    static let shares=[1,0.5,0.25,0.12],small=160*90.0,large=480*270.0   // small, large: the pixels of a trial, see measure() in milk-helper.c
    init(_ folder:URL,_ parcels:[Parcel]=Parcel.all,library:URL=Milk.library,_ defaults:UserDefaults = .standard){
        self.defaults=defaults;self.library=library;shelf=MilkShelf(folder,parcels);presets=Presets(defaults)
        shelf.done={[weak self] in self?.open()}
        watch=shelf.objectWillChange.receive(on:DispatchQueue.main).sink{[weak self] in self?.objectWillChange.send()}
    }
    /// The button under the plain text. The only way to a download.
    func agree(){shelf.fetch()}
    /// When the listener picks MilkDrop. Downloads nothing.
    func open(){
        guard shelf.state == .ready,state == .ask else{return}
        state = .opening;opened+=1
        let mine=opened,file=shelf.presets
        DispatchQueue.global(qos:.userInitiated).async{[weak self] in
            let made=Result{let z=try Zip(file);return (z,Presets.list(z))}
            DispatchQueue.main.async{
                guard let self,mine==self.opened else{return}
                guard case .success(let (zip,list))=made,!list.isEmpty else{self.state = .failed(tr("The presets can’t be read. Remove them and download them again."));return}
                self.presets.fill(zip,list);self.state = .ready
                let last=self.defaults.string(forKey:"milkLast")
                if let i=list.firstIndex(where:{$0.0.path==last}),!list[i].0.poor,!self.presets.broken.contains(list[i].0.path) {self.play(i,smooth:false)} else {self.random()}
                self.update()
            }
        }
    }
    /// When MilkDrop is no longer shown. Ends a download too, and gives back everything but this object.
    func close(){
        shelf.cancel();opened+=1;going=false;listing=false;rest?.cancel();rest=nil;helper?.stop();helper=nil;presets.empty();next=nil;asked=nil;trying=false;tried=nil
        deaths=0;fails=0;suspects=[];share=1;slow=0;note="";name="";locked=false;picture=nil;show(nil);state = .ask
        // The list was many small pieces. Some of their pages go back at once when asked; the rest are used again next time
        DispatchQueue.global(qos:.utility).asyncAfter(deadline:.now()+0.5){malloc_zone_pressure_relief(nil,0)}
    }
    func again(){guard case .failed=state else{return};deaths=0;fails=0;suspects=[];note="";state = .ask;open()}
    func remove(){close();shelf.remove()}

    func play(_ i:Int,smooth:Bool=true){
        guard let text=presets.text(i),text.count<1<<20 else{if presets.items.indices.contains(i) {note=tr(Self.undrawable,presets.items[i].name)};return}
        presets.go(i);began(i,text,smooth)
    }
    private func began(_ i:Int,_ text:Data,_ smooth:Bool){next=(i,text,smooth);name=presets.items[i].name;since=0;note="";defaults.set(presets.items[i].path,forKey:"milkLast")}
    func forward(){if let i=presets.step(1) {play(i)}}
    func random(){if let i=presets.random() {play(i)}}
    func backward(){if let i=presets.back() ?? presets.step(-1),let text=presets.text(i) {presets.arrive(i);began(i,text,true)}}
    func lock(){locked.toggle();since=0}
    func star(){if let i=presets.now {objectWillChange.send();presets.star(i)}}
    var starred:Bool {presets.now.map{presets.stars.contains(presets.items[$0].path)} ?? false}
    /// Asked before the visualizer looks at a key. L, R and F are not used: they mean lyrics, repeat and full-screen lyrics everywhere else in the app. D is for a favourite, as ⌘D is for a song.
    func key(_ e:NSEvent,typing:Bool=false)->Bool {
        let f=e.modifierFlags.intersection([.command,.option,.control,.shift]),c=e.charactersIgnoringModifiers?.lowercased() ?? "",enter=[36,76].contains(e.keyCode)
        if f == .command && c=="f" {if state == .ready && !e.isARepeat {listing.toggle()};return true}   // or it would search the list behind
        guard f.isEmpty else{return false}
        if listing {
            switch e.keyCode {
            case 53:if !e.isARepeat {listing=false};return true
            case 125,126:presets.point(e.keyCode==125 ? 1:-1);return true
            case 36,76:if !e.isARepeat,presets.found.indices.contains(presets.at) {play(presets.found[presets.at])};return true
            default:break
            }
        }
        if typing {return false}
        if enter && state == .ask {if !e.isARepeat {agree()};return true}
        guard state == .ready,let act=["n":forward,"p":backward,"x":random,"k":lock,"d":star][c] else{return false}
        if !e.isARepeat {act();if c != "k" && c != "d" {AccessibilityNotification.Announcement(name).post()}}
        return true
    }

    var drawing:Bool {going && state == .ready}
    private func update(){
        run(drawing)
        rest?.cancel();rest=nil
        if drawing {last = -1;return}
        guard helper != nil else{return}
        let w=DispatchWorkItem{[weak self] in guard let self,!self.drawing else{return};self.helper?.stop();self.helper=nil}
        rest=w;DispatchQueue.main.asyncAfter(deadline:.now()+linger,execute:w)
    }
    private var pixels:Double {min(mostPixels,size.width*size.height)}
    /// From the screen's clock while `drawing`. Draws at most `fps` times a second, and never asks for a picture before the last one is there.
    func tick(_ now:Double){
        guard drawing,size.width>=2,size.height>=2 else{return}
        if last>=0,now-last<1/Double(fps)-0.002 {return}
        if helper?.busy==true {return}
        if last>=0 {since+=min(now-last,0.5)}
        last=now
        if !locked && since>=seconds {random()}
        if let n=next,n.i != tried,let h=helper,h.bytes>most {h.stop();helper=nil}
        if helper==nil {
            do{helper=try MilkHelper(library,shelf.textures)}catch{state = .failed(tr("MilkDrop could not be started (%lld).",0));update();return}
            good=0;trying=false;helper!.answer={[weak self] in self?.drew($0)};helper!.ended={[weak self] in self?.ended($0)}
            if next==nil,let i=presets.now,let t=presets.text(i) {next=(i,t,false)}   // a new helper knows no preset
            heard=hear(.max).end                                                      // only what is new from here on
        }
        if let n=next,n.i != tried {   // first small and out of sight: see drew
            asked=n.i;trying=true;helper!.ask(.init(preset:n.text,trial:true),patience:patience);return
        }
        if next != nil {slow=0}
        var a=MilkHelper.Ask(fps:fps)
        let k=(share*pixels/(size.width*size.height)).squareRoot()
        a.width=max(2,Int(size.width*k) & ~1);a.height=max(2,Int(size.height*k) & ~1)   // odd sizes leave a seam (found by Spotifast)
        if let n=next {a.preset=n.text;a.smooth=n.smooth && drawn>0;asked=n.i;next=nil}
        let h=hear(heard);heard=h.end;a.sound=h.sound
        helper!.ask(a,patience:patience)
    }
    /// Seconds for a picture of so many pixels, judged by a trial.
    static func cost(_ a:MilkHelper.Answer,_ pixels:Double)->Double {
        max(Double(a.small),Double(a.micros)+Double(max(0,a.micros-a.small))*(pixels-large)/(large-small))*1e-6
    }
    private func drew(_ a:MilkHelper.Answer){
        if trying {
            trying=false
            guard let i=asked,next?.i==i else{asked=nil;return}   // another was chosen meanwhile
            asked=nil
            if a.failed {skip(i,Self.undrawable);return}
            if Self.cost(a,pixels*Self.shares.last!)>1/30 {skip(i,Self.crawling);return}
            share=Self.shares.first{Self.cost(a,pixels*$0)<0.6/Double(fps)} ?? Self.shares.last!   // leaves room for the rest of the screen
            tried=i;return
        }
        drawn+=1;micros=a.micros;good+=1
        if good==steady {deaths=0;suspects.forEach(presets.remember);suspects=[]}
        if asked==nil,let i=presets.now {   // the picture that loads a preset takes longer and says nothing about the rest
            slow=Double(a.micros)*1e-6*Double(fps)>0.6 ? slow+1:0
            if slow>=30 {
                slow=0
                if let less=Self.shares.first(where:{$0<share}) {share=less} else if a.micros>33_000 {skip(i,Self.crawling);return}
            }
        }
        if let i=asked {
            asked=nil
            if a.failed {skip(i,Self.undrawable);if state != .ready {return}} else {fails=0}
        }
        if state == .ready {picture=a.surface;show(a.surface)}
    }
    private static let undrawable="“%@” can’t be drawn, so it was skipped.",crawling="“%@” is too slow for this Mac, so it was skipped."
    private func skip(_ i:Int,_ why:String){
        presets.blame(i);fails+=1
        if next?.i==i {next=nil}
        if fails>=8 {state = .failed(tr("None of the presets can be drawn."));update();return}
        if next==nil {random()}
        note=tr(why,presets.items[i].name)
    }
    private func ended(_ why:MilkHelper.End){
        helper=nil;deaths+=1;good=0;trying=false
        if case .refused(let why)=why {state = .failed(why);update();return}
        if deaths>=3 {state = .failed(tr("MilkDrop stopped three times in a row."));update();return}
        if let i=asked ?? presets.now {suspects.append(i);skip(i,why == .hung ? Self.crawling:Self.undrawable)}
        asked=nil
    }
    /// Reads the equalizer's copy of the sound. `lift` undoes the player's own volume, as for the other styles.
    static func newest(_ t:UnsafeMutablePointer<Tone>,_ since:Int,lift:Float=1)->(end:Int,sound:[Float]) {
        let end=t.pointee.frames.load(ordering:.acquiring),ring=t.pointee.ring
        let n=since>end ? 0:min(end-since,2048)   // more than one picture can use; the ring keeps four times that
        return (end,(0..<n).map{ring[(end-n+$0) & (Tone.ringSize-1)]*lift})
    }

    // MARK: its place in the visualizer
    static let id="MilkDrop"
    static let shared=Milk(hidden ? FileManager.default.temporaryDirectory.appendingPathComponent("milk-\(getpid())"):player.folder.appendingPathComponent("milk"))
    /// Empty if the app was built without the library. Nothing else exists until MilkDrop is picked.
    static var others:[Visual.Other] {FileManager.default.fileExists(atPath:library.path) ? [other(shared)]:[]}
    static func other(_ m:@autoclosure @escaping ()->Milk)->Visual.Other {
        Visual.Other(style:Style(id:id,name:id,text:"",file:false),view:{AnyView(MilkView(m:m(),v:$0))},bar:{_ in AnyView(MilkBar(m:m(),p:m().presets))},
            open:{v in
                let m=m()
                m.hear={[weak v] since in guard let s=v?.ear,s.state == .on,s.hearing else{return (since,[])};return newest(s.tone,since,lift:s.lift)}
                m.unfocus={[weak v] in v?.window()?.makeFirstResponder(nil)}
                m.open()
            },going:{m().going=$0},close:{m().close()},key:{m().key($0,typing:$1)},needs:{switch m().state {case .ask,.failed:true;case .opening,.ready:false}},watch:Deferred{m().objectWillChange}.eraseToAnyPublisher(),busy:{let m=m();return m.listing || m.state != .ready})
    }
}

// MARK: on screen

/// Shows the helper's pictures. They are already on the GPU, so this copies nothing.
final class MilkStage:NSView {
    private let m:Milk,v:Visual?
    private var link:CADisplayLink?
    init(_ m:Milk,_ v:Visual?){
        self.m=m;self.v=v;super.init(frame:.zero)
        wantsLayer=true;layerContentsRedrawPolicy = .never
        layer!.isOpaque=true;layer!.backgroundColor=NSColor.black.cgColor;layer!.contentsGravity = .resize   // opaque: presets leave anything in the alpha
        layer!.actions=["contents":NSNull()]
        setAccessibilityElement(false)
        m.show={[weak self] in self?.layer?.contents=$0};m.run={[weak self] in self?.run($0)}
    }
    required init?(coder:NSCoder){fatalError()}
    override func viewDidMoveToWindow(){
        super.viewDidMoveToWindow();link?.invalidate();link=nil
        guard window != nil else{return}
        let l=displayLink(target:self,selector:#selector(tick));l.isPaused=true;l.add(to:.main,forMode:.common);link=l
        measure();run(m.drawing)
    }
    override func setFrameSize(_ s:NSSize){super.setFrameSize(s);measure()}
    override func viewDidChangeBackingProperties(){super.viewDidChangeBackingProperties();measure()}
    private func measure(){m.size=convertToBacking(bounds.size)}
    private func run(_ on:Bool){let f=Float(m.fps);link?.preferredFrameRateRange=CAFrameRateRange(minimum:min(30,f),maximum:f,preferred:f);link?.isPaused = !on}
    @objc private func tick(_ l:CADisplayLink){m.tick(l.timestamp)}
    override func updateTrackingAreas(){
        super.updateTrackingAreas();trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect:.zero,options:[.mouseMoved,.activeInKeyWindow,.inVisibleRect],owner:self))
    }
    override func mouseMoved(with e:NSEvent){v?.wake()}
    override func mouseDown(with e:NSEvent){v?.wake();if m.listing {m.listing=false} else if e.clickCount==2 {v?.fill()}}
    deinit{link?.invalidate()}
}
private struct MilkPicture:NSViewRepresentable {
    let m:Milk,v:Visual?
    func makeNSView(context:Context)->MilkStage {MilkStage(m,v)}
    func updateNSView(_ v:MilkStage,context:Context){}
}
/// The picture, or what stands in its way.
struct MilkView:View {
    @ObservedObject var m:Milk
    var v:Visual?
    var body:some View {
        ZStack{
            Color.black
            if m.state == .ready {MilkPicture(m:m,v:v)}
            Group{
                switch m.state {
                case .ask:MilkOffer(m:m,s:m.shelf)
                case .opening:ProgressView().controlSize(.small).accessibilityLabel("Loading…")
                case .failed(let why):
                    VStack(spacing:14){Text(why).font(Face.label);HStack(spacing:12){pill("Try again",true){m.again()};pill("Remove the presets",false){m.remove()}}}
                case .ready:EmptyView()
                }
            }.padding(.bottom,90)   // above the player's controls
        }.foregroundStyle(.white)
        .onChange(of:m.note){if !m.note.isEmpty {AccessibilityNotification.Announcement(m.note).post()}}
    }
}
private func pill(_ t:String,_ main:Bool,_ act:@escaping ()->Void)->some View {
    Button(action:act){Text(tr(t)).fontWeight(.semibold).foregroundStyle(main ? Ink.onAccent:.white).padding(.horizontal,16).padding(.vertical,8).background(main ? Ink.accent:.white.opacity(0.14),in:Capsule())}.buttonStyle(.plain)
}
/// First use: the warning, what, how much, from where, and that nobody gave a licence. Nothing happens before the green button.
struct MilkOffer:View {
    @ObservedObject var m:Milk
    @ObservedObject var s:MilkShelf
    static func size(_ n:Int)->String {ByteCountFormatter.string(fromByteCount:Int64(n),countStyle:.file)}
    var body:some View {
        VStack(alignment:.leading,spacing:14){
            Text(Milk.id).font(.system(size:20,weight:.bold))
            Text("Many presets flash and flicker. If flashing light is a problem for you, don’t use this.").foregroundStyle(Ink.warning)
            Text(tr("This downloads 9,795 presets and their pictures, about %@, from %@. Their authors gave no licence.",Self.size(s.total),Parcel.from))
            VStack(alignment:.leading,spacing:4){
                Link(Parcel.credit,destination:Parcel.page).underline().foregroundStyle(.white)
                Text("GitHub, which sends them, sees your IP address.")
            }.font(Face.small).opacity(0.75)
            Group{
                switch s.state {
                case .fetching(let part):HStack(spacing:12){ProgressView(value:part).tint(Ink.accent).accessibilityLabel("Downloading the presets");Text(part.formatted(.percent.precision(.fractionLength(0)))).monospacedDigit().accessibilityHidden(true);pill("Cancel",false){s.cancel()}}
                case .checking:HStack(spacing:12){ProgressView().controlSize(.small);Text("Checking…");Spacer();pill("Cancel",false){s.cancel()}}
                case .failed(let why):Text(why).foregroundStyle(Ink.danger);pill("Try again",true){m.agree()}
                case .missing,.ready:pill("Download",true){m.agree()}
                }
            }
        }.font(.system(size:14)).fixedSize(horizontal:false,vertical:true).padding(24).frame(width:440).background(Ink.panel,in:RoundedRectangle(cornerRadius:12))
        .onChange(of:s.state){if case .failed(let why)=s.state {AccessibilityNotification.Announcement(why).post()}}
    }
}
/// Its own controls, above the ones every style has.
struct MilkBar:View {
    @ObservedObject var m:Milk
    @ObservedObject var p:Presets
    static func buttons(_ m:Milk)->some View {
        HStack(spacing:0){
            stageButton("chevron.left","Previous preset  P"){m.backward()}
            stageButton("chevron.right","Next preset  N"){m.forward()}
            stageButton("shuffle","Random preset  X"){m.random()}
            stageButton(m.locked ? "lock.fill":"lock.open","Keep this preset  K",on:m.locked){m.lock()}
            stageButton(m.starred ? "star.fill":"star","Favourite preset  D",on:m.starred){m.star()}
            stageButton("magnifyingglass","Search presets  ⌘F",on:m.listing){m.listing.toggle()}
        }
    }
    var body:some View {
        if m.state == .ready {
            VStack(alignment:.trailing,spacing:8){
                if m.listing {MilkList(m:m,p:p)}
                if !m.note.isEmpty {Text(m.note).font(Face.second).lineLimit(2).padding(.horizontal,12).padding(.vertical,8).background(.black.opacity(0.6),in:RoundedRectangle(cornerRadius:8)).frame(maxWidth:560,alignment:.trailing)}
                HStack(spacing:0){
                    Text(m.name).font(Face.label).lineLimit(1).truncationMode(.middle).frame(maxWidth:320,alignment:.trailing).padding(.trailing,8)
                    MilkBar.buttons(m)
                }
            }.frame(maxWidth:.infinity,alignment:.trailing)
        }
    }
}
private struct MilkRow:View,Equatable {
    let name:String,group:String,on:Bool,at:Bool,star:Bool,play:()->Void,mark:()->Void
    static func ==(a:Self,b:Self)->Bool {a.name==b.name && a.group==b.group && a.on==b.on && a.at==b.at && a.star==b.star}
    var body:some View {
        HStack(spacing:8){
            Button(action:play){
                VStack(alignment:.leading,spacing:1){Text(name).font(Face.second).foregroundStyle(on ? Ink.accent:Ink.text);Text(group).font(Face.small).foregroundStyle(Ink.second)}
                    .lineLimit(1).frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel(name).accessibilityAddTraits(on ? .isSelected:[])
            Button(action:mark){Image(systemName:star ? "star.fill":"star").foregroundStyle(star ? Ink.accent:Ink.second).frame(width:28,height:28).contentShape(Rectangle())}
                .buttonStyle(.plain).help(tr("Favourite preset")).accessibilityLabel(tr("Favourite preset")+", "+name).accessibilityAddTraits(star ? .isSelected:[])
        }.padding(.horizontal,12).frame(height:42).background(at ? Ink.hover:.clear)
    }
}
struct MilkList:View {
    @ObservedObject var m:Milk
    @ObservedObject var p:Presets
    @FocusState private var typing:Bool
    var body:some View {
        VStack(alignment:.leading,spacing:8){
            HStack(spacing:12){
                TextField("Search presets",text:Binding(get:{p.query},set:{p.search($0)})).textFieldStyle(.roundedBorder).focused($typing)
                Toggle("Favourites only",isOn:$p.starsOnly).toggleStyle(.checkbox).font(Face.small).fixedSize()
            }.padding([.horizontal,.top],12)
            ScrollViewReader{to in
                ScrollView{
                    LazyVStack(spacing:0){
                        ForEach(Array(p.found.enumerated()),id:\.element){n,i in
                            if p.items.indices.contains(i) {
                                let x=p.items[i]
                                MilkRow(name:x.name,group:x.group,on:i==p.now,at:n==p.at,star:p.stars.contains(x.path),play:{m.play(i)},mark:{p.star(i)}).equatable()
                            }
                        }
                    }
                }.onChange(of:p.at){if p.found.indices.contains(p.at) {to.scrollTo(p.found[p.at])}}
            }.overlay{if p.found.isEmpty {Text(p.starsOnly && p.stars.isEmpty ? "No favourites yet. Press D while a preset plays.":"Nothing found").font(Face.second).foregroundStyle(Ink.second)}}
            HStack{
                Text(String(format:tr("%lld presets"),locale:.current,p.found.count)).foregroundStyle(Ink.second)
                Spacer()
                Button("Remove the presets"){m.remove()}.buttonStyle(.plain).foregroundStyle(Ink.second).underline()
            }.font(Face.small).padding([.horizontal,.bottom],12)
        }.foregroundStyle(Ink.text).frame(width:400,height:290).background(Ink.panel.opacity(0.95),in:RoundedRectangle(cornerRadius:10))
        .onAppear{typing=true}
    }
}

// MARK: presets that are never chosen for the listener

/// Those that libprojectM refused when all 9,795 were tried, and the slowest of the 410 that were timed: Presets.mark of each path.
/// Whoever picks one from the list still gets it, if it passes the trial.
private let poorMarks="""
03cb1ce7 03d3d748 0506d59d 084b1b67 085a71b1 0b29cddf 0daaa1ec 10bef23c 12194c04 1324124d 1819b036 1b182f3b 1c4afe88 1dc3cfc6 20864d8f 212352d4
222aabc0 2a86030c 2bf04c15 2c5951b4 2fa0d440 3147ef9d 324155a3 32c519d0 37905c9d 37efac3d 385d390a 3ac587a3 3ba7b714 44cd530e 46b51d5e 4837072f
4bfab267 4d2cf306 51b40ddf 56034bac 58291e0c 5b517f0b 5ba06330 5cd2fb4d 5ce7fdb8 5e0a258b 5e70f71b 60e8e721 6371e856 65a65042 65bff316 69491a9b
698e58e5 6adb1fdf 6d13b623 6f60e586 70de0ef9 725ccda3 72f10c74 7726a3da 780d15f1 7ac41132 7ad66455 7bb4a07d 7f23d9ea 8262c784 841e6386 85355a43
86adee63 86fd10bf 871b18fa 8b0eeb7e 8b85b2f4 8e20e2bd 8fa0cf39 92ad18ad 92e3e21d 946b6530 951e1ff6 955aa868 98516ef0 9cd9291e 9d0be1ae 9e7afcc4
a2529854 a38075f9 a734430a a7ba9ade aaad32c7 adc6eb35 ae53d6ed ae8062b7 b0694184 b2f2b814 b5155e0f b699f4d8 b6e0d1e4 b849c15d b8551e7d bd4131f3
c5a6caff c6f7dc10 c940715c ca6ae7f4 caa48571 cad371cd cbc0bfdd cdf58b70 cf73d808 d3f909e7 d7e06107 d9563649 da5ebce1 db92473f ddaac109 df70fc8e
e28744fb ea0e143a eb231584 ed4a6e84 ef0b8a79 f0703ef4 fc2952d1 fe992d15
"""
