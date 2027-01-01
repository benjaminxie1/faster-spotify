import SwiftUI
import AppKit

/// Dark, light or the Mac's own setting, and the accent colour: both chosen in the View menu.
/// The colours themselves are in Theme.swift. Each picks its dark or light side when drawn, so a change of side needs no redraw from here.
final class Look:ObservableObject {
    enum Side:String,CaseIterable {
        case system,light,dark
        var title:String {["system":"Follow System","light":"Light","dark":"Dark"][rawValue]!}
        var appearance:NSAppearance? {self == .system ? nil:NSAppearance(named:self == .dark ? .darkAqua:.aqua)}
    }
    static let shared=Look()
    private let kept:UserDefaults?
    private(set) var side:Side
    @Published private(set) var accent:Accent
    init(_ kept:UserDefaults?=hidden ? nil:.standard){
        self.kept=kept
        side=kept?.string(forKey:"side").flatMap(Side.init) ?? (loginBench && ProcessInfo.processInfo.environment["SIDE"]=="light" ? .light:.dark)
        accent=kept?.string(forKey:"accent").flatMap{id in Accent.all.first{$0.id==id}} ?? Accent.all[0]
    }
    /// Every window, menu and the glass of the mini player follow the app's appearance.
    func apply(){NSApplication.shared.appearance=side.appearance}
    func choose(_ s:Side){side=s;kept?.set(s.rawValue,forKey:"side");apply()}
    func choose(_ a:Accent){guard a != accent else{return};accent=a;kept?.set(a.id,forKey:"accent")}
}
/// Rebuilds a window's content when the accent changes: rows compare themselves by what they show, and would keep the old colour.
struct Tinted:ViewModifier {
    @ObservedObject private var look=Look.shared
    func body(content:Content)->some View {content.tint(Ink.accent).id(look.accent.id)}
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
        item.submenu=view;bar.insertItem(item,at:2)   // after Edit, where Mac apps have it
    }
    @objc func chooseSide(_ i:NSMenuItem){(i.representedObject as? String).flatMap(Look.Side.init).map{Look.shared.choose($0)}}
    @objc func chooseAccent(_ i:NSMenuItem){Accent.all.first{$0.id==i.representedObject as? String}.map{Look.shared.choose($0)}}
    func checkView(_ i:NSMenuItem)->Bool? {
        switch i.action {
        case #selector(chooseSide(_:)):i.state=i.representedObject as? String==Look.shared.side.rawValue ? .on:.off;return true
        case #selector(chooseAccent(_:)):i.state=i.representedObject as? String==Look.shared.accent.id ? .on:.off;return true
        default:return nil
        }
    }
}
