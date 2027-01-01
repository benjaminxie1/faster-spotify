// The search field and the sections follow Spotifast, MIT, see THIRD_PARTY.md.
import SwiftUI
import AppKit
import Combine

// ⌘,: every choice the app keeps, in one window with a search field. To add a row, put a Setting in the list of its section below.
// The rows are made again whenever something they show changes, so they read the truth and keep nothing. Nothing here exists while the window is closed.

struct Setting:Identifiable {
    let title:String,note:String          // in English; a note with a name or number in it is translated already
    var below=false                       // a wide control goes under the words
    let control:AnyView
    var id:String {title}
    init<V:View>(_ title:String,_ note:String="",below:Bool=false,@ViewBuilder _ control:()->V){self.title=title;self.note=note;self.below=below;self.control=AnyView(control())}
    /// A switch.
    init(_ title:String,_ note:String="",on:Bool,locked:Bool=false,_ set:@escaping (Bool)->Void){
        self.init(title,note){
            Toggle(tr(title),isOn:Binding(get:{on},set:{set($0)})).toggleStyle(.switch).labelsHidden().controlSize(.small).tint(Ink.accent).disabled(locked)
        }
    }
    /// A button.
    init(_ title:String,_ note:String="",_ button:String,locked:Bool=false,_ act:@escaping ()->Void){
        self.init(title,note){Chip(title:button,on:false,act:act).disabled(locked).opacity(locked ? 0.5:1).accessibilityLabel(tr(button)+", "+tr(title))}
    }
}
struct SettingGroup {let title:String,rows:()->[Setting]}

enum Settings {
    static let groups=[
        SettingGroup(title:"Appearance",rows:look),SettingGroup(title:"Windows",rows:windows),SettingGroup(title:"Menu Bar and Dock",rows:system),
        SettingGroup(title:"Playback",rows:playback),SettingGroup(title:"Lyrics and Sound",rows:extras),SettingGroup(title:"Keyboard and Commands",rows:keys),
        SettingGroup(title:"Storage",rows:storage),SettingGroup(title:"Updates",rows:update),SettingGroup(title:"About",rows:about)]

    // MARK: sections
    static func look()->[Setting] {
        let l=Look.shared
        return [
            Setting("Dark or Light"){HStack(spacing:6){ForEach(Look.Side.allCases,id:\.self){s in Chip(title:s.title,on:l.side==s){l.choose(s);SettingsWindow.fresh()}}}},
            Setting("Accent Color"){HStack(spacing:8){ForEach((l.themed ? [Accent.own]:[])+Accent.all+[.cover],id:\.id){a in Swatch(a:a,on:l.accent==a){l.choose(a)}}}},
            Setting("Dark Theme"){ThemePick(look:l,dark:true)},Setting("Light Theme"){ThemePick(look:l,dark:false)},
            Setting("Your Themes","Make one from four colors, or open a theme file. Spotifast’s files work too.",below:true){ThemeList(look:l)},
            Setting("Compact Track List","One line a song, without covers.",on:l.compact){l.choose(compact:$0)},
            Setting("Typeface",below:true){HStack(spacing:6){ForEach(Look.Typeface.allCases,id:\.self){f in Chip(title:f.title,on:l.face==f){l.choose(f)}.fontDesign(f.design ?? .default)}}},
            Setting("Text Size",below:true){HStack(spacing:6){ForEach(Look.scales.indices,id:\.self){i in Chip(title:Look.scales[i].title,on:l.size==i){l.choose(size:i)}}}}
        ]+bar()
    }
    static func bar()->[Setting] {
        #if SOUND
        let s=strip,still=s.calm()
        var all=[Setting("Player Bar Visualizer",still ? "Off while Reduce Motion is on.":s.style != .off && !s.allowed ? "Open the visualizer or turn on the equalizer once first, so that macOS can ask for permission.":"It moves while music plays on this Mac.",below:true){
            HStack(spacing:6){ForEach(Strip.Style.allCases,id:\.self){x in Chip(title:x.title,on:s.style==x){s.style=x}}}
        }]
        if s.style != .off {
            all.append(Setting("Its Colors"){HStack(spacing:6){Chip(title:"From the Cover",on:!s.plain){s.plain=false};Chip(title:"Accent Color",on:s.plain){s.plain=true}}})
            all.append(Setting("Its Pictures per Second"){HStack(spacing:6){Chip(title:"30",on:!s.fast){s.fast=false};Chip(title:"60",on:s.fast){s.fast=true}}})
        }
        return all
        #else
        return []
        #endif
    }
    static func windows()->[Setting] {
        var all=[Setting("Mini Player","A small player that floats over other windows.",on:player.mini){player.mini=$0},
         Setting("Island Player","A player around the notch, or at the top of the screen.",on:player.island){delegate.showIsland($0)}]
        #if SKINS
        all.append(Setting("Mini Player Skin","Classic Winamp 2 skins. Drop a .wsz file on any window of this app to add it.",below:true){SkinChooser()})
        #endif
        return all
    }
    static func system()->[Setting] {
        let d=desk
        var all=[
            Setting("Show in Menu Bar",d.dock ? "The playing song, Play, Next and Previous, and the window.":"Stays while the app is not in the Dock.",on:d.barItem,locked:!d.dock){d.setBar($0)},
            Setting("Show in Dock","When off, the app is only in the menu bar.",on:d.dock){d.setDock($0)},
            Setting("Start at Login",!d.loginError.isEmpty ? d.loginError:d.waiting ? "macOS waits for your permission in System Settings > General > Login Items.":"",below:true){
                HStack(spacing:6){
                    ForEach(Desk.Start.allCases,id:\.self){s in Chip(title:s.rawValue,on:d.start==s){d.choose(s)}}
                    if d.waiting {Chip(title:"Open System Settings",on:false){d.allow()}}
                }
            }]
        all.append(Setting("Open Spotify Links",d.linkError.isEmpty ? "spotify: addresses, such as those on web pages, open here and not in Spotify’s own app.":d.linkError,on:d.links){d.setLinks($0)})
        return all
    }
    static func playback()->[Setting] {
        let p=player,ok=p.engine == .ready
        return [Setting("Play on This Mac",ok ? "Ready. Spotify’s own player makes the sound.":p.engine == .starting ? "Starting player…":"Not set up yet.",ok ? "Show Setup":"Set Up…",locked:!p.ready){
            delegate.show();p.showSetup=true
        },Setting("Keep a History","Every song you play here, for longer than the last 50 that Spotify keeps. Only on this Mac; clear it under Recently played.",on:p.diary.on){p.diary.turn($0);SettingsWindow.fresh()}]
    }
    static func extras()->[Setting] {
        var all=[Setting]()
        #if LYRICS
        all.append(Setting("Lyrics","Lyrics come from lrclib.net, which gets each song’s title, artist, album and length.",on:lyrics.on){lyrics.turn($0)})
        if lyrics.on {all.append(Setting("Keep Lyrics on This Mac",tr(Lyrics.keepNote,Lyrics.size(lyrics.shelf.most)),on:lyrics.keeps){lyrics.keep($0)})}
        #endif
        #if SOUND
        all.append(Setting("Equalizer","Works on the player’s sound, which Spotify’s rules may not allow. Nothing is recorded. macOS asks for permission once.",on:sound?.on ?? visual.defaults.bool(forKey:"soundOn")){Sound.made.on=$0;SettingsWindow.fresh()})
        all.append(Setting("Visualizer Hears the Music","When off, only Calm is shown, which does not listen.",on:visual.agreed){on in
            visual.defaults.set(on,forKey:"visualOK");if !on {visual.close()};SettingsWindow.fresh()
        })
        #endif
        return all
    }
    static func keys()->[Setting] {
        [Setting("Keyboard Shortcuts","","Show"){if KeysWindow.open==nil {delegate.toggleKeys()} else {KeysWindow.open?.makeKeyAndOrderFront(nil)}},
         Setting("Terminal Command","Controls the app from scripts. Copy this line into Terminal once; then faster-spotify --help lists what it can do.","Copy"){
            clipboard.clearContents();clipboard.setString(command,forType:.string)
         }]
    }
    /// Puts the command where the shell looks for it. Nothing is installed by the app itself.
    static var command:String {"sudo mkdir -p /usr/local/bin && sudo ln -sf '"+Bundle.main.bundlePath.replacingOccurrences(of:"'",with:"'\\''")+"/Contents/Helpers/faster-spotify' /usr/local/bin/faster-spotify"}
    static func storage()->[Setting] {
        Bin.all.map{b in
            let n=SettingsWindow.model.sizes[b.title],busy=SettingsWindow.model.busy.contains(b.title),why=b.blocked()
            return Setting(b.title,why ?? b.note){
                HStack(spacing:10){
                    Text(n.map{ByteCountFormatter.string(fromByteCount:$0,countStyle:.file)} ?? "…").font(Face.second).monospacedDigit().foregroundStyle(soft)
                    Chip(title:b.button,on:false){SettingsWindow.model.clear(b)}.disabled(busy || why != nil || (n ?? 0)==0).opacity(busy || why != nil || (n ?? 0)==0 ? 0.5:1).accessibilityLabel(tr(b.button)+", "+tr(b.title))
                }
            }
        }+[Setting("Covers","Kept in memory only, 6 MB at most, and gone when the app quits."){EmptyView()}]
    }
    static func update()->[Setting] {
        let u=updates
        return [
            Setting("Check for Updates","Once a day, GitHub is asked for the newest version. Nothing about you is sent.",on:u.on){u.turnOn($0)},
            u.found != nil ? Setting("Newest Version",tr("Version %@ is out",u.version ?? ""),"Open Its Page"){u.show()}
            :Setting("Newest Version",u.asking ? "Checking…":u.failed ? "GitHub did not answer.":u.asked == nil ? "":"You have the newest version.","Check Now",locked:u.asking){u.ask()}]
    }
    static func about()->[Setting] {
        [Setting("Faster Spotify",tr("Version %@",updates.current),"Release Notes"){updates.open(URL(string:Updates.pages)!)},
         Setting("Source Code","","Open GitHub"){updates.open(URL(string:"https://github.com/benjaminxie1/faster-spotify")!)},
         Setting("Licenses","The work of others in this app.","Show"){if let f=Bundle.main.url(forResource:"THIRD_PARTY",withExtension:"md") {updates.open(f)}}]
    }

    // MARK: finding
    /// The rows that have every word typed, in their title, their note or their section's name.
    static func find(_ typed:String)->[(title:String,rows:[Setting])] {
        let words=Choice.plain(typed).split(separator:" ")
        return groups.map{g in (g.title,g.rows().filter{r in let t=Choice.plain([r.title,r.note,g.title].map{tr($0)}.joined(separator:" "));return words.allSatisfy{t.contains($0)}})}.filter{!$0.rows.isEmpty}
    }
    /// For the palette: each opens this window at its row.
    static func choices()->[Choice] {groups.flatMap{$0.rows()}.map{r in Choice(tr(r.title),tr("Settings")){SettingsWindow.show(tr(r.title))}}}
}
private struct Swatch:View {
    let a:Accent,on:Bool,act:()->Void
    @ViewBuilder private var dot:some View {
        switch a.id {
        case Accent.cover.id:Circle().fill(AngularGradient(colors:Accent.all.map(\.fill.color)+[Accent.all[0].fill.color],center:.center))
        case Accent.own.id:Circle().fill(Ink.hover).overlay{Image(systemName:"paintpalette").font(.same(size:10,weight:.semibold)).foregroundStyle(Ink.text)}
        default:Circle().fill(a.fill.color)
        }
    }
    var body:some View {
        Button(action:act){dot.frame(width:18,height:18).padding(4).overlay{if on {Circle().strokeBorder(Ink.text,lineWidth:2)}}.contentShape(Circle())}
            .buttonStyle(.plain).help(tr(a.title)).accessibilityLabel(tr(a.title)).accessibilityAddTraits(on ? .isSelected:[])
    }
}

// MARK: storage
/// Something kept on disk that can be made or fetched again.
struct Bin {
    let title:String,note:String,button:String,folder:URL
    var blocked:()->String?={nil}
    let clear:(@escaping ()->Void)->Void
    static var all:[Bin]=pretend ? []:made()
    static func made()->[Bin] {
        var all=[Bin(title:"Music Cache",note:"What Spotify’s player keeps so that songs start sooner. 512 MB at most.",button:"Clear",folder:player.soloist.cache,
            blocked:{player.thisMac && player.playing && !player.local ? "Pause the music to clear this.":nil},clear:{player.clearMusic($0)})]
        #if LYRICS
        all.append(Bin(title:"Kept Lyrics",note:"Words of songs you have seen the lyrics of. They can be looked up again.",button:"Clear",folder:lyrics.shelf.folder,clear:{lyrics.forget();lyrics.shelf.clear($0)}))
        #endif
        #if MILK
        let milk=player.folder.appendingPathComponent("milk")
        if FileManager.default.fileExists(atPath:milk.path) {
            all.append(Bin(title:"MilkDrop Presets",note:"Downloaded for the visualizer. They can be downloaded again.",button:"Remove",folder:milk){done in
                Milk.shared.remove();DispatchQueue.main.asyncAfter(deadline:.now()+0.5,execute:done)
            })
        }
        #endif
        return all
    }
    /// What the files in a folder take on the disk. Links are not followed.
    static func size(_ folder:URL)->Int64 {
        let keys:[URLResourceKey]=[.isRegularFileKey,.totalFileAllocatedSizeKey]
        guard let all=FileManager.default.enumerator(at:folder,includingPropertiesForKeys:keys) else{return 0}
        var n:Int64=0
        for case let f as URL in all {
            if let v=try? f.resourceValues(forKeys:Set(keys)),v.isRegularFile==true {n+=Int64(v.totalFileAllocatedSize ?? 0)}
        }
        return n
    }
    static func empty(_ folder:URL){
        guard (try? folder.resourceValues(forKeys:[.isSymbolicLinkKey]))?.isSymbolicLink==false else{return}
        for f in (try? FileManager.default.contentsOfDirectory(at:folder,includingPropertiesForKeys:nil)) ?? [] {try? FileManager.default.removeItem(at:f)}
    }
}
extension Player {
    /// The player has its cache open, so it stops first and starts again after.
    func clearMusic(_ done:@escaping ()->Void){
        let pid=soloist.pid,folder=soloist.cache;if pid != nil {soloist.stop()}
        DispatchQueue.global(qos:.userInitiated).async{
            var gone=pid==nil;for _ in 0..<80 where !gone {gone=kill(pid!,0) != 0;if !gone {usleep(50_000)}}
            if gone {Bin.empty(folder)}
            DispatchQueue.main.async{if pid != nil && self.ready {self.startEngine()};done()}
        }
    }
}

// MARK: window
final class SettingsModel:ObservableObject {
    @Published var find=""
    @Published private(set) var sizes=[String:Int64]()
    @Published private(set) var busy=Set<String>()
    private var watch=Set<AnyCancellable>()
    /// Only while the window is there.
    func begin(){
        let p=player
        var all:[AnyPublisher<Void,Never>]=[p.$mini.map{_ in}.eraseToAnyPublisher(),p.$island.map{_ in}.eraseToAnyPublisher(),p.$engine.map{_ in}.eraseToAnyPublisher(),p.$ready.map{_ in}.eraseToAnyPublisher(),
            p.$playing.map{_ in}.eraseToAnyPublisher(),desk.objectWillChange.eraseToAnyPublisher(),updates.objectWillChange.eraseToAnyPublisher(),NSApp.publisher(for:\.appearance).map{_ in}.eraseToAnyPublisher()]
        #if LYRICS
        all.append(lyrics.objectWillChange.eraseToAnyPublisher())
        #endif
        all.append(Look.shared.objectWillChange.eraseToAnyPublisher())
        #if SOUND
        all.append(strip.objectWillChange.eraseToAnyPublisher())
        #endif
        // These tell before they change, so look one turn later.
        Publishers.MergeMany(all).receive(on:DispatchQueue.main).sink{[weak self] in self?.objectWillChange.send()}.store(in:&watch)
    }
    func end(){watch=[];find="";sizes=[:]}
    func measure(){
        for b in Bin.all {DispatchQueue.global(qos:.utility).async{let n=Bin.size(b.folder);DispatchQueue.main.async{if self.sizes[b.title] != n,!self.watch.isEmpty {self.sizes[b.title]=n}}}}
    }
    func clear(_ b:Bin){
        guard busy.insert(b.title).inserted else{return}
        b.clear{self.busy.remove(b.title);self.measure()}
    }
}
final class SettingsWindow:NSWindow {
    static var open:SettingsWindow?
    static let model=SettingsModel()
    static func fresh(){model.objectWillChange.send()}
    static func show(_ find:String=""){
        let w=open ?? SettingsWindow()
        if !find.isEmpty {model.find=find}
        if !hidden {NSApp.activate(ignoringOtherApps:true)}
        w.makeKeyAndOrderFront(nil)
    }
    init(){
        if !pretend {Bin.all=Bin.made()}
        super.init(contentRect:NSRect(x:0,y:0,width:SettingsView.width,height:640),styleMask:[.titled,.closable,.resizable,.fullSizeContentView],backing:.buffered,defer:true)
        title=tr("Settings");titleVisibility = .hidden;titlebarAppearsTransparent=true;backgroundColor=Ink.base.ns
        isReleasedWhenClosed=false;animationBehavior = .none
        contentView=NSHostingView(rootView:SettingsView(m:Self.model))
        contentMinSize=NSSize(width:SettingsView.width,height:320);contentMaxSize=NSSize(width:SettingsView.width,height:1400)
        #if SKINS
        registerForDraggedTypes([.fileURL]);delegate=SkinDrop.shared
        #endif
        center();conceal(self);if !pretend {setFrameAutosaveName("Settings")}
        Self.open=self;Self.model.begin();look()
    }
    private func look(){desk.sync();Self.model.measure()}
    override func becomeKey(){super.becomeKey();look()}   // System Settings may have changed something meanwhile
    override func sendEvent(_ e:NSEvent){
        guard e.type == .keyDown,e.keyCode==53,(firstResponder as? NSTextView)?.hasMarkedText() != true else{super.sendEvent(e);return}
        if Self.model.find.isEmpty {close()} else {Self.model.find=""}
    }
    override func close(){super.close();Self.open=nil;Self.model.end();contentView=nil}
}
extension Delegate {
    @objc func openSettings(){if !repeating {SettingsWindow.show()}}
}
struct SettingsView:View {
    static let width:CGFloat=560
    @ObservedObject var m:SettingsModel
    @FocusState private var focus:Bool
    private func row(_ r:Setting)->some View {
        VStack(alignment:.leading,spacing:10){
            HStack(spacing:16){
                VStack(alignment:.leading,spacing:3){
                    Text(tr(r.title)).font(Face.row).foregroundStyle(Ink.text)
                    if !r.note.isEmpty {Text(tr(r.note)).font(Face.small).foregroundStyle(soft).fixedSize(horizontal:false,vertical:true)}
                }.frame(maxWidth:.infinity,alignment:.leading)
                if !r.below {r.control.fixedSize()}
            }
            if r.below {r.control}
        }.padding(.horizontal,14).padding(.vertical,11).accessibilityElement(children:.contain)
    }
    var body:some View {
        let found=Settings.find(m.find)
        VStack(alignment:.leading,spacing:0){
            VStack(alignment:.leading,spacing:12){
                Text("Settings").font(.system(size:24,weight:.bold)).tracking(-0.4).foregroundStyle(Ink.text).accessibilityAddTraits(.isHeader)
                HStack(spacing:9){
                    Image(systemName:"magnifyingglass").font(.system(size:13,weight:.medium)).foregroundStyle(soft).accessibilityHidden(true)
                    TextField("Find a setting",text:$m.find,prompt:Text("Find a setting").foregroundStyle(soft)).textFieldStyle(.plain).font(.system(size:14)).focused($focus)
                    if !m.find.isEmpty {icon("xmark","Clear search",size:12){m.find=""}.padding(.trailing,-8)}
                }.padding(.horizontal,12).frame(height:34).background(Ink.surface,in:Capsule(style:.circular)).overlay{if focus {Capsule(style:.circular).strokeBorder(Ink.active)}}
            }.padding(.horizontal,Size.page).padding(.top,40).padding(.bottom,14)
            Ink.outline.frame(height:1)
            ScrollView{
                VStack(alignment:.leading,spacing:22){
                    ForEach(found,id:\.title){g in
                        VStack(alignment:.leading,spacing:8){
                            Text(tr(g.title)).font(Face.section).foregroundStyle(Ink.text).accessibilityAddTraits(.isHeader)
                            VStack(spacing:0){
                                ForEach(Array(g.rows.enumerated()),id:\.element.id){i,r in
                                    if i>0 {Ink.outline.frame(height:1).padding(.leading,14)}
                                    row(r)
                                }
                            }.background(Ink.panel,in:RoundedRectangle(cornerRadius:10)).overlay{RoundedRectangle(cornerRadius:10).strokeBorder(Ink.outline)}
                        }
                    }
                    if found.isEmpty {EmptyState(symbol:"magnifyingglass",title:"No settings found",text:"")}
                }.padding(Size.page)
            }
        }.frame(width:Self.width).tint(Ink.accent).fontDesign(Look.shared.face.design).background(ground).ignoresSafeArea().onAppear{focus=true}
    }
}
