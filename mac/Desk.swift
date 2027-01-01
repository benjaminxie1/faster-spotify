// Adapted from Spotifast, MIT, see THIRD_PARTY.md: the menu-bar item's place, and a login agent that starts the app without its window.
import SwiftUI
import AppKit
import ServiceManagement

// How the app sits in macOS: the menu-bar item, the Dock icon, starting at login and who opens spotify: addresses.
// The choices are in Settings. Tests get pretend ports, so a test can never change what this Mac does.

let pretend=hidden || testing || bench

// MARK: what macOS keeps
enum LoginState {case off,on,waiting}   // waiting: the listener has to allow it in System Settings
protocol LoginPort {
    /// `quiet`: the entry that starts the app without its window.
    func state(_ quiet:Bool)->LoginState
    func set(_ quiet:Bool,_ on:Bool) throws
    func openSettings()
}
struct RealLogin:LoginPort {
    /// A login item cannot say "without the window", so that one is a small agent in the app, login.plist.
    private func item(_ quiet:Bool)->SMAppService {quiet ? .agent(plistName:"local.benjaminx.Needle.login.plist"):.mainApp}
    func state(_ quiet:Bool)->LoginState {switch item(quiet).status {case .enabled:.on;case .requiresApproval:.waiting;default:.off}}
    func set(_ quiet:Bool,_ on:Bool) throws {if on {try item(quiet).register()} else {try item(quiet).unregister()}}
    func openSettings(){SMAppService.openSystemSettingsLoginItems()}
}
protocol LinkPort {
    var ours:Bool {get}        // spotify: addresses open here
    var other:URL? {get}       // another app that can open them
    func give(_ app:URL,_ done:@escaping (String?)->Void)
    var me:URL {get}
}
struct RealLinks:LinkPort {
    private let any=URL(string:"spotify:track:0")!
    var me:URL {Bundle.main.bundleURL}
    private func mine(_ u:URL)->Bool {Bundle(url:u)?.bundleIdentifier==Bundle.main.bundleIdentifier}
    var ours:Bool {NSWorkspace.shared.urlForApplication(toOpen:any).map(mine) ?? false}
    var other:URL? {
        let all=NSWorkspace.shared.urlsForApplications(toOpen:any).filter{!mine($0)}
        return all.first{Bundle(url:$0)?.bundleIdentifier=="com.spotify.client"} ?? all.first
    }
    func give(_ app:URL,_ done:@escaping (String?)->Void){
        NSWorkspace.shared.setDefaultApplication(at:app,toOpenURLsWithScheme:"spotify"){e in DispatchQueue.main.async{done(e?.localizedDescription)}}
    }
}

// MARK: the choices
final class Desk:NSObject,ObservableObject,NSMenuDelegate {
    enum Start:String,CaseIterable {case off="Off",window="With the Window",menu="In the Menu Bar"}
    private let kept:UserDefaults?,login:LoginPort,link:LinkPort
    @Published private(set) var dock:Bool
    @Published private var wanted:Bool
    @Published private(set) var start=Start.off
    @Published private(set) var waiting=false
    @Published private(set) var links=false
    @Published private(set) var loginError=""
    @Published private(set) var linkError=""
    var policy:(NSApplication.ActivationPolicy)->Void={_ in}
    private(set) var menu:NSMenu?          // there while the item is
    private var item:NSStatusItem?
    private var began=false
    /// Without the Dock icon the item is the only way back to the window.
    var barItem:Bool {wanted || !dock}
    init(_ kept:UserDefaults?,_ login:LoginPort,_ link:LinkPort){
        self.kept=kept;self.login=login;self.link=link
        dock=kept?.object(forKey:"dock") as? Bool ?? true;wanted=kept?.object(forKey:"barItem") as? Bool ?? true
    }
    /// Once the app is up.
    func begin(){began=true;place()}
    private func place(){
        guard began,barItem != (menu != nil) else{return}
        guard barItem else{if let item {NSStatusBar.system.removeStatusItem(item)};item=nil;menu=nil;return}
        let m=NSMenu();m.delegate=self;m.autoenablesItems=false;menu=m
        if pretend {return}
        let i=NSStatusBar.system.statusItem(withLength:NSStatusItem.squareLength)
        i.button?.image=Self.sign;i.button?.toolTip="Faster Spotify";i.menu=m;item=i
    }
    /// The logo's play button made of sound bars, in the menu bar's own colour.
    static let sign:NSImage={
        let i=NSImage(size:NSSize(width:18,height:18),flipped:false){_ in
            NSColor.black.setFill()
            for (n,h) in [14.0,11,8,5,2].enumerated() {NSBezierPath(roundedRect:NSRect(x:2.5+Double(n)*3,y:9-h/2,width:2,height:h),xRadius:1,yRadius:1).fill()}
            return true
        }
        i.isTemplate=true;i.accessibilityDescription="Faster Spotify";return i
    }()
    func setBar(_ on:Bool){
        guard on || dock else{return}
        wanted=on;kept?.set(on,forKey:"barItem");place()
        if !barItem && start == .menu {choose(.window)}   // or nothing would show that the app runs
    }
    func setDock(_ on:Bool){
        guard on != dock else{return}
        dock=on;kept?.set(on,forKey:"dock");place();policy(on ? .regular:.accessory)
        if !barItem && start == .menu {choose(.window)}
        guard !pretend else{return}
        let front=NSApp.keyWindow   // macOS puts the app behind the others when its Dock icon goes
        DispatchQueue.main.async{NSApp.activate(ignoringOtherApps:true);front?.makeKeyAndOrderFront(nil)}
    }
    /// What macOS says now: it can be changed in System Settings too. Asked only while Settings is open.
    func sync(){
        let quiet=login.state(true),open=login.state(false)
        start=quiet != .off ? .menu:open != .off ? .window:.off
        waiting=(quiet != .off ? quiet:open) == .waiting
        links=link.ours
    }
    func choose(_ s:Start){
        loginError=""
        if s == .menu && !barItem {wanted=true;kept?.set(true,forKey:"barItem");place()}
        do {
            for quiet in [false,true] where login.state(quiet) != .off && s != (quiet ? .menu:.window) {try login.set(quiet,false)}
            if s != .off && login.state(s == .menu) == .off {try login.set(s == .menu,true)}
        }catch{loginError=error.localizedDescription}
        sync()
        if waiting {loginError=""}   // macOS calls that an error too
    }
    func allow(){login.openSettings()}
    func setLinks(_ on:Bool){
        linkError=""
        guard let app=on ? link.me:link.other else{linkError=tr("No other app on this Mac opens Spotify links.");return}
        link.give(app){[weak self] err in self?.sync();self?.linkError=err ?? ""}
    }

    // MARK: its menu
    func menuNeedsUpdate(_ m:NSMenu){
        m.removeAllItems();let p=player,s=p.now
        func add(_ title:String,_ action:Selector?,_ on:Bool=true,tag:Int=0){let i=m.addItem(withTitle:title,action:action,keyEquivalent:"");i.target=delegate;i.tag=tag;i.isEnabled=on && action != nil}
        add(p.ready ? s.map{$0.artist.isEmpty ? $0.title:$0.title+" · "+$0.artist} ?? tr("Nothing playing"):tr(p.status),nil)
        m.addItem(.separator())
        for (i,t) in [p.playing ? "Pause":"Play","Next","Previous"].enumerated() {add(tr(t),#selector(Delegate.dockPress(_:)),p.ready && (s != nil || i==0),tag:i)}
        m.addItem(.separator())
        add(tr(delegate.windowSeen ? "Hide Faster Spotify":"Show Faster Spotify"),#selector(Delegate.toggleWindow))
        add(tr("Settings…"),#selector(Delegate.openSettings))
        m.addItem(.separator())
        add(tr("Quit Faster Spotify"),#selector(Delegate.quitNow))
    }
}
let desk:Desk={
    let d=pretend ? Desk(nil,FakeLogin(),FakeLinks()):Desk(.standard,RealLogin(),RealLinks())
    if !pretend {d.policy={NSApp.setActivationPolicy($0)}}
    return d
}()
/// What the login agent starts the app with. Only while the menu-bar item is there, or nothing would show that the app runs.
let startsHidden=CommandLine.arguments.contains("--start-hidden") && desk.barItem
extension Delegate {
    /// A window that others cover completely does not count: then "show" is what helps.
    var windowSeen:Bool {w.isVisible && (pretend || w.occlusionState.contains(.visible))}
    @objc func toggleWindow(){if windowSeen {w.orderOut(nil)} else {show()}}
    @objc func quitNow(){NSApp.terminate(nil)}   // not through the menu bar: there is none without the Dock icon
}
