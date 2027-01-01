import SwiftUI
import AppKit
import Combine

/// Where the island goes. A screen with a notch comes first, wherever the menu bar is: the island hugs that notch.
/// Without one it is a small pill in the middle of the menu bar, or in the same spot when that bar hides.
struct IslandPlace:Equatable {
    struct Screen {var frame:NSRect,notch:NSRect?,menu:CGFloat}   // menu: height of the menu bar, 0 while it hides
    static let body=NSSize(width:372,height:138),pill=NSSize(width:62,height:22)
    let rest:NSRect,open:NSRect,notch:CGFloat   // the notch's height, 0 without one
    init?(_ screens:[Screen]){
        guard let s=screens.first(where:{$0.notch != nil}) ?? screens.first else{return nil}
        let size:NSSize,top:CGFloat,middle:CGFloat
        if let n=s.notch {
            notch=n.height;size=NSSize(width:(n.width+2*(n.height+2)).rounded(.up),height:n.height);top=s.frame.maxY;middle=n.midX
        }else{
            notch=0;size=Self.pill;top=s.frame.maxY-max(1,((s.menu-size.height)/2).rounded(.down));middle=s.frame.midX
        }
        rest=NSRect(x:(middle-size.width/2).rounded(),y:top-size.height,width:size.width,height:size.height)
        let wide=max(rest.width,Self.body.width+rest.width.truncatingRemainder(dividingBy:2)),high=Self.body.height+notch   // both odd or both even: they share one middle
        open=NSRect(x:rest.midX-wide/2,y:top-high,width:wide,height:high)
    }
    /// In full screen the notch stands in a black band, so the island covers nothing there. A pill would cover the film: it stays away.
    var spaces:NSWindow.CollectionBehavior {[.canJoinAllSpaces,.stationary,.ignoresCycle,notch>0 ? .fullScreenAuxiliary:.fullScreenNone]}
    static func screens()->[Screen] {
        NSScreen.screens.map{s in
            let f=s.frame,h=s.safeAreaInsets.top
            guard h>0,let l=s.auxiliaryTopLeftArea,let r=s.auxiliaryTopRightArea,l.width+r.width<f.width else{return Screen(frame:f,notch:nil,menu:f.maxY-s.visibleFrame.maxY)}
            return Screen(frame:f,notch:NSRect(x:f.minX+l.width,y:f.maxY-h,width:f.width-l.width-r.width,height:h),menu:h)
        }
    }
}
/// What the island shows. Its own object, so typing, lists and the clock never redraw it.
final class IslandState:ObservableObject {
    @Published var song:Song?
    @Published var playing=false
    @Published var liked:Bool?   // nil when this song can't be liked
    @Published var open=false
    @Published var place:IslandPlace
    init(_ place:IslandPlace){self.place=place}
}
/// A small player around the notch. It grows under the pointer; right-click turns it off. Made only once it is turned on.
/// The window is never larger than the island, and what is clear in it lets clicks through as long as ignoresMouseEvents is left alone.
final class Island:NSPanel {
    static var store=UserDefaults.standard
    static var saved:Bool {get{store.bool(forKey:"island")} set{store.set(newValue,forKey:"island")}}
    private let p:Player
    let state:IslandState
    var screens=IslandPlace.screens,pointer={NSEvent.mouseLocation},pressed={NSEvent.pressedMouseButtons != 0}
    var still={NSWorkspace.shared.accessibilityDisplayShouldReduceMotion}
    private(set) var work:DispatchWorkItem?   // the one thing it may be waiting for
    private var watch=Set<AnyCancellable>(),likes:AnyCancellable?
    init(_ p:Player,screens:@escaping ()->[IslandPlace.Screen]=IslandPlace.screens){
        self.p=p;self.screens=screens
        let place=IslandPlace(screens()) ?? IslandPlace([.init(frame:NSRect(x:0,y:0,width:1440,height:900),notch:nil,menu:24)])!
        state=IslandState(place)
        super.init(contentRect:place.rest,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:true)
        level = .statusBar;isOpaque=false;backgroundColor = .clear;hasShadow=false
        hidesOnDeactivate=false;isReleasedWhenClosed=false;allowsToolTipsWhenApplicationIsInactive=true;animationBehavior = .none;isMovable=false
        appearance=NSAppearance(named:.darkAqua);title=tr("Island Player");conceal(self)
        p.$now.combineLatest(p.$playing,p.$ready).receive(on:DispatchQueue.main).sink{[weak self] in self?.update($2 ? $0:nil,$1)}.store(in:&watch)
        NotificationCenter.default.publisher(for:NSApplication.didChangeScreenParametersNotification).sink{[weak self] _ in self?.moved()}.store(in:&watch)
    }
    override var canBecomeKey:Bool {false}
    override var canBecomeMain:Bool {false}
    override func constrainFrameRect(_ r:NSRect,to screen:NSScreen?)->NSRect {r}   // over the menu bar is where it belongs
    private func update(_ song:Song?,_ playing:Bool){
        guard let song else{
            guard isVisible else{return}
            reset();orderOut(nil);contentView=nil;return
        }
        if state.song != song {state.song=song}
        if state.playing != playing {state.playing=playing}
        if state.open {readLike()}
        if !isVisible {contentView=IslandHost(self);moved(true);orderFrontRegardless()}
    }
    private func reset(){work?.cancel();work=nil;likes=nil;if state.open {state.open=false}}
    /// Another screen, resolution or lid position: start again at rest, in the right place.
    private func moved(_ first:Bool=false){
        guard first || isVisible,let new=IslandPlace(screens()) else{return}
        reset();if state.place != new {state.place=new}
        collectionBehavior=new.spaces;setFrame(new.rest,display:true)
    }
    private func readLike(){
        let new=state.song.flatMap{s in s.kind=="track" ? p.edit?.liked(s.key):nil}
        if state.liked != new {state.liked=new}
    }
    private func wait(_ s:Double,_ act:@escaping ()->Void){
        let w=DispatchWorkItem{[weak self] in self?.work=nil;act()}
        work?.cancel();work=w;DispatchQueue.main.asyncAfter(deadline:.now()+s,execute:w)
    }
    /// The pointer on the island itself, not on what is still clear around it. At the very top of a screen it is one point past the frame.
    private var over:Bool {(state.open ? state.place.open:state.place.rest).insetBy(dx:-1,dy:-1).contains(pointer())}

    // A pointer on its way to a menu passes over; one that stays opens it.
    func enter(){
        guard over else{return}
        if state.open {work?.cancel();work=nil}else{wait(0.15){[weak self] in if self?.over==true {self?.grow()}else{self?.settle()}}}
    }
    func leave(){
        if !state.open {if frame != state.place.rest {wait(0.3){[weak self] in self?.settle()}} else {work?.cancel();work=nil};return}
        wait(0.3){[weak self] in
            guard let self,!self.over else{return}
            if self.pressed() {self.leave()} else {self.shrink()}   // it may be the line being dragged, or a click elsewhere whose end is never told here: look again
        }
    }
    func grow(){
        guard isVisible,!state.open else{return}
        work?.cancel();work=nil;readLike()
        likes=p.objectWillChange.receive(on:DispatchQueue.main).sink{[weak self] in self?.readLike()}
        setFrame(state.place.open,display:true)
        withAnimation(still() ? nil:glide){state.open=true}
    }
    func shrink(){
        guard state.open else{return}
        likes=nil
        withAnimation(still() ? nil:glide){state.open=false}
        if still() {work?.cancel();work=nil;settle()} else {wait(0.3){[weak self] in self?.settle()}}
    }
    private func settle(){
        guard isVisible,!state.open else{return}
        if frame != state.place.rest {setFrame(state.place.rest,display:true);if over {enter()}}
    }
    override func sendEvent(_ e:NSEvent){
        if e.type == .rightMouseDown || (e.type == .leftMouseDown && e.modifierFlags.contains(.control)) {DispatchQueue.main.async{hideIsland()};return}
        super.sendEvent(e)
        if e.type == .leftMouseUp && state.open && !over {leave()}
    }
    func end(){watch=[];reset();orderOut(nil);contentView=nil}
    fileprivate var root:IslandView {IslandView(s:state,p:p,grow:{[weak self] in self?.grow()},shrink:{[weak self] in self?.shrink()})}
}
extension Delegate {
    @objc func toggleIsland(){showIsland(!player.island)}
    func showIsland(_ on:Bool){
        if player.island != on {player.island=on}
        if on {if island==nil {island=Island(player)}} else {island?.end();island=nil}
    }
}
private func hideIsland(){delegate.showIsland(false)}   // a window has a delegate of its own
final class IslandHost:NSHostingView<IslandView> {
    private weak var island:Island?
    init(_ i:Island){
        island=i;super.init(rootView:i.root)
        sizingOptions=[];safeAreaRegions=[]   // or the notch would push the player down
        addTrackingArea(NSTrackingArea(rect:.zero,options:[.mouseEnteredAndExited,.activeAlways,.inVisibleRect],owner:self))
    }
    required init(rootView:IslandView){super.init(rootView:rootView)}
    @available(*,unavailable) required init?(coder:NSCoder){nil}
    override func acceptsFirstMouse(for event:NSEvent?)->Bool {true}
    override func mouseEntered(with e:NSEvent){super.mouseEntered(with:e);island?.enter()}
    override func mouseExited(with e:NSEvent){super.mouseExited(with:e);island?.leave()}
}
struct IslandView:View {
    @ObservedObject var look=Look.shared   // see Tinted
    @ObservedObject var s:IslandState
    let p:Player,grow:()->Void,shrink:()->Void   // p is not observed: only for commands and the clock
    var body:some View {
        let at=s.place,size=(s.open ? at.open:at.rest).size,round:CGFloat=s.open ? 24:at.notch>0 ? 10:11,top=at.notch>0 ? 0:round
        ZStack(alignment:.top){
            if let song=s.song {
                if s.open {full(song).frame(width:at.open.width,height:at.open.height,alignment:.top).transition(.opacity)}
                else {small(song).frame(width:at.rest.width,height:at.rest.height).transition(.opacity)}
            }
        }
        .frame(width:size.width,height:size.height,alignment:.top).background(.black)
        .clipShape(UnevenRoundedRectangle(topLeadingRadius:top,bottomLeadingRadius:round,bottomTrailingRadius:round,topTrailingRadius:top,style:s.open ? .continuous:.circular))
        .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.top).environment(\.colorScheme,.dark).tinted()   // black like the notch, in light mode too
    }
    /// Nothing in it moves or counts, so it costs nothing while music plays.
    func small(_ song:Song)->some View {
        let side=s.place.notch>0 ? s.place.notch-10:16
        return Button(action:grow){
            HStack(spacing:0){
                Cover(song:song,size:side,radius:side/4)
                Spacer(minLength:0)
                Group {
                    if s.playing {HStack(spacing:side*0.09){ForEach([0.3,0.62,0.42,0.52],id:\.self){Capsule().fill(Ink.accent).frame(width:side*0.11,height:side*$0)}}}
                    else {Image(systemName:"pause.fill").font(.system(size:side*0.5,weight:.semibold)).foregroundStyle(Ink.second)}
                }.frame(width:side)
            }.padding(.horizontal,s.place.notch>0 ? 7:5).frame(maxHeight:.infinity).contentShape(Rectangle())
        }.buttonStyle(.plain)
        .accessibilityElement(children:.ignore).accessibilityAddTraits(.isButton).accessibilityLabel("Island player").accessibilityValue(song.title+", "+song.artist+", "+(s.playing ? tr("Playing"):tr("Paused"))).accessibilityAction(.default,grow)
    }
    func full(_ song:Song)->some View {
        VStack(spacing:0){
            HStack(spacing:4){
                Button{delegate.show()}label:{
                    HStack(spacing:11){
                        Cover(song:song,size:48,radius:6)
                        VStack(alignment:.leading,spacing:2){
                            Text(song.title).font(.system(size:14,weight:.semibold)).foregroundStyle(Ink.text)
                            if !song.artist.isEmpty {Text(song.artist).font(.system(size:12)).foregroundStyle(Ink.second)}
                        }.lineLimit(1).frame(maxWidth:.infinity,alignment:.leading)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityElement(children:.ignore).accessibilityAddTraits(.isButton).accessibilityLabel(song.title+", "+song.artist).help("Opens Faster Spotify").accessibilityHint("Opens Faster Spotify").accessibilityAction{delegate.show()}
                if let on=s.liked {heart(on,on ? "Unlike":"Like"){p.edit?.like(song)}}
            }
            Scrubber(p:p,clock:p.clock,total:song.seconds).padding(.horizontal,-10).padding(.top,7).padding(.bottom,3)
            HStack(spacing:18){
                icon("backward.end.fill","Previous",size:16){p.send("previous")}
                PlayDot(size:34,playing:s.playing,light:true){p.toggle()}
                icon("forward.end.fill","Next",size:16){p.send("next")}
            }
        }.padding(.horizontal,18).padding(.top,s.place.notch+(s.place.notch>0 ? 8:14))
        .accessibilityElement(children:.contain).accessibilityAction(.escape,shrink)
    }
}
