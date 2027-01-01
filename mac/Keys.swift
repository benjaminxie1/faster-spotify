// Adapted from Spotifast, MIT, see THIRD_PARTY.md: the plain keys and when they rest, and how the sleep timer follows a song.
import SwiftUI
import AppKit
import Carbon
import Combine

// MARK: shortcuts
/// Plain keys in the main window. `keyAction` works from this table and the shortcuts window lists it.
let plainKeys:[(codes:[UInt16],sign:String,title:String,does:KeyAction)]=[
    ([49],"Space","Play or Pause",.toggle),([126],"↑","Up the List",.up),([125],"↓","Down the List",.down),
    ([36,76],"↩","Play or Open",.open),([53],"Esc","Hide Window",.hide),
    ([],"⇧↑  ⇧↓","Select More Songs",.none)]   // in Picks.swift, with ⌘A, ⌘C, ⌘X and ⌘V from the Edit menu
func plainKey(_ code:UInt16)->KeyAction {plainKeys.first{$0.codes.contains(code)}?.does ?? .none}
/// The one key that works from any app.
let summon=(code:UInt32(kVK_Space),flags:UInt32(optionKey),sign:"⌥Space",title:"Show from Any App")
/// Shortcuts added to the menus that main.swift builds. The menus are the table of all other keys: the shortcuts window reads them.
private let added:[(menu:String,title:String,action:Selector,key:String,flags:NSEvent.ModifierFlags)]=[
    ("Playback","Back 10 Seconds",#selector(Delegate.seekBack),String(UnicodeScalar(NSLeftArrowFunctionKey)!),[.command,.option]),
    ("Playback","Forward 10 Seconds",#selector(Delegate.seekOn),String(UnicodeScalar(NSRightArrowFunctionKey)!),[.command,.option]),
    ("Playback","Mute or Unmute",#selector(Delegate.mute),"m",[.command,.control]),
    ("Playback","Shuffle",#selector(Delegate.shuffle),"h",[.command,.control]),
    ("Playback","Repeat Off, All or One",#selector(Delegate.changeRepeat),"r",[.command,.control]),
    ("Go","Command Palette",#selector(Delegate.togglePalette),"P",.command),
    ("Window","Show or Hide Queue",#selector(Delegate.toggleQueue),"u",[.command,.option]),
    ("Help","Keyboard Shortcuts",#selector(Delegate.toggleKeys),"/",.command)]
/// Single keys for menu items, as in Spotifast. They work only when no text field has focus.
let letters:[(sign:String,action:Selector)]=[
    ("⇧←",#selector(Delegate.seekBack)),("⇧→",#selector(Delegate.seekOn)),("M",#selector(Delegate.mute)),("S",#selector(Delegate.shuffle)),("R",#selector(Delegate.changeRepeat)),
    ("Q",#selector(Delegate.toggleQueue)),("L",NSSelectorFromString("toggleLyrics")),("F",NSSelectorFromString("toggleFull")),("/",#selector(Delegate.focus)),("?",#selector(Delegate.toggleKeys))]+visualKey
#if SOUND
private let visualKey:[(sign:String,action:Selector)]=[("V",#selector(Delegate.toggleVisual))]
#else
private let visualKey:[(sign:String,action:Selector)]=[]
#endif
/// What was in the search field at the last Return. Until it changes, nobody is typing, so the next key may skip or pause.
var entered:String?
/// These answer what is being typed or only change the window, so they also work halfway through a word.
private let whileTyping:Set<String>=["show","focus","addSelected","toggleLyrics","toggleMini","toggleIsland","toggleSidebar","toggleKeys","togglePalette","openSettings"]
extension Delegate {
    func addKeys(_ bar:NSMenu){
        bar.addItem(withTitle:"Help",action:nil,keyEquivalent:"").submenu=NSMenu(title:"Help")
        for k in added {
            let menu=bar.item(withTitle:k.menu)!.submenu!,item=NSMenuItem(title:k.title,action:k.action,keyEquivalent:k.key)
            item.keyEquivalentModifierMask=k.flags
            menu.insertItem(item,at:k.menu=="Playback" ? menu.indexOfItem(withTarget:nil,andAction:#selector(addSelected)):menu.numberOfItems)
        }
        let menu=bar.item(withTitle:"Playback")!.submenu!,timer=NSMenuItem(title:"Sleep Timer",action:nil,keyEquivalent:"")
        let sub=NSMenu(title:"Sleep Timer")
        for (i,c) in Sleep.choices.enumerated() {
            if c.plan == .off {sub.addItem(.separator())}
            sub.addItem(withTitle:c.title,action:#selector(setSleep(_:)),keyEquivalent:"").tag=i
        }
        timer.submenu=sub;menu.addItem(.separator());menu.addItem(timer);sleeper.item=timer
    }
    var typing:Bool {
        guard let text=(NSApp.keyWindow ?? w).firstResponder as? NSTextView else{return false}
        return text.hasMarkedText() || !(text.string.isEmpty || (text.string==entered && text.string==player.query))
    }
    /// Runs the menu item a single key stands for, if that item is there and enabled.
    func letter(_ e:NSEvent)->Bool {
        guard e.modifierFlags.intersection([.command,.option,.control]).isEmpty,!(w.firstResponder is NSTextView),let c=e.charactersIgnoringModifiers,let u=c.unicodeScalars.first else{return false}
        let shift=e.modifierFlags.contains(.shift),arrow=arrows[Int(u.value)]
        if shift && arrow==nil && u.properties.isAlphabetic {return false}
        let sign=(shift && arrow != nil ? "⇧":"")+(arrow ?? c.uppercased())
        guard let action=letters.first(where:{$0.sign==sign})?.action,
              let item=NSApp.mainMenu?.items.lazy.compactMap({m in m.submenu?.items.first{$0.action==action}}).first,validateMenuItem(item) else{return false}
        return NSApp.sendAction(action,to:self,from:item)
    }
    /// nil when main.swift decides. A menu opened by hand always works; only its keys rest while someone types.
    func checkKey(_ item:NSMenuItem)->Bool? {
        if item.action == #selector(dockPress(_:)) {return player.ready && (player.now != nil || item.tag==0)}
        let pressed = !choosing && NSApp.currentEvent?.type == .keyDown && RunLoop.current.currentMode != .eventTracking
        if pressed,Palette.open != nil,item.action != #selector(togglePalette) {return false}   // its list is what the keys are for
        if pressed,typing,let a=item.action,!whileTyping.contains(NSStringFromSelector(a)) {return false}
        switch item.action {
        case #selector(seekBack),#selector(seekOn):
            item.title=tr(item.action==#selector(seekBack) ? "Back %lld Seconds":"Forward %lld Seconds",player.leap);return player.ready && player.now != nil
        case #selector(mute):return player.ready
        case #selector(shuffle):item.state=player.shuffle ? .on:.off;return player.ready
        case #selector(changeRepeat):item.state=player.mode=="off" ? .off:player.mode=="track" ? .mixed:.on;return player.ready
        case #selector(toggleQueue):return listShown
        case #selector(setSleep(_:)):
            let plan=Sleep.choices[item.tag].plan
            item.state=plan==sleeper.plan && plan != .off ? .on:.off
            return sleeper.can(plan)
        default:return nil
        }
    }
    @objc func seekBack(){if !repeating {player.nudgeSeek(-player.leap)}}
    @objc func seekOn(){if !repeating {player.nudgeSeek(player.leap)}}
    @objc func mute(){if !repeating {player.changeVolume(player.volume==0 ? player.lastVolume:0)}}
    @objc func shuffle(){if !repeating {player.send("shuffle",String(!player.shuffle))}}
    @objc func changeRepeat(){if !repeating {player.send("repeat",player.mode=="off" ? "context":player.mode=="context" ? "track":"off")}}
    @objc func toggleQueue(){if !repeating {player.openQueue()}}
    @objc func setSleep(_ item:NSMenuItem){sleeper.set(Sleep.choices[item.tag].plan)}
    @objc func toggleKeys(){
        if repeating {return}
        if let open=KeysWindow.open {open.close()} else {KeysWindow().makeKeyAndOrderFront(nil)}
    }

    // MARK: Dock menu
    func applicationDockMenu(_ sender:NSApplication)->NSMenu? {
        guard player.ready else{return nil}
        let menu=NSMenu(),s=player.now
        menu.addItem(withTitle:s.map{$0.artist.isEmpty ? $0.title:$0.title+" · "+$0.artist} ?? tr("Nothing playing"),action:nil,keyEquivalent:"")
        for (i,title) in [player.playing ? "Pause":"Play","Next","Previous"].enumerated() {
            let item=menu.addItem(withTitle:tr(title),action:#selector(dockPress(_:)),keyEquivalent:"");item.tag=i;item.target=self
        }
        return menu
    }
    /// Its own action: the last key pressed says nothing about a click in the Dock.
    @objc func dockPress(_ item:NSMenuItem){if item.tag==0 {player.toggle()} else {player.send(item.tag==1 ? "next":"previous")}}
}

// MARK: shortcuts window
struct KeyLine:Hashable {let title:String,sign:String}
/// macOS adds its own menu items (Dictation, Emoji, Close All), and Cut or Paste mean nothing outside a text field: only this app's count.
func ours(_ i:NSMenuItem)->Bool {i.action.map{a in i.target.map{Bundle(for:Swift.type(of:$0))==Bundle.main} ?? false || delegate.responds(to:a) || [#selector(NSWindow.performClose(_:)),#selector(NSApplication.hide(_:)),#selector(NSApplication.terminate(_:))].contains(a)} ?? false}
/// Every shortcut, read from what the keys themselves use.
func keyLines()->[(group:String,lines:[KeyLine])] {
    func line(_ i:NSMenuItem)->KeyLine? {
        guard !i.keyEquivalent.isEmpty,let a=i.action,ours(i),!["hide:","terminate:"].contains(NSStringFromSelector(a)) else{return nil}
        let single=letters.first{$0.action==a}?.sign
        return KeyLine(title:i.title,sign:keySign(i)+(single.map{"  "+tr("or")+"  "+$0} ?? ""))
    }
    var all=[(group:tr("Plain Keys"),lines:plainKeys.map{KeyLine(title:tr($0.title),sign:tr($0.sign))}+[KeyLine(title:tr(summon.title),sign:summon.sign)])]
    for m in NSApp.mainMenu?.items ?? [] {all.append((m.title,(m.submenu?.items ?? []).compactMap(line)))}
    return all.filter{!$0.lines.isEmpty}
}
private let arrows=[NSLeftArrowFunctionKey:"←",NSRightArrowFunctionKey:"→",NSUpArrowFunctionKey:"↑",NSDownArrowFunctionKey:"↓"]
func keySign(_ item:NSMenuItem)->String {
    let k=item.keyEquivalent,f=item.keyEquivalentModifierMask,shift=f.contains(.shift) || k != k.lowercased()
    let name=k=="\r" ? "↩":k=="\u{8}" ? "⌫":arrows[Int(k.unicodeScalars.first!.value)]
    return (f.contains(.control) ? "⌃":"")+(f.contains(.option) ? "⌥":"")+(shift ? "⇧":"")+(f.contains(.command) ? "⌘":"")+(name ?? k.uppercased())
}
final class KeysWindow:NSPanel {
    static var open:KeysWindow?
    init(){
        let view=NSHostingView(rootView:KeysView(groups:keyLines()))
        super.init(contentRect:NSRect(origin:.zero,size:view.fittingSize),styleMask:[.titled,.closable],backing:.buffered,defer:true)
        title=tr("Keyboard Shortcuts");backgroundColor=Ink.sheet.ns
        isReleasedWhenClosed=false;hidesOnDeactivate=false;animationBehavior = .none
        contentView=view;center();conceal(self);Self.open=self
    }
    override func cancelOperation(_ sender:Any?){close()}
    override func close(){super.close();Self.open=nil}
}
struct KeysView:View {
    let groups:[(group:String,lines:[KeyLine])]
    func spoken(_ sign:String)->String {
        let words:[Character:String]=["⌃":"Control","⌥":"Option","⇧":"Shift","⌘":"Command","←":"Left Arrow","→":"Right Arrow","↑":"Up Arrow","↓":"Down Arrow","↩":"Return","⌫":"Delete","[":"Left Bracket","]":"Right Bracket","/":"Slash","?":"Question Mark"]
        return sign.contains{words[$0] != nil} ? sign.map{(words[$0].map{tr($0)+" "}) ?? String($0)}.joined().trimmingCharacters(in:.whitespaces):sign
    }
    func column(_ some:[(group:String,lines:[KeyLine])])->some View {
        VStack(alignment:.leading,spacing:14){
            ForEach(some,id:\.group){g in
                VStack(alignment:.leading,spacing:4){
                    Text(g.group).font(.same(size:14,weight:.semibold)).foregroundStyle(Ink.text).accessibilityAddTraits(.isHeader)
                    ForEach(g.lines,id:\.self){l in
                        HStack{Text(l.title).foregroundStyle(soft);Spacer(minLength:20);Text(l.sign).fontWeight(.medium).foregroundStyle(Ink.text)}
                            .accessibilityElement(children:.ignore).accessibilityLabel(l.title+", "+spoken(l.sign))
                    }
                }
            }
        }.frame(width:inEnglish ? 270:340)   // longer words, or the window would be higher than a small screen
    }
    /// Plain keys and playback on the left, and the last menus too as long as that makes the window lower.
    var columns:([(group:String,lines:[KeyLine])],[(group:String,lines:[KeyLine])]) {
        let first=["Plain Keys","Playback"].map{tr($0)}
        var left=groups.filter{first.contains($0.group)},right=groups.filter{!first.contains($0.group)}
        func high(_ c:[(group:String,lines:[KeyLine])])->Int {c.reduce(0){$0+2+$1.lines.count}}   // a title and its space are two lines
        while let g=right.last,high(left+[g])<high(right) {right.removeLast();left.insert(g,at:left.firstIndex{!first.contains($0.group)} ?? left.count)}
        return (left,right)
    }
    var body:some View {
        let c=columns;HStack(alignment:.top,spacing:40){column(c.0);column(c.1)}
            .font(.same(size:13)).padding(.horizontal,24).padding(.vertical,20).background(panel)   // one size, or it would be higher than a small screen
    }
}

// MARK: sleep timer
/// Pauses after a while or when the song ends. One single-shot timer while on, nothing while off.
final class Sleep:ObservableObject {
    enum Plan:Hashable {case off,minutes(Int),song}
    static let choices:[(title:String,plan:Plan)]=[15,30,45,60].map{(tr("%lld Minutes",$0),.minutes($0))}+[(tr("End of This Song"),.song),(tr("Turn Off"),.off)]
    private let p:Player
    @Published private(set) var plan=Plan.off
    @Published private(set) var left="" {didSet{item?.title=tr("Sleep Timer")+(left.isEmpty ? "":" · "+left)}}
    weak var item:NSMenuItem?
    /// Wall time, which also passes while the Mac sleeps. Tests move it by hand.
    var now={Date()}
    var later:(Double,DispatchWorkItem)->Void={DispatchQueue.main.asyncAfter(wallDeadline:.now()+$0,execute:$1)}
    private(set) var work:DispatchWorkItem?
    private var end=Date.distantFuture,song:String?,watch=Set<AnyCancellable>()
    init(_ p:Player){self.p=p}
    func can(_ plan:Plan)->Bool {p.ready && (plan == .off ? self.plan != .off:plan != .song || p.now != nil)}
    func set(_ new:Plan){
        guard new == .off || can(new) else{return}
        work?.cancel();work=nil;watch=[];plan=new;left=""
        switch new {
        case .off:return
        case .minutes(let m):end=now()+Double(m)*60
        case .song:
            song=p.now?.key;end = .distantFuture;left=tr("This song")
            p.clock.moved.sink{[weak self] in self?.sync()}.store(in:&watch)   // play, pause, seek and a new song all end up here
        }
        p.$ready.sink{[weak self] in if !$0 {self?.set(.off)}}.store(in:&watch)
        sync()
        if plan != .off {AccessibilityNotification.Announcement(tr("Sleep timer on, %@",left)).post()}
    }
    private func wait(_ s:Double){
        let w=DispatchWorkItem{[weak self] in self?.sync(due:true)}
        work=w;later(max(0,s),w)
    }
    private func finish(){set(.off);if p.playing || p.listStarting || p.local {p.send("pause")}}
    private func sync(due:Bool=false){
        work?.cancel();work=nil
        switch plan {
        case .off:return
        case .minutes:
            let s=end.timeIntervalSince(now())
            if s<=0 {finish();return}
            let m=ceil(s/60),text=tr("%lld min",Int(m))
            if left != text {left=text}
            wait(s-(m-1)*60)   // when the text changes next, or the end
        case .song:
            // Another song: this one ran out just before the timer, or the listener picked something else.
            guard let s=p.now else{if now()>=end-3 {set(.off)} else {end = .distantFuture};return}   // nothing reported for a moment: wait
            guard s.key==song else{if now()>=end-3 {finish()} else {set(.off)};return}
            guard s.seconds>0 else{end = .distantPast;return}
            guard p.playing else{end = .distantFuture;return}
            let rest=Double(s.seconds)-p.clock.place(true)
            // Another device plays on while this Mac sleeps; the player on this Mac sleeps with it.
            if rest<=0.05 || (due && !p.thisMac) {finish();return}
            end=now()+rest;wait(rest)
        }
    }
}
let sleeper=Sleep(player)
struct SleepMenu:View {
    @ObservedObject var s:Sleep
    var body:some View {
        ForEach(Sleep.choices,id:\.plan){c in
            if c.plan != .off {Toggle(c.title,isOn:Binding(get:{s.plan==c.plan},set:{_ in s.set(c.plan)})).disabled(!s.can(c.plan))}
            else if s.plan != .off {Divider();Button(c.title){s.set(.off)}}
        }
    }
}
/// Beside the search field, only while the timer is on.
struct SleepBadge:View {
    @ObservedObject var s:Sleep
    var body:some View {
        if s.plan != .off {
            Menu{SleepMenu(s:s)}label:{
                HStack(spacing:5){Image(systemName:"moon.fill").font(.system(size:11));Text(s.left).font(.system(size:12,weight:.medium)).monospacedDigit()}
                    .foregroundStyle(accent).padding(.horizontal,9).frame(height:27).background(Ink.tint,in:Capsule()).background(Ink.badge,in:Capsule()).contentShape(Capsule())
            }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            .help("Sleep timer").accessibilityLabel("Sleep timer").accessibilityValue(s.plan == .song ? s.left:tr("%@ left",s.left))
        }
    }
}
