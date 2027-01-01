import SwiftUI
import AppKit
/// The command palette, in the real window with a pretend library. Hidden. Reports every failure.
func testPalette(_ p:Player,_ songs:[Object]){
    var bad=0,sent=[String]()
    func want(_ ok:Bool,_ why:String,_ got:@autoclosure ()->Any=""){if ok {print("ok",why)} else {bad+=1;print("FAIL",why,"-",got())}}
    let old=p.transport,rows=p.library.rows,w=delegate.w!,bar=NSApp.mainMenu!,settle={(t:Double) in RunLoop.main.run(until:Date()+t)}
    p.transport={
        let m=try! JSONSerialization.jsonObject(with:$0) as! Object,op=m["op"] as! String
        sent.append(op+" "+(m["value"] as! String));p.receive(["id":m["id"]!,"data":op=="saved" ? ["saved":songs.map{_ in false}] as Object:songs])
    }
    func list(_ names:[String],_ id:String,_ kind:String)->[Song] {names.enumerated().compactMap{Song(["id":"\(id)\($0)","name":$1,"kind":kind,"owner":["Ann"]])}}
    func library(_ n:Int){p.library.rows=["lists":list(["Gym","Café Mornings","Shuffle Party"]+(3..<max(3,n)).map{"Playlist number \($0)"},"p","playlist"),"albums":list(["After Hours","Gymnopédies"],"a","album")]}
    func open(){
        NSApp.postEvent(NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[.command,.shift],timestamp:0,windowNumber:w.windowNumber,context:nil,characters:"P",charactersIgnoringModifiers:"P",isARepeat:false,keyCode:35)!,atStart:true)
        _=bar.performKeyEquivalent(with:NSApp.nextEvent(matching:.keyDown,until:Date()+1,inMode:.default,dequeue:true)!)
    }
    func type(_ s:String){guard let q=Palette.open else{return};q.field.stringValue=s;q.controlTextDidChange(Notification(name:NSControl.textDidChangeNotification))}
    func press(_ s:Selector){if let q=Palette.open {_=q.control(q.field,textView:NSTextView(),doCommandBy:s)}}
    func names()->[String] {Palette.open?.shown.map{$0.title} ?? []}
    let down=#selector(NSResponder.moveDown(_:)),up=#selector(NSResponder.moveUp(_:)),enter=#selector(NSResponder.insertNewline(_:))
    p.query="";p.navigate("recent");p.selected=1;p.receive(["event":"state","data":["item":songs[1],"is_playing":true,"progress_ms":50000] as Object]);library(3);w.makeFirstResponder(nil);p.canEdit=true;_=p.edit;settle(0.2)
    want(Set(keyLines().flatMap{$0.lines.map{$0.sign}}).isSuperset(of:["⌘D","⇧⌘D","⌘⌫","⇧⌘R"]),"the shortcuts window has the Song menu too",keyLines())

    open();want(Palette.open?.isVisible==true && Palette.open?.alphaValue==0,"⇧⌘P opens it, hidden in tests");let q=Palette.open
    // What the menus themselves say can be done now
    choosing=true;var menus=[String]();for m in bar.items.compactMap({$0.submenu}) {m.update();menus+=m.items.filter{ours($0) && $0.isEnabled && !$0.isHidden && $0.submenu==nil && $0.action != #selector(Delegate.togglePalette)}.map{$0.title}};choosing=false
    want(menus.count>25 && Set(menus).isSubset(of:Set(names())),"it has every menu command",Set(menus).subtracting(names()))
    want(["Next","Shuffle","Like Selected Song","15 Minutes","Quit Faster Spotify"].allSatisfy(names().contains),"also from the Song menu and submenus",names())
    want(["Gym","Café Mornings","Shuffle Party","After Hours","Gymnopédies"].allSatisfy(names().contains),"and every loaded playlist and album",names())
    want(Set(q?.shown.map{$0.title+"|"+$0.detail} ?? []).count==q?.shown.count && !names().contains("Command Palette") && !names().contains{$0.contains("Emoji") || $0=="Paste"},"nothing twice, and nothing that means nothing here",names())
    want(!names().contains("Turn Off") && !names().contains("Forward"),"what can't be done now is left out")
    want(q?.shown.first{$0.title=="Next"}?.sign=="⌃⌘→","it shows the keys")
    if let v=q?.contentView {
        settle(0.2);let rep=v.bitmapImageRepForCachingDisplay(in:v.bounds)!;v.cacheDisplay(in:v.bounds,to:rep)
        try! rep.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:FileManager.default.currentDirectoryPath+"/palette.png"))
    }
    // Finding
    type("shuf");want(names()==["Shuffle","Shuffle Party"],"typing filters",names())
    type("cafe");want(names().first=="Café Mornings","accents don't matter",names());type("MORN caf");want(names().first=="Café Mornings","nor order or capitals",names())
    type("gym");want(names().prefix(2)==["Gym","Gymnopédies"],"the playlist before the album",names());type("ymno");want(names()==["Gymnopédies"],"inside a word too",names())
    type("up");want(names().first=="Volume Up","the start of a word before its middle",names())
    type("zzz");want(names().isEmpty && q?.empty.isHidden==false,"says when nothing is found");press(enter);want(Palette.open != nil,"and Return does nothing then")
    type("");want(names().count==q?.numberOfRows(in:q!.table) && q?.empty.isHidden==true && q?.table.selectedRow==0,"all again")
    press(up);want(q?.table.selectedRow==0,"up stops at the top");press(down);press(down);press(up);want(q?.table.selectedRow==1,"arrows move",q?.table.selectedRow as Any)
    // Doing
    sent=[];type("next");press(enter);want(sent==["next "] && Palette.open==nil && q?.isVisible==false,"Return does it and closes",sent)
    open();type("gym");sent=[];press(enter);want(p.section=="playlist" && p.playlist?.title=="Gym" && sent.contains("playlist p0:0"),"opens a playlist",(p.section,sent))
    open();type("gym");press(down);sent=[];press(enter);want(p.section=="album" && p.playlist?.title=="Gymnopédies","opens an album",(p.section,sent))
    p.history(-1);want(p.section=="playlist","and Back returns");p.navigate("recent");p.selected=1
    open();press(#selector(NSResponder.cancelOperation(_:)));want(Palette.open==nil,"Escape closes it");open();open();want(Palette.open==nil,"⇧⌘P again too")
    open();Palette.open?.resignKey();want(q != nil && Palette.open==nil,"so does a click elsewhere")
    open();type("30 min");press(enter);want(sleeper.plan == .minutes(30),"a submenu's command works",sleeper.plan);sleeper.set(.off)
    // The menus change while it is open
    open();type("add selected song to q");let row=names();p.rows=[];sent=[];press(enter);want(!row.isEmpty && sent.isEmpty,"a command that stopped making sense does nothing",(row,sent));p.navigate("recent")
    // From a half-typed search
    delegate.focus();settle(0.3);(w.firstResponder as? NSTextView)?.insertText("slow",replacementRange:NSRange(location:NSNotFound,length:0));settle(0.4)
    want(p.query=="slow" && delegate.typing,"typing in search",p.query)
    open();want(names().contains("Next"),"opens while typing, with every command");type("next");sent=[];press(enter);want(sent==["next "],"and does it",sent)
    entered=nil;w.makeFirstResponder(nil);p.search("");p.navigate("recent");settle(0.1)
    // ⌘K stays search; keys for the main window rest under the palette
    open();let next=bar.items.flatMap{$0.submenu?.items ?? []}.first{$0.title=="Next"}!
    NSApp.postEvent(NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[.command,.control,.function,.numericPad],timestamp:0,windowNumber:w.windowNumber,context:nil,characters:next.keyEquivalent,charactersIgnoringModifiers:next.keyEquivalent,isARepeat:false,keyCode:124)!,atStart:true)
    sent=[];_=bar.performKeyEquivalent(with:NSApp.nextEvent(matching:.keyDown,until:Date()+1,inMode:.default,dequeue:true)!);want(sent.isEmpty,"other keys rest while it is open",sent);Palette.open?.close()
    want(bar.items.flatMap{$0.submenu?.items ?? []}.contains{$0.action==#selector(Delegate.focus) && keySign($0)=="⌘K"},"⌘K is still search")
    p.askID=true;open();want(!names().contains("Gym") && !names().contains("Liked Songs") && names().contains("Next"),"no page behind the client ID screen",names());Palette.open?.close();p.askID=false
    p.ready=false;open();want(names().contains("Quit Faster Spotify") && !names().contains("Next") && !names().contains("Gym"),"signed out: only what works",names());Palette.open?.close();p.ready=true
    // The Mac goes from dark to light while it is open
    open();func ground(_ n:NSAppearance.Name)->[CGColor?] {let q=Palette.open;q?.appearance=NSAppearance(named:n);settle(0.1);return [q?.contentView?.layer?.backgroundColor,q?.contentView?.layer?.borderColor]}
    func right(_ n:NSAppearance.Name)->[CGColor?] {var c=[CGColor?]();NSAppearance(named:n)!.performAsCurrentDrawingAppearance{c=[NSColor(Ink.panel).cgColor,NSColor(Ink.outline).cgColor]};return c}
    for n in [NSAppearance.Name.darkAqua,.aqua,.darkAqua] {let g=ground(n);want(g==right(n) && right(.aqua) != right(.darkAqua),"its ground follows "+n.rawValue,g)};Palette.open?.close()
    // Speed
    library(500);var opens=[Double](),most=0,types=[Double](),now={Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID))/1e9}   // its own time, whatever else the Mac is doing
    for _ in 0..<9 {
        var t=now();open();Palette.open?.displayIfNeeded();CATransaction.flush();opens.append((now()-t)*1000);most=names().count
        t=now();type("number 4");Palette.open?.displayIfNeeded();CATransaction.flush();types.append((now()-t)*1000);Palette.open?.close()
    }
    print("PALETTE",delegate.choices().count,"rows, opens in",opens.map{Int($0)},"ms, a letter",types.map{Int($0)},"ms")
    want(most>520 && opens.sorted()[4]<60 && types.sorted()[4]<30,"instant with 500 playlists",(opens,types))
    want(NSApp.windows.allSatisfy{$0.alphaValue==0 || !$0.isVisible} && !NSApp.isActive,"nothing was shown by the palette")
    p.canEdit=false;p.library.rows=rows;p.transport=old
    check(bad==0,"\(bad) palette checks")
}
