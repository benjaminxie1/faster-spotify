import SwiftUI
import AppKit
import Carbon
import Darwin

let startTime=ProcessInfo.processInfo.systemUptime
let engineTest=CommandLine.arguments.contains("--engine-test")
let webTest=CommandLine.arguments.contains("--web-test")
let benchingUI=CommandLine.arguments.contains("--bench-ui")
let soaking=CommandLine.arguments.contains("--soak")
let testing=CommandLine.arguments.contains("--test") || soaking || benchingUI
let bench=CommandLine.arguments.contains("--bench")
/// Test and benchmark runs never show a window, a Dock icon or a prompt, and never take focus. --visible turns that off.
let hidden=(testing || bench || engineTest || webTest) && !CommandLine.arguments.contains("--visible")
// A failed check in a hidden run must not put a "quit unexpectedly" notice on the screen.
if hidden {for s in [SIGTRAP,SIGABRT,SIGILL,SIGSEGV,SIGBUS] {signal(s){_ in write(2,"FAIL stopped at a failed check\n",31);_exit(1)}}}
func conceal(_ w:NSWindow){
    guard hidden else{return}
    w.alphaValue=0;w.ignoresMouseEvents=true;w.isRestorable=false
}
let player=Player()
enum KeyAction:Equatable {case up,down,open,toggle,none}
/// What a plain key press does in the main window. `control`: keyboard navigation is on and something other than text has focus,
/// so Return and Space belong to it. Arrows always move through the list.
func keyAction(_ code:UInt16,_ flags:NSEvent.ModifierFlags,typing:Bool,emptySearch:Bool,control:Bool)->KeyAction {
    guard flags.intersection([.command,.option,.control]).isEmpty else{return .none}
    switch code {
    case 126:return .up
    case 125:return .down
    case 36,76:return control ? .none:.open
    case 49:return control || (typing && !emptySearch) ? .none:.toggle
    default:return .none
    }
}
var shortcut:EventHotKeyRef?
final class Delegate:NSObject,NSApplicationDelegate,NSWindowDelegate,NSMenuItemValidation {
    var w:NSWindow!
    var mini:Mini?
    var status:NSStatusItem!
    var early:NSTextField?
    var queued:String?
    var host:NSHostingView<Panel>?
    @objc func enqueue(_ sender:NSTextField) {
        queued=sender.stringValue
        w.makeFirstResponder(sender)
    }
    func restorePanel(_ ready:Bool)->Bool {
        guard let field=early else{return false}
        let value=field.stringValue
        if ready {player.query=value}
        early=nil
        let content=NSHostingView(rootView:Panel(p:player))
        host=content
        w.contentView=content
        return ready && !value.isEmpty && queued==value
    }
    func firstWindow(){
        w=NSWindow(contentRect:NSRect(x:0,y:0,width:910,height:618),styleMask:[.titled,.closable,.miniaturizable,.resizable,.fullSizeContentView],backing:.buffered,defer:false)
        w.title="Faster Spotify";w.titleVisibility = .hidden;w.titlebarAppearsTransparent=true
        w.backgroundColor=NSColor(white:0.055,alpha:1);w.appearance=NSAppearance(named:.darkAqua)
        w.delegate=self;w.center();conceal(w)
        if !testing && !bench {w.setFrameAutosaveName("NeedleMain")}
        w.animationBehavior = .none
        if bench || (!testing && UserDefaults.standard.bool(forKey:"connected")) {
            let canvas=w.contentView!
            let field=NSTextField(frame:NSRect(x:sideWidth+searchInset,y:canvas.bounds.height-(barHeight+34)/2,width:canvas.bounds.width-sideWidth-searchInset-16,height:34))
            field.autoresizingMask=[.width,.minYMargin]
            field.placeholderString="What do you want to play?"
            field.font = .systemFont(ofSize:14)
            field.bezelStyle = .roundedBezel
            field.target=self;field.action=#selector(enqueue(_:))
            canvas.addSubview(field);early=field
            let label=NSTextField(labelWithString:"Faster Spotify    ·    Connecting…")
            label.textColor = .secondaryLabelColor;label.alignment = .center
            label.frame=NSRect(x:0,y:canvas.bounds.height-96,width:canvas.bounds.width,height:24)
            label.autoresizingMask=[.width,.minYMargin];canvas.addSubview(label)
            player.startup={ [weak self] ready in self?.restorePanel(ready) ?? false }
            w.initialFirstResponder=field
            w.makeKeyAndOrderFront(nil)
            w.makeFirstResponder(field)
            w.displayIfNeeded()
            if bench {
                print("search",Int((ProcessInfo.processInfo.systemUptime-startTime)*1000))
                fflush(stdout)
            }
        }else{
            let view=NSHostingView(rootView:Panel(p:player));host=view;w.contentView=view
        }
    }
    @objc func show(){
        if !hidden {NSApp.activate(ignoringOtherApps:true)}
        w.makeKeyAndOrderFront(nil)
        focus()
    }
    @objc func focus(){
        if let field=early {w.makeFirstResponder(field);return}
        NotificationCenter.default.post(name:Notification.Name("FocusNeedle"),object:nil)
        (w.firstResponder as? NSTextView)?.selectAll(nil)
    }
    @objc func logout(){player.signOut();show()}
    /// A held key repeats. That is right for volume and wrong for anything that skips, starts or adds a song.
    var repeating:Bool {NSApp.currentEvent.map{$0.type == .keyDown && $0.isARepeat} ?? false}
    var listShown:Bool {player.ready && w.isVisible && w.attachedSheet==nil}
    @objc func toggle(){if !repeating {player.toggle()}}
    @objc func reload(){player.load(force:true)}
    @objc func skipNext(){if !repeating {player.send("next")}}
    @objc func skipPrevious(){if !repeating {player.send("previous")}}
    @objc func louder(){player.nudgeVolume(10)}
    @objc func quieter(){player.nudgeVolume(-10)}
    @objc func addSelected(){if !repeating && player.canQueue(player.selected) {player.send("add",player.rows[player.selected].key)}}
    @objc func goBack(){player.history(-1)}
    @objc func goForward(){player.history(1)}
    @objc func openPage(_ item:NSMenuItem){if let page=item.representedObject as? String {player.navigate(page)}}
    func validateMenuItem(_ item:NSMenuItem)->Bool {
        switch item.action {
        case #selector(addSelected):return listShown && player.canQueue(player.selected)
        case #selector(goBack):return listShown && !player.back.isEmpty
        case #selector(goForward):return listShown && !player.forwardStack.isEmpty
        case #selector(toggle),#selector(reload),#selector(skipNext),#selector(skipPrevious),#selector(louder),#selector(quieter),#selector(toggleSidebar):return player.ready
        case #selector(openPage(_:)):return listShown
        default:return true
        }
    }
    @objc func toggleSidebar(){player.slim.toggle()}
    @objc func toggleMini(){player.mini.toggle()}
    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows flag:Bool)->Bool {show();return true}
    func applicationShouldTerminate(_ sender:NSApplication)->NSApplication.TerminateReply {
        guard !player.mock && player.web.refreshingNow else{return .terminateNow}
        player.web.finish{sender.reply(toApplicationShouldTerminate:true)}
        return .terminateLater
    }
    func applicationWillTerminate(_ notification:Notification){player.stop()}
    func windowShouldClose(_ sender:NSWindow)->Bool {sender.orderOut(nil);return false}
    func applicationDidFinishLaunching(_ notification:Notification){
        signal(SIGPIPE,SIG_IGN)
        umask(0o077)
        player.mock=testing || bench
        if early != nil && !player.mock {player.start()}
        let bar=NSMenu()
        func menu(_ name:String)->NSMenu {
            let item=bar.addItem(withTitle:name,action:nil,keyEquivalent:"")
            let sub=NSMenu(title:name);item.submenu=sub;return sub
        }
        let main=menu("Faster Spotify")
        main.addItem(withTitle:"Show Faster Spotify",action:#selector(show),keyEquivalent:"0")
        main.addItem(withTitle:"Sign Out",action:#selector(logout),keyEquivalent:"")
        main.addItem(.separator())
        main.addItem(withTitle:"Hide Faster Spotify",action:#selector(NSApplication.hide(_:)),keyEquivalent:"h")
        main.addItem(withTitle:"Quit Faster Spotify",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
        let edit=menu("Edit")
        for (n,a,k) in [("Undo","undo:","z"),("Cut","cut:","x"),("Copy","copy:","c"),("Paste","paste:","v"),("Select All","selectAll:","a"),("Search","focus","k")] {
            edit.addItem(withTitle:n,action:NSSelectorFromString(a),keyEquivalent:k)
        }
        let playback=menu("Playback")
        func add(_ m:NSMenu,_ title:String,_ action:Selector,_ key:Int,_ flags:NSEvent.ModifierFlags=[.command,.control]){
            m.addItem(withTitle:title,action:action,keyEquivalent:String(UnicodeScalar(key)!)).keyEquivalentModifierMask=flags
        }
        playback.addItem(withTitle:"Play or Pause",action:#selector(toggle),keyEquivalent:"p")
        add(playback,"Next",#selector(skipNext),NSRightArrowFunctionKey)
        add(playback,"Previous",#selector(skipPrevious),NSLeftArrowFunctionKey)
        add(playback,"Volume Up",#selector(louder),NSUpArrowFunctionKey)
        add(playback,"Volume Down",#selector(quieter),NSDownArrowFunctionKey)
        add(playback,"Add Selected Song to Queue",#selector(addSelected),13,.command)
        playback.addItem(.separator())
        playback.addItem(withTitle:"Reload List",action:#selector(reload),keyEquivalent:"r")
        let go=menu("Go")
        go.addItem(withTitle:"Back",action:#selector(goBack),keyEquivalent:"[")
        go.addItem(withTitle:"Forward",action:#selector(goForward),keyEquivalent:"]")
        go.addItem(.separator())
        for (i,(title,page)) in [("Recently Played","recent"),("Liked Songs","liked"),("Playlists","lists")].enumerated() {
            go.addItem(withTitle:title,action:#selector(openPage(_:)),keyEquivalent:String(i+1)).representedObject=page
        }
        let windows=menu("Window")
        windows.addItem(withTitle:"Close",action:#selector(NSWindow.performClose(_:)),keyEquivalent:"w")
        let library=windows.addItem(withTitle:"Open or Close Library",action:#selector(toggleSidebar),keyEquivalent:"s")
        library.keyEquivalentModifierMask=[.command,.control]
        windows.addItem(withTitle:"Show or Hide Mini Player",action:#selector(toggleMini),keyEquivalent:"M")
        NSApp.mainMenu=bar
        if !player.mock {
            status=NSStatusBar.system.statusItem(withLength:NSStatusItem.squareLength)
            status.button?.image=NSImage(systemSymbolName:"record.circle",accessibilityDescription:"Show Faster Spotify")
            status.button?.action=#selector(show);status.button?.target=self
            status.button?.toolTip="Faster Spotify   ⌥ Space"
            var eventType=EventTypeSpec(eventClass:OSType(kEventClassKeyboard),eventKind:UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(),{_,_,_ in delegate.show();return noErr},1,&eventType,nil,nil)
            RegisterEventHotKey(UInt32(kVK_Space),UInt32(optionKey),EventHotKeyID(signature:0x4E454544,id:1),GetApplicationEventTarget(),0,&shortcut)
        }
        NSEvent.addLocalMonitorForEvents(matching:.keyDown){ e in
            guard self.w.isKeyWindow else{return e}
            // Accents and Chinese, Japanese or Korean input use these keys to pick a candidate.
            if (self.w.firstResponder as? NSTextView)?.hasMarkedText()==true {return e}
            if e.keyCode==53 {self.w.orderOut(nil);return nil}
            guard player.ready else{return e}
            if e.modifierFlags.contains(.command) && e.keyCode==40 {self.focus();return nil}
            let typing=self.w.firstResponder is NSTextView
            let control=NSApp.isFullKeyboardAccessEnabled && !typing && self.w.firstResponder !== self.w
            switch keyAction(e.keyCode,e.modifierFlags,typing:typing,emptySearch:player.query.isEmpty,control:control) {
            case .up:player.selected=max(0,min(player.rows.count-1,player.selected-1))
            case .down:player.selected=max(0,min(player.rows.count-1,player.selected+1))
            case .open:if !e.isARepeat {player.enter()}
            case .toggle:if !e.isARepeat {player.toggle()}
            case .none:return e
            }
            return nil
        }
        if !bench {mini=Mini(player)}
        if early==nil {show()} else if !hidden {NSApp.activate(ignoringOtherApps:true)}
        if soaking {soak();return}
        if benchingUI {benchUI();return}
        if testing {test(host!);return}
        if bench {
            DispatchQueue.main.async {
                precondition(self.w.firstResponder is NSTextView)
                self.early!.stringValue="sample search"
                self.enqueue(self.early!)
                player.transport={_ in}
                player.receive(["event":"ready"])
                precondition(player.query=="sample search" && player.playAfterSearch)
                self.w.displayIfNeeded()
                print("library shell",Int((ProcessInfo.processInfo.systemUptime-startTime)*1000))
                self.w.orderOut(nil)
                DispatchQueue.main.asyncAfter(deadline:.now()+0.4){
                    let t=ProcessInfo.processInfo.systemUptime
                    self.show()
                    self.w.displayIfNeeded()
                    print("reopen",Int((ProcessInfo.processInfo.systemUptime-t)*1000))
                    fflush(stdout)
                    NSApp.terminate(nil)
                }
            }
            return
        }
        player.media()
    }
}
if engineTest {runEngineTest()}
if webTest {runWebTest()}
let delegate=Delegate()
let app=NSApplication.shared
if hidden {
    // A killed test must not bring up macOS's "reopen windows?" question next time.
    var domain=UserDefaults.standard.volatileDomain(forName:UserDefaults.argumentDomain)
    domain["ApplePersistenceIgnoreState"]=true
    UserDefaults.standard.setVolatileDomain(domain,forName:UserDefaults.argumentDomain)
}
app.setActivationPolicy(bench ? .prohibited:hidden ? .accessory:.regular)
app.delegate=delegate
delegate.firstWindow()
app.run()
