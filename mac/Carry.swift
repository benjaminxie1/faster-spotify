// Dragging songs and albums to the sidebar, and scrolling near an edge, follow Spotifast's behaviour (docs/_guide/using-spotifast.md), MIT, see THIRD_PARTY.md.
import SwiftUI
import AppKit

/// What is being dragged and where it is. Only the few views that can take it watch this, and nothing here runs between drags.
final class Carry:ObservableObject {
    enum Load {case songs([Song]),album(Song),side(Song)}   // side: a row of the library, to another place in it
    unowned let p:Player
    @Published private(set) var at:CGPoint?      // from the window's top left corner
    @Published private(set) var load:Load?
    private(set) var target:String?              // "liked" or "playlist:key", under the pointer
    private var after=false                      // the lower half of it
    private var rowStart:CGFloat=0,rowAt:CGPoint = .zero,inRows=false
    private var lists=[NSScrollView](),timer:Timer?,speed:CGFloat=0
    private weak var scrolling:NSScrollView?,editor:Edit?
    init(_ p:Player){self.p=p}
    var on:Bool {load != nil && at != nil}
    var side:Song? {if case .side(let s)=load {return s};return nil}
    var label:String {
        switch load {
        case .songs(let s):s.count>1 ? tr("%@ and %lld more",s[0].title,s.count-1):s[0].title
        case .album(let s),.side(let s):s.title
        case nil:""
        }
    }
    func lift(_ new:Load?){
        guard load==nil,let new else{return}
        func all(_ v:NSView)->[NSView] {[v]+v.subviews.flatMap(all)}
        lists=delegate.w.contentView.map{all($0).compactMap{$0 as? NSScrollView}} ?? []
        target=nil;load=new
    }
    /// A drag inside the list on screen: the row it began on, and for an own playlist the place it would land.
    func rows(_ y:CGFloat,_ now:CGPoint,_ e:Edit?){
        if load==nil {
            let i=Int(y/Edit.rowHeight);guard p.rows.indices.contains(i),!p.stale else{return}
            let s=p.rows[i]
            lift(s.kind=="track" ? .songs(p.picks.many && p.picks.has(s) ? p.picks.songs:[s]):s.kind=="album" ? .album(s):nil)
            rowStart=y;inRows=true;editor=e
        }
        rowAt=now;place()
    }
    private func place(){
        guard inRows,let e=editor,e.own,p.order.fixed==nil else{return}
        e.dragged(from:rowStart,to:rowAt.y)
        let out=rowAt.x<0;if e.drag.away != out {e.drag.away=out}
    }
    func move(_ to:CGPoint){if load != nil {at=to;edge()}}
    /// A row of the sidebar says that the pointer is over it, or no longer. half: 1 upper, 2 lower, 0 not here.
    func over(_ id:String,_ half:Int){if half>0 {target=id;after=half==2} else if target==id {target=nil}}
    /// The list under a point that can scroll up or down.
    func under(_ at:CGPoint)->NSScrollView? {
        lists.filter{s in s.window != nil && frame(s).contains(at) && (s.documentView?.frame.height ?? 0)>s.contentView.bounds.height+1}.min{$0.frame.height*$0.frame.width<$1.frame.height*$1.frame.width}
    }
    private func frame(_ v:NSView)->CGRect {
        guard let w=v.window?.contentView else{return .zero}
        let f=v.convert(v.bounds,to:nil);return CGRect(x:f.minX,y:w.bounds.height-f.maxY,width:f.width,height:f.height)
    }
    /// The sidebar's rows are drawn past its edges, where they can't be seen: only what shows can take something.
    func inSide(_ at:CGPoint)->Bool {at.x<sideWidth && lists.contains{frame($0).contains(at)}}
    func drop(_ e:Edit?=nil){
        let load=load,to=target,after=after,rows=inRows
        if let to,load != nil {
            e?.drag.from=nil;cancel()
            switch load {
            case .songs(let s):give(s,to)
            case .album(let a):p.picks.album(a){[weak self] in self?.give($0,to)}
            case .side(let s):if let i=to.firstIndex(of:":") {p.library.order.place(s,by:String(to[to.index(after:i)...]),after:after)}
            case nil:break
            }
            return
        }
        let moved=rows && (e?.own ?? false),away=rowAt.x<0
        cancel()
        guard moved,let e else{return}
        if e.drag.from != nil {if away {e.drag.from=nil} else {e.dropped()}}
        else if !away {_=e.movable()}   // says why songs can't be moved now
    }
    private func give(_ songs:[Song],_ to:String){
        guard let e=p.edit,!songs.isEmpty else{return}
        if to=="liked" {
            e.likeAll(songs,to:true){[weak p] _,err in p?.say(err ?? tr("Added to %@",tr("“%@”",tr("Liked Songs"))),for:err==nil ? 2.5:nil)}
        }else if let list=p.library.rows["lists"]?.first(where:{"playlist:"+$0.key==to}) {p.picks.add(songs,to:list)}
    }
    func cancel(){
        timer?.invalidate();timer=nil;speed=0;lists=[];inRows=false;editor=nil;target=nil
        if load != nil {load=nil};if at != nil {at=nil}
    }

    // MARK: Near an edge the list under the pointer scrolls, faster the closer it is
    static let reach:CGFloat=48
    static func speed(_ y:CGFloat,_ height:CGFloat)->CGFloat {   // points a second
        let up=reach-y,down=y-(height-reach)
        return up>0 ? -900*min(1,up/reach):down>0 ? 900*min(1,down/reach):0
    }
    private func edge(){
        guard let at,let s=under(at) else{halt();return}
        let f=frame(s);speed=Self.speed(at.y-f.minY,f.height);scrolling=s
        if speed==0 {halt()} else if timer==nil {
            let t=Timer(timeInterval:1/60,repeats:true){[weak self] _ in self?.step()}
            timer=t;RunLoop.main.add(t,forMode:.common)
        }
    }
    private func halt(){timer?.invalidate();timer=nil;speed=0}
    private func step(){
        guard let s=scrolling,let d=s.documentView,load != nil else{halt();return}
        let clip=s.contentView,was=clip.bounds.minY,low = -s.contentInsets.top,high=max(low,d.frame.height-clip.bounds.height+s.contentInsets.bottom)
        let now=max(low,min(high,was+speed/60))
        if now==was {halt();return}
        clip.scroll(to:NSPoint(x:clip.bounds.minX,y:now));s.reflectScrolledClipView(clip)
        if inRows,at.map({$0.x>=sideWidth}) ?? false {rowAt.y+=now-was;place()}
    }
}
/// Lets one thing be picked up and carried to the sidebar.
struct Lift:ViewModifier {
    let p:Player,load:()->Carry.Load?
    var always=false   // also without permission to change playlists
    @GestureState private var on=false
    func body(content:Content)->some View {
        content.simultaneousGesture(DragGesture(minimumDistance:6,coordinateSpace:.global).updating($on){_,s,_ in s=true}
            .onChanged{p.carry.lift(load());p.carry.move($0.location)}.onEnded{_ in p.carry.drop()},including:always || p.canEdit ? .all:.subviews)
            .onChange(of:on){if !on {p.carry.cancel()}}
    }
}
extension View {
    /// A song, with the rest of the selection if it is part of one, or an album.
    func carried(_ p:Player,_ s:Song)->some View {
        modifier(Lift(p:p,load:{s.kind=="track" ? .songs(p.picks.many && p.picks.has(s) ? p.picks.songs:[s]):s.kind=="album" ? .album(s):nil}))
    }
}
/// Over a row of the sidebar: a frame when songs can go in, a line where a row of the library would land.
struct DropSpot:View {
    @ObservedObject var c:Carry
    let id:String,takes:Bool
    var body:some View {
        if c.on,let at=c.at {
            GeometryReader{g in
                let f=g.frame(in:.global),over=f.contains(at) && c.inSide(at) && (c.side==nil ? takes:id != "liked"),low=at.y>f.midY
                ZStack(alignment:low ? .bottom:.top){
                    Color.clear
                    if over {
                        if c.side==nil {RoundedRectangle(cornerRadius:6).strokeBorder(Ink.accent,lineWidth:2)} else {Capsule().fill(Ink.accent).frame(height:2)}
                    }
                }.onChange(of:over ? (low ? 2:1):0,initial:true){c.over(id,$1)}
            }.allowsHitTesting(false).accessibilityHidden(true)
        }
    }
}
/// What is carried, beside the pointer.
struct CarryTag:View {
    @ObservedObject var c:Carry
    var body:some View {
        if c.on,let at=c.at {
            Text(c.label).font(Face.label).foregroundStyle(Ink.text).lineLimit(1).padding(.horizontal,12).frame(height:30).frame(maxWidth:240).fixedSize()
                .background(Ink.overlay,in:Capsule()).shadow(color:.black.opacity(0.35),radius:6,y:2)
                .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading).offset(x:at.x+14,y:at.y+8).allowsHitTesting(false).accessibilityHidden(true)
        }
    }
}
