import SwiftUI
import AppKit
import Combine

/// Everything about the looks that the listener chooses: dark, light or the Mac's own setting, a theme for each of the two, the accent, the lists and the type.
/// The colours themselves are in Theme.swift and Paint.swift. Each picks its dark or light side when drawn, so a change of side needs no redraw from here.
final class Look:ObservableObject {
    enum Side:String,CaseIterable {
        case system,light,dark
        var title:String {["system":"Follow System","light":"Light","dark":"Dark"][rawValue]!}
        var appearance:NSAppearance? {self == .system ? nil:NSAppearance(named:self == .dark ? .darkAqua:.aqua)}
    }
    /// The faces that come with macOS.
    enum Typeface:String,CaseIterable {
        case standard,rounded,serif,mono
        var title:String {["standard":"Standard","rounded":"Rounded","serif":"Serif","mono":"Monospaced"][rawValue]!}
        var design:Font.Design? {[.standard:nil,.rounded:.rounded,.serif:.serif,.mono:.monospaced][self]!}
    }
    static let scales:[(title:String,by:CGFloat)]=[("Small",0.92),("Standard",1),("Large",1.06),("Larger",1.12)]
    static let shared=Look()
    private let kept:UserDefaults?
    private(set) var side:Side
    @Published private(set) var accent:Accent
    @Published private(set) var themes:[Scheme]
    private(set) var darkID:String,lightID:String         // empty: the app's own
    @Published private(set) var compact:Bool
    @Published private(set) var face:Typeface
    @Published private(set) var size:Int                  // in `scales`
    /// Counts changes that every view must be built again for.
    @Published private(set) var stamp=0
    private(set) var paint=Paint()
    private var fixed:Glow,watch:AnyCancellable?,later:DispatchWorkItem?
    /// Signing in has to fit the smallest window, so it keeps the standard size.
    var scale:CGFloat {player.ready && !player.askID ? Self.scales[size].by:1}
    var tone:Glow {accent.id==Accent.cover.id ? LiveGlow.shared.tone ?? fixed:fixed}
    init(_ kept:UserDefaults?=hidden ? nil:.standard){
        self.kept=kept
        side=kept?.string(forKey:"side").flatMap(Side.init) ?? (loginBench && ProcessInfo.processInfo.environment["SIDE"]=="light" ? .light:.dark)
        accent=kept?.string(forKey:"accent").flatMap{id in Accent.choices.first{$0.id==id}} ?? Accent.all[0]
        themes=(kept?.array(forKey:"themes") as? [[String:String]] ?? []).compactMap{d in (d["file"]?.data(using:.utf8)).flatMap{try? Scheme($0,name:"")}.map{var s=$0;s.id=d["id"] ?? s.id;return s}}
        darkID=kept?.string(forKey:"darkTheme") ?? "";lightID=kept?.string(forKey:"lightTheme") ?? ""
        compact=kept?.bool(forKey:"compactList") ?? false
        face=kept?.string(forKey:"typeface").flatMap(Typeface.init) ?? .standard
        size=(kept?.object(forKey:"typeSize") as? Int).flatMap{Self.scales.indices.contains($0) ? $0:nil} ?? (hidden && ProcessInfo.processInfo.environment["TYPE"]=="larger" ? 3:1)   // for --lang-test
        fixed=Glow(Accent.all[0])
        if !(darkID+lightID).isEmpty || accent != Accent.all[0] {mixPaint()}
    }
    /// Every window, menu and the glass of the mini player follow the app's appearance.
    func apply(){NSApplication.shared.appearance=side.appearance;follow()}
    func choose(_ s:Side){objectWillChange.send();side=s;kept?.set(s.rawValue,forKey:"side");apply()}
    func choose(_ a:Accent){guard a != accent else{return};accent=a;kept?.set(a.id,forKey:"accent");follow();repaint()}
    func choose(compact on:Bool){guard on != compact else{return};compact=on;kept?.set(on,forKey:"compactList");stamp+=1}
    func choose(_ f:Typeface){guard f != face else{return};face=f;kept?.set(f.rawValue,forKey:"typeface");stamp+=1}
    func choose(size n:Int){guard n != size,Self.scales.indices.contains(n) else{return};size=n;kept?.set(n,forKey:"typeSize");stamp+=1}

    // MARK: themes
    var themed:Bool {theme(true) != nil || theme(false) != nil}
    func theme(_ dark:Bool)->Scheme? {let id=dark ? darkID:lightID;return themes.first{$0.id==id && $0.dark==dark}}
    /// nil goes back to the app's own colours. A theme brings its own accent; any other can be picked after it.
    func use(_ s:Scheme?,dark:Bool){
        guard s==nil || s!.dark==dark else{return}
        objectWillChange.send()
        if dark {darkID=s?.id ?? ""} else {lightID=s?.id ?? ""}
        kept?.set(darkID,forKey:"darkTheme");kept?.set(lightID,forKey:"lightTheme")
        if s != nil {accent = .own} else if accent == .own && theme(true)==nil && theme(false)==nil {accent=Accent.all[0]}
        kept?.set(accent.id,forKey:"accent");follow();repaint()
    }
    func add(_ s:Scheme){guard themes.count<60 else{return};themes.append(s);save();use(s,dark:s.dark)}
    /// A copy of what is on that side now, to start from.
    func make(dark:Bool)->Scheme {var s=theme(dark) ?? .plain(dark);s.id=UUID().uuidString;s.name=tr("My Theme");add(s);return s}
    /// While a colour is being chosen this comes many times a second, so the windows wait for a short rest.
    func change(_ s:Scheme){
        guard let i=themes.firstIndex(where:{$0.id==s.id}),themes[i] != s else{return}
        let old=themes[i];themes[i]=s;themes[i].name=String(s.name.prefix(40))
        later?.cancel()
        let w=DispatchWorkItem{[weak self] in
            guard let self else{return}
            self.later=nil;self.save();if [self.darkID,self.lightID].contains(s.id) && (old.background,old.surface,old.text,old.accent) != (s.background,s.surface,s.text,s.accent) {self.repaint()}
        }
        later=w;DispatchQueue.main.asyncAfter(deadline:.now()+0.15,execute:w)
    }
    func remove(_ s:Scheme){
        themes.removeAll{$0.id==s.id};save()
        if (s.dark ? darkID:lightID)==s.id {use(nil,dark:s.dark)}
    }
    private func save(){kept?.set(themes.map{["id":$0.id,"file":String(decoding:$0.file,as:UTF8.self)]},forKey:"themes")}
    private func mixPaint(){
        let d=theme(true),l=theme(false)
        paint=Paint(d.map(Shades.init) ?? .night,l.map(Shades.init) ?? .day)
        // The app's own accents are right on its own colours as they are.
        func seed(_ s:Scheme?,_ dark:Bool)->RGB {rgb(accent == .own || accent == .cover ? s?.accent ?? Scheme.plain(dark).accent:dark ? accent.dark:accent.light)}
        fixed=d==nil && l==nil ? Glow(Accent.all.first{$0==accent} ?? Accent.all[0]):Glow(paint,seed(d,true),seed(l,false))
        if let c=cover {LiveGlow.shared.tone=Glow(paint,cover:c)}
    }
    private func repaint(){
        mixPaint();stamp+=1
        guard self===Look.shared else{return}
        delegate.w?.backgroundColor=Ink.base.ns;KeysWindow.open?.backgroundColor=Ink.sheet.ns
        SettingsWindow.open?.backgroundColor=Ink.base.ns
        #if SOUND
        SoundWindow.shared?.backgroundColor=Ink.base.ns
        #endif
    }
    // MARK: colour from the cover
    private(set) var cover:RGB?   // the last one known stays until the next is
    private func follow(){
        guard accent == .cover,self===Look.shared else{watch=nil;cover=nil;return}
        guard watch==nil else{return}
        watch=player.$now.map{$0?.cover}.removeDuplicates().combineLatest(Tints.shared.$found).compactMap{k,found in k.flatMap{found[$0]}}.removeDuplicates().receive(on:DispatchQueue.main).sink{[weak self] in self?.show(cover:$0)}
    }
    private func show(cover c:RGB){guard accent == .cover else{return};cover=c;LiveGlow.shared.tone=Glow(paint,cover:c)}
}
/// Rebuilds a window's content when its colours or type change: rows compare themselves by what they show, and would keep the old ones.
/// Not around the theme editor: a rebuild would close the colour picker.
/// The view that uses it watches Look too, for the colours it gives out itself.
struct Tinted:ViewModifier {
    @ObservedObject private var look=Look.shared
    func body(content:Content)->some View {content.tint(Ink.accent).fontDesign(look.face.design).id(look.stamp)}
}
extension View {func tinted()->some View {modifier(Tinted())}}

// MARK: View menu
extension Delegate {
    func addLook(_ bar:NSMenu){
        let item=NSMenuItem(title:"View",action:nil,keyEquivalent:""),view=NSMenu(title:"View"),colours=NSMenu(title:"Accent Color")
        for s in Look.Side.allCases {view.addItem(withTitle:s.title,action:#selector(chooseSide(_:)),keyEquivalent:"").representedObject=s.rawValue}
        view.addItem(.separator())
        view.addItem(withTitle:"Accent Color",action:nil,keyEquivalent:"").submenu=colours
        for a in Accent.all {
            let i=colours.addItem(withTitle:a.title,action:#selector(chooseAccent(_:)),keyEquivalent:"");i.representedObject=a.id
            i.image=NSImage(size:NSSize(width:12,height:12),flipped:false){a.fill.ns.setFill();NSBezierPath(ovalIn:$0).fill();return true}
        }
        colours.addItem(.separator())
        for a in [Accent.cover,.own] {colours.addItem(withTitle:a.title,action:#selector(chooseAccent(_:)),keyEquivalent:"").representedObject=a.id}
        view.addItem(.separator())
        view.addItem(withTitle:"Compact Track List",action:#selector(toggleCompact),keyEquivalent:"")
        #if SOUND
        let moves=NSMenu(title:"Player Bar Visualizer")
        for s in Strip.Style.allCases {moves.addItem(withTitle:s.title,action:#selector(chooseStrip(_:)),keyEquivalent:"").representedObject=s.rawValue}
        view.addItem(withTitle:moves.title,action:nil,keyEquivalent:"").submenu=moves
        #endif
        item.submenu=view;bar.insertItem(item,at:2)   // after Edit, where Mac apps have it
    }
    @objc func chooseSide(_ i:NSMenuItem){(i.representedObject as? String).flatMap(Look.Side.init).map{Look.shared.choose($0)}}
    @objc func chooseAccent(_ i:NSMenuItem){Accent.choices.first{$0.id==i.representedObject as? String}.map{Look.shared.choose($0)}}
    @objc func toggleCompact(){Look.shared.choose(compact:!Look.shared.compact)}
    func checkView(_ i:NSMenuItem)->Bool? {
        switch i.action {
        case #selector(chooseSide(_:)):i.state=i.representedObject as? String==Look.shared.side.rawValue ? .on:.off;return true
        case #selector(chooseAccent(_:)):i.state=i.representedObject as? String==Look.shared.accent.id ? .on:.off;return i.representedObject as? String != Accent.own.id || Look.shared.themed
        case #selector(toggleCompact):i.state=Look.shared.compact ? .on:.off;return true
        #if SOUND
        case #selector(chooseStrip(_:)):i.state=i.representedObject as? String==strip.style.rawValue ? .on:.off;return true
        #endif
        default:return nil
        }
    }
}
