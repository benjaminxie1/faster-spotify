import SwiftUI
import AppKit
import Combine

// Liking songs and changing the user's own playlists. Made only when the saved sign-in may do it (Player.canEdit).
// A change shows at once. When Spotify refuses it, the last state Spotify took comes back with a short message.

/// What a song row needs to know about editing; nil when nothing may be changed.
struct RowEdit:Equatable,@unchecked Sendable {
    let e:Edit,liked:Bool,own:Bool,lists:Int,list:String   // list: the playlist the row is in
    nonisolated static func ==(a:Self,b:Self)->Bool {a.e===b.e && a.liked==b.liked && a.own==b.own && a.lists==b.lists && a.list==b.list}
}
extension Player {
    static var changed:String {tr("The list changed meanwhile, so nothing was done. Try again.")}
    /// Where a song is now. A menu that is open keeps the row it was opened on, while the list goes on loading, sorting and changing under it.
    /// nil when it is gone, or when several copies are left and none is where it was.
    func row(of s:Song,_ i:Int)->Int? {
        func song(_ n:Int)->Bool {rows[n].key==s.key && rows[n].kind==s.kind}
        if rows.indices.contains(i),song(i),rows[i].place==s.place {return i}
        let all=rows.indices.filter(song),there=all.filter{rows[$0].place==s.place}
        return there.count==1 ? there[0]:all.count==1 ? all[0]:nil
    }
    /// For playing, the nearest copy will do.
    func play(_ s:Song,_ i:Int){
        guard let n=row(of:s,i) ?? rows.indices.filter({rows[$0].key==s.key && rows[$0].kind==s.kind}).min(by:{abs($0-i)<abs($1-i)}) else{say(Self.changed,for:4);return}
        play(n)
    }
}
/// Moves with every mouse event, so it lives apart from Player.
final class Drag:ObservableObject {
    @Published var from:Int?
    @Published var to=0
    var song:Song?,visit=0,rows=[String]()   // the list as it was picked up from
    weak var scroll:NSScrollView?
}
final class Edit:NSObject,NSMenuDelegate,NSMenuItemValidation {
    unowned let p:Player
    let drag=Drag()
    var lookAfter=0.25, settle=1.0   // seconds: before asking which songs are saved, and before reading an edited page again
    private var watch=[AnyCancellable](), looking=false, again:DispatchWorkItem?
    init(_ p:Player){
        self.p=p;super.init()
        watch=[p.$rows.sink{[weak self] in self?.arrived($0)},p.$now.map{$0?.key}.removeDuplicates().sink{[weak self] _ in self?.lookSoon()}]
        DispatchQueue.main.async{[weak self] in self?.addMenu()}
    }
    func end(){
        watch=[];again?.cancel();jobs=[];undo=nil
        if let item=menuItem {item.menu?.removeItem(item)};menuItem=nil
    }
    private func redraw(){p.objectWillChange.send()}
    private func short(_ s:Song)->String {tr("“%@”",s.title)}

    // MARK: Which songs are saved
    private(set) var known=[String:Bool]()
    private var asked=Set<String>()
    func liked(_ key:String?)->Bool {key.flatMap{known[$0]} ?? false}
    func forgetLikes(){known=known.filter{likes[$0.key] != nil};asked=[]}
    private var land:(place:Int,key:String,visit:Int)?   // the song that went over the edge of a page, to select it there
    private func arrived(_ rows:[Song]){
        if let l=land,!rows.isEmpty {
            land=nil
            DispatchQueue.main.async{[weak self] in   // the rows are not there yet
                guard let p=self?.p,l.visit==p.opened,let i=p.rows.firstIndex(where:{$0.place==l.place && $0.key==l.key}) ?? p.rows.firstIndex(where:{$0.key==l.key}) else{return}
                p.selected=i
            }
        }
        if p.section=="liked" {for s in p.order.near(rows) where likes[s.key]==nil {known[s.key]=true;asked.remove(s.key)}}
        if p.section=="lists" && !rows.isEmpty {keepLists(rows)}
        lookSoon()
    }
    func lookSoon(){
        guard !looking else{return}
        looking=true
        DispatchQueue.main.asyncAfter(deadline:.now()+lookAfter){[weak self] in self?.looking=false;self?.look()}
    }
    private func look(){
        guard p.ready,p.canEdit else{return}
        if p.section=="liked" {for s in p.order.near(p.rows) where known[s.key]==nil && likes[s.key]==nil {known[s.key]=true}}
        var seen=Set<String>()
        let shown=((p.section=="lists" ? []:p.order.near(p.rows).filter{$0.kind=="track"})+[p.now].compactMap{$0}.filter{$0.kind=="track"}).map{$0.key}
        let new=shown.filter{k in known[k]==nil && !asked.contains(k) && !k.isEmpty && k.allSatisfy{$0.isASCII && ($0.isLetter || $0.isNumber)} && seen.insert(k).inserted}
        if known.count>600 {let on=Set(shown);known=known.filter{on.contains($0.key) || likes[$0.key] != nil}}
        for start in stride(from:0,to:new.count,by:40) {
            let some=Array(new[start..<min(start+40,new.count)])
            asked.formUnion(some)
            p.helper("saved",some.joined(separator:",")){[weak self] r in
                guard let self else{return}
                let list=(r["data"] as? Object)?["saved"] as? [Bool] ?? []
                for (n,k) in some.enumerated() where self.asked.remove(k) != nil && n<list.count {self.known[k]=list[n]}   // a like pressed meanwhile is newer
                self.redraw()
            }
        }
    }

    // MARK: Likes and names: one request at a time for each, then the newest value
    private struct Change<V:Equatable> {var good:V?,sent:V,want:V}
    private var likes=[String:Change<Bool>](), names=[String:Change<String>]()
    private func change<V:Equatable>(_ all:ReferenceWritableKeyPath<Edit,[String:Change<V>]>,_ key:String,from:V?,to:V,ask:@escaping (V)->(String,String),show:@escaping (V?)->Void,done:@escaping ()->Void){
        show(to)
        if self[keyPath:all][key] != nil {self[keyPath:all][key]!.want=to;return}
        self[keyPath:all][key]=Change(good:from,sent:to,want:to)
        func go(_ v:V){
            let (op,value)=ask(v)
            p.helper(op,value){[weak self] r in
                guard let self,var c=self[keyPath:all][key] else{return}
                let err=r["error"] as? String
                if err==nil {c.good=c.sent}
                if c.want != c.sent && c.want != c.good {c.sent=c.want;self[keyPath:all][key]=c;go(c.want);return}
                self[keyPath:all][key]=nil
                if let err,c.want==c.sent {show(c.good);self.p.say(err)}
                done()
            }
        }
        go(to)
    }
    /// `to` is what the button said it would do. Without it, the other way round.
    func like(_ s:Song,to want:Bool?=nil){
        guard s.kind=="track" else{return}   // own files and episodes are not songs Spotify can like
        if let want,known[s.key]==want {return}
        asked.remove(s.key)
        change(\.likes,s.key,from:known[s.key],to:want ?? !liked(s.key),ask:{($0 ? "like":"unlike",s.key)},show:{[weak self] in self?.known[s.key]=$0;self?.redraw()}){[weak self] in
            guard let self else{return}
            self.p.forget("liked:");self.p.order.like(s,self.liked(s.key));self.refreshSoon()
        }
    }
    private var naming:Int?   // the visit whose heading is a text field
    var renaming:Bool {naming==p.opened && mine}
    var mine:Bool {own && p.playlist?.mine==true}   // a shared playlist can be changed, but only its owner may rename it
    func startRename(){if mine && page() != nil {naming=p.opened;redraw()}}
    func stopRename(){if naming != nil {naming=nil;redraw()}}
    func rename(_ text:String){
        guard renaming,let list=p.playlist else{return}
        let name=text.trimmingCharacters(in:.whitespacesAndNewlines)
        stopRename()
        guard !name.isEmpty && name != list.title else{return}
        change(\.names,list.key,from:list.title,to:name,ask:{("plRename",list.key+":"+$0)},show:{[weak self] in self?.show(name:$0 ?? list.title,list.key)}){[weak self] in
            self?.p.forget("lists:");self?.refreshSoon()
        }
    }
    /// The name is also in the history and in the menu.
    private func show(name:String,_ key:String){
        update(key){$0.title=name}
    }
    private func update(_ key:String,_ change:(inout Song)->Void){
        func new(_ s:Song?)->Song? {guard var s,s.key==key,s.kind=="playlist" else{return s};change(&s);return s}
        func moved(_ r:Route)->Route {Route(tab:r.tab,query:r.query,playlist:new(r.playlist),offset:r.offset,selected:r.selected)}
        p.playlist=new(p.playlist);p.back=p.back.map(moved);p.forwardStack=p.forwardStack.map(moved)
        if let l=lists {keepLists(l.map{new($0)!})}
    }

    // MARK: The user's playlists
    private(set) var lists:[Song]?, listsVersion=0
    private var listsAsked=Date.distantPast
    private func keepLists(_ rows:[Song]){
        let own=rows.filter{$0.own};guard own != lists else{return}
        lists=own;listsVersion+=1
    }
    /// Asked for when a pointer reaches a song or the menu opens, so launch does not wait for it.
    func wantLists(){
        guard Date().timeIntervalSince(listsAsked)>(lists==nil ? 10:120) else{return}
        listsAsked=Date()
        p.helper("lists",""){[weak self] r in
            guard let self,let rows=r["data"] as? [Object] else{return}
            let all=rows.compactMap(Song.init);self.keepLists(all)
            for l in all where l.own {self.update(l.key){$0.own=true;$0.mine=l.mine}}   // pages opened before this was known
            self.redraw()
            if let m=self.listMenu {self.menuNeedsUpdate(m)}
        }
    }
    func add(_ s:Song,to list:Song,made:Bool=false){
        guard s.kind=="track" else{return}
        p.helper("plAdd",list.key+":"+s.key){[weak self] r in
            guard let self else{return}
            if let err=r["error"] as? String {self.p.say(made ? tr("Made %@, but the song was not added. %@",self.short(list),tr(err)):err);return}
            self.p.say(tr("Added to %@",self.short(list)),for:2.5)
            self.p.order.doubt("playlist:"+list.key);self.p.forget("playlist:\(list.key):");self.refreshSoon()
        }
    }
    var creating:Song? {didSet{redraw()}}   // the song a new playlist is being named for
    func create(_ text:String){
        let name=text.trimmingCharacters(in:.whitespacesAndNewlines)
        guard let s=creating,!name.isEmpty else{return}
        creating=nil
        p.helper("plCreate",name){[weak self] r in
            guard let self else{return}
            guard let d=r["data"] as? Object,var list=Song(d) else{self.p.say(r["error"] as? String ?? "Spotify didn’t make the playlist.");return}
            list.own=true;list.mine=true;self.keepLists([list]+(self.lists ?? []));self.p.forget("lists:")
            if self.lists?.count==1 {self.listsAsked = .distantPast}   // the others may not have been read yet
            self.add(s,to:list,made:true);self.refreshSoon()
        }
    }

    // MARK: Songs in the open playlist
    // Changes go out one by one, because each position depends on the change before it.
    private final class Job {
        enum Kind {case move(from:Int,end:Int),turn(from:Int,by:Int),remove,restore([Int])}
        let list:Song,visit:Int,song:Song
        var kind:Kind,before:[Song],after:[Song],started=false,sent=false
        var copies=[Int](), clean=false
        var total:Int?,doubt=false,told = -1,unread:Int?   // songs before a removal; whether some of the copies may be unknown; the message that said so; the page that was taken as it stood on screen
        init(_ list:Song,_ visit:Int,_ song:Song,_ kind:Kind,_ before:[Song],_ after:[Song]){self.list=list;self.visit=visit;self.song=song;self.kind=kind;self.before=before;self.after=after}
    }
    /// Changes on screen that Spotify has not taken yet.
    var saving:Bool {!jobs.isEmpty || !likes.isEmpty || !names.isEmpty || pressed != nil}
    private var changes=0   // to know that nothing came after one
    private var jobs=[Job](), base=[Song]()   // base: the rows as Spotify last had them
    var own:Bool {p.section=="playlist" && p.playlist?.own==true}
    var midway:Bool {jobs.last?.visit==p.opened}   // a change to the list on screen is on its way
    /// Every song of the list as far as it is here: the page, or all of it while sorted or searched. Changes are worked out on these.
    private var all:[Song] {p.order.on ? p.order.songs:p.rows}
    private func put(_ rows:[Song]){if p.order.on {p.order.set(rows)} else {p.rows=rows}}
    private var here:String {p.section+":"+(p.section=="playlist" ? (p.playlist?.key ?? "")+":":"")+String(p.offset)}
    /// The playlist on screen, when it can be changed now.
    private func page()->Song? {
        guard p.canEdit && p.ready && own && !p.busy && !p.stale,let list=p.playlist else{return nil}
        if let j=jobs.last {
            if case .turn=j.kind {return nil}
            if j.visit != p.opened {p.say("Still saving the last change. Try again in a moment.",for:2.5);return nil}
        }
        if p.order.on && !p.order.sure {p.say("Wait until the whole list has loaded.",for:2.5);return nil}
        return list
    }
    /// Rows with their positions in the whole playlist.
    private func placed(_ rows:[Song],_ offset:Int)->[Song] {
        rows.enumerated().map{i,s in var s=s;s.place=s.place ?? offset+i;return s}
    }
    private func enqueue(_ j:Job){
        if jobs.isEmpty {base=all}
        checking=nil;if let j=pressed {pressed=nil;cannot(j)}   // another change came first
        p.generation+=1;undo=nil;redo=nil   // a page asked for before this change is out of date
        changes+=1;put(j.after);jobs.append(j);run()
    }
    /// Says why not, once.
    private func movable()->Bool {
        guard let why=p.order.fixed else{return true}
        if p.message != why {p.say(why,for:5)}
        return false
    }
    /// `to` is the row it lands in front of; the row count means the end of the page.
    func move(_ i:Int,to:Int){
        guard movable(),let list=page(),p.rows.indices.contains(i),(0...p.rows.count).contains(to),to != i,to != i+1 else{return}
        var r=placed(p.rows,p.offset)
        let from=r[i].place!,before=to<r.count ? r[to].place!:r[r.count-1].place!+1,end=before>from ? before-1:before
        for k in r.indices {
            var q=r[k].place!
            if k==i {q=end} else {if q>from {q-=1};if q>=end {q+=1}}
            r[k].place=q
        }
        let s=r.remove(at:i),at=to>i ? to-1:to;r.insert(s,at:at)
        if let last=jobs.last,!last.started,case .move(let first,let was)=last.kind,was==from {   // a key held down: one longer move
            p.generation+=1;undo=nil;p.rows=r;last.after=r;last.kind = .move(from:first,end:end)
            if first==end {jobs.removeLast()}
            p.selected=at
        }else{
            let j=Job(list,p.opened,s,.move(from:from,end:end),p.rows,r)
            enqueue(j);if p.rows==r {p.selected=at}
        }
    }
    /// One step up or down. At the edge of a page the song goes on to the next one, and so does the view.
    func nudge(_ i:Int,_ by:Int){
        guard movable() else{return}
        if p.rows.indices.contains(i+by) {move(i,to:by<0 ? i-1:i+2);return}
        guard let list=page(),p.rows.indices.contains(i),by<0 ? p.offset>0:p.more else{return}
        enqueue(Job(list,p.opened,p.rows[i],.turn(from:placed(p.rows,p.offset)[i].place!,by:by),p.rows,p.rows))
    }
    /// For menus: they say which song they are about, and of which playlist.
    func on(_ s:Song,_ i:Int,_ list:String,_ act:(Int)->Void){
        guard own,p.playlist?.key==list,!p.busy,!p.stale,let n=p.row(of:s,i) else{p.say(Player.changed,for:4);return}
        act(n)
    }
    func remove(_ i:Int){
        guard let list=page(),p.rows.indices.contains(i) else{return}
        let song=p.rows[i],key=song.key,at=p.selected-p.rows.prefix(p.selected).filter{$0.key==key}.count
        let before=placed(all,p.offset),gone=before.filter{$0.key==key}.map{$0.place!}
        let after=before.filter{$0.key != key}.map{s in var s=s;let q=s.place!;s.place=q-gone.filter{$0<q}.count;return s}
        let j=Job(list,p.opened,song,.remove,before,after)
        j.clean=p.order.on || jobs.isEmpty && p.pages[here]?.rows==p.rows;if j.clean {j.copies=gone}
        enqueue(j)
        guard all.count==after.count else{return}   // refused already
        p.selected=max(0,min(p.rows.count-1,at))
        if !j.sent {offer(j,gone.count)} else if j.doubt {tell(j,j.copies.count)} else {offer(j,j.copies.count)}
    }
    private func run(){
        guard let j=jobs.first,!j.started else{return}
        guard j.visit==p.opened else{drop();return}
        j.started=true
        switch j.kind {
        // The song goes along with its place: someone else may have changed the playlist since it was read.
        case .move(let from,let end):ask(j,"plMove","\(from):\(end>from ? end+1:end):\(j.song.key)"){[weak self] in self?.finish(j)}
        case .turn(let from,let by):
            ask(j,"plMove","\(from):\(by<0 ? from-1:from+2):\(j.song.key)"){[weak self] in
                guard let self else{return}
                self.finish(j)
                guard j.visit==self.p.opened else{return}
                let at=max(0,from+by);self.p.offset=at/50*50;self.p.load();self.land=(at,j.song.key,self.p.opened);self.arrived(self.p.rows)
            }
        case .remove:if p.order.on && p.order.far {confirm(j)} else {count(j)}
        case .restore(let places):restore(j,places)
        }
    }
    private func ask(_ j:Job,_ op:String,_ value:String,_ next:@escaping ()->Void){
        j.sent=true
        p.helper(op,j.list.key+":"+value){[weak self] r in
            guard let self,self.jobs.first===j else{return}
            if let err=r["error"] as? String {self.fail(j,err)} else {next()}
        }
    }
    private func finish(_ j:Job){
        jobs.removeFirst();base=j.after
        p.order.changed("playlist:"+j.list.key,here:j.visit==p.opened)
        p.forget("playlist:\(j.list.key):");run();refreshSoon()
    }
    private func fail(_ j:Job,_ err:String){
        jobs=[];undo=nil;redo=nil;checking=nil;pressed=nil
        if j.visit==p.opened {put(base);p.selected=p.rows.firstIndex{$0.key==j.song.key} ?? max(0,min(p.rows.count-1,p.selected))}
        p.order.doubt("playlist:"+j.list.key)
        p.forget("playlist:\(j.list.key):");p.say(j.visit==p.opened ? err:tr("%@ was not changed. %@",short(j.list),tr(err)));refreshSoon()
    }
    /// The user left before these were sent.
    private func drop(){
        guard let j=jobs.first else{return}
        jobs=[];undo=nil;checking=nil;pressed=nil;left(j)
        p.order.doubt("playlist:"+j.list.key)
        p.forget("playlist:\(j.list.key):");refreshSoon()
    }
    /// Removing a song takes every copy of it, so first find the copies on other pages: only then can Undo put them all back.
    /// Up to `countAll` songs all pages are read, two at a time. A longer playlist is not: the song must go before the listener does.
    /// There, the number of songs before and after tells whether copies went that nobody saw. See `verify`.
    private func count(_ j:Job){
        var next=0,end=Int.max,flying=0
        func ask(){
            while next<end,flying<(j.total==nil ? 1:2) {
                let at=next;next+=50
                if j.clean && at==p.offset {if !p.more {end=next};continue}
                flying+=1
                p.helper("playlist","\(j.list.key):\(at)"){[weak self] r in
                    guard let self,self.jobs.first===j,!j.sent else{return}
                    guard j.visit==self.p.opened else{self.drop();return}
                    if let err=r["error"] as? String {self.fail(j,err);return}
                    let d=r["data"] as? Object
                    flying-=1
                    if let t=d?["total"] as? Int {
                        if let was=j.total,was != t {j.doubt=true}   // someone is changing it right now
                        j.total=t;end=min(end,t)
                    }
                    if (j.total ?? .max)>Self.countAll,end>Self.countTo {end=Self.countTo;j.doubt=true}
                    if d?["more"] as? Bool != true {end=min(end,at+50)}
                    j.copies+=self.placed((d?["items"] as? [Object] ?? []).compactMap(Song.init),at).filter{$0.key==j.song.key}.map{$0.place!}
                    ask()
                }
            }
            guard flying==0,next>=end,self.jobs.first===j,!j.sent else{return}
            // Earlier pages were read just now, this one when it was opened.
            if j.clean || p.offset>=end {j.unread=p.offset}
            if p.offset>=end {j.copies=Array(Set(j.copies+placed(j.before,p.offset).filter{$0.key==j.song.key}.map{$0.place!}))}
            takeOut(j)
        }
        ask()
    }
    /// After a removal whose copies could not all be counted: Undo is offered only when no more songs went than are known.
    private func verify(_ j:Job,again:Bool=false){
        let mine=changes
        p.helper("playlist","\(j.list.key):\(j.unread ?? 0)"){[weak self] r in
            guard let self,mine==self.changes else{return}
            let asked=self.pressed===j,here=j.visit==self.p.opened
            let went=((r["data"] as? Object)?["total"] as? Int).flatMap{now in j.total.map{$0-now}}
            if here,went==0,!again {   // Spotify may still answer with the list from before
                DispatchQueue.main.asyncAfter(deadline:.now()+self.settle){[weak self] in if let self,mine==self.changes {self.verify(j,again:true)}};return
            }
            // Someone else may have moved the songs before the removal. The number of songs does not tell, but their places do.
            let seen=self.placed(((r["data"] as? Object)?["items"] as? [Object] ?? []).compactMap(Song.init),j.unread ?? 0)
            let should=Dictionary(self.placed(j.after,j.unread ?? 0).map{($0.place!,$0.key)},uniquingKeysWith:{a,_ in a})
            let moved=j.unread != nil && seen.contains{s in should[s.place!].map{$0 != s.key} ?? false}
            if self.checking===j {self.checking=nil}
            if asked {self.pressed=nil}
            if !here {if asked {self.left(j)};return}
            if went==j.copies.count,moved {if asked {self.changed(j)}}
            else if went==j.copies.count {
                j.doubt=false
                if asked {self.putBack(j)} else if j.told==self.p.notice,!self.p.message.isEmpty {self.offer(j,j.copies.count)}
            }
            else if asked {self.cannot(j)}
            else if let went,went>j.copies.count,j.told==self.p.notice,!self.p.message.isEmpty {self.tell(j,went)}
            self.redraw()
        }
    }
    private var checking:Job?, pressed:Job?   // the removal `verify` is looking at; the same once Undo was pressed for it, which then waits for the answer
    private func cannot(_ j:Job){p.say(tr("%@ can’t be put back, because it’s not certain where every copy was.",short(j.song)),for:5)}
    private func changed(_ j:Job){p.say(tr("This playlist was changed somewhere else, so %@ can’t be put back where it was.",short(j.song)),for:5)}
    private func left(_ j:Job){p.say(tr("Your last change to %@ was not saved, because you left it.",short(j.list)))}
    /// A list that was sorted a while ago: look whether the song is still where it was, or Undo would put it somewhere else.
    private func confirm(_ j:Job,_ n:Int=0){
        guard n<j.copies.count else{takeOut(j);return}
        let at=j.copies[n]
        p.helper("playlist","\(j.list.key):\(at)"){[weak self] r in
            guard let self,self.jobs.first===j else{return}
            guard j.visit==self.p.opened else{self.drop();return}
            if let err=r["error"] as? String {self.fail(j,err);return}
            let first=(((r["data"] as? Object)?["items"] as? [Object])?.first).flatMap(Song.init)
            if first?.key==j.song.key && first?.place==at {self.confirm(j,n+1)}
            else {self.fail(j,"This playlist was changed somewhere else, so nothing was removed. Try again.")}
        }
    }
    private func takeOut(_ j:Job){
        j.copies.sort()
        // Copies on earlier pages move everything on this one up.
        let first=j.before.first?.place ?? 0,n=j.copies.filter{$0<first}.count
        if n>0 {
            func up(_ rows:[Song])->[Song] {rows.map{s in var s=s;s.place=s.place.map{$0-n};return s}}
            j.after=up(j.after);p.rows=up(p.rows)
            for k in jobs.dropFirst() {
                k.before=up(k.before);k.after=up(k.after)
                if case .move(let a,let b)=k.kind {k.kind = .move(from:a-n,end:b-n)}
                if case .turn(let a,let b)=k.kind {k.kind = .turn(from:a-n,by:b)}
            }
        }
        if j.doubt {checking=j}
        if undo?.job===j,offered {
            if j.doubt {undo=nil;tell(j,j.copies.count)} else if undo?.count != j.copies.count {offer(j,j.copies.count)}
        }
        ask(j,"plRemove",j.song.key){[weak self] in self?.finish(j);if j.doubt {self?.verify(j)}}
    }

    static let countAll=1000,countTo=300   // songs

    // MARK: Undo
    private var undo:(job:Job,count:Int,notice:Int)?
    private var offered:Bool {undo.map{$0.notice==p.notice && !p.message.isEmpty && $0.job.visit==p.opened} ?? false}
    var canUndo:Bool {offered || (checking.map{$0.told==p.notice && !p.message.isEmpty && $0.visit==p.opened} ?? false)}
    private var redo:(key:String,visit:Int,notice:Int)?
    var canRedo:Bool {redo.map{$0.notice==p.notice && !p.message.isEmpty && $0.visit==p.opened} ?? false}
    func redoRemove(){
        guard canRedo,let r=redo,let i=p.rows.firstIndex(where:{$0.key==r.key}) else{return}
        redo=nil;remove(i)
    }
    private func offer(_ j:Job,_ count:Int){
        tell(j,count);undo=(j,count,p.notice);redraw()
    }
    private func tell(_ j:Job,_ count:Int){
        p.say(count>1 ? tr("Removed all %lld copies of %@",count,short(j.song)):tr("Removed %@",short(j.song)),for:8)
        j.told=p.notice;redraw()
    }
    func undoRemove(){
        guard canUndo else{return}
        if !offered,let j=checking {pressed=j;p.say(tr("Putting back %@…",short(j.song)));redraw();return}
        guard let j=undo?.job,page() != nil else{return}
        putBack(j)
    }
    private func putBack(_ j:Job){
        undo=nil
        guard page() != nil else{cannot(j);return}
        // The list may have been read again since. Then the places are only right if nobody else changed it.
        let now=Dictionary(placed(all,p.offset).map{($0.place!,$0.key)},uniquingKeysWith:{a,_ in a})
        func fits(_ rows:[Song])->Bool {!rows.contains{s in s.place.flatMap{now[$0]}.map{$0 != s.key} ?? false}}
        // Spotify may have answered with the list from before the removal. Then the song is there too, just where it was.
        let late=fits(j.before) && j.before.allSatisfy{$0.key != j.song.key || now[$0.place!]==$0.key}
        guard fits(j.after) || late else{
            changed(j);return
        }
        p.say(tr("Put back %@",short(j.song)),for:8)
        let said=p.notice
        if j.sent {enqueue(Job(j.list,j.visit,j.song,.restore(j.copies),all,j.before))}
        else {jobs.removeAll{$0===j};p.generation+=1;put(j.before);run();refreshSoon()}
        if let i=p.rows.firstIndex(where:{$0.key==j.song.key}) {p.selected=i}
        redo=(j.song.key,j.visit,said);redraw()
    }
    /// From the top down, so each copy lands exactly where it was.
    private func restore(_ j:Job,_ places:[Int]){
        guard let at=places.first else{finish(j);return}
        ask(j,"plAdd","\(j.song.key):\(at)"){[weak self] in self?.restore(j,Array(places.dropFirst()))}
    }
    /// Reads the page on screen again once things are quiet.
    private func refreshSoon(){
        again?.cancel()
        let w=DispatchWorkItem{[weak self] in self?.refresh()}
        again=w;DispatchQueue.main.asyncAfter(deadline:.now()+settle,execute:w)
    }
    private func refresh(){
        guard p.ready,p.canEdit,jobs.isEmpty,["liked","playlist","lists"].contains(p.section),p.order.on || p.pages[here]==nil else{return}
        if p.busy || drag.from != nil {refreshSoon();return}
        if p.order.on && p.order.sure {p.order.settle();return}   // reading thousands of songs again for each change is too much
        p.load(select:p.selected,quiet:true)
    }

    // MARK: Drag
    static let rowHeight:CGFloat=56
    func dragged(from y:CGFloat,to now:CGFloat){
        if drag.from==nil {
            let i=Int(y/Self.rowHeight);guard p.rows.indices.contains(i),movable(),page() != nil else{return}
            drag.song=p.rows[i];drag.visit=p.opened;drag.rows=p.rows.map{$0.key};drag.from=i
            func all(_ v:NSView)->[NSView] {[v]+v.subviews.flatMap(all)}
            drag.scroll=delegate.w.contentView.flatMap{all($0).compactMap{$0 as? NSScrollView}.max{($0.documentView?.frame.height ?? 0)<($1.documentView?.frame.height ?? 0)}}
        }
        let to=max(0,min(p.rows.count,Int((now/Self.rowHeight).rounded())))
        if drag.to != to {drag.to=to}
        if let e=NSApp.currentEvent,e.type == .leftMouseDragged {drag.scroll?.documentView?.autoscroll(with:e)}
    }
    func dropped(){
        guard let i=drag.from else{return}
        drag.from=nil
        let same=drag.visit==p.opened && p.rows.map{$0.key}==drag.rows;drag.rows=[]
        if same {move(i,to:drag.to)} else {p.say(Player.changed,for:4)}   // the line was drawn between other songs
    }

    // MARK: Menu bar, the keyboard's way to all of this
    private(set) var menuItem:NSMenuItem?
    private weak var listMenu:NSMenu?
    private func addMenu(){
        guard menuItem==nil,!watch.isEmpty,let bar=NSApp?.mainMenu else{return}
        let top=NSMenuItem(title:"Song",action:nil,keyEquivalent:""),m=NSMenu(title:"Song")
        func add(_ title:String,_ action:Selector,_ key:String,_ flags:NSEvent.ModifierFlags=[.command]){
            let i=m.addItem(withTitle:title,action:action,keyEquivalent:key);i.keyEquivalentModifierMask=flags;i.target=self
        }
        add("Like Selected Song",#selector(likeSelected),"d")
        add("Like Current Song",#selector(likeCurrent),"D")
        m.addItem(.separator())
        let to=m.addItem(withTitle:"Add Selected Song to Playlist",action:nil,keyEquivalent:""),sub=NSMenu(title:to.title)
        sub.delegate=self;to.submenu=sub;listMenu=sub
        add("Remove from This Playlist",#selector(removeSelected),"\u{8}")
        add("Move Up",#selector(moveUp),String(UnicodeScalar(NSUpArrowFunctionKey)!),[.command,.option])
        add("Move Down",#selector(moveDown),String(UnicodeScalar(NSDownArrowFunctionKey)!),[.command,.option])
        m.addItem(.separator())
        add("Rename This Playlist",#selector(renameShown),"R")
        top.submenu=m;translate(m);top.title=m.title;bar.insertItem(top,at:min(3,bar.items.count));menuItem=top
    }
    func menuNeedsUpdate(_ m:NSMenu){
        wantLists();m.removeAllItems()
        m.addItem(withTitle:tr("New Playlist…"),action:#selector(newList),keyEquivalent:"").target=self
        m.addItem(.separator())
        for l in lists ?? [] {let i=m.addItem(withTitle:l.title,action:#selector(addSelected(_:)),keyEquivalent:"");i.target=self;i.representedObject=l.key}
        if lists==nil {m.addItem(withTitle:tr("Loading playlists…"),action:nil,keyEquivalent:"")}
    }
    /// Without this, every key press would fill the menu and ask for the playlists.
    func menuHasKeyEquivalent(_ menu:NSMenu,for event:NSEvent,target:AutoreleasingUnsafeMutablePointer<AnyObject?>,action:UnsafeMutablePointer<Selector?>)->Bool {false}
    private var picked:Song? {delegate.listShown && p.canQueue(p.selected) && p.rows[p.selected].kind=="track" ? p.rows[p.selected]:nil}
    /// What the menu was opened on, or the key pressed for: macOS asks which items to offer right before. The selection can pass to another song while a menu is open.
    private var aim:(song:Song?,row:Int,list:String,liked:Bool,now:Song?,loved:Bool)?
    private func take()->(song:Song?,row:Int,list:String,liked:Bool,now:Song?,loved:Bool) {
        defer{aim=nil}
        return aim ?? (picked,p.selected,p.playlist?.key ?? "",liked(picked?.key),p.now,liked(p.now?.key))
    }
    func validateMenuItem(_ item:NSMenuItem)->Bool {
        aim=nil;aim=take()
        switch item.action {
        case #selector(likeSelected):item.title=tr(liked(picked?.key) ? "Unlike Selected Song":"Like Selected Song");return picked != nil
        case #selector(likeCurrent):item.title=tr(liked(p.now?.key) ? "Unlike Current Song":"Like Current Song");return p.ready && p.now?.kind=="track"
        case #selector(removeSelected),#selector(moveUp),#selector(moveDown):return own && picked != nil && !renaming
        case #selector(renameShown):return mine && delegate.listShown && !p.busy
        default:return picked != nil
        }
    }
    /// ⌘⌫ also deletes text. Whoever is typing means the text, so it always gets it first.
    func deleteText(_ e:NSEvent,_ field:NSResponder?)->Bool {
        guard e.keyCode==51,e.modifierFlags.contains(.command),let text=field as? NSTextView,text.isEditable else{return false}
        text.doCommand(by:#selector(NSResponder.deleteToBeginningOfLine(_:)));return true
    }
    @objc private func likeSelected(){let a=take();if !delegate.repeating,let s=a.song {like(s,to:!a.liked)}}
    @objc private func likeCurrent(){let a=take();if !delegate.repeating,let s=a.now {like(s,to:!a.loved)}}
    @objc private func removeSelected(){let a=take();if !delegate.repeating,let s=a.song {on(s,a.row,a.list){remove($0)}}}
    @objc private func moveUp(){let a=take();if let s=a.song {on(s,a.row,a.list){nudge($0,-1)}}}
    @objc private func moveDown(){let a=take();if let s=a.song {on(s,a.row,a.list){nudge($0,1)}}}
    @objc private func renameShown(){startRename()}
    @objc private func newList(){creating=take().song}
    @objc private func addSelected(_ i:NSMenuItem){if let s=take().song,let l=lists?.first(where:{$0.key==i.representedObject as? String}) {add(s,to:l)}}
}

// MARK: A sign-in from before likes and edits
extension Player {
    static let again="Sign in again to like songs and edit playlists"
    func checkEdit(){
        canEdit=web.canEdit
        offerEdit=web.editing && !canEdit && !web.defaults.bool(forKey:"noEdit")
    }
    /// The music and the old sign-in go on until Spotify has said yes.
    func signAgain(){
        if web.needsOwnID {askID=true} else {signAgain(as:nil)}
    }
    /// From the client ID screen, which may stand over a sign-in that still works.
    func useID(_ id:String){typedID=id;if ready {askID=false;signAgain(as:id)} else {start(as:id)}}
    func keepID(){askID=false;if !ready && web.signedIn {start()}}
    private func signAgain(as id:String?){
        let mine=epoch
        web.signIn(as:id){[weak self] err in
            guard let self,mine==self.epoch else{return}
            if let err {self.say(err);return}
            self.checkEdit();self.pages=[:];self.order.clear();self.library.clear();self.library.load();self.load(force:true);self.edit?.wantLists()
            self.say(self.canEdit ? "You can now like songs and edit your playlists.":"Spotify didn’t give this permission.",for:6)
        }
        say("Allow it in your browser, then come back.")
    }
    func noEdit(){offerEdit=false;if !mock {web.defaults.set(true,forKey:"noEdit")}}
}
struct SignAgain:View {
    let p:Player,slim:Bool
    var body:some View {
        if slim {icon("heart.text.square",Player.again){p.signAgain()}.padding(.leading,15).padding(.bottom,6)}
        else {
            HStack(alignment:.top,spacing:4){
                Button{p.signAgain()}label:{Text(tr(Player.again)).font(.system(size:12,weight:.medium)).foregroundStyle(accent).fixedSize(horizontal:false,vertical:true).multilineTextAlignment(.leading).contentShape(Rectangle())}.buttonStyle(.plain)
                Spacer(minLength:0)
                icon("xmark","Not now. It stays in the Faster Spotify menu"){p.noEdit()}.font(.system(size:10)).offset(y:-5)
            }.padding(.leading,20).padding(.bottom,8)
        }
    }
}

// MARK: Views
func heart(_ on:Bool,_ title:String,_ action:@escaping ()->Void)->some View {
    icon(on ? "heart.fill":"heart",title,on,size:16,action:action)
}
/// Used in a song's context menu and, without the playlists, as VoiceOver's actions for the row.
struct RowMenu:View {
    let r:RowEdit,i:Int,s:Song
    var spoken=false
    // The song goes along: by the time a line is chosen, row i may be another one.
    func like(){r.e.like(s,to:!r.liked)}
    func move(_ by:Int){r.e.on(s,i,r.list){r.e.nudge($0,by)}}
    func remove(){r.e.on(s,i,r.list){r.e.remove($0)}}
    var body:some View {
        Button(r.liked ? "Unlike":"Like",action:like)
        if !spoken {
            Menu("Add to playlist"){
                Button("New playlist…"){r.e.creating=s}
                Divider()
                if let all=r.e.lists {ForEach(all,id:\.key){l in Button(l.title){r.e.add(s,to:l)}}}
                else {Text("Loading playlists…")}
            }
        }
        if r.own {
            if !spoken {Divider()}
            Button("Move up"){move(-1)}
            Button("Move down"){move(1)}
            Button("Remove from this playlist",action:remove)
        }
    }
}
/// Lets rows be dragged to a new place, with a line where the song will land.
struct Reorder:ViewModifier {
    let e:Edit?
    @GestureState private var on=false
    func body(content:Content)->some View {
        content.coordinateSpace(.named("rows"))
            .simultaneousGesture(DragGesture(minimumDistance:6,coordinateSpace:.named("rows")).updating($on){_,s,_ in s=true}
                .onChanged{e?.dragged(from:$0.startLocation.y,to:$0.location.y)}.onEnded{_ in e?.dropped()},including:e==nil ? .subviews:.all)
            .onChange(of:on){if !on {e?.drag.from=nil}}   // also when the system ends the drag
            .overlay(alignment:.top){if let e {DropLine(d:e.drag)}}
    }
}
struct DropLine:View {
    @ObservedObject var d:Drag
    var body:some View {
        if let from=d.from {
            ZStack(alignment:.top){
                RoundedRectangle(cornerRadius:5).fill(ground.opacity(0.6)).frame(height:Edit.rowHeight).offset(y:CGFloat(from)*Edit.rowHeight)
                Capsule().fill(accent).frame(height:2).offset(y:CGFloat(d.to)*Edit.rowHeight-1)
            }.allowsHitTesting(false).accessibilityHidden(true)
        }
    }
}
/// The heading of an own playlist: its name, or a field to change it.
struct ListTitle:View {
    let e:Edit,title:String,renaming:Bool,mine:Bool
    @State private var text=""
    @FocusState private var focus:Bool
    var body:some View {
        if renaming {
            TextField("Playlist name",text:$text).textFieldStyle(.plain).focused($focus).onSubmit{e.rename(text)}
                .font(.system(size:32,weight:.bold)).padding(.horizontal,10).padding(.vertical,4).background(Ink.surface,in:RoundedRectangle(cornerRadius:8)).overlay{RoundedRectangle(cornerRadius:8).strokeBorder(Ink.active)}.frame(maxWidth:480)
                .onAppear{text=title;DispatchQueue.main.async{focus=true}}.onChange(of:focus){if !focus {e.stopRename()}}
        }else{
            HStack(spacing:6){Text(title).accessibilityAddTraits(.isHeader);if mine {icon("pencil","Rename playlist  ⇧⌘R",size:16){e.startRename()}}}
        }
    }
}
struct NewList:View {
    let e:Edit
    @State private var name=""
    var empty:Bool {name.trimmingCharacters(in:.whitespaces).isEmpty}
    var body:some View {
        VStack(alignment:.leading,spacing:14){
            Text("New playlist").font(.system(size:18,weight:.bold)).foregroundStyle(Ink.text).accessibilityAddTraits(.isHeader)
            TextField("Name",text:$name,prompt:Text("Name").foregroundStyle(soft)).field().onSubmit{e.create(name)}
            Text("Private at first. The song goes straight in.").font(Face.second).foregroundStyle(soft)
            HStack(spacing:8){
                Spacer()
                Chip(title:"Cancel",on:false){e.creating=nil}.keyboardShortcut(.cancelAction)
                Chip(title:"Create",on:true){e.create(name)}.disabled(empty).opacity(empty ? 0.5:1)
            }
        }.padding(24).frame(width:360).background(panel).tinted()
    }
}
