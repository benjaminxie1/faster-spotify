// Selecting several songs, and copying and pasting them as links, follow Spotifast's behaviour (docs/_guide/using-spotifast.md), MIT, see THIRD_PARTY.md.
import SwiftUI
import AppKit
import Combine

/// Several selected songs. One selected song is still Player.selected; this is empty then, and costs a row one comparison.
final class Picks {
    /// A song and its place, so the selection stays on its songs while the list loads or is sorted.
    private struct Mark:Hashable {let key:String,place:Int?;init(_ s:Song){key=s.key;place=s.place}}
    unowned let p:Player
    private var marks=Set<Mark>(), spot="", start:(row:Int,visit:Int)?, watch:AnyCancellable?
    var flags:()->NSEvent.ModifierFlags={NSApp.currentEvent?.modifierFlags ?? []}   // tests hold keys down here
    init(_ p:Player){self.p=p;watch=p.$rows.dropFirst().sink{[weak self] in self?.arrived($0)}}
    private func arrived(_ rows:[Song]){
        guard !marks.isEmpty else{return}
        marks=spot==p.spot ? marks.intersection(rows.map(Mark.init)):[]
    }
    func has(_ s:Song)->Bool {!marks.isEmpty && marks.contains(Mark(s)) && spot==p.spot}
    var many:Bool {marks.count>1 && spot==p.spot && !p.stale}
    var count:Int {many ? marks.count:0}
    private func able(_ i:Int)->Bool {p.rows.indices.contains(i) && !p.stale && p.rows[i].kind=="track" && !shelves.contains(p.section)}
    /// The selected rows from top to bottom; the one selected song when there is no more.
    var rows:[Int] {many ? p.rows.indices.filter{has(p.rows[$0])}:able(p.selected) ? [p.selected]:[]}
    var songs:[Song] {rows.map{p.rows[$0]}}
    var liked:Bool {guard let e=p.edit else{return false};return songs.allSatisfy{e.liked($0.key)}}

    // MARK: Choosing
    private func changed(){p.objectWillChange.send()}
    func clear(){start=nil;if !marks.isEmpty {marks=[];changed()}}
    /// One song is selected, by a click or an arrow key: where ⇧ starts from.
    func plain(){clear();start=(p.selected,p.opened)}
    func click(_ i:Int){
        let f=flags(),from=start.flatMap{$0.visit==p.opened && able($0.row) ? $0.row:nil}
        if able(i),f.contains(.shift),let from {range(from,i,more:f.contains(.command));return}
        guard able(i),f.contains(.command),from != nil else{p.selected=i;plain();return}
        if !many {marks=able(p.selected) ? [Mark(p.rows[p.selected])]:[];spot=p.spot}
        let m=Mark(p.rows[i])
        if marks.contains(m) && marks.count>1 {
            marks.remove(m)
            if p.selected==i,let next=p.rows.indices.filter({has(p.rows[$0])}).min(by:{abs($0-i)<abs($1-i)}) {p.selected=next}
        }else{marks.insert(m);p.selected=i}
        start=(i,p.opened)
        if marks.count<2 {marks=[]}
        changed()
    }
    private func range(_ a:Int,_ b:Int,more:Bool=false){
        let new=Set((min(a,b)...max(a,b)).filter(able).map{Mark(p.rows[$0])})
        marks=more && spot==p.spot ? marks.union(new):new;spot=p.spot
        if marks.count<2 {marks=[]}
        p.selected=b;start=(a,p.opened);changed()
    }
    /// ⇧↑ and ⇧↓.
    func extend(_ by:Int){
        if start?.visit != p.opened || !(start.map{able($0.row)} ?? false) {start=(p.selected,p.opened)}
        guard let s=start,able(p.selected),able(p.selected+by) else{return}
        range(s.row,p.selected+by)
    }
    /// Every song the list shows now.
    func all(){
        let some=p.rows.indices.filter(able);guard let first=some.first else{return}
        marks=Set(some.map{Mark(p.rows[$0])});spot=p.spot;if marks.count<2 {marks=[]}
        if !able(p.selected) {p.selected=first}
        start=(first,p.opened);changed()
        p.say(tr("%@ selected",songCount(some.count)),for:2.5)
    }
    /// Keys the list takes before the window does. An empty search field has nothing to copy or select, so the list gets those keys.
    func key(_ e:NSEvent)->Bool {
        guard p.ready else{return false}
        let text=delegate.w.firstResponder as? NSTextView,f=e.modifierFlags.intersection([.command,.option,.control,.shift])
        if e.keyCode==53,f.isEmpty,many {clear();return true}
        if [125,126].contains(e.keyCode),f==[.shift],text==nil || text!.string==p.query,able(p.selected) {extend(e.keyCode==125 ? 1:-1);return true}
        guard f==[.command],let text,text.string.isEmpty,able(p.selected) else{return false}
        switch e.charactersIgnoringModifiers {
        case "a":all()
        case "c":copy()
        case "x" where p.edit?.own==true:if !e.isARepeat {cut()}
        default:return false
        }
        return true
    }

    // MARK: What to do with them
    func like(_ on:Bool){
        guard let e=p.edit else{return}
        let some=songs,sure=some.allSatisfy{e.known[$0.key] != nil},turned=some.filter{e.known[$0.key] != on}
        e.likeAll(some,to:on){[weak self,weak e] n,err in
            guard let self,let e else{return}
            if let err {self.p.say(err);return}
            let text=on ? tr("Added %@ to %@",songCount(n),tr("“%@”",tr("Liked Songs"))):tr("Removed %@",songCount(n))
            if sure && !turned.isEmpty {e.offer(text){[weak e] in e?.likeAll(turned,to:!on){_,_ in}}} else {self.p.say(text,for:2.5)}
        }
    }
    func remove(){p.edit?.remove(rows)}
    func newList(){guard let e=p.edit,let first=songs.first else{return};e.others=Array(songs.dropFirst());e.creating=first}
    /// One after the other, so they arrive in order.
    func queue(){
        let some=Array(songs.prefix(100)),all=songs.count
        func go(_ i:Int){
            guard i<some.count else{
                p.say(all>some.count ? tr("The first %@ were added to the queue",songCount(some.count)):tr("Added %@ to the queue",songCount(some.count)),for:2.5)
                if p.showQueue {p.reloadQueue()}
                return
            }
            p.send("add",some[i].entry){[weak self] r in if let err=r["error"] as? String {self?.p.say(err)} else {go(i+1)}}
        }
        if !some.isEmpty {go(0)}
    }

    // MARK: Links
    @discardableResult func copy()->Bool {
        let some=songs,links=some.compactMap{SongLink($0)?.address}
        guard !links.isEmpty,links.count==some.count else{return false}
        clipboard.clearContents();clipboard.setString(links.joined(separator:"\n"),forType:.string)
        p.say(links.count==1 ? "Link copied":tr("Copied links to %@",songCount(links.count)),for:2.5);return true
    }
    /// The songs go only once their links are on the clipboard and the playlist can be changed.
    func cut(){guard let e=p.edit,e.own,e.page() != nil,copy() else{return};e.remove(rows)}
    static func links(in text:String)->[String] {text.split(whereSeparator:\.isWhitespace).compactMap{SongLink(String($0))}.filter{$0.kind=="track"}.map{$0.id}}
    func paste(){
        guard let e=p.edit,e.own,let list=e.page() else{return}
        let keys=Self.links(in:clipboard.string(forType:.string) ?? "")
        guard !keys.isEmpty else{p.say("There are no song links on the clipboard.",for:4);return}
        add(keys.prefix(Self.most).compactMap{Song(["id":$0,"name":$0])},to:list)
    }

    // MARK: Adding to a playlist
    static let most=2000   // songs at once, and how long a playlist may be to look through all of it first
    /// A question before songs go in twice. `there`: which are in the playlist already; nil when it is too long to look.
    struct Ask {let songs:[Song],list:Song,there:Set<String>?}
    var ask:Ask? {didSet{changed()}}
    func answer(_ all:Bool){
        guard let a=ask else{return}
        ask=nil;put(all ? a.songs:a.songs.filter{!a.there!.contains($0.key)},in:a.list,fresh:!all)
    }
    /// Looks first whether some are there already.
    func add(_ some:[Song],to list:Song){
        let some=some.filter{$0.kind=="track"};guard !some.isEmpty,p.edit != nil else{return}
        let want=Set(some.map{$0.key});var there=Set<String>(),next=0,end=Int.max,flying=0,over=false
        p.edit?.batches+=1
        func finish(_ err:String?,_ long:Bool=false){
            over=true;p.edit?.batches-=1
            if let err {p.say(err);return}
            if long || !there.isEmpty {ask=Ask(songs:some,list:list,there:long ? nil:there)} else {put(some,in:list,fresh:true)}
        }
        func read(){
            while !over,next<end,flying<(end == .max ? 1:2) {
                let at=next;next+=50;flying+=1
                p.helper("playlist","\(list.key):\(at)"){r in
                    guard !over else{return}
                    flying-=1
                    if let err=r["error"] as? String {finish(err);return}
                    let d=r["data"] as? Object,total=d?["total"] as? Int
                    for o in d?["items"] as? [Object] ?? [] {if let k=Song(o)?.key,want.contains(k) {there.insert(k)}}
                    if let total {end=total} else if d?["more"] as? Bool != true {end=min(end,at+50)}
                    if end != .max,end>Self.most {finish(nil,true);return}
                    if flying==0 && next>=end {finish(nil)} else {read()}
                }
            }
        }
        read()
    }
    /// At the end of the playlist, 100 a request. `fresh`: none was there before, so Undo can take out exactly these.
    func put(_ some:[Song],in list:Song,fresh:Bool){
        guard let e=p.edit,!some.isEmpty else{return}
        let name=tr("“%@”",list.title);e.batches+=1
        func over(_ n:Int,_ err:String?){
            e.batches-=1
            guard p.edit===e else{return}
            touched(list)
            let text=n==1 && some.count==1 ? tr("Added to %@",name):tr("Added %@ to %@",songCount(n),name)
            if let err,n==0 {p.say(err);return}
            let full=err.map{tr("Only %@ were added to %@. %@",songCount(n),name,tr($0))} ?? text
            if fresh {e.offer(full){[weak self] in self?.take(some.prefix(n).map{$0.key},from:list)}} else {p.say(full,for:err==nil ? 2.5:nil)}
        }
        func go(_ from:Int){
            let to=min(from+100,some.count)
            p.helper("plAdd",list.key+":"+some[from..<to].map{$0.key}.joined(separator:",")){r in
                if let err=r["error"] as? String {over(from,err)} else if to<some.count {go(to)} else {over(to,nil)}
            }
        }
        go(0)
    }
    private func touched(_ list:Song){
        if p.playlist?.key==list.key {p.edit?.disturb()}
        p.order.doubt("playlist:"+list.key);p.forget("playlist:\(list.key):");p.edit?.refreshSoon()
    }
    private func take(_ keys:[String],from list:Song){
        guard let e=p.edit else{return}
        let some=Set(keys).sorted();e.batches+=1
        func go(_ from:Int){
            let to=min(from+100,some.count)
            p.helper("plRemove",list.key+":"+some[from..<to].joined(separator:",")){[weak self] r in
                guard let self else{return}
                let err=r["error"] as? String
                if err==nil && to<some.count {go(to);return}
                e.batches-=1;guard self.p.edit===e else{return}
                self.touched(list);self.p.say(err ?? tr("Removed %@",songCount(keys.count)),for:err==nil ? 2.5:nil)
            }
        }
        go(0)
    }
    /// Every song of an album, in its order.
    func album(_ s:Song,_ done:@escaping ([Song])->Void){
        var all=[Song]()
        func page(_ at:Int){
            p.helper("album","\(s.key):\(at)"){[weak self] r in
                if let err=r["error"] as? String {self?.p.say(err);return}
                let new=Page(r["data"],"album");all+=new.rows
                if new.more && at<Self.most {page(at+50)} else {done(all.filter{$0.kind=="track"})}
            }
        }
        page(0)
    }
}

// MARK: Keys and menus
extension Delegate {
    /// Cut, Copy, Paste and Select All reach the app itself only when no text field takes them.
    private var onList:Bool {listShown && (NSApp.keyWindow==nil || NSApp.keyWindow===w)}
    func checkLists(_ i:NSMenuItem)->Bool? {
        switch i.action {
        case #selector(selectAll(_:)):return onList && player.isSong(0)
        case #selector(copy(_:)):return onList && !player.picks.rows.isEmpty
        case #selector(cut(_:)):return onList && player.edit?.own==true && !player.picks.rows.isEmpty
        case #selector(paste(_:)):return onList && player.edit?.own==true
        case #selector(copyWords(_:)):return onList && player.picks.rows.count==1
        case #selector(sortLibrary(_:)):return player.ready && player.library.order.check(i)
        default:return nil
        }
    }
    @objc func selectAll(_ sender:Any?){player.picks.all()}
    @objc func copy(_ sender:Any?){player.picks.copy()}
    @objc func cut(_ sender:Any?){if !repeating {player.picks.cut()}}
    @objc func paste(_ sender:Any?){if !repeating {player.picks.paste()}}
    @objc func copyWords(_ i:NSMenuItem){if let s=player.picks.songs.first {player.copyWords(CopyWords.all[i.tag].text(s))}}
    func addLists(_ bar:NSMenu){
        if let edit=bar.item(withTitle:"Edit")?.submenu {
            let sub=NSMenu(title:"Copy Song Details")
            for (n,w) in CopyWords.all.enumerated() {sub.addItem(withTitle:w.menu,action:#selector(copyWords(_:)),keyEquivalent:"").tag=n}
            edit.insertItem(withTitle:sub.title,action:nil,keyEquivalent:"",at:edit.indexOfItem(withTitle:"Copy Song Link")+1).submenu=sub
        }
        if let view=bar.item(withTitle:"View")?.submenu {
            view.addItem(.separator())
            view.addItem(withTitle:"Sort Library By",action:nil,keyEquivalent:"").submenu=SideOrder.menu()
        }
    }
}
/// The menu of a selection. `n` is how many songs it was opened on.
struct PickMenu:View {
    let p:Player,n:Int,own:Bool
    var spoken=false
    private func act(_ f:@escaping (Picks)->Void)->()->Void {{[p,n] in if p.picks.count==n {f(p.picks)} else {p.say(Player.changed,for:4)}}}
    var body:some View {
        Button("Add to queue",action:act{$0.queue()})
        Button("Copy song links",action:act{$0.copy()})
        if let e=p.edit {
            Button("Like all",action:act{$0.like(true)})
            Button("Unlike all",action:act{$0.like(false)})
            if !spoken {
                Menu("Add to playlist"){
                    Button("New playlist…",action:act{$0.newList()})
                    Divider()
                    if let all=e.lists {ForEach(all,id:\.key){l in Button(l.title,action:act{$0.add($0.songs,to:l)})}}
                    else {Text("Loading playlists…")}
                }
            }
            if own {
                if !spoken {Divider()}
                Button("Remove from this playlist",action:act{$0.remove()})
            }
        }
    }
}
/// Some of the songs are in the playlist already.
struct AskAdd:View {
    let p:Player,a:Picks.Ask
    var body:some View {
        let n=a.songs.filter{a.there?.contains($0.key) ?? false}.count
        VStack(alignment:.leading,spacing:14){
            Text(a.there==nil ? "Add these songs?":"Already in this playlist").font(.system(size:18,weight:.bold)).foregroundStyle(Ink.text).accessibilityAddTraits(.isHeader)
            Text(a.there==nil ? tr("%@ is too long to look for songs that are in it already.",tr("“%@”",a.list.title)):tr("%@ of %@ are in %@ already.",n.formatted(),songCount(a.songs.count),tr("“%@”",a.list.title)))
                .font(Face.second).foregroundStyle(soft).fixedSize(horizontal:false,vertical:true)
            HStack(spacing:8){
                Spacer()
                Chip(title:"Cancel",on:false){p.picks.ask=nil}.keyboardShortcut(.cancelAction)
                if a.there != nil && n<a.songs.count {Chip(title:"Add the others",on:false){p.picks.answer(false)}}
                Chip(title:a.there==nil ? "Add":"Add anyway",on:true){p.picks.answer(true)}.keyboardShortcut(.defaultAction)
            }
        }.padding(24).frame(width:400).background(panel).tinted()
    }
}
