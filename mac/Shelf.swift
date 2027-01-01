// The orders of the library follow Spotifast's (docs/_guide/using-spotifast.md, Library order), MIT, see THIRD_PARTY.md.
import SwiftUI
import AppKit
import Combine

/// How the sidebar orders playlists, albums and podcasts, and what is pinned to the top. Kept on this Mac; nothing here changes anything at Spotify.
final class SideOrder {
    enum By:String,CaseIterable {
        case spotify,name,recent,added,own
        var title:String {switch self{case .spotify:"Spotify’s order";case .name:"Name";case .recent:"Recently played";case .added:"Recently added";case .own:"My own order"}}
    }
    private struct Kept:Codable,Equatable {
        var by=[String:String](),own=[String:[String]](),pins=[String:[String]](),mine=false,last=[String:Int]()   // last: when a list last played, only while something is ordered by it
    }
    unowned let library:Library
    lazy var defaults:UserDefaults?=library.p.flatMap{$0.mock ? nil:$0.web.defaults} {didSet{kept=Self.read(defaults)}}
    private lazy var kept=Self.read(defaults)
    private var made=[String:(from:[Song],rows:[Song])](),watch:AnyCancellable?
    init(_ l:Library){library=l}
    private static func read(_ d:UserDefaults?)->Kept {(d?.data(forKey:"library")).flatMap{try? JSONDecoder().decode(Kept.self,from:$0)} ?? Kept()}
    private func change(_ f:(inout Kept)->Void){
        var new=kept;f(&new);guard new != kept else{return}
        library.objectWillChange.send()
        kept=new;made=[:]
        if let defaults {if new==Kept() {defaults.removeObject(forKey:"library")} else if let d=try? JSONEncoder().encode(new) {defaults.set(d,forKey:"library")}}
    }
    func forget(){watch=nil;change{$0=Kept()}}
    func by(_ op:String)->By {kept.by[op].flatMap(By.init) ?? .spotify}
    /// Spotify tells when albums and podcasts were saved, not when a playlist was followed.
    func choices(_ op:String)->[By] {By.allCases.filter{$0 != .added || op != "lists"}}
    var mine:Bool {kept.mine && library.p?.canEdit==true}   // without that permission nobody knows whose they are
    func only(_ on:Bool){change{$0.mine=on}}
    func pinned(_ s:Song)->Bool {kept.pins[Self.op(s)]?.contains(s.key) ?? false}
    func pin(_ s:Song,_ on:Bool){change{k in
        k.pins[Self.op(s),default:[]].removeAll{$0==s.key};if on {k.pins[Self.op(s)]!.append(s.key)}
        if k.pins[Self.op(s)]!.isEmpty {k.pins[Self.op(s)]=nil}
    };library.complete()}
    static func op(_ s:Song)->String {["album":"albums","show":"shows"][s.kind] ?? "lists"}
    /// Whether the rows of a section need all of it, not just what was loaded so far.
    func whole(_ op:String)->Bool {by(op) != .spotify || kept.pins[op] != nil}
    func choose(_ b:By,_ op:String){
        change{$0.by[op]=b == .spotify ? nil:b.rawValue;if b == .own && $0.own[op]==nil {$0.own[op]=sorted(op).map{$0.key}};if !$0.by.values.contains(By.recent.rawValue) {$0.last=[:]}}
        library.complete();follow()
    }
    /// Notes what starts playing, while an order depends on it. Spotify is asked once for what it remembers.
    func follow(){
        guard kept.by.values.contains(By.recent.rawValue) else{watch=nil;return}
        guard watch==nil,let p=library.p else{return}
        func heard(_ new:[String:Int]){change{k in
            k.last.merge(new.filter{["playlist","album","show"].contains($0.key.split(separator:":").first ?? "")}){max($0,$1)}
            if k.last.count>400 {k.last=Dictionary(uniqueKeysWithValues:k.last.sorted{$0.value>$1.value}.prefix(300).map{($0.key,$0.value)})}
        }}
        watch=p.$source.removeDuplicates().sink{s in if !s.isEmpty {heard([s:Int(Date().timeIntervalSince1970)])}}
        p.send("contexts"){r in if let d=r["data"] as? [String:Int] {heard(d)}}   // without it, this Mac's own notes count
    }
    /// What the sidebar shows.
    func rows(_ op:String)->[Song] {
        let from=library.rows[op] ?? []
        guard whole(op) || op=="lists" && mine else{return from}
        if let m=made[op],m.from==from {return m.rows}
        var rows=sorted(op);if op=="lists" && mine {rows=rows.filter{$0.mine}}
        made[op]=(from,rows);return rows
    }
    private func sorted(_ op:String)->[Song] {
        let from=library.rows[op] ?? [],at=Dictionary((kept.own[op] ?? []).enumerated().map{($1,$0)},uniquingKeysWith:{a,_ in a}),kind=["albums":"album:","shows":"show:"][op] ?? "playlist:"
        func up(_ v:(Song)->Int)->[Song] {from.enumerated().map{($0.offset,v($0.element),$0.element)}.sorted{($0.1,$0.0)<($1.1,$1.0)}.map{$0.2}}   // equal ones stay as Spotify has them
        let rows:[Song]
        switch by(op) {
        case .spotify:rows=from
        case .name:rows=from.sorted{$0.title.localizedStandardCompare($1.title) == .orderedAscending}
        case .recent:rows=up{-(kept.last[kind+$0.key] ?? 0)}
        case .added:rows=up{-$0.added}
        case .own:rows=up{at[$0.key] ?? -1}   // new ones first
        }
        guard let pins=kept.pins[op] else{return rows}
        let pinned=Dictionary(rows.filter{pins.contains($0.key)}.map{($0.key,$0)},uniquingKeysWith:{a,_ in a})
        return pins.compactMap{pinned[$0]}+rows.filter{pinned[$0.key]==nil}
    }
    /// Puts a row beside another one. Among the pinned ones it changes their order; otherwise the section gets an order of its own.
    func place(_ s:Song,by key:String,after:Bool){
        guard s.key != key else{return}
        let op=Self.op(s)
        library.complete(op){[weak self] in
            guard let self else{return}
            let all=self.sorted(op);guard let other=all.first(where:{$0.key==key}) else{return}
            func moved(_ keys:[String])->[String] {
                var k=keys.filter{$0 != s.key};let i=k.firstIndex(of:key) ?? k.count
                k.insert(s.key,at:min(k.count,i+(after ? 1:0)));return k
            }
            if self.pinned(s) && self.pinned(other) {self.change{$0.pins[op]=moved($0.pins[op]!)};return}
            self.change{k in
                let pins=k.pins[op] ?? []
                if pins.contains(s.key) {k.pins[op]=pins.count==1 ? nil:pins.filter{$0 != s.key}}
                // Dropped among the pinned ones it comes right after them.
                let keys=all.map{$0.key}
                k.own[op]=pins.contains(key) ? pins+[s.key]+keys.filter{$0 != s.key && !pins.contains($0)}:moved(keys)
                k.by[op]=By.own.rawValue
            }
        }
    }
    /// The same by one step, for VoiceOver.
    func step(_ s:Song,_ by:Int){
        let all=rows(Self.op(s));guard let i=all.firstIndex(where:{$0.key==s.key}),all.indices.contains(i+by) else{return}
        place(s,by:all[i+by].key,after:by>0)
    }

    // MARK: The View menu's way to it
    static func menu()->NSMenu {
        let m=NSMenu(title:"Sort Library By")
        for b in By.allCases {m.addItem(withTitle:b.title,action:#selector(Delegate.sortLibrary(_:)),keyEquivalent:"").representedObject=b.rawValue}
        m.addItem(.separator());m.addItem(withTitle:"Only Playlists by You",action:#selector(Delegate.sortLibrary(_:)),keyEquivalent:"")
        return m
    }
    func check(_ i:NSMenuItem)->Bool {
        guard let b=(i.representedObject as? String).flatMap(By.init) else{i.state=mine ? .on:.off;return library.p?.canEdit==true && library.filter=="lists"}
        i.state=by(library.filter)==b ? .on:.off;return choices(library.filter).contains(b)
    }
}
extension Delegate {
    @objc func sortLibrary(_ i:NSMenuItem){
        let o=player.library.order
        if let b=(i.representedObject as? String).flatMap(SideOrder.By.init) {o.choose(b,player.library.filter)} else {o.only(!o.mine)}
    }
}
/// Beside the word Library.
struct SideOrderMenu:View {
    @ObservedObject var library:Library
    var body:some View {
        let o=library.order,op=library.filter,by=o.by(op),on=by != .spotify || op=="lists" && o.mine
        Menu{
            ForEach(o.choices(op),id:\.self){b in Toggle(tr(b.title),isOn:Binding(get:{by==b},set:{_ in o.choose(b,op)}))}
            if op=="lists" && library.p?.canEdit==true {
                Divider()
                Toggle("Only playlists by you",isOn:Binding(get:{o.mine},set:{o.only($0)}))
            }
        }label:{Image(systemName:"arrow.up.arrow.down").font(.system(size:13,weight:.medium)).foregroundStyle(on ? Ink.accent:Ink.second).frame(width:30,height:26).contentShape(Rectangle())}
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().help("Sort the library").accessibilityLabel("Sort the library").accessibilityValue(tr(by.title)+(op=="lists" && o.mine ? ", "+tr("Only playlists by you"):""))
    }
}

// MARK: Playing from the sidebar
extension Player {
    /// Liked Songs from the top: what is on screen if it is open, else its first songs.
    func playLiked(){
        if section=="liked",!rows.isEmpty,!busy {play(0);return}
        begin("liked","0"){songs in self.source="liked";self.send("track",songs.prefix(200).map{$0.key}.joined(separator:","))}
    }
    /// A podcast's newest episode.
    func playShow(_ key:String){
        begin("show",key+":0"){songs in self.source="show:"+key;self.send("episode",songs[0].key)}
    }
    private func begin(_ op:String,_ value:String,_ go:@escaping ([Song])->Void){
        if let p=pages[op+":"+value],!p.rows.isEmpty {go(p.rows);return}
        send(op,value){r in
            if let err=r["error"] as? String {self.say(err);return}
            let songs=Page(r["data"],op).rows;if !songs.isEmpty {go(songs)}
        }
    }
}
/// The click that is being handled is the second of two.
var clicks:()->Int={let e=NSApp.currentEvent;return e.map{[.leftMouseUp,.leftMouseDown].contains($0.type) ? $0.clickCount:1} ?? 1}
