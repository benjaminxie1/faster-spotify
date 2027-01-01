import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// The skins on this Mac and which one is worn. Without one, only `take` ever runs, and it reads one setting.
final class Skins:ObservableObject {
    /// What can be worn: "" is the glass pill, "random", "built-in", or the name of a file in the folder.
    static var kept:UserDefaults?=hidden ? nil:.standard
    static func set(_ v:Any,_ key:String){kept?.set(v,forKey:key)}
    static var choice:String {get{kept?.string(forKey:"skin") ?? ""} set{kept?.set(newValue,forKey:"skin")}}
    static var folder=hidden ? FileManager.default.temporaryDirectory.appendingPathComponent("skins-\(getpid())"):player.folder.appendingPathComponent("skins")
    static var window:SkinWindow?
    static let shared=Skins()
    static let museum=URL(string:"https://skins.webamp.org")!
    /// Called by the pill when it would show or hide. A skin takes its place: then the pill is told to stay away.
    static func take(_ show:Bool)->Bool {
        if choice.isEmpty {drop();return show}
        if !show {drop()} else if window==nil {return !shared.open()}
        return false
    }
    private static func drop(){if let w=window {window=nil;w.shut();shared.file=nil}}

    @Published private(set) var files=[String]()
    @Published private(set) var worn=""      // with "random": the one that was picked
    @Published var error=""
    private var file:SkinFile?
    /// Skin files in the folder. Links and folders do not count.
    func look(){
        let all=(try? FileManager.default.contentsOfDirectory(at:Self.folder,includingPropertiesForKeys:[.isRegularFileKey],options:.skipsHiddenFiles)) ?? []
        let new=all.filter{["wsz","zip"].contains($0.pathExtension.lowercased()) && (try? $0.resourceValues(forKeys:[.isRegularFileKey]))?.isRegularFile==true}
            .map(\.lastPathComponent).sorted{$0.localizedStandardCompare($1) == .orderedAscending}.prefix(2000)
        if files != Array(new) {files=Array(new)}
    }
    static func name(_ id:String)->String {id=="built-in" ? SkinArt.skin.name:(id as NSString).deletingPathExtension}
    /// Only names that are really in the folder are ever opened.
    func read(_ id:String) throws(SkinError)->Skin {
        if id=="built-in" {return SkinArt.skin}
        if !files.contains(id) {look()}
        guard files.contains(id) else{throw .unreadable}
        return try Skin.read(Self.folder.appendingPathComponent(id))
    }
    /// A different one each time.
    func draw()->String {
        look();let last=Self.kept?.string(forKey:"skinLast") ?? "",all=["built-in"]+files
        return all.filter{$0 != last}.randomElement() ?? "built-in"
    }
    private func open()->Bool {
        let id=Self.choice=="random" ? draw():Self.choice
        do {
            let skin=try read(id);if Self.choice=="random" {Self.set(id,"skinLast")}
            worn=id;let w=SkinWindow(player,skin);Self.window=w;follow(id);w.show();return true
        }catch{
            if Self.choice=="random",id != "built-in" {Self.set(id,"skinLast");worn="built-in";let w=SkinWindow(player,SkinArt.skin);Self.window=w;w.show();return true}
            player.say(tr("The skin “%@” can’t be used.",Self.name(id))+" "+error.text);self.error=error.text;Self.choice="";worn="";return false
        }
    }
    /// A skin that is being drawn, or made from the desktop's colours, changes on the player as soon as its file is saved.
    private func follow(_ id:String){
        file=id=="built-in" ? nil:SkinFile(Self.folder.appendingPathComponent(id)){[weak self] in
            guard let self,self.worn==id,let w=Self.window else{return}
            if let s=try? self.read(id) {w.skinned.skin=s}
            self.follow(id)
        }
    }
    /// Puts a skin on, and the mini player on the screen with it.
    func wear(_ id:String){
        error=""
        if id.isEmpty || id=="random" {Self.choice=id;worn="";Self.drop()}
        else {
            do {
                let skin=try read(id)
                Self.choice=id;worn=id
                if let w=Self.window {w.skinned.skin=skin;follow(id)}
            }catch{self.error=tr("The skin “%@” can’t be used.",Self.name(id))+" "+error.text;return}
        }
        objectWillChange.send()
        if player.mini {delegate.mini?.again()} else {player.mini=true}
    }

    // MARK: adding and removing
    /// A plain name of its own for a file in our folder, whatever the stranger's was called.
    static func clean(_ name:String)->String {
        let good=CharacterSet.alphanumerics.union(CharacterSet(charactersIn:" -_()&'+,"))
        let kept=String(String.UnicodeScalarView(name.unicodeScalars.filter(good.contains).prefix(50))).trimmingCharacters(in:.whitespaces)
        return kept.isEmpty ? "skin":kept
    }
    /// Checks a file, copies it into the folder and answers with its name there.
    func add(_ url:URL) throws(SkinError)->String {
        let real=url.resolvingSymlinksInPath()
        guard let v=try? real.resourceValues(forKeys:[.isRegularFileKey,.fileSizeKey]),v.isRegularFile==true else{throw .unreadable}
        guard v.fileSize ?? 0<=Skin.most else{throw .big}
        guard let d=try? Data(contentsOf:real) else{throw .unreadable}
        let stem=Self.clean(url.deletingPathExtension().lastPathComponent)
        _=try Skin.read(d,stem)
        try? FileManager.default.createDirectory(at:Self.folder,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        for n in 1...999 {
            let name=stem+(n==1 ? "":" \(n)")+".wsz",to=Self.folder.appendingPathComponent(name)
            if let there=try? Data(contentsOf:to) {if there==d {look();return name};continue}
            let half=Self.folder.appendingPathComponent(".new-"+UUID().uuidString)   // whole or not at all, and never over another
            do {try d.write(to:half,options:.withoutOverwriting);try FileManager.default.moveItem(at:half,to:to)}
            catch {
                try? FileManager.default.removeItem(at:half)
                if FileManager.default.fileExists(atPath:to.path) {continue}
                throw .unreadable
            }
            look();return name
        }
        throw .unreadable
    }
    /// Files dropped on a window or chosen in the panel. The last good one is put on.
    func add(all urls:[URL]){
        var last:String?,wrong:SkinError?
        for u in urls.prefix(100) {do {last=try add(u)} catch {wrong=error}}
        if let last {wear(last)}
        if let wrong {error=wrong.text;player.say(wrong.text,for:6)}
    }
    static var trash:(URL)->Bool={u in hidden ? (try? FileManager.default.removeItem(at:u)) != nil:(try? FileManager.default.trashItem(at:u,resultingItemURL:nil)) != nil}
    func remove(_ id:String){
        guard files.contains(id) else{return}
        if Self.choice==id || worn==id {wear("")}
        if !Self.trash(Self.folder.appendingPathComponent(id)) {error=tr("The skin “%@” could not be removed.",Self.name(id))}
        look()
    }
    /// The row in Settings.
    static func choose(){SettingsWindow.show(tr("Mini Player Skin"))}
    func pick(){
        guard !hidden else{return}
        let o=NSOpenPanel();o.allowsMultipleSelection=true;o.allowedContentTypes=["wsz","zip"].compactMap{UTType(filenameExtension:$0)}
        NSApp.activate(ignoringOtherApps:true)
        if o.runModal() == .OK {add(all:o.urls)}
    }
    func menu()->NSMenu {
        look();let m=NSMenu(),now=Self.choice
        m.addItem(Pick(tr("Glass pill"),now.isEmpty){[self] in wear("")})
        m.addItem(Pick(tr("Random"),now=="random"){[self] in wear("random")})
        m.addItem(.separator())
        for id in ["built-in"]+files.prefix(40) {m.addItem(Pick(Self.name(id),worn==id && !now.isEmpty){[self] in wear(id)})}
        m.addItem(.separator());m.addItem(Pick(tr("Choose a Skin…")){Skins.choose()})
        return m
    }
}
/// Tells once when a file is written, replaced or gone.
final class SkinFile {
    private let source:DispatchSourceFileSystemObject
    init?(_ url:URL,_ changed:@escaping ()->Void){
        let f=Darwin.open(url.path,O_EVTONLY);guard f>=0 else{return nil}
        source=DispatchSource.makeFileSystemObjectSource(fileDescriptor:f,eventMask:[.write,.extend,.delete,.rename],queue:.main)
        source.setCancelHandler{Darwin.close(f)}
        source.setEventHandler{[weak self] in
            guard let self,!self.source.isCancelled else{return}
            self.source.cancel();DispatchQueue.main.asyncAfter(deadline:.now()+0.4,execute:changed)   // the rest of it may still be on its way
        }
        source.resume()
    }
    deinit{source.cancel()}
}

// MARK: dropping files
final class SkinDrop:NSObject,NSWindowDelegate,NSDraggingDestination {
    static let shared=SkinDrop()
    static func skins(_ i:NSDraggingInfo)->[URL] {
        let all=i.draggingPasteboard.readObjects(forClasses:[NSURL.self],options:[.urlReadingFileURLsOnly:true]) as? [URL] ?? []
        return all.filter{$0.pathExtension.lowercased()=="wsz"}
    }
    static func take(_ i:NSDraggingInfo)->Bool {
        let all=skins(i);guard !all.isEmpty else{return false}
        DispatchQueue.main.async{Skins.shared.add(all:all)};return true   // after the drag is over
    }
    func draggingEntered(_ i:NSDraggingInfo)->NSDragOperation {Self.skins(i).isEmpty ? []:.copy}
    func draggingUpdated(_ i:NSDraggingInfo)->NSDragOperation {Self.skins(i).isEmpty ? []:.copy}
    func performDragOperation(_ i:NSDraggingInfo)->Bool {Self.take(i)}
}
extension Delegate:NSDraggingDestination {   // the main window passes its drops on to its delegate
    func draggingEntered(_ i:NSDraggingInfo)->NSDragOperation {SkinDrop.skins(i).isEmpty ? []:.copy}
    func draggingUpdated(_ i:NSDraggingInfo)->NSDragOperation {SkinDrop.skins(i).isEmpty ? []:.copy}
    func performDragOperation(_ i:NSDraggingInfo)->Bool {SkinDrop.take(i)}
    func addSkins(_ bar:NSMenu){
        w.registerForDraggedTypes([.fileURL])
        guard let view=bar.item(withTitle:"View")?.submenu else{return}
        view.addItem(.separator());view.addItem(withTitle:"Mini Player Skin…",action:#selector(chooseSkin),keyEquivalent:"")
    }
    @objc func chooseSkin(){if !repeating {Skins.choose()}}
}

// MARK: the chooser
/// Every skin with its picture. A row in Settings.
struct SkinChooser:View {
    @ObservedObject var look=Look.shared   // see Tinted
    @ObservedObject var s=Skins.shared
    var body:some View {
        VStack(alignment:.leading,spacing:14){
            LazyVGrid(columns:[GridItem(.adaptive(minimum:170),spacing:12)],spacing:12){
                card("","Glass pill")
                card("random","Random")
                SkinCard(s:s,id:"built-in",title:Skins.name("built-in"),on:lit("built-in"))
                ForEach(s.files,id:\.self){SkinCard(s:s,id:$0,title:Skins.name($0),on:lit($0))}
            }
            if !s.error.isEmpty {Text(s.error).font(Face.second).foregroundStyle(Ink.danger).fixedSize(horizontal:false,vertical:true)}
            ViewThatFits(in:.horizontal){HStack(spacing:8){buttons};VStack(alignment:.leading,spacing:8){buttons}}
            Text("Skins are made by their fans and artists, not by this app. They are only pictures here: nothing in them is run.").font(Face.small).foregroundStyle(Ink.second).fixedSize(horizontal:false,vertical:true)
        }.onAppear{s.look()}
    }
    private func lit(_ id:String)->Bool {Skins.choice==id}
    private func card(_ id:String,_ title:String)->some View {SkinCard(s:s,id:id,title:tr(title)+(id=="random" && lit(id) && !s.worn.isEmpty ? ": "+Skins.name(s.worn):""),on:lit(id))}
    @ViewBuilder private var buttons:some View {
        Chip(title:"Add skin…",on:false){s.pick()}.help("Choose .wsz files on this Mac")
        Chip(title:"Open folder",on:false){try? FileManager.default.createDirectory(at:Skins.folder,withIntermediateDirectories:true);AirPlay.open(Skins.folder)}.help("Shows the skins in the Finder")
        Chip(title:"Winamp Skin Museum",on:false){AirPlay.open(Skins.museum)}.help("Opens skins.webamp.org in your browser, with skins to download")
    }
}
struct SkinCard:View {
    @ObservedObject var look=Look.shared   // see Tinted
    let s:Skins,id:String,title:String,on:Bool
    @State private var picture:CGImage?
    @State private var over=false
    @State private var bad=false
    /// One at a time and out of the way: a folder can hold hundreds.
    private static let queue=DispatchQueue(label:"skins",qos:.utility)
    static func draw(_ id:String,_ folder:URL)->CGImage? {
        guard let skin=id=="built-in" ? SkinArt.skin:try? Skin.read(folder.appendingPathComponent(id)) else{return nil}
        var f=SkinFace();f.title="Faster Spotify";f.loaded=true;f.playing=true;f.seconds=83;f.total=214
        return f.image(skin,1)
    }
    private var removable:Bool {!id.isEmpty && id != "random" && id != "built-in"}
    var body:some View {
        Button{s.wear(id)}label:{
            VStack(alignment:.leading,spacing:7){
                ZStack{
                    Ink.surface
                    if let picture {Image(decorative:picture,scale:1).interpolation(.high).resizable()}
                    else if id.isEmpty {Image(systemName:"capsule").font(.system(size:34,weight:.light)).foregroundStyle(Ink.second)}
                    else if id=="random" {Image(systemName:"shuffle").font(.system(size:24)).foregroundStyle(Ink.second)}
                    else if bad {Text("No picture").font(Face.small).foregroundStyle(Ink.second)}
                }.aspectRatio(275/116,contentMode:.fit).clipShape(RoundedRectangle(cornerRadius:4))
                HStack(spacing:5){
                    Text(title).font(Face.label).foregroundStyle(Ink.text).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength:0)
                    if on {Image(systemName:"checkmark").font(.system(size:11,weight:.bold)).foregroundStyle(Ink.accent)}
                }.frame(height:18).padding(.trailing,removable ? 22:0)
            }.padding(8).background(over ? Ink.hover:Ink.surface.opacity(0.5),in:RoundedRectangle(cornerRadius:8))
            .overlay{RoundedRectangle(cornerRadius:8).strokeBorder(on ? Ink.accent:Ink.outline,lineWidth:on ? 2:1)}.contentShape(RoundedRectangle(cornerRadius:8))
        }.buttonStyle(.plain).help(title).accessibilityLabel(title).accessibilityAddTraits(on ? .isSelected:[])
        .overlay(alignment:.bottomTrailing){if removable {icon("trash",tr("Remove “%@”",title),size:12){s.remove(id)}.padding(2)}}
        .onHover{over=$0}
        .task(id:id){
            guard !id.isEmpty,id != "random",picture==nil else{return}
            let id=id,folder=Skins.folder
            picture=await withCheckedContinuation{c in Self.queue.async{let p=autoreleasepool{Self.draw(id,folder)};c.resume(returning:p)}}
            bad=picture==nil
        }
    }
}
