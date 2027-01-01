// Adapted from Spotifast, MIT, see THIRD_PARTY.md: what each of Winamp's buttons does to a Spotify player.
import SwiftUI
import AppKit
import Combine

/// The mini player in a skin: one window with the player, the equalizer and the playlist under each other. It exists only while it is worn and shown.
final class SkinWindow:NSPanel {
    let skinned:SkinView
    private var watch=Set<AnyCancellable>()
    init(_ p:Player,_ skin:Skin){
        skinned=SkinView(p,skin)
        super.init(contentRect:NSRect(x:0,y:0,width:275,height:116),styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:true)
        isOpaque=false;backgroundColor = .clear;hasShadow=false;hidesOnDeactivate=false;isReleasedWhenClosed=false;animationBehavior = .none
        allowsToolTipsWhenApplicationIsInactive=true
        title=tr("Mini Player");contentView=skinned;conceal(self)
        registerForDraggedTypes([.fileURL]);delegate=SkinDrop.shared
        let n=NotificationCenter.default
        n.publisher(for:NSWindow.didMoveNotification,object:self).sink{[weak self] _ in self?.moved()}.store(in:&watch)
        for name in [NSWindow.didChangeOcclusionStateNotification,NSWindow.didBecomeKeyNotification,NSWindow.didResignKeyNotification] {n.publisher(for:name,object:self).sink{[weak self] _ in self?.skinned.later()}.store(in:&watch)}
        for name in [NSApplication.didBecomeActiveNotification,NSApplication.didResignActiveNotification] {n.publisher(for:name).sink{[weak self] _ in self?.skinned.later()}.store(in:&watch)}
        n.publisher(for:NSApplication.didChangeScreenParametersNotification).sink{[weak self] _ in self?.fit();self?.place()}.store(in:&watch)
    }
    override var canBecomeKey:Bool {true}
    override var canBecomeMain:Bool {false}
    private var placing=false
    private func moved(){if isVisible && !placing {Skins.set(NSStringFromPoint(NSPoint(x:frame.minX,y:frame.maxY)),"skinSpot")}}
    private var area:NSRect {(screen ?? NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? NSRect(x:0,y:0,width:1440,height:860)}
    /// Points for one pixel of the skin: what was chosen, or less if that would not fit the screen.
    static func scale(_ chosen:Int,_ high:Int,_ room:NSSize)->Int {(1...4).last{$0<=chosen && CGFloat($0*275)<=room.width && CGFloat($0*high)<=room.height} ?? 1}
    /// Takes the size of its contents. The top left corner stays where it is.
    func fit(){
        let high=skinned.face.height,s=Self.scale(skinned.face.size,high,area.size),size=NSSize(width:275*s,height:high*s)
        level=skinned.face.top ? .floating:.normal
        collectionBehavior=skinned.face.top ? [.canJoinAllSpaces,.fullScreenAuxiliary,.stationary,.ignoresCycle]:[.managed,.ignoresCycle]
        guard skinned.scale != CGFloat(s) || frame.size != size else{return}
        skinned.scale=CGFloat(s)
        placing=true;setFrame(NSRect(x:frame.minX,y:frame.maxY-size.height,width:size.width,height:size.height),display:true);placing=false
    }
    /// Where it was last, if its title bar can still be reached there. Else the top right corner.
    func place(){
        placing=true;defer{placing=false}
        if let saved=Skins.kept?.string(forKey:"skinSpot") {
            let c=NSPointFromString(saved),bar=NSRect(x:c.x,y:c.y-14*skinned.scale,width:frame.width,height:14*skinned.scale)
            if c.x.isFinite,c.y.isFinite,NSScreen.screens.contains(where:{let r=$0.visibleFrame.intersection(bar);return r.width>=60 && r.height>=bar.height-1}) {setFrameTopLeftPoint(c);return}
        }
        guard let a=(NSScreen.main ?? NSScreen.screens.first)?.visibleFrame else{return}
        setFrameTopLeftPoint(NSPoint(x:a.maxX-frame.width-16,y:a.maxY-16))
    }
    func show(){skinned.refresh();fit();place();orderFrontRegardless();skinned.refresh()}
    /// Lets go of everything, so that an unworn skin leaves nothing behind.
    func shut(){skinned.end();orderOut(nil);watch=[];delegate=nil;contentView=nil}
}

/// A menu line that carries what it does.
final class Pick:NSMenuItem {
    private let act:()->Void
    init(_ title:String,_ on:Bool=false,_ act:@escaping ()->Void){self.act=act;super.init(title:title,action:#selector(go),keyEquivalent:"");target=self;state=on ? .on:.off}
    required init(coder:NSCoder){fatalError()}
    @objc private func go(){act()}
}

final class SkinView:NSView,NSViewToolTipOwner {
    let p:Player
    var skin:Skin {didSet{old=nil;picture=SkinPicture();refresh()}}
    private(set) var face=SkinFace()
    private var old:SkinFace?
    var scale:CGFloat=1 {didSet{if scale != oldValue {old=nil;tipped=[];refresh()}}}
    private(set) var parts=[SkinPart]()
    private(set) var words=[Words]()
    private let moving=CALayer(),texts=CALayer()
    private var watch=Set<AnyCancellable>(),queued=false,ended=false
    // what the mouse holds
    private var held:String?,news:String?,volume:Int?
    private var seek:Double?,pull=0.0,wheel=0.0
    private var anchor=0
    init(_ p:Player,_ skin:Skin){
        self.p=p;self.skin=skin
        super.init(frame:NSRect(x:0,y:0,width:275,height:116))
        wantsLayer=true;layerContentsRedrawPolicy = .never
        layer?.magnificationFilter = .nearest;layer?.minificationFilter = .nearest;layer?.contentsGravity = .resize
        moving.magnificationFilter = .nearest;moving.isHidden=true;moving.zPosition=1;texts.zPosition=2
        let none=["contents":NSNull(),"bounds":NSNull(),"position":NSNull(),"hidden":NSNull()] as [String:CAAction]
        moving.actions=none;texts.actions=none;layer?.addSublayer(moving);layer?.addSublayer(texts)
        for k in ["skinShade","skinEqShade","skinListShade","skinEq","skinList"] {on[k]=Skins.kept?.bool(forKey:k) ?? false}
        face.top=Skins.kept?.object(forKey:"skinTop") as? Bool ?? true;face.size=max(1,min(4,Skins.kept?.object(forKey:"skinSize") as? Int ?? 2))
        face.picture=max(0,min(2,Skins.kept?.integer(forKey:"skinPicture") ?? 0));face.left=Skins.kept?.bool(forKey:"skinLeft") ?? false
        face.listHigh=Self.tall(Skins.kept?.object(forKey:"skinListHigh") as? Int ?? 174)
        p.objectWillChange.sink{[weak self] _ in self?.later()}.store(in:&watch)
        p.clock.$seconds.removeDuplicates().sink{[weak self] _ in self?.later()}.store(in:&watch)
        p.$now.map{$0?.key}.removeDuplicates().receive(on:DispatchQueue.main).sink{[weak self] _ in self?.face.ticker=0;self?.askQueue()}.store(in:&watch)
        p.$notice.dropFirst().receive(on:DispatchQueue.main).sink{[weak self] _ in self?.hear()}.store(in:&watch)
        NSWorkspace.shared.notificationCenter.publisher(for:NSWorkspace.accessibilityDisplayOptionsDidChangeNotification).sink{[weak self] _ in self?.later()}.store(in:&watch)
    }
    required init?(coder:NSCoder){fatalError()}
    override var isFlipped:Bool {true}
    override func acceptsFirstMouse(for event:NSEvent?)->Bool {true}
    override var acceptsFirstResponder:Bool {true}
    static func tall(_ h:Int)->Int {116+(max(116,min(SkinFace.tallest,h))-116)/29*29}
    private var on=[String:Bool]()
    private func flip(_ key:String){on[key]=on[key] != true;Skins.set(on[key]!,key);refresh();if key=="skinList" {askQueue()}}
    private func keep(_ v:Any,_ key:String){Skins.set(v,key);refresh()}
    func end(){
        ended=true;watch=[];beat?.invalidate();beat=nil
        #if SOUND
        ear?.skin=false;ear=nil
        #endif
    }

    // MARK: what it shows
    func later(){
        guard !queued,!ended else{return}
        queued=true;DispatchQueue.main.async{[weak self] in self?.queued=false;self?.refresh()}
    }
    private static func line(_ s:Song)->String {s.artist.isEmpty ? s.title:s.artist+" - "+s.title}
    /// The song that plays and what comes after it.
    var songs:[Song] {(p.now.map{[$0]} ?? [])+p.queue}
    private func askQueue(){if face.list,!ended,p.ready {p.reloadQueue()}}
    private func hear(){   // the app's own messages pass through the title, as Winamp's did
        let text=p.message;guard !text.isEmpty else{return}
        news=tr(text);refresh()
        DispatchQueue.main.asyncAfter(deadline:.now()+4){[weak self] in guard let self,self.news==tr(text) else{return};self.news=nil;self.refresh()}
    }
    func refresh(){
        guard !ended else{return}
        var f=face
        f.shade=on["skinShade"]==true;f.eqShade=on["skinEqShade"]==true;f.listShade=on["skinListShade"]==true;f.list=on["skinList"]==true;f.eq=false
        f.active=hidden || NSApp.isActive || window?.isKeyWindow==true
        f.title=p.now.map(Self.line) ?? "";f.loaded=p.now != nil;f.playing=p.playing;f.busy=p.listStarting;f.seconds=p.elapsed;f.total=p.now?.seconds ?? 0
        f.volume=volume ?? p.volume;f.shuffle=p.shuffle;f.repeats=p.mode != "off";f.seek=seek;f.said=news
        if f.list {
            let all=songs;f.lines=all.enumerated().map{SkinFace.Line(text:"\($0.offset+1). "+Self.line($0.element),seconds:$0.element.seconds)}
            f.scroll=max(0,min(f.most,f.scroll));f.picked=f.picked.filter{$0<all.count}
        }else{f.lines=[];f.picked=[]}
        #if SOUND
        f.eq=on["skinEq"]==true
        if f.eq {let s=gear();f.eqOn=s.on;f.gains=s.gains;if tuned==nil {tuned=s.objectWillChange.sink{[weak self] _ in self?.later()}}} else {tuned=nil}
        #endif
        face=f
        if f != old {draw()}
        listen()
    }
    private func draw(){
        let size=(old?.height,old?.top,old?.size);old=face
        let (b,w)=face.paint(skin);layer?.contents=b.image
        let all=face.parts();if all != parts {parts=all;spoken=nil;NSAccessibility.post(element:self,notification:.layoutChanged)}
        if size != (face.height,face.top,face.size) {(window as? SkinWindow)?.fit()}
        if w != words || texts.bounds.size != bounds.size {words=w;write()}
        tips();placePicture()
    }
    /// The texts over the picture, at the screen's own sharpness. Made only when they change.
    private func write(){
        texts.isHidden=words.isEmpty;texts.frame=bounds;texts.contents=nil
        let fine=window?.backingScaleFactor ?? 2,w=Int(bounds.width*fine),h=Int(bounds.height*fine)
        guard !words.isEmpty,w>0,h>0,let c=CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:0,space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else{return}
        c.translateBy(x:0,y:CGFloat(h));c.scaleBy(x:fine,y:-fine);SkinFace.draw(words,c,scale);texts.contents=c.makeImage()
    }
    override func viewDidChangeBackingProperties(){super.viewDidChangeBackingProperties();write()}
    override func setFrameSize(_ s:NSSize){super.setFrameSize(s);write();placePicture()}

    // MARK: hover labels
    private var tipped=[SkinPart]()
    /// The rest of the picture that looks like a control.
    var notes:[(at:Area,text:String)] {
        var all=[(at:Area,text:String)]()
        if !face.shade {all.append((Area(177,57,38,13),tr("Balance: always in the middle")))}
        if face.eq {all.append(face.eqShade ? (Area(164,face.eqTop+4,43,7),tr("Balance: always in the middle")):(Area(21,face.eqTop+38,14,63),tr("Overall level: set by itself, so that nothing gets too loud")))}
        return all
    }
    private func rect(_ a:Area)->NSRect {NSRect(x:CGFloat(a.x)*scale,y:CGFloat(a.y)*scale,width:CGFloat(a.w)*scale,height:CGFloat(a.h)*scale)}
    private func tips(){
        guard tipped.map(\.at) != parts.map(\.at) else{return}
        tipped=parts;removeAllToolTips()
        for a in notes.map(\.at)+parts.map(\.at) {addToolTip(rect(a),owner:self,userData:nil)}
    }
    func tip(_ x:Int,_ y:Int)->String {
        if let p=parts.last(where:{$0.at.has(x,y)}) {if case .row=p.kind {return p.says};return p.tip}
        return notes.first{$0.at.has(x,y)}?.text ?? ""
    }
    func view(_ view:NSView,stringForToolTip tag:NSView.ToolTipTag,point:NSPoint,userData data:UnsafeMutableRawPointer?)->String {tip(Int(point.x/scale),Int(point.y/scale))}

    // MARK: the moving parts
    private var beat:Timer?,rolled=0.0
    private(set) var picture=SkinPicture()
    var still:()->Bool={NSWorkspace.shared.accessibilityDisplayShouldReduceMotion}
    /// Seconds between two steps, 0 while nothing moves. Nothing does while paused, covered, or with Reduce Motion.
    var pace:Double {beat?.timeInterval ?? 0}
    private var seen:Bool {window.map{$0.isVisible && (hidden || $0.occlusionState.contains(.visible))} ?? false}
    private var rolls:Bool {seen && p.playing && !face.shade && face.long && !still()}
    private func listen(){
        var fast=false
        #if SOUND
        let hears=seen && p.playing && face.picture<2 && !still()
        let s=hears ? allowed():nil
        if ear !== s {ear?.skin=false;ear=s}
        ear?.skin=true;fast=ear != nil
        moving.isHidden = !fast
        #endif
        let want=fast ? 1/30.0:rolls ? 0.2:0
        guard want != pace else{return}
        beat?.invalidate();beat=nil
        guard want>0 else{return}
        let t=Timer(timeInterval:want,repeats:true){[weak self] _ in self?.step()}
        t.tolerance=want/6;RunLoop.main.add(t,forMode:.common);beat=t
    }
    private func step(){
        let now=ProcessInfo.processInfo.systemUptime
        if rolls,now-rolled>=0.19 {rolled=now;face.ticker=(face.ticker+1)%100000;draw()}
        #if SOUND
        guard let s=ear else{return}
        let live=s.state == .on && s.hearing,x=live ? s.levels.newest(s.tone,lift:s.lift):[]
        if face.picture==0 {picture.step(live ? s.levels.measure(x,s.route.rate,SkinPicture.bars):[]);moving.contents=picture.bars(skin.vis,small:face.shade).image}
        else {moving.contents=picture.wave(Array(x.suffix(576)),skin.vis,small:face.shade).image}
        #endif
    }
    private func placePicture(){
        let a=face.shade ? SkinFace.small:SkinFace.pixels;moving.frame=rect(Area(a.x,a.y,a.w,a.h))
    }
    #if SOUND
    private var ear:Sound?,tuned:AnyCancellable?
    /// For the equalizer. Making it opens nothing.
    var gear:()->Sound={Sound.made}
    /// For the picture: only if the listener has turned the equalizer or the visualizer on, and so has already allowed it.
    var allowed:()->Sound?={
        if let sound {return sound.on || sound.style != .off ? sound:nil}
        let d=UserDefaults.standard
        return !hidden && (d.bool(forKey:"soundOn") || Sound.Style(rawValue:d.string(forKey:"soundStyle") ?? "").map{$0 != .off}==true) ? Sound.made:nil
    }
    #endif

    // MARK: the mouse
    private func place(_ e:NSEvent)->(Int,Int) {let q=convert(e.locationInWindow,from:nil);return (Int((q.x/scale).rounded(.down)),Int((q.y/scale).rounded(.down)))}
    /// Outside the skin's shape there is no window.
    func solid(_ x:Int,_ y:Int)->Bool {
        let (name,top)=y<face.mainHigh ? (face.shade ? "windowshade":"normal",0):y<face.listTop ? (face.eqShade ? "equalizerws":"equalizer",face.eqTop):("",0)
        return skin.shapes[name]?.has(x,y-top) ?? true
    }
    override func hitTest(_ point:NSPoint)->NSView? {
        guard let v=super.hitTest(point) else{return nil}
        let q=convert(point,from:superview);return solid(Int(q.x/scale),Int(q.y/scale)) ? v:nil
    }
    private func part(_ x:Int,_ y:Int)->SkinPart? {parts.last{$0.at.has(x,y)}}
    private func set(_ part:SkinPart,_ x:Int,_ y:Int){
        var v=0.0
        switch part.kind {
        case .slide(_,let thumb):v=(Double(x-part.at.x)-Double(thumb)/2)/Double(part.at.w-thumb)
        case .rise:v=1-(Double(y-part.at.y)-5.5)/52
        default:return
        }
        v=max(0,min(1,v));move(part.id,to:v)
    }
    private func move(_ id:String,to v:Double){
        switch id {
        case "volume","eqVolume":volume=Int((v*100).rounded());refresh();say("volume",id)
        case "position":seek=v
        default:
            #if SOUND
            if let i=Int(id.dropFirst(4)),id.hasPrefix("band") {let d=v*24-12;gear().slide(i,abs(d)<0.6 ? 0:d);refresh();say(id,id)}
            #endif
        }
        refresh()
    }
    private func say(_ id:String,_ real:String){if let q=parts.first(where:{$0.id==id || $0.id==real}) {news=q.spoken+" "+q.says}}
    override func mouseDown(with e:NSEvent){
        if e.modifierFlags.contains(.control) {rightMouseDown(with:e);return}
        let (x,y)=place(e);guard solid(x,y) else{return}
        guard let q=part(x,y) else{
            let bar=y<14 ? "skinShade":y>=face.eqTop && y<face.eqTop+14 && face.eq ? "skinEqShade":y>=face.listTop && y<face.listTop+14 && face.list ? "skinListShade":nil
            if e.clickCount==2,let bar {flip(bar)} else if !hidden {window?.performDrag(with:e)}
            return
        }
        held=q.id;face.pressed=q.id
        switch q.kind {
        case .slide,.rise:set(q,x,y)
        case .row(let n):
            window?.makeKey()   // so the arrows and Return work in the list; the buttons leave the keyboard where it is
            held=nil;face.pressed=nil
            if e.clickCount==2 {playRow(n);return}
            if e.modifierFlags.contains(.command) {if face.picked.remove(n)==nil {face.picked.insert(n)};anchor=n}
            else if e.modifierFlags.contains(.shift) {face.picked=Set(min(anchor,n)...max(anchor,n))}
            else {face.picked=[n];anchor=n}
        case .button:if q.id=="grip" {pull=0}
        }
        refresh()
    }
    override func mouseDragged(with e:NSEvent){
        guard let held,let q=parts.first(where:{$0.id==held}) else{return}
        let (x,y)=place(e)
        switch q.kind {
        case .slide,.rise:set(q,x,y)
        case _ where held=="scroll":face.scroll=face.scrolled(y-face.listTop)
        case _ where held=="grip":
            pull+=Double(e.deltaY/scale)
            let steps=Int(pull/29);if steps != 0 {pull-=Double(steps*29);face.listHigh=Self.tall(face.listHigh+steps*29);Skins.set(face.listHigh,"skinListHigh")}
        default:face.pressed=q.at.has(x,y) ? held:nil
        }
        refresh()
    }
    override func mouseUp(with e:NSEvent){
        guard let id=held else{return}
        let (x,y)=place(e),q=parts.first{$0.id==id}
        held=nil;face.pressed=nil
        if let q {switch q.kind {case .slide,.rise:commit(id);default:if q.at.has(x,y) {act(id)}}} else {volume=nil;seek=nil;news=nil}
        refresh()
    }
    private func commit(_ id:String){
        if let v=volume {volume=nil;p.changeVolume(v)}
        if let s=seek,let total=p.now?.seconds,total>0 {seek=nil;let at=s*Double(total);p.elapsed=Int(at);p.send("seek",String(Int(at*1000)))}
        seek=nil;news=nil
    }
    override func rightMouseDown(with e:NSEvent){pop(options(),e)}
    override func scrollWheel(with e:NSEvent){
        let (x,y)=place(e),list=face.list && !face.listShade && y>=face.listTop,level=part(x,y)?.id
        guard list || level=="volume" || level=="eqVolume" else{return}
        wheel+=e.hasPreciseScrollingDeltas ? Double(e.scrollingDeltaY)/Double(13*scale):Double(e.scrollingDeltaY)*3
        let n=Int(wheel);guard n != 0 else{return}
        wheel-=Double(n)
        if list {face.scroll=max(0,min(face.most,face.scroll-n));refresh()} else if e.momentumPhase.isEmpty {p.nudgeVolume(n*2)}
    }
    override func keyDown(with e:NSEvent){
        guard e.modifierFlags.intersection([.command,.option,.control]).isEmpty || e.keyCode==0 else{super.keyDown(with:e);return}
        switch e.keyCode {
        case 49:if !e.isARepeat {p.toggle()}
        case 123:p.nudgeSeek(-p.leap)
        case 124:p.nudgeSeek(p.leap)
        case 125,126:
            guard face.list,!face.lines.isEmpty else{return}
            let n=max(0,min(face.lines.count-1,(face.picked.isEmpty ? -1:anchor)+(e.keyCode==125 ? 1:-1)))
            face.picked=[n];anchor=n;face.scroll=max(n-face.fits+1,min(n,face.scroll));refresh()
        case 36,76:if !e.isARepeat,let n=face.picked.min() {playRow(n)}
        case 0 where e.modifierFlags.contains(.command):face.picked=Set(face.lines.indices);refresh()
        default:super.keyDown(with:e)
        }
    }

    // MARK: what the buttons do
    func act(_ whole:String){
        let id=whole.hasPrefix("list.") ? String(whole.dropFirst(5)):whole
        func stop(){p.elapsed=0;p.send("seek","0")}
        switch id {
        case "previous","next":p.send(id)
        case "play":if p.now==nil {p.toggle()} else if p.playing {stop()} else {p.send("resume")}   // again while it plays: from the start, as Winamp did
        case "pause":p.toggle()
        case "stop":if p.now != nil {if p.playing {p.send("pause")};stop()}
        case "open","about":delegate.show()
        case "minimize","close":p.mini=false
        case "shade":flip("skinShade")
        case "eqShade":flip("skinEqShade")
        case "listShade":flip("skinListShade")
        case "eq","eqClose":flip("skinEq")
        case "list","listClose":flip("skinList")
        case "top":face.top.toggle();keep(face.top,"skinTop")
        case "size":resize(face.size%4+1)
        case "time":face.left.toggle();keep(face.left,"skinLeft")
        case "picture":face.picture=(face.picture+1)%3;keep(face.picture,"skinPicture")
        case "shuffle":p.send("shuffle",String(!p.shuffle))
        case "repeat":p.send("repeat",p.mode=="off" ? "context":p.mode=="context" ? "track":"off")
        case "info":if let page=p.now.map(p.filled)?.record {go(page)}
        default:
            #if SOUND
            if id=="eqOn" {gear().on.toggle();refresh();return}
            if id=="eqFlat" {gear().pick(Bands.presets[0].name);refresh();return}
            #endif
            if let m=menu(for:id) {pop(m,NSApp.currentEvent)}
        }
    }
    private func go(_ page:Song){delegate.show();p.open(page)}
    private func resize(_ n:Int){face.size=n;keep(n,"skinSize");(window as? SkinWindow)?.fit()}
    /// Plays a song of the list and what follows it there.
    func playRow(_ n:Int){
        let all=songs;guard all.indices.contains(n) else{return}
        if n==0 && p.now != nil {p.elapsed=0;p.send("seek","0");if !p.playing {p.send("resume")};return}
        let from=n-(p.now==nil ? 0:1)
        if p.local {for _ in 0...from {p.send("next")};return}   // the app's own list of files
        if all[n].kind=="episode" {p.source="";p.send("episode",all[n].key);return}
        p.source="";p.send("track",all[n...].filter{$0.kind=="track"}.map(\.key).joined(separator:","))
    }
    private func pop(_ m:NSMenu,_ e:NSEvent?){if !hidden,let e {NSMenu.popUpContextMenu(m,with:e,for:self)}}

    // MARK: menus
    func menu(for id:String)->NSMenu? {
        let m=NSMenu()
        switch id {
        case "menu","options":return options()
        case "display":
            for (i,t) in ["Bars","Wave","Nothing"].enumerated() {m.addItem(Pick(tr(t),face.picture==i){[self] in face.picture=i;keep(i,"skinPicture")})}
            #if SOUND
            m.addItem(.separator());m.addItem(Pick(tr("Equalizer and Visualizer")){Sound.toggle()})
            #endif
        #if SOUND
        case "eqPresets":
            for name in Bands.presets.map(\.name)+["Custom"] {m.addItem(Pick(tr(name),gear().preset==name){[self] in gear().pick(name);refresh()})}
        #endif
        case "add":
            m.addItem(Pick(tr("Search")){delegate.show()})
            m.addItem(Pick(tr("Liked Songs")){[self] in delegate.show();p.navigate("liked")})
        case "select":
            m.addItem(Pick(tr("Select All")){[self] in face.picked=Set(face.lines.indices);refresh()})
            m.addItem(Pick(tr("Select None")){[self] in face.picked=[];refresh()})
            m.addItem(Pick(tr("Invert Selection")){[self] in face.picked=Set(face.lines.indices).subtracting(face.picked);refresh()})
        case "more":
            let all=songs,n=face.picked.min() ?? 0
            guard all.indices.contains(n) else{return m}
            let s=p.filled(all[n])
            if let a=s.record {m.addItem(Pick(tr("Go to album")){[self] in go(a)})}
            for a in s.known {m.addItem(Pick(a.title){[self] in go(a)})}
            if m.items.isEmpty {m.addItem(withTitle:tr("Nothing more is known about this song"),action:nil,keyEquivalent:"")}
        case "lists":
            for s in (p.library.rows["lists"] ?? []).prefix(60) {m.addItem(Pick(s.title){[self] in p.send("list",s.key)})}
            if m.items.isEmpty {m.addItem(withTitle:tr("No playlists loaded yet"),action:nil,keyEquivalent:"")}
        default:return nil
        }
        return m
    }
    func options()->NSMenu {
        let m=NSMenu(),size=NSMenu()
        func sub(_ title:String,_ s:NSMenu){let i=NSMenuItem(title:title,action:nil,keyEquivalent:"");i.submenu=s;m.addItem(i)}
        m.addItem(Pick(tr("Show Faster Spotify")){delegate.show()})
        m.addItem(.separator())
        sub(tr("Skin"),Skins.shared.menu())
        for n in 1...4 {size.addItem(Pick("\(n)x",face.size==n){[self] in resize(n)})}
        sub(tr("Size"),size)
        m.addItem(Pick(tr("Always on top"),face.top){[self] in act("top")})
        m.addItem(Pick(tr("Show the time left"),face.left){[self] in act("time")})
        m.addItem(.separator())
        #if SOUND
        m.addItem(Pick(tr("Equalizer"),face.eq){[self] in act("eq")})
        #endif
        m.addItem(Pick(tr("Playlist"),face.list){[self] in act("list")})
        m.addItem(Pick(tr("Roll up to the title bar"),face.shade){[self] in act("shade")})
        m.addItem(.separator())
        m.addItem(Pick(tr("Hide mini player")){[self] in p.mini=false})
        return m
    }

    // MARK: VoiceOver
    private var spoken:[SkinElement]?
    override func isAccessibilityElement()->Bool {false}
    override func accessibilityRole()->NSAccessibility.Role? {.group}
    override func accessibilityChildren()->[Any]? {
        if let spoken {return spoken}
        let all=parts.filter{$0.id != "scroll" && $0.id != "grip"}.map{SkinElement(self,$0)};spoken=all;return all
    }
    fileprivate func box(_ a:Area)->NSRect {window?.convertToScreen(convert(rect(a),to:nil)) ?? .zero}
    fileprivate func press(_ q:SkinPart){if case .row(let n)=q.kind {playRow(n)} else {act(q.id)}}
    fileprivate func nudge(_ id:String,_ by:Double){
        switch id {
        case "volume","eqVolume":p.nudgeVolume(Int(by*10))
        case "position":p.nudgeSeek(Int(by)*5)
        default:
            #if SOUND
            if let i=Int(id.dropFirst(4)) {gear().slide(i,gear().gains[i]+by)}
            #endif
        }
        refresh()
    }
}
/// One control, as VoiceOver meets it.
final class SkinElement:NSAccessibilityElement {
    private weak var v:SkinView?
    private let q:SkinPart
    init(_ v:SkinView,_ q:SkinPart){self.v=v;self.q=q;super.init()}
    private var slides:Bool {switch q.kind {case .slide,.rise:return true;default:return false}}
    private var row:Bool {if case .row=q.kind {return true};return false}
    override func isAccessibilityElement()->Bool {true}
    override func accessibilityParent()->Any? {v}
    override func accessibilityRole()->NSAccessibility.Role? {slides ? .slider:.button}
    override func accessibilityLabel()->String? {row ? q.says:q.spoken}
    override func accessibilityHelp()->String? {row ? nil:q.tip}
    override func accessibilityValue()->Any? {slides || (!q.says.isEmpty && !row) ? q.says:q.on.map{NSNumber(value:$0)}}
    override func isAccessibilitySelected()->Bool {row && q.on==true}
    override func isAccessibilityEnabled()->Bool {true}
    override func accessibilityFrame()->NSRect {v?.box(q.at) ?? .zero}
    override func accessibilityPerformPress()->Bool {guard let v,!slides else{return false};v.press(q);return true}
    override func accessibilityPerformIncrement()->Bool {guard let v,slides else{return false};v.nudge(q.id,1);return true}
    override func accessibilityPerformDecrement()->Bool {guard let v,slides else{return false};v.nudge(q.id,-1);return true}
}
