import SwiftUI
import AppKit
import Combine

/// Floating glass pill. Drag to move it, double-click to open the main window, right-click to hide it.
final class Mini:NSPanel {
    static let size=NSSize(width:316,height:80)   // the pill plus room for the glass shadow
    private let p:Player
    private var watch=Set<AnyCancellable>()
    init(_ p:Player){
        self.p=p
        super.init(contentRect:NSRect(origin:.zero,size:Self.size),styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:true)
        level = .floating;isOpaque=false;backgroundColor = .clear;hasShadow=false
        hidesOnDeactivate=false;isReleasedWhenClosed=false;allowsToolTipsWhenApplicationIsInactive=true;animationBehavior = .none
        collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary,.stationary,.ignoresCycle]
        title=tr("Mini Player");conceal(self)
        #if SKINS
        registerForDraggedTypes([.fileURL]);delegate=SkinDrop.shared
        #endif
        p.$mini.combineLatest(p.$ready).receive(on:DispatchQueue.main).sink{[weak self] on,ready in self?.update(on && ready)}.store(in:&watch)
        NotificationCenter.default.publisher(for:NSWindow.didMoveNotification,object:self).sink{[weak self] _ in
            guard let self,self.isVisible,!p.mock else{return}
            UserDefaults.standard.set(NSStringFromPoint(self.frame.origin),forKey:"miniOrigin")
        }.store(in:&watch)
        NotificationCenter.default.publisher(for:NSApplication.didChangeScreenParametersNotification).sink{[weak self] _ in
            if let self,self.isVisible {self.place()}
        }.store(in:&watch)
    }
    override var canBecomeKey:Bool {false}
    override var canBecomeMain:Bool {false}
    /// The choice of a skin changed.
    func again(){update(p.mini && p.ready)}
    private func update(_ show:Bool){
        #if SKINS
        let show=Skins.take(show)   // false when a skin is worn instead of the glass
        #endif
        guard show != isVisible else{return}
        if show {
            if contentView is MiniHost == false {contentView=MiniHost(rootView:MiniView(p:p))}
            place();orderFrontRegardless()
        }else{orderOut(nil)}
    }
    /// Saved spot if it is still on a screen, otherwise the top right corner.
    private func place(){
        var spot:NSRect?
        if !p.mock,let saved=UserDefaults.standard.string(forKey:"miniOrigin") {
            let r=NSRect(origin:NSPointFromString(saved),size:Self.size)
            if NSScreen.screens.contains(where:{$0.visibleFrame.insetBy(dx:-16,dy:-16).contains(r)}) {spot=r}
        }
        guard let area=(NSScreen.main ?? NSScreen.screens.first)?.visibleFrame else{return}
        setFrame(spot ?? NSRect(x:area.maxX-Self.size.width,y:area.maxY-Self.size.height,width:Self.size.width,height:Self.size.height),display:true)
    }
    override func sendEvent(_ e:NSEvent){
        if e.type == .rightMouseDown || (e.type == .leftMouseDown && e.modifierFlags.contains(.control)) {p.mini=false;return}
        super.sendEvent(e)
    }
}
final class MiniHost:NSHostingView<MiniView> {
    override func acceptsFirstMouse(for event:NSEvent?)->Bool {true}
}
struct Ring:View {
    @ObservedObject var clock:Clock
    let total:Int
    var body:some View {
        ZStack {
            Circle().stroke(.primary.opacity(0.16),lineWidth:2)
            Circle().trim(from:0,to:total>0 ? min(1,Double(clock.seconds)/Double(total)):0)
                .stroke(.primary.opacity(0.85),style:StrokeStyle(lineWidth:2,lineCap:.round)).rotationEffect(.degrees(-90))
        }.frame(width:32,height:32)
    }
}
/// Glass came with macOS 26. Before it: the frosted ground of the system's own panels.
private struct Glass:ViewModifier {
    func body(content:Content)->some View {
        if #available(macOS 26,*) {content.glassEffect(.regular,in:Capsule())} else {content.background(.regularMaterial,in:Capsule())}
    }
}
struct MiniView:View {
    @ObservedObject var p:Player
    func button(_ name:String,_ title:String,_ size:CGFloat=14,action:@escaping ()->Void)->some View {
        Button(action:action){Image(systemName:name).font(.system(size:size,weight:.semibold)).frame(width:30,height:34).contentShape(Rectangle())}
            .buttonStyle(.plain).help(tr(title)).accessibilityLabel(tr(title))
    }
    var body:some View {
        HStack(spacing:4){
            HStack(spacing:10){
                Cover(song:p.now,size:40,radius:20)
                VStack(alignment:.leading,spacing:1){
                    Text(p.now?.title ?? tr("Nothing playing")).font(.system(size:13,weight:.semibold))
                    if let s=p.now,!s.artist.isEmpty {Text(s.artist).font(.system(size:11)).foregroundStyle(.primary.opacity(0.7))}
                }.lineLimit(1).frame(maxWidth:.infinity,alignment:.leading)
            }.contentShape(Rectangle())
            .onTapGesture(count:2){delegate.show()}
            .gesture(WindowDragGesture()).allowsWindowActivationEvents(true)
            button("backward.fill","Previous",12){p.send("previous")}
            button(p.playing ? "pause.fill":"play.fill",p.playing ? "Pause":"Play"){p.toggle()}
                .background{Ring(clock:p.clock,total:p.now?.seconds ?? 0)}
            button("forward.fill","Next",12){p.send("next")}
        }
        .padding(.leading,8).padding(.trailing,10).frame(width:292,height:56)
        .modifier(Glass())
        .frame(width:Mini.size.width,height:Mini.size.height)
        .help("Double-click to open Faster Spotify. Right-click to hide.")
    }
}
