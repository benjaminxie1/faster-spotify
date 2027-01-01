// Adapted from Spotifast (src/ui/collection.rs: which columns a width has room for, and the three clicks on a heading), MIT, see THIRD_PARTY.md.
import SwiftUI
import AppKit
import Combine

// Sorting and searching a whole playlist or Liked Songs. Both need every song, so the pages are read behind the list,
// two at a time and through the same limits as any other request. Until then pages of 50 stay as they are.

/// Titles, artists and albums in one block of memory, without capitals and accents: sorting and searching only compare bytes.
struct Folded {
    private var bytes=[UInt8](), starts:[Int32]=[0], seconds=[Int32](), added=[Int]()
    var count:Int {seconds.count}
    static func fold(_ text:String,into out:inout [UInt8]){
        var text=text
        let plain=text.withUTF8{u->Bool in
            guard u.allSatisfy({$0<128}) else{return false}
            for b in u {out.append(b>=65 && b<=90 ? b+32:b)}
            return true
        }
        if !plain {out.append(contentsOf:text.folding(options:[.caseInsensitive,.diacriticInsensitive,.widthInsensitive],locale:nil).replacingOccurrences(of:"’",with:"'").utf8)}
    }
    mutating func add(_ songs:some Sequence<Song>){
        for s in songs {
            for t in [s.title,s.artist,s.album] {Self.fold(t,into:&bytes);bytes.append(10);starts.append(Int32(bytes.count))}   // the line end keeps a search inside one field
            seconds.append(Int32(clamping:s.seconds));added.append(s.added)
        }
    }
    func total(_ ids:[Int32])->Int {ids.reduce(0){$0+Int(seconds[Int($1)])}}
    /// Songs with every word somewhere in the title, artist or album, in the list's order.
    func matches(_ text:String)->[Int32] {
        var line=[UInt8]();Self.fold(text,into:&line)
        let words=line.split(whereSeparator:{$0<=32}).map(Array.init)
        return bytes.withUnsafeBytes{b in (0..<Int32(count)).filter{i in
            let from=Int(starts[Int(i)*3]),n=Int(starts[Int(i)*3+3])-from
            return words.allSatisfy{memmem(b.baseAddress!+from,n,$0,$0.count) != nil}
        }}
    }
    /// Songs that are equal keep the list's order, both ways. An artist's songs stay together by album.
    func sorted(_ ids:[Int32],_ sort:Order.Sort)->[Int32] {
        let up=sort.up
        return bytes.withUnsafeBytes{b in starts.withUnsafeBufferPointer{starts in
            func field(_ i:Int32,_ f:Int)->UnsafeRawBufferPointer {let at=Int(i)*3+f;return UnsafeRawBufferPointer(rebasing:b[Int(starts[at])..<Int(starts[at+1])-1])}
            func compare(_ x:Int32,_ y:Int32,_ f:Int)->Int32 {
                let p=field(x,f),q=field(y,f),n=min(p.count,q.count),c=n==0 ? 0:memcmp(p.baseAddress!,q.baseAddress!,n)
                return c != 0 ? c:Int32(p.count-q.count)
            }
            let f=[.title:0,.artist:1,.album:2][sort.by] ?? -1
            // The first eight letters as one number settle most comparisons.
            var keyed=ids.map{i->(UInt64,Int32) in
                if f<0 {return (UInt64(max(0,sort.by == .added ? added[Int(i)]:Int(seconds[Int(i)]))),i)}
                let t=field(i,f);var k:UInt64=0
                for n in 0..<8 {k=k<<8|(n<t.count ? UInt64(t[n]):0)}
                return (k,i)
            }
            keyed.sort{x,y in
                if x.0 != y.0 {return (x.0<y.0)==up}
                if f>=0 {
                    let c=compare(x.1,y.1,f);if c != 0 {return (c<0)==up}
                    if f==1 {let a=compare(x.1,y.1,2);if a != 0 {return a<0}}
                }
                return x.1<y.1
            }
            return keyed.map{$0.1}
        }}
    }
}

final class Order:NSObject,ObservableObject,NSMenuItemValidation {
    enum By:String,CaseIterable {
        case title,artist,album,added,length
        var name:String {switch self{case .title:tr("title");case .artist:tr("artist");case .album:tr("album");case .added:tr("date added");case .length:tr("length")}}
        /// "Date added". In a menu English has "Date Added".
        var label:String {name.prefix(1).uppercased()+name.dropFirst()}
        var menu:String {self == .added ? tr("Date Added"):label}
        var head:String {switch self{case .title:tr("TITLE");case .artist:tr("ARTIST");case .album:tr("ALBUM");case .added:tr("DATE ADDED");case .length:""}}
        var sorts:String {switch self{case .title:tr("Sort by title");case .artist:tr("Sort by artist");case .album:tr("Sort by album");case .added:tr("Sort by date added");case .length:tr("Sort by length")}}
    }
    struct Sort:Equatable {
        var by:By,up=true
        var text:String {(up ? "":"-")+by.rawValue}
        init(_ by:By,_ up:Bool=true){self.by=by;self.up=up}
        init?(text:String){guard let b=By(rawValue:text.replacingOccurrences(of:"-",with:"")) else{return nil};self.init(b,!text.hasPrefix("-"))}
        var spoken:String {by == .added ? (up ? tr("Oldest first"):tr("Newest first")):by == .length ? (up ? tr("Shortest first"):tr("Longest first")):up ? tr("A to Z"):tr("Z to A")}
    }
    unowned let p:Player
    @Published private(set) var sort:Sort?
    @Published private(set) var finding=false   // the search line is open
    @Published private(set) var find=""
    @Published private(set) var progress:Progress?   // only when there is more than one page to read
    @Published private(set) var failed=""
    @Published private(set) var focus=0   // counts calls for the search line
    var typing=false   // the search line has the keyboard
    struct Progress:Equatable {let have:Int,all:Int}
    private(set) var key=""            // the list on screen, as Player.spot names it; empty for other pages
    // The one list that is held whole. It stays after leaving, so coming back is quick.
    private(set) var songs=[Song](), complete=false
    private var folded=Folded(), whole="", total:Int?, doubtful=false
    var at=Date.distantPast        // when all of it was read
    private var checked=Date.distantPast, doubts=0   // when its first page was last looked at
    var old:Bool {Date().timeIntervalSince(max(at,checked))>=60}
    /// A look at the first page says nothing about the places of songs further down.
    var far:Bool {Date().timeIntervalSince(at)>=60}
    private var token=0, reading=false, wanted=0, watch:AnyCancellable?
    private(set) var dated=false, shared=false, seconds=0   // of what is on screen
    lazy var defaults:UserDefaults?=p.mock ? nil:p.web.defaults
    private lazy var kept:[String:String]=defaults?.dictionary(forKey:"sorts") as? [String:String] ?? [:]
    init(_ p:Player){
        self.p=p;super.init()
        watch=p.$rows.sink{[weak self] r in if let self,!self.on {self.learn(r)}}
    }
    var needle:String {find.trimmingCharacters(in:.whitespacesAndNewlines)}
    /// The page shows the whole list, sorted or searched, and not its pages.
    var on:Bool {!key.isEmpty && (sort != nil || !needle.isEmpty)}
    var here:Bool {p.section=="liked" || p.section=="playlist"}
    private var op:String {key=="liked" ? "liked":"playlist"}
    private func value(_ from:Int)->String {(key=="liked" ? "":String(key.dropFirst(9))+":")+String(from)}
    private func learn(_ rows:[Song]){
        dated=here && rows.contains{$0.added>0}
        let first=rows.first{!$0.by.isEmpty}?.by
        shared=here && first != nil && (p.playlist.map{$0.own && !$0.mine} ?? false || rows.contains{!$0.by.isEmpty && $0.by != first})
    }

    // MARK: Choosing
    /// Once A to Z, twice Z to A, a third time the list's own order.
    func press(_ by:By){choose(sort?.by==by ? sort!.up ? Sort(by,false):nil:Sort(by))}
    func choose(_ new:Sort?){
        guard here,!key.isEmpty,new != sort,change(to:new != nil || !needle.isEmpty) else{return}
        let was=on
        sort=new;kept[key]=new?.text;defaults?.set(kept,forKey:"sorts")
        turn(was)
        AccessibilityNotification.Announcement(new.map{tr("Sorted by %@, %@",$0.by.name,$0.spoken)} ?? tr("Original order")).post()
    }
    func search(_ text:String){
        guard finding,text != find,change(to:sort != nil || !text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty) else{return}
        let was=on,old=needle
        find=text;if needle != old {turn(was)}
    }
    func openFind(){guard here else{return};if !finding {finding=true};focus+=1}
    func closeFind(){search("");if find.isEmpty && finding {finding=false;typing=false}}
    /// Changes to a playlist are sent in terms of the rows on screen, so those must not be swapped for others halfway.
    private func change(to:Bool)->Bool {
        guard to != on,p.edit?.midway==true else{return true}
        p.say("Still saving the last change. Try again in a moment.",for:2.5);return false
    }
    private func turn(_ was:Bool){
        if on && was && whole==key {show(0)} else {p.offset=0;p.load()}
    }
    func clear(){cancel();key="";whole="";songs=[];folded=Folded();complete=false;sort=nil;find="";finding=false;failed=""}
    func forgetAll(){kept=[:];(defaults ?? (p.mock ? nil:p.web.defaults))?.removeObject(forKey:"sorts")}

    // MARK: Loading
    /// Asked by Player.load: does this page show its list whole?
    func takes(_ op:String)->Bool {
        let k=op=="liked" || op=="playlist" ? p.spot:""
        if k != key {
            cancel();key=k
            if finding {finding=false};if !find.isEmpty {find=""}
            let s=k.isEmpty ? nil:kept[k].flatMap(Sort.init(text:));if sort != s {sort=s}
        }
        if !on {cancel()}
        return on
    }
    private func cancel(){
        token+=1;reading=false
        if progress != nil {progress=nil};if !failed.isEmpty {failed=""}
        if !complete {whole="";songs=[];folded=Folded()}
    }
    func open(select:Int,force:Bool,quiet:Bool){
        p.offset=0;if p.more {p.more=false};if !p.parts.isEmpty {p.parts=[]}
        let same=whole==key && complete
        if same {show(quiet ? nil:select)}
        else {
            cancel();whole=key;songs=force ? []:p.pages[op+":"+value(0)]?.rows ?? []
            folded=Folded();folded.add(songs)
            if !quiet || !songs.isEmpty {show(0)}
        }
        if !quiet {p.opened+=1}
        guard p.ready else{return}
        if same && !force && !doubtful {if old {check()};return}
        wanted=select;read()
    }
    /// One page and the number of songs tell whether a list this app already has is still right. Only then is all of it read again.
    private func check(){
        token+=1
        let mine=token
        p.helper(op,value(0)){[weak self] r in
            guard let self,mine==self.token,r["error"]==nil else{return}
            let d=r["data"] as? Object,rows=Page(d,self.op).rows
            if d?["total"] as? Int==self.total,self.total != nil,zip(rows,self.songs).allSatisfy({$0.key==$1.key && $0.place==$1.place}),rows.count<=self.songs.count {self.checked=Date()}
            else {self.wanted=self.p.selected;self.read()}
        }
    }
    func read(again:Bool=false){
        token+=1;reading=true;if !failed.isEmpty {failed=""}
        let mine=token,sure=doubts
        var got=[Int:[Song]](),ready=0,next=0,end=Int.max,all:Int?,flying=0,moved=false,new=[Song](),keys=Folded(),first:Page?
        func ask(){
            while mine==token,next<end,flying<(all==nil ? 1:2) {
                let from=next;next+=50;flying+=1
                p.helper(op,value(from)){[weak self] r in
                    guard let self,mine==self.token else{return}
                    flying-=1
                    if let err=r["error"] as? String {self.stopped(err);return}
                    let d=r["data"] as? Object,page=Page(d,self.op)
                    if from==0 {first=page}
                    if let t=d?["total"] as? Int {if let all {moved=moved || all != t} else {all=t;end=t}}
                    if !page.more {end=min(end,from+50)}
                    got[from]=page.rows
                    while let rows=got.removeValue(forKey:ready) {new+=rows;keys.add(rows);ready+=50}
                    if flying==0 && next>=end {
                        if moved && !again {self.read(again:true);return}   // songs came or went meanwhile: the places are off
                        self.songs=new;self.folded=keys;self.total=all ?? new.count;self.complete=true;self.reading=false;self.at=Date();self.doubtful=self.doubts != sure
                        if let first {self.p.keep(first,self.op+":"+self.value(0))}
                        if self.progress != nil {self.progress=nil}
                        self.p.busy=false
                        let to=self.wanted>0 && self.p.selected==0 ? self.wanted:nil
                        self.show(to);return
                    }
                    if !self.complete && new.count>=self.songs.count {
                        self.songs=new;self.folded=keys
                        // Rows that jump about on every page would be hard to use. A search is better off with what there is.
                        if from==0 || !self.needle.isEmpty {self.show(nil)}
                    }
                    let now=Progress(have:min(ready,all ?? ready),all:all ?? 0)
                    if self.progress != now {self.progress=now}
                    ask()
                }
            }
        }
        ask()
    }
    private func stopped(_ err:String){
        token+=1;reading=false;if progress != nil {progress=nil}
        p.busy=false
        if complete {return}   // a failed refresh leaves the list as it was
        if songs.isEmpty {p.pageError=err;p.message=err} else {failed=err}
    }
    /// Puts the rows on screen. nil keeps the selected song selected.
    private func show(_ select:Int?){
        var ids=needle.isEmpty ? Array(0..<Int32(folded.count)):folded.matches(needle)
        if let sort {ids=folded.sorted(ids,sort)}
        var rows=[Song]();rows.reserveCapacity(ids.count)
        for i in ids {rows.append(songs[Int(i)])}
        seconds=folded.total(ids);learn(songs)
        let was=p.selected,old=select==nil && p.rows.indices.contains(was) ? p.rows[was]:nil
        p.rows=rows
        let to=select ?? old.flatMap{o in rows.firstIndex{$0.key==o.key && $0.place==o.place} ?? rows.firstIndex{$0.key==o.key}} ?? was
        let fit=max(0,min(rows.count-1,to));if p.selected != fit {p.selected=fit}
        let wait=songs.isEmpty && !complete;if p.busy != wait {p.busy=wait}
    }

    // MARK: Changes
    /// Why songs can't be moved now, or nil.
    var fixed:String? {!on ? nil:sort != nil ? "Moving songs is off while the list is sorted. Choose the original order first.":"Moving songs is off during a search. Clear it first."}
    /// The list after a change this app made.
    func set(_ rows:[Song]){
        if reading {token+=1;reading=false;at = .distantPast;checked = .distantPast;if progress != nil {progress=nil}}
        total=total.map{$0+rows.count-songs.count}
        songs=rows;folded=Folded();folded.add(rows)
        if on && whole==key {show(nil)}
    }
    /// What this app holds of a list may be wrong: read it again when it is next shown.
    func doubt(_ list:String){if whole==list {doubtful=true;doubts+=1}}
    /// A change this app made has arrived at Spotify. While the list is shown whole, `set` has it already. Otherwise what is held here never heard of it.
    func changed(_ list:String,here:Bool){
        guard whole==list,!(on && here) else{return}
        if on && key==list {doubt(list)} else {token+=1;reading=false;whole="";songs=[];folded=Folded();complete=false}
    }
    var sure:Bool {complete && !doubtful}
    func like(_ s:Song,_ yes:Bool){
        guard whole=="liked" else{return}
        guard complete else{doubt("liked");return}
        let has=songs.contains{$0.key==s.key}
        if yes && !has {var s=s;s.place=nil;s.by="";s.added=Int(Date().timeIntervalSince1970);set([s]+songs)}
        else if !yes && has && !(on && key=="liked") {set(songs.filter{$0.key != s.key})}   // on screen it stays a moment, in case it was a slip
    }
    func likeAll(_ some:[Song],_ yes:Bool){
        guard whole=="liked" else{return}
        guard complete else{doubt("liked");return}
        let keys=Set(some.map{$0.key}),has=Set(songs.map{$0.key}),now=Int(Date().timeIntervalSince1970)
        if yes {
            let new=some.reversed().filter{!has.contains($0.key)}.map{s in var s=s;s.place=nil;s.by="";s.added=now;return s}   // the last one liked comes first
            if !new.isEmpty {set(new+songs)}
        }else if !(on && key=="liked") {set(songs.filter{!keys.contains($0.key)})}
    }
    func settle(){
        guard key=="liked",on,complete,let e=p.edit else{return}
        let left=songs.filter{e.known[$0.key] != false};if left.count<songs.count {set(left)}
    }
    // Rows that scrolled into view. Which songs are liked is asked for these only, not for thousands.
    private var seen=[Int]()
    func saw(_ i:Int){guard on else{return};seen.append(i);if seen.count>90 {seen.removeFirst(30)};p.edit?.lookSoon()}
    func near(_ rows:[Song])->[Song] {
        guard on && rows.count>50 else{return rows}
        return Set(seen+[p.selected]+Array(0..<20)).sorted().compactMap{rows.indices.contains($0) ? rows[$0]:nil}
    }

    // MARK: Keys and menu
    /// Keys the search line takes before the window does.
    func key(_ e:NSEvent)->Bool {
        guard finding,e.modifierFlags.intersection([.command,.option,.control]).isEmpty else{return false}
        switch e.keyCode {
        case 53:closeFind();return true
        case 125,126:guard typing else{return false};return p.move(0,e.keyCode==125 ? 1:-1)
        case 36,76:guard typing else{return false};if !e.isARepeat && !p.rows.isEmpty {p.play(p.selected)};return true
        default:return false
        }
    }
    func addMenu(_ edit:NSMenu){
        func add(_ m:NSMenu,_ title:String,_ action:Selector,_ key:String="",_ flags:NSEvent.ModifierFlags = .command)->NSMenuItem {
            let i=m.addItem(withTitle:title,action:action,keyEquivalent:key);i.keyEquivalentModifierMask=flags;i.target=self;return i
        }
        _=add(edit,"Find in This List",#selector(findHere),"f")
        _=add(edit,"Copy Song Link",#selector(copySelected),"c",[.command,.shift])
        edit.addItem(.separator())
        let sub=NSMenu(title:"Sort This List By")
        edit.addItem(withTitle:sub.title,action:nil,keyEquivalent:"").submenu=sub
        _=add(sub,"Original Order",#selector(sortList(_:)));sub.addItem(.separator())
        for by in By.allCases {add(sub,by.menu,#selector(sortList(_:))).representedObject=by.rawValue}
    }
    func validateMenuItem(_ i:NSMenuItem)->Bool {
        let by=(i.representedObject as? String).flatMap(By.init)
        if i.action == #selector(sortList(_:)) {i.state=sort?.by==by ? .on:.off;if let by {i.title=by.menu+(sort?.by==by ? "  "+sort!.spoken:"")}}
        guard delegate.listShown else{return false}
        switch i.action {
        case #selector(copySelected):return p.picked.map{SongLink($0) != nil} ?? false
        default:return here && (on || !p.rows.isEmpty)
        }
    }
    @objc private func findHere(){openFind()}
    @objc private func copySelected(){if let s=p.picked {p.copyLink(s)}}
    @objc private func sortList(_ i:NSMenuItem){if let by=(i.representedObject as? String).flatMap(By.init) {press(by)} else {choose(nil)}}
}

// MARK: Views
/// The headings of a playlist or Liked Songs. Each sorts.
struct OrderHead:View {
    @ObservedObject var o:Order
    let fit:Columns
    struct Head:View {
        let o:Order,by:Order.By,sort:Order.Sort?
        @State private var over=false
        var body:some View {
            let on=sort?.by==by
            Button{o.press(by)}label:{
                HStack(spacing:4){
                    if by == .length {Image(systemName:"clock").font(.system(size:13))} else {Text(by.head).lineLimit(1).minimumScaleFactor(0.7)}
                    if on {Image(systemName:sort!.up ? "chevron.up":"chevron.down").font(.system(size:9,weight:.bold))}
                }.foregroundStyle(on ? Ink.accent:over ? Ink.text:Ink.second).frame(height:30).contentShape(Rectangle())
            }.buttonStyle(.plain).onHover{over=$0}.help(by.sorts).accessibilityLabel(by.sorts).accessibilityValue(on ? sort!.spoken:"")
        }
    }
    func head(_ by:Order.By)->some View {Head(o:o,by:by,sort:o.sort)}
    var body:some View {
        VStack(spacing:0){
            HStack(spacing:0){
                Text("#").frame(width:Columns.number).accessibilityHidden(true)
                HStack(spacing:16){head(.title);head(.artist)}.padding(.leading,Columns.cover).frame(maxWidth:.infinity,alignment:.leading)
                if fit.album>0 {head(.album).frame(width:fit.album,alignment:.leading)}
                if fit.by>0 {Text("ADDED BY").frame(width:fit.by,alignment:.leading).accessibilityHidden(true)}
                if fit.date>0 {head(.added).frame(width:fit.date,alignment:.leading)}
                if !fit.tight {head(.length).frame(width:Columns.length).padding(.leading,fit.heart).padding(.trailing,Columns.more)}
            }.font(Face.head).foregroundStyle(Ink.second).frame(height:30)
            Ink.outline.frame(height:1)
        }.padding(.horizontal,8).padding(.bottom,12)
    }
}
/// Beside the page's play button: search this list, and every way to sort it, also those without a column in a small window.
struct ListTools:View {
    @ObservedObject var o:Order
    var body:some View {
        icon("magnifyingglass","Find in this list  ⌘F",o.finding){if o.finding {o.closeFind()} else {o.openFind()}}
        Menu{
            Toggle("Original order",isOn:Binding(get:{o.sort==nil},set:{_ in o.choose(nil)}))
            Divider()
            ForEach(Order.By.allCases,id:\.self){by in
                Toggle(by.label+(o.sort?.by==by ? "  "+o.sort!.spoken:""),isOn:Binding(get:{o.sort?.by==by},set:{_ in o.press(by)}))
            }
        }label:{Image(systemName:"arrow.up.arrow.down").font(.system(size:15,weight:.medium)).foregroundStyle(o.sort==nil ? soft:accent).frame(width:30,height:30).contentShape(Rectangle())}
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().help("Sort this list").accessibilityLabel("Sort this list").accessibilityValue(o.sort.map{$0.by.name+", "+$0.spoken} ?? tr("Original order"))
    }
}
/// Above the list, so it stays in sight: the search line, how far loading is, and what went wrong.
struct ListLine:View {
    @ObservedObject var o:Order
    let count:Int
    @FocusState private var focus:Bool
    var body:some View {
        if o.finding || o.progress != nil || !o.failed.isEmpty {
            HStack(spacing:10){
                if o.finding {
                    HStack(spacing:8){
                        Image(systemName:"magnifyingglass").font(.system(size:12,weight:.medium)).foregroundStyle(soft)
                        TextField("Find in this list",text:Binding(get:{o.find},set:{o.search($0)}),prompt:Text("Find in this list").foregroundStyle(soft)).textFieldStyle(.plain).font(.system(size:13)).focused($focus)
                        icon("xmark","Close  Esc",size:11){o.closeFind()}.padding(.trailing,-8)
                    }.padding(.horizontal,10).frame(maxWidth:300).frame(height:30).background(Ink.surface,in:Capsule(style:.circular)).overlay{if focus {Capsule(style:.circular).strokeBorder(Ink.active)}}
                    if !o.needle.isEmpty {Text(songCount(count)).monospacedDigit().fixedSize()}
                }
                if !o.failed.isEmpty {
                    Text(tr("Only part of this list loaded. %@",tr(o.failed))).foregroundStyle(Ink.text).lineLimit(2)
                    Button("Try again"){o.read()}.buttonStyle(.plain).font(Face.label).foregroundStyle(accent)
                }else if let at=o.progress {
                    ProgressView(value:Double(at.have),total:Double(max(at.all,at.have,1))).progressViewStyle(.linear).frame(width:80).accessibilityHidden(true)
                    Text(at.all>0 ? tr("Loading songs, %@ of %@",at.have.formatted(),at.all.formatted()):tr("Loading songs, %@",at.have.formatted())).monospacedDigit().lineLimit(1).layoutPriority(1)
                }
                Spacer(minLength:0)
            }.font(Face.second).foregroundStyle(soft).frame(minHeight:36).padding(.horizontal,Size.page).padding(.bottom,4)
            .onAppear{if o.finding {focus=true}}.onChange(of:o.focus){DispatchQueue.main.async{focus=true}}
            .onChange(of:focus){o.typing=focus}.onDisappear{o.typing=false}
        }
    }
}

// MARK: Dates
/// Seconds since 1970 from "2026-10-26T10:00:00Z". Spotify writes 1970 for dates it never recorded, so 0 means unknown.
func when(_ text:String?)->Int {
    guard let text else{return 0}
    let n=text.utf8.split(whereSeparator:{$0<48 || $0>57}).prefix(6).map{$0.reduce(0){$0*10+Int($1)-48}}
    guard n.count==6,n[0]>1970,n[0]<10000,(1...12).contains(n[1]) else{return 0}
    let y=n[1]<3 ? n[0]-1:n[0],era=y/400,yoe=y-era*400,doy=(153*(n[1]+(n[1]>2 ? -3:9))+2)/5+n[2]-1   // days_from_civil
    return (era*146097+yoe*365+yoe/4-yoe/100+doy-719468)*86400+n[3]*3600+n[4]*60+n[5]
}
private let dayFormat:DateFormatter={let f=DateFormatter();f.dateStyle = .medium;f.timeStyle = .none;return f}()
func addedText(_ s:Int,now:Date=Date())->String {
    guard s>0 else{return ""}
    let day=Date(timeIntervalSince1970:Double(s)),c=Calendar.current
    let ago=c.dateComponents([.day],from:c.startOfDay(for:day),to:c.startOfDay(for:now)).day ?? 99
    return ago<0 || ago>30 ? dayFormat.string(from:day):ago==0 ? tr("Today"):ago==1 ? tr("Yesterday"):tr("%lld days ago",ago)
}
