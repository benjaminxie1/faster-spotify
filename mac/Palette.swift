import SwiftUI
import AppKit

// ⇧⌘P: every menu command and every loaded playlist and album in one list. AppKit, so that hundreds of rows cost nothing until they are seen.

struct Choice {
    let title:String,detail:String,sign:String,act:()->Void
    fileprivate let words:[Substring],text:String
    init(_ title:String,_ detail:String,_ sign:String="",_ act:@escaping ()->Void){
        self.title=title;self.detail=detail;self.sign=sign;self.act=act
        text=Self.plain(title+" "+detail);words=text.split{!$0.isLetter && !$0.isNumber}
    }
    static func plain(_ s:String)->String {s.folding(options:[.caseInsensitive,.diacriticInsensitive,.widthInsensitive],locale:nil).replacingOccurrences(of:"ı",with:"i")}   // Turkish: Karıştır is also "karistir"
    /// Lower is better: the name begins so, words begin so, the letters are somewhere. nil: no.
    func rank(_ typed:String,_ parts:[Substring])->Int? {
        if text.hasPrefix(typed) {return 0}
        guard parts.allSatisfy({text.contains($0)}) else{return nil}
        return parts.allSatisfy{p in words.contains{$0.hasPrefix(p)}} ? 1:2
    }
    static func find(_ typed:String,in all:[Choice])->[Choice] {
        let t=plain(typed).trimmingCharacters(in:.whitespaces),parts=t.split(separator:" ")
        if parts.isEmpty {return all}
        var found:[[Choice]]=[[],[],[]]
        for c in all {if let r=c.rank(t,parts) {found[r].append(c)}}
        return found.flatMap{$0}
    }
}
/// True while the palette asks the menus what can be done, so that a half-typed search does not switch their commands off.
var choosing=false
extension Delegate {
    /// Read from the menus and the library each time, so nothing is listed by hand. Commands that can't be used now are left out.
    func choices()->[Choice] {
        choosing=true;defer{choosing=false}
        var all=[Choice](),later=[Choice]()
        func walk(_ m:NSMenu,_ name:String,_ sub:Bool){
            if m.delegate != nil {m.delegate!.menuNeedsUpdate?(m)}
            m.update()
            for i in m.items where !i.isHidden && i.isEnabled {
                if let s=i.submenu {walk(s,i.title,true);continue}
                guard ours(i),i.action != #selector(togglePalette) else{continue}
                let c=Choice(i.title,name,i.keyEquivalent.isEmpty ? "":keySign(i)){
                    choosing=true;i.menu?.update();choosing=false   // it may have changed since
                    if i.isEnabled,let a=i.action {NSApp.sendAction(a,to:i.target,from:i)}
                }
                if sub && m.delegate != nil {later.append(c)} else {all.append(c)}   // one line for each playlist: after the playlists themselves
            }
        }
        for top in NSApp.mainMenu?.items ?? [] {if let m=top.submenu {walk(m,top.title,false)}}
        let named=Set(all.map{$0.title});later+=Settings.choices().filter{!named.contains($0.title)}
        guard player.ready && !player.askID else{return all+later}   // the client ID screen covers the pages
        for (op,kind,name) in [("lists","playlist","Playlist"),("albums","album","Album")] {
            for s in player.library.rows[op] ?? [] {
                all.append(Choice(s.title,tr(name)+(s.artist.isEmpty ? "":" • "+s.artist)){[self] in
                    if !w.isVisible {show()}
                    w.makeFirstResponder(nil);player.navigate(kind,s)
                })
            }
        }
        return all+later
    }
    @objc func togglePalette(){
        if repeating {return}
        if let open=Palette.open {open.close();return}
        guard w.attachedSheet==nil else{return}
        Palette(choices(),over:w).makeKeyAndOrderFront(nil)
    }
}
final class Palette:NSPanel,NSTextFieldDelegate,NSTableViewDataSource,NSTableViewDelegate {
    static var open:Palette?
    static let size=NSSize(width:560,height:424)
    let field=NSTextField(),table=NSTableView(),empty=NSTextField(labelWithString:tr("Nothing found"))
    private let all:[Choice],main:NSWindow
    private(set) var shown:[Choice]
    init(_ all:[Choice],over w:NSWindow){
        self.all=all;shown=all;main=w
        super.init(contentRect:NSRect(origin:.zero,size:Self.size),styleMask:[.borderless],backing:.buffered,defer:true)
        title=tr("Command Palette");isOpaque=false;backgroundColor = .clear;hasShadow=true
        isReleasedWhenClosed=false;animationBehavior = .none
        let back=Ground(frame:NSRect(origin:.zero,size:Self.size)),l=CALayer()
        l.cornerRadius=12;l.borderWidth=1
        back.layer=l;back.wantsLayer=true;contentView=back;back.paint()
        field.frame=NSRect(x:20,y:Self.size.height-40,width:Self.size.width-40,height:24)
        field.isBordered=false;field.drawsBackground=false;field.focusRingType = .none;field.font = .systemFont(ofSize:17);field.textColor=NSColor(Ink.text)
        field.placeholderString=tr("Go to a command, playlist or album");field.setAccessibilityLabel(field.placeholderString)
        field.cell?.isScrollable=true;field.delegate=self;back.addSubview(field)
        let line=NSBox(frame:NSRect(x:0,y:Self.size.height-54,width:Self.size.width,height:1));line.boxType = .custom;line.borderWidth=0;line.fillColor=NSColor(Ink.outline);back.addSubview(line)
        let column=NSTableColumn(identifier:.init("c"));column.width=Self.size.width-16;table.addTableColumn(column)
        table.headerView=nil;table.rowHeight=40;table.intercellSpacing = .zero;table.style = .plain;table.backgroundColor = .clear;table.refusesFirstResponder=true
        table.dataSource=self;table.delegate=self;table.target=self;table.action=#selector(clicked);table.setAccessibilityLabel(tr("Results"))
        let scroll=NSScrollView(frame:NSRect(x:8,y:4,width:Self.size.width-16,height:Self.size.height-62))
        scroll.drawsBackground=false;scroll.hasVerticalScroller=true;scroll.scrollerStyle = .overlay;scroll.documentView=table;back.addSubview(scroll)
        empty.frame=NSRect(x:0,y:Self.size.height-110,width:Self.size.width,height:20);empty.alignment = .center;empty.textColor=NSColor(Ink.second);empty.isHidden=true;back.addSubview(empty)
        conceal(self)
        setFrameOrigin(NSPoint(x:w.frame.midX-Self.size.width/2,y:w.frame.maxY-Self.size.height-70))
        initialFirstResponder=field;Self.open=self;select(0)
    }
    override var canBecomeKey:Bool {true}
    override func resignKey(){super.resignKey();close()}   // a click elsewhere puts it away
    override func performClose(_ sender:Any?){close()}
    override func cancelOperation(_ sender:Any?){close()}
    override func close(){guard Self.open===self else{return};Self.open=nil;super.close()}
    /// A layer does not follow light and dark by itself.
    private final class Ground:NSView {
        func paint(){effectiveAppearance.performAsCurrentDrawingAppearance{layer?.backgroundColor=NSColor(Ink.panel).cgColor;layer?.borderColor=NSColor(Ink.outline).cgColor}}
        override func viewDidChangeEffectiveAppearance(){super.viewDidChangeEffectiveAppearance();paint()}
    }
    private func select(_ i:Int){
        guard !shown.isEmpty else{return}
        let i=max(0,min(shown.count-1,i));table.selectRowIndexes([i],byExtendingSelection:false);table.scrollRowToVisible(i)
    }
    func controlTextDidChange(_ n:Notification){
        shown=Choice.find(field.stringValue,in:all);table.reloadData();empty.isHidden = !shown.isEmpty;select(0)
        say(shown.first.map{tr("%@, %lld found",$0.title,shown.count)} ?? tr("Nothing found"))
    }
    func control(_ c:NSControl,textView:NSTextView,doCommandBy s:Selector)->Bool {
        let step=[#selector(moveUp(_:)):-1,#selector(moveDown(_:)):1,#selector(pageUp(_:)):-8,#selector(pageDown(_:)):8,#selector(scrollPageUp(_:)):-8,#selector(scrollPageDown(_:)):8][s]
        if let step {select(table.selectedRow+step);if shown.indices.contains(table.selectedRow) {say(shown[table.selectedRow].title)};return true}
        if s==#selector(insertNewline(_:)) {choose(table.selectedRow);return true}
        if s==#selector(cancelOperation(_:)) {close();return true}
        return false
    }
    /// The keyboard stays in the field, so VoiceOver has to be told what the arrows reach.
    private func say(_ text:String){AccessibilityNotification.Announcement(text).post()}
    @objc private func clicked(){choose(table.clickedRow)}
    private func choose(_ i:Int){
        guard shown.indices.contains(i) else{return}
        let c=shown[i];close()
        if main.isVisible {main.makeKeyAndOrderFront(nil)}   // the command means the main window
        c.act()
    }
    func numberOfRows(in t:NSTableView)->Int {shown.count}
    func tableView(_ t:NSTableView,rowViewForRow i:Int)->NSTableRowView? {Row()}
    func tableView(_ t:NSTableView,viewFor c:NSTableColumn?,row i:Int)->NSView? {
        let v=t.makeView(withIdentifier:Cell.id,owner:nil) as? Cell ?? Cell();v.fill(shown[i]);return v
    }
    private final class Row:NSTableRowView {
        override var isEmphasized:Bool {get{false} set{}}
        override func drawSelection(in r:NSRect){NSColor(Ink.active).setFill();NSBezierPath(roundedRect:bounds.insetBy(dx:0,dy:1),xRadius:6,yRadius:6).fill()}
    }
    private final class Cell:NSTableCellView {
        static let id=NSUserInterfaceItemIdentifier("choice")
        let name=NSTextField(labelWithString:""),detail=NSTextField(labelWithString:""),sign=NSTextField(labelWithString:"")
        init(){
            super.init(frame:NSRect(x:0,y:0,width:Palette.size.width-16,height:40));identifier=Self.id
            for (l,size,weight,color) in [(name,14,NSFont.Weight.medium,Ink.text),(detail,12.5,.regular,Ink.second),(sign,13,.medium,Ink.second)] as [(NSTextField,CGFloat,NSFont.Weight,Color)] {
                l.font = .systemFont(ofSize:size,weight:weight);l.textColor=NSColor(color);l.lineBreakMode = .byTruncatingTail;addSubview(l)
            }
        }
        required init?(coder:NSCoder){nil}
        func fill(_ c:Choice){name.stringValue=c.title;detail.stringValue=c.detail;sign.stringValue=c.sign;needsLayout=true}
        override func layout(){
            super.layout()
            func put(_ l:NSTextField,_ x:CGFloat,_ w:CGFloat){let h=l.intrinsicContentSize.height;l.frame=NSRect(x:x,y:(bounds.height-h)/2,width:max(0,w),height:h)}
            let end=bounds.width-12,s=sign.stringValue.isEmpty ? 0:ceil(sign.intrinsicContentSize.width)+4,room=end-12-s-(s>0 ? 14:0)
            let n=min(ceil(name.intrinsicContentSize.width)+4,room*0.72)
            put(name,12,n);put(detail,12+n+8,room-n-8);put(sign,end-s,s)
        }
    }
}
