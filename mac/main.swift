import SwiftUI
import AppKit
import Carbon
import Darwin

let startTime=ProcessInfo.processInfo.systemUptime
let engineTest=CommandLine.arguments.contains("--engine-test")
let webTest=CommandLine.arguments.contains("--web-test")
let langTest=CommandLine.arguments.contains("--lang-test")   // English unless -AppleLanguages "(de)" follows
let soundTest=CommandLine.arguments.contains("--sound-test")
let milkTest=CommandLine.arguments.contains("--milk-test")
let benchingUI=CommandLine.arguments.contains("--bench-ui")
let benchingFiles=CommandLine.arguments.contains("--bench-files")
let soaking=CommandLine.arguments.contains("--soak")
let lyricsTest=CommandLine.arguments.contains("--lyrics-test")
let skinTest=CommandLine.arguments.contains("--skin-test")
let benchingSort=CommandLine.arguments.contains("--bench-sort")
let testing=CommandLine.arguments.contains("--test") || soaking || benchingUI || benchingFiles || benchingSort || lyricsTest || skinTest || langTest
let loginBench=CommandLine.arguments.contains("--bench-login")   // the same without a saved sign-in
let bench=CommandLine.arguments.contains("--bench") || loginBench
// A test script with a flag this build does not know must not open the real app on someone's screen.
if let odd=CommandLine.arguments.dropFirst().first(where:{$0.hasPrefix("--") && !["--engine-test","--web-test","--bench-ui","--bench-files","--bench-sort","--soak","--test","--bench","--bench-login","--visible","--hold","--real","--lyrics-test","--skin-test","--sound-test","--milk-test","--lang-test","--start-hidden"].contains($0)}) {
    write(2,"Unknown option \(odd)\n",odd.utf8.count+16);exit(2)
}
/// Test and benchmark runs never show a window, a Dock icon or a prompt, and never take focus. --visible turns that off.
let hidden=(testing || bench || engineTest || webTest || soundTest || milkTest) && !CommandLine.arguments.contains("--visible")
// A failed check in a hidden run must not put a "quit unexpectedly" notice on the screen.
if hidden {for s in [SIGTRAP,SIGABRT,SIGILL,SIGSEGV,SIGBUS] {signal(s){_ in write(2,"FAIL stopped at a failed check\n",31);_exit(1)}}}
if (testing || hidden) && !CommandLine.arguments.contains("-AppleLanguages") {speakEnglish()}
func conceal(_ w:NSWindow){
    guard hidden else{return}
    w.alphaValue=0;w.ignoresMouseEvents=true;w.isRestorable=false
    w.collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary]   // or the accessibility checks lose it when the user changes desktops
}
/// On until the listener turns them off. The equalizer starts flat, so macOS asks about sound only when it, or the visualizer, is used.
let fromTheStart:[String:Any]=["lyrics":true,"lyricsKeep":true,"soundOn":true,"visualOK":true]
let player=Player()
enum KeyAction:Equatable {case up,down,open,toggle,hide,none}
/// What a plain key press does in the main window. `control`: keyboard navigation is on and something other than text has focus,
/// so Return and Space belong to it. Arrows always move through the list.
func keyAction(_ code:UInt16,_ flags:NSEvent.ModifierFlags,typing:Bool,emptySearch:Bool,control:Bool)->KeyAction {
    guard flags.intersection([.command,.option,.control]).isEmpty else{return .none}
    let does=plainKey(code)
    switch does {
    case .open:return control ? .none:does
    case .toggle:return control || (typing && !emptySearch) ? .none:does
    default:return does
    }
}
var shortcut:EventHotKeyRef?
final class Delegate:NSObject,NSApplicationDelegate,NSWindowDelegate,NSMenuItemValidation {
    var w:NSWindow!
    var mini:Mini?
    var island:Island?   // only while it is turned on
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
        player.mock=testing || bench
        w=NSWindow(contentRect:NSRect(x:0,y:0,width:910,height:618),styleMask:[.titled,.closable,.miniaturizable,.resizable,.fullSizeContentView],backing:.buffered,defer:false)
        w.title="Faster Spotify";w.titleVisibility = .hidden;w.titlebarAppearsTransparent=true
        w.backgroundColor=Ink.base.ns
        w.delegate=self;w.center();conceal(w)
        if !testing && !bench {w.setFrameAutosaveName("NeedleMain")}
        w.animationBehavior = .none
        if (bench && !loginBench) || (!testing && !bench && UserDefaults.standard.bool(forKey:"connected")) {
            let canvas=w.contentView!
            let field=NSTextField(frame:NSRect(x:sideWidth+searchInset,y:canvas.bounds.height-(barHeight+34)/2,width:min(searchWidth,canvas.bounds.width-sideWidth-searchInset-Size.page),height:34))
            field.autoresizingMask=[.minYMargin]
            field.placeholderString=tr("What do you want to play?")
            field.font = .systemFont(ofSize:14)
            field.bezelStyle = .roundedBezel
            field.target=self;field.action=#selector(enqueue(_:))
            canvas.addSubview(field);early=field
            let label=NSTextField(labelWithString:"Faster Spotify    ·    "+tr("Connecting…"))
            label.textColor = .secondaryLabelColor;label.alignment = .center
            label.frame=NSRect(x:0,y:canvas.bounds.height-96,width:canvas.bounds.width,height:24)
            label.autoresizingMask=[.width,.minYMargin];canvas.addSubview(label)
            player.startup={ [weak self] ready in self?.restorePanel(ready) ?? false }
            firstFrame(field)
        }else{
            w.contentView=NSHostingView(rootView:FirstLook(p:player));firstFrame()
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
    @objc func signAgain(){show();player.signAgain()}
    @objc func logout(){player.signOut();show()}
    /// A held key repeats. That is right for volume and wrong for anything that skips, starts or adds a song.
    var repeating:Bool {NSApp.currentEvent.map{$0.type == .keyDown && $0.isARepeat} ?? false}
    var listShown:Bool {player.ready && !player.askID && w.isVisible && w.attachedSheet==nil}
    @objc func toggle(){if !repeating {player.toggle()}}
    @objc func reload(){player.edit?.forgetLikes();if filePages.contains(player.section) {player.files.scan(true)};player.load(force:true)}
    @objc func skipNext(){if !repeating {player.send("next")}}
    @objc func skipPrevious(){if !repeating {player.send("previous")}}
    @objc func louder(){player.nudgeVolume(10)}
    @objc func quieter(){player.nudgeVolume(-10)}
    private var aim:Song?   // what the menu was opened on: the selection can pass to another song meanwhile
    @objc func addSelected(){if player.picks.many {if !repeating {player.picks.queue()};return};let s=aim ?? (player.canQueue(player.selected) ? player.picked:nil);aim=nil;if !repeating,player.ready,let s,s.queues {player.send("add",s.entry)}}
    @objc func goBack(){player.history(-1)}
    @objc func goForward(){player.history(1)}
    @objc func goArtist(){if let page=player.picked?.known.first {player.open(page)}}
    @objc func goAlbum(){if let page=player.picked?.record {player.open(page)}}
    @objc func openPage(_ item:NSMenuItem){if let page=item.representedObject as? String {player.navigate(page)}}
    func validateMenuItem(_ item:NSMenuItem)->Bool {
        if let ok=checkView(item) ?? checkLists(item) ?? checkKey(item) {return ok}
        switch item.action {
        case #selector(addSelected):let ok=listShown && player.canQueue(player.selected);aim=ok ? player.picked:nil;return ok
        case #selector(goBack):return listShown && !player.back.isEmpty
        case #selector(goForward):return listShown && !player.forwardStack.isEmpty
        case #selector(toggle),#selector(reload),#selector(skipNext),#selector(skipPrevious),#selector(louder),#selector(quieter),#selector(toggleSidebar):return player.ready
        case #selector(openPage(_:)):return listShown
        case #selector(goArtist):return listShown && player.picked?.known.isEmpty==false
        case #selector(goAlbum):return listShown && player.picked?.record != nil
        #if LYRICS
        case #selector(toggleLyrics),#selector(toggleFull):return listShown
        #endif
        #if SOUND
        case #selector(toggleVisual):return listShown
        #endif
        case #selector(signAgain):item.isHidden=player.mock ? !player.offerEdit:!player.ready || !player.web.editing || player.canEdit;return true
        default:return true
        }
    }
    @objc func toggleSidebar(){player.slim.toggle()}
    @objc func toggleMini(){player.mini.toggle()}
#if SOUND
    @objc func toggleSound(){Sound.toggle()}
#endif
    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows flag:Bool)->Bool {show();return true}
    func applicationShouldTerminate(_ sender:NSApplication)->NSApplication.TerminateReply {
        guard !player.mock && (player.web.refreshingNow || player.edit?.saving==true) else{return .terminateNow}
        // A change shown as done but not sent yet gets a moment too.
        func wait(_ left:Int){
            if left>0 && player.edit?.saving==true {DispatchQueue.main.asyncAfter(deadline:.now()+0.1){wait(left-1)};return}
            player.web.finish{sender.reply(toApplicationShouldTerminate:true)}
        }
        wait(40)
        return .terminateLater
    }
    func applicationWillTerminate(_ notification:Notification){remote.stop();player.stop()}
    func windowShouldClose(_ sender:NSWindow)->Bool {sender.orderOut(nil);return false}
    func applicationDidFinishLaunching(_ notification:Notification){
        signal(SIGPIPE,SIG_IGN)
        umask(0o077)
        // An open dialog must not keep the app from quitting, by the menu, by an update or when the Mac shuts down.
        NotificationCenter.default.addObserver(forName:NSWindow.willBeginSheetNotification,object:nil,queue:.main){n in
            let w=n.object as? NSWindow;RunLoop.main.perform(inModes:[.common]){w?.sheets.forEach{$0.preventsApplicationTerminationWhenModal=false}}
        }
        fullPanel()
        if early != nil && !player.mock {player.start()}
        let bar=NSMenu()
        func menu(_ name:String)->NSMenu {
            let item=bar.addItem(withTitle:name,action:nil,keyEquivalent:"")
            let sub=NSMenu(title:name);item.submenu=sub;return sub
        }
        let main=menu("Faster Spotify")
        main.addItem(withTitle:"Show Faster Spotify",action:#selector(show),keyEquivalent:"0")
        main.addItem(withTitle:Player.again,action:#selector(signAgain),keyEquivalent:"").isHidden=true
        main.addItem(withTitle:"Sign Out",action:#selector(logout),keyEquivalent:"")
        main.addItem(.separator())
        main.addItem(withTitle:"Settings…",action:#selector(openSettings),keyEquivalent:",")
        main.addItem(.separator())
        main.addItem(withTitle:"Hide Faster Spotify",action:#selector(NSApplication.hide(_:)),keyEquivalent:"h")
        main.addItem(withTitle:"Quit Faster Spotify",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
        let edit=menu("Edit")
        for (n,a,k) in [("Undo","undo:","z"),("Redo","redo:","Z"),("Cut","cut:","x"),("Copy","copy:","c"),("Paste","paste:","v"),("Select All","selectAll:","a"),("Search","focus","k")] {
            edit.addItem(withTitle:n,action:NSSelectorFromString(a),keyEquivalent:k)
        }
        player.order.addMenu(edit)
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
#if SOUND
        playback.addItem(withTitle:"Equalizer and Visualizer",action:#selector(toggleSound),keyEquivalent:"e").keyEquivalentModifierMask=[.command,.option]
#endif
        playback.addItem(withTitle:"Reload List",action:#selector(reload),keyEquivalent:"r")
        let go=menu("Go")
        go.addItem(withTitle:"Back",action:#selector(goBack),keyEquivalent:"[")
        go.addItem(withTitle:"Forward",action:#selector(goForward),keyEquivalent:"]")
        go.addItem(.separator())
        for (page,key) in [("home","5"),("recent","1"),("liked","2"),("albums","4"),("lists","3"),("shows","6"),("files","7")] {   // 1 to 3 are older than the rest
            go.addItem(withTitle:place(page).title,action:#selector(openPage(_:)),keyEquivalent:key).representedObject=page
        }
        go.addItem(.separator())
        add(go,"Artist of Selected Song",#selector(goArtist),97,[.command,.option])
        add(go,"Album of Selected Song",#selector(goAlbum),98,[.command,.option])
        let windows=menu("Window")
        windows.addItem(withTitle:"Close",action:#selector(NSWindow.performClose(_:)),keyEquivalent:"w")
        let library=windows.addItem(withTitle:"Open or Close Library",action:#selector(toggleSidebar),keyEquivalent:"s")
        library.keyEquivalentModifierMask=[.command,.control]
        windows.addItem(withTitle:"Show or Hide Mini Player",action:#selector(toggleMini),keyEquivalent:"M")
        windows.addItem(withTitle:"Show or Hide Island Player",action:#selector(toggleIsland),keyEquivalent:"I")
        #if LYRICS
        windows.addItem(withTitle:"Show or Hide Lyrics",action:#selector(toggleLyrics),keyEquivalent:"l")
        windows.addItem(withTitle:"Full-Screen Lyrics",action:#selector(toggleFull),keyEquivalent:"L")
        #endif
        #if SOUND
        windows.addItem(withTitle:"Open or Close Visualizer",action:#selector(toggleVisual),keyEquivalent:"E")
        #endif
        addKeys(bar);addLook(bar);addLists(bar)
        #if SKINS
        addSkins(bar)
        #endif
        translate(bar)
        NSApp.mainMenu=bar
        if !player.mock {
            var eventType=EventTypeSpec(eventClass:OSType(kEventClassKeyboard),eventKind:UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(),{_,_,_ in delegate.show();return noErr},1,&eventType,nil,nil)
            RegisterEventHotKey(summon.code,summon.flags,EventHotKeyID(signature:0x4E454544,id:1),GetApplicationEventTarget(),0,&shortcut)
        }
        NSEvent.addLocalMonitorForEvents(matching:.keyDown){ e in
            guard self.w.isKeyWindow else{return e}
            #if LYRICS
            if full.key(e) {return nil}
            #endif
            #if SOUND
            if visual.key(e) {return nil}
            #endif
            // Accents and Chinese, Japanese or Korean input use these keys to pick a candidate.
            if (self.w.firstResponder as? NSTextView)?.hasMarkedText()==true {return e}
            if player.edit?.deleteText(e,self.w.firstResponder)==true {return nil}
            if player.edit?.renaming==true && self.w.firstResponder is NSTextView {   // the name field keeps its keys
                guard e.keyCode==53 else{return e}
                player.edit?.stopRename();return nil
            }
            if player.ready && player.askID {   // the client ID screen covers the list, so no key may reach it
                if e.keyCode==53 {player.keepID();return nil}
                return e
            }
            if player.bigCover != nil,e.keyCode==53 {player.bigCover=nil;return nil}
            if player.order.key(e) || player.picks.key(e) {return nil}
            if plainKey(e.keyCode) == .hide {self.w.orderOut(nil);return nil}
            guard player.ready else{return e}
            if self.letter(e) {return nil}
            if e.modifierFlags.contains(.command) && e.keyCode==40 {self.focus();return nil}
            let typing=self.w.firstResponder is NSTextView
            if let text=self.w.firstResponder as? NSTextView,text.string != player.query {return e}   // some other field, such as a name
            if [123,124].contains(e.keyCode),!typing || player.query.isEmpty,e.modifierFlags.intersection([.command,.option,.control,.shift]).isEmpty,
               player.move(e.keyCode==123 ? -1:1,0) {return nil}
            let control=NSApp.isFullKeyboardAccessEnabled && !typing && self.w.firstResponder !== self.w
            switch keyAction(e.keyCode,e.modifierFlags,typing:typing,emptySearch:player.query.isEmpty,control:control) {
            case .up:_=player.move(0,-1)
            case .down:_=player.move(0,1)
            case .open:if !e.isARepeat {entered=player.query;player.enter()}
            case .toggle:if !e.isARepeat {player.toggle()}
            case .hide,.none:return e
            }
            return nil
        }
        if !bench || loginBench {mini=Mini(player)}
        if startsHidden {} else if early==nil {show()} else if !hidden {NSApp.activate(ignoringOtherApps:true)}
        if soaking {soak();return}
        if benchingUI {benchUI();return}
        if benchingSort {benchSort(host!);return}
        if benchingFiles {Timer.scheduledTimer(withTimeInterval:0,repeats:false){_ in benchFiles()};return}
        #if LYRICS
        if lyricsTest {testLyrics(host!);return}
        #endif
        #if SKINS
        if skinTest {testSkins();return}
        #endif
        if langTest {testLang(host!);return}
        if testing {test(host!);return}
        if loginBench {finishLoginBench();return}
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
        desk.begin();remote.start();updates.begin()
        if player.island {showIsland(true)}   // no sooner: it needs the first song anyway
#if SOUND
        Sound.resume()
#endif
    }
}
if engineTest {runEngineTest()}
if webTest {runWebTest()}
#if SOUND
if soundTest {runSoundTest()}
#else
if soundTest {print("FAIL built without Sound");exit(1)}   // or it would start as the real app
#endif
#if MILK
if milkTest {runMilkTest()}
#else
if milkTest {print("FAIL built without MilkDrop");exit(1)}
#endif
if !hidden {UserDefaults.standard.register(defaults:fromTheStart)}
UserDefaults.standard.register(defaults:["NSInitialToolTipDelay":350])   // what an icon does, in milliseconds under the pointer: macOS waits well over a second
let delegate=Delegate()
let app=NSApplication.shared
Look.shared.apply()
if hidden {
    // A killed test must not bring up macOS's "reopen windows?" question next time.
    var domain=UserDefaults.standard.volatileDomain(forName:UserDefaults.argumentDomain)
    domain["ApplePersistenceIgnoreState"]=true
    UserDefaults.standard.setVolatileDomain(domain,forName:UserDefaults.argumentDomain)
}
app.setActivationPolicy(bench ? .prohibited:hidden || !desk.dock ? .accessory:.regular)
app.delegate=delegate
delegate.firstWindow()
app.run()
