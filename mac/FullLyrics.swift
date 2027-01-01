import SwiftUI
import AppKit
import Combine

// Lyrics that fill the screen (F), over the cover's colours or over the visualizer. Uses Lyrics.swift's requests and its question, and Visual.swift as it is.
// Nothing of it exists until it is opened. Goes with Lyrics.swift.

final class FullLyrics:ObservableObject {
    @Published private(set) var open=false
    @Published private(set) var behind=false    // the visualizer, not the cover, is behind the words
    @Published var queue=false
    @Published private(set) var bar=true        // the controls are shown
    @Published private(set) var art:NSImage?    // the cover, blurred and dark
    private(set) var times=0
    let p:Player
    var kept:UserDefaults?=hidden ? nil:.standard   // the tests put their own here
    var window:()->NSWindow?={delegate.w}
    var rest=3.0,spoken={NSWorkspace.shared.isVoiceOverEnabled}
    /// In and out of the Mac's full screen. Tests only write it down.
    lazy var fill:(Bool)->Void={[weak self] on in
        guard !hidden,let w=self?.window(),w.styleMask.contains(.fullScreen) != on else{return}
        w.toggleFullScreen(nil)
    }
    private var filled=false,was=false,typed=false,watch=Set<AnyCancellable>(),asked:AnyCancellable?,fading:DispatchWorkItem?,switching=false
    init(_ p:Player){self.p=p}

    func toggle(){open ? close():show()}
    func show(){
        guard !open,p.ready else{return}
        #if SOUND
        was=visual.open
        #endif
        if let w=window() {typed=w.firstResponder is NSTextView;w.makeFirstResponder(nil);filled = !w.styleMask.contains(.fullScreen)}
        #if SOUND
        if was && visual.handOver() {filled=true}
        #endif
        times+=1;open=true;queue=false;art=nil;lyrics.big=true
        put(behind:was || kept?.bool(forKey:"lyricsVisual")==true)
        p.$ready.sink{[weak self] in if !$0 {self?.close()}}.store(in:&watch)
        p.$now.map{$0?.key}.removeDuplicates().dropFirst().receive(on:DispatchQueue.main).sink{[weak self] _ in if self?.queue==true {self?.p.reloadQueue()}}.store(in:&watch)
        p.$playing.receive(on:DispatchQueue.main).sink{[weak self] _ in self?.wake()}.store(in:&watch)
        NotificationCenter.default.publisher(for:NSWindow.didExitFullScreenNotification).sink{[weak self] n in
            guard let self,n.object as? NSWindow===self.window() else{return}
            self.filled=false;self.close()
        }.store(in:&watch)
        #if SOUND
        visual.$open.dropFirst().sink{[weak self] on in if let self,!on,self.behind,!self.switching {self.close()}}.store(in:&watch)   // a page was opened, or it was closed by hand
        #endif
        if filled {fill(true)}
        wake();AccessibilityNotification.Announcement(tr("Full-screen lyrics")).post()
    }
    func close(){
        guard open else{return}
        open=false;watch=[];asked=nil;fading?.cancel();fading=nil;lyrics.big=false;art=nil;p.turned=nil
        #if SOUND
        visual.words=false
        if behind {
            if !was {visual.close()}
            else if visual.open {p.turned={visual.close()}}
        }
        #endif
        behind=false
        if filled {filled=false;fill(false)}
        if typed {NotificationCenter.default.post(name:Notification.Name("FocusNeedle"),object:nil)}
    }
    /// V: the visualizer or the cover. The choice is kept.
    func swap(){put(behind:!behind);kept?.set(behind,forKey:"lyricsVisual");wake()}
    private func put(behind on:Bool){
        #if SOUND
        switching=true;defer{switching=false}
        behind=on;asked=nil;visual.words=on
        if on {
            visual.show()
            asked=visual.objectWillChange.merge(with:Publishers.MergeMany(Visual.others.map(\.watch)).map{}).receive(on:DispatchQueue.main).sink{[weak self] in self?.objectWillChange.send()}
        }else{
            if visual.open {if visual.handOver() {filled=true};visual.close()}
            p.turned={[weak self] in self?.close()}
        }
        #else
        p.turned={[weak self] in self?.close()}
        #endif
    }
    /// The visualizer has a question or a message of its own, so the words make room for it.
    var hides:Bool {
        #if SOUND
        return behind && visual.asks
        #else
        return false
        #endif
    }
    func showQueue(){queue.toggle();if queue {p.reloadQueue()};wake()}
    func step(_ by:Int){
        #if SOUND
        guard behind,!hides else{return}
        if visual.other==nil {visual.step(by)} else {press(by>0 ? "n":"p",by>0 ? 45:35)}
        wake()
        #endif
    }
    private func press(_ c:String,_ code:UInt16){
        #if SOUND
        if let e=NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[],timestamp:0,windowNumber:0,context:nil,characters:c,charactersIgnoringModifiers:c,isARepeat:false,keyCode:code) {_=visual.other?.key(e,false)}
        #endif
    }
    func paint(_ i:NSImage){art=Self.backdrop(i)}

    // MARK: controls that fade
    func wake(){
        guard open else{return}
        if !bar {bar=true}
        fading?.cancel()
        let w=DispatchWorkItem{[weak self] in
            guard let self,self.open,self.p.playing,!self.spoken() else{return}
            self.bar=false;if !hidden && self.window()?.isKeyWindow==true {NSCursor.setHiddenUntilMouseMoves(true)}
        }
        fading=w;DispatchQueue.main.asyncAfter(deadline:.now()+rest,execute:w)
    }
    /// Keys while it is open. True: dealt with.
    func key(_ e:NSEvent)->Bool {
        guard open else{return false}
        let f=e.modifierFlags.intersection([.command,.option,.control,.shift]),c=e.charactersIgnoringModifiers?.lowercased() ?? "",again=e.isARepeat
        if f.contains(.command) {
            if f == .command && ["f","a","x","v","\u{7f}"].contains(c) {return true}   // they would search or change the list behind
            if f == .command,["k","l","1","2","3","4","5","6","7","[","]"].contains(c) || f==[.command,.option] && c=="u" {close()}   // these show something behind it
            return false
        }
        guard f.subtracting(.shift).isEmpty else{return false}
        if hides && ![3,53,9].contains(e.keyCode) && !["f","v"].contains(c) {return false}   // Return answers the question
        let control=NSApp.isFullKeyboardAccessEnabled && window().map{$0.firstResponder !== $0} ?? false
        wake()
        switch e.keyCode {
        case 53:if !again {if hides {swap()} else {close()}};return true
        case 123,124:return f.isEmpty   // with Shift they seek
        case 125,126,51,117:return true   // nor may the Delete key take a song out of it
        case 36,76:return !control      // or Return would play the song selected behind it
        case 49:
            if control {return false}
            if !again {p.toggle()}
            return true
        default:break
        }
        switch c {
        case "f":if !again {close()}
        case "v":if !again {swap()}
        case "q":if !again {showQueue()}
        case "n","p":if !again {step(c=="n" ? 1:-1)}
        #if SOUND
        case "x","k","d":if behind {return visual.other?.key(e,false) ?? true}
        #endif
        case "l","/":close();return false
        default:return false
        }
        return true
    }

    // MARK: colours
    /// White words on a picture of any colour: how much black lies over it. White under this much leaves 4.5 to 1.
    static let shade=0.56,ceiling=0.07
    /// The cover as a few soft patches of colour, none lighter than white words allow.
    static func backdrop(_ image:NSImage)->NSImage? {
        let n=5,size=420
        guard let cg=image.cgImage(forProposedRect:nil,context:nil,hints:nil),let space=CGColorSpace(name:CGColorSpace.sRGB),
              let few=CGContext(data:nil,width:n,height:n,bitsPerComponent:8,bytesPerRow:n*4,space:space,bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue),
              let big=CGContext(data:nil,width:size,height:size,bitsPerComponent:8,bytesPerRow:size*4,space:space,bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue),
              let from=few.data?.assumingMemoryBound(to:UInt8.self),let to=big.data?.assumingMemoryBound(to:UInt8.self) else{return nil}
        few.interpolationQuality = .high;few.draw(cg,in:CGRect(x:0,y:0,width:n,height:n))
        let spots=(0..<n*n).map{i in let c=RGB(Double(from[i*4]),Double(from[i*4+1]),Double(from[i*4+2]))/255;var k=c;while Tints.light(k)>ceiling {k*=0.98};return k}
        // Which two spots a pixel lies between, and how far along, with soft ends
        let way=(0..<size).map{i in let at=Double(i)/Double(size-1)*Double(n-1),a=min(n-2,Int(at)),t=at-Double(a);return (a,t*t*(3-2*t))}
        var seed:UInt32=7
        for y in 0..<size {
            let (row,down)=way[y],line=(0..<n).map{mix(spots[row*n+$0],spots[(row+1)*n+$0],down)}
            for x in 0..<size {
                let (a,t)=way[x],c=mix(line[a],line[a+1],t)*255,at=(y*size+x)*4
                seed=seed &* 1664525 &+ 1013904223;let noise=Double(seed>>16)/65536   // or the steps between 8-bit colours show as stripes
                for k in 0..<3 {to[at+k]=UInt8(min(255,c[k]+noise))}
            }
        }
        return big.makeImage().map{NSImage(cgImage:$0,size:.zero)}
    }
}
let full=FullLyrics(player)
extension Delegate {@objc func toggleFull(){if !repeating {full.toggle()}}}

/// Over the window while open. What is behind it is neither drawn nor read out; the visualizer hides the pages itself.
struct FullCover:ViewModifier {
    @ObservedObject var f:FullLyrics
    func body(content:Content)->some View {
        let covers=f.open && !f.behind
        content.opacity(covers ? 0:1).allowsHitTesting(!covers)
            .overlay{if f.open {FullView(f:f,p:f.p,l:lyrics).ignoresSafeArea().id(f.times)}}
    }
}
/// Tells when the mouse moves over the window.
private struct Moves:NSViewRepresentable {
    let act:()->Void
    final class Spot:NSView {
        var act:(()->Void)?
        override func updateTrackingAreas(){super.updateTrackingAreas();trackingAreas.forEach(removeTrackingArea);addTrackingArea(NSTrackingArea(rect:.zero,options:[.mouseMoved,.activeInKeyWindow,.inVisibleRect],owner:self))}
        override func mouseMoved(with e:NSEvent){act?()}
    }
    func makeNSView(context:Context)->Spot {let v=Spot();v.act=act;return v}
    func updateNSView(_ v:Spot,context:Context){}
}
private struct BigLine:View,Equatable {
    let l:Lyrics
    let i:Int,text:String,now:Bool,still:Bool,size:CGFloat,quiet:Double
    nonisolated static func ==(a:Self,b:Self)->Bool {a.i==b.i && a.text==b.text && a.now==b.now && a.still==b.still && a.size==b.size && a.quiet==b.quiet}
    var body:some View {
        Button{l.seek(i)}label:{
            Text(text.isEmpty ? "♪":text).font(.system(size:size,weight:.heavy)).foregroundStyle(.white.opacity(now ? 1:quiet))
                .multilineTextAlignment(.leading).fixedSize(horizontal:false,vertical:true)
                .frame(maxWidth:.infinity,alignment:.leading).padding(.vertical,size*0.24).contentShape(Rectangle())
                .animation(still ? nil:fade,value:now)
        }.buttonStyle(.plain).accessibilityLabel(text.isEmpty ? tr("Music"):text).accessibilityHint("Plays from this line").accessibilityAddTraits(now ? .isSelected:[])
    }
}
struct FullView:View {
    @ObservedObject var f:FullLyrics
    @ObservedObject var p:Player
    @ObservedObject var l:Lyrics
    @Environment(\.accessibilityReduceMotion) private var still
    /// Words that are not being sung: weaker, but still 3 to 1 at this size.
    static func quiet(_ behind:Bool)->Double {behind ? 0.78:0.6}
    private func timed(_ lines:[LRC.Line],_ size:CGFloat,_ high:CGFloat)->some View {
        ScrollViewReader{reader in
            let go={(glides:Bool) in
                guard l.following else{return}
                withAnimation(still || !glides ? nil:.easeInOut(duration:0.45)){reader.scrollTo(l.current ?? 0,anchor:UnitPoint(x:0.5,y:0.38))}
            }
            ScrollView{
                VStack(alignment:.leading,spacing:0){
                    ForEach(lines.indices,id:\.self){i in BigLine(l:l,i:i,text:lines[i].text,now:i==l.current,still:still,size:size,quiet:Self.quiet(f.behind)).equatable().id(i)}
                }.padding(.top,high*0.38).padding(.bottom,high*0.55).background{Scrolled{if l.following {l.following=false}}}
            }.scrollIndicators(.never)
            .onAppear{DispatchQueue.main.async{go(false)}}
            .onChange(of:l.current){go(true)}.onChange(of:l.following){go(true)}.onChange(of:size){go(false)}
            .overlay(alignment:.bottom){
                if !l.following {
                    Button{l.following=true}label:{Text("Back to current line").font(.system(size:13,weight:.semibold)).padding(.horizontal,15).padding(.vertical,9).foregroundStyle(.black).background(.white,in:Capsule())}
                        .buttonStyle(.plain).padding(.bottom,8).transition(.opacity)
                }
            }.animation(still ? nil:fade,value:l.following)
        }.id(lines.map{$0.text})
    }
    @ViewBuilder private func words(_ size:CGFloat,_ high:CGFloat)->some View {
        switch l.page {
        case .synced(let lines):timed(lines,size,high)
        case .plain(let lines):
            ScrollView{
                VStack(alignment:.leading,spacing:size*0.3){
                    ForEach(lines.indices,id:\.self){i in Text(lines[i]).font(.system(size:size*0.72,weight:.bold)).fixedSize(horizontal:false,vertical:true).accessibilityHidden(lines[i].isEmpty)}
                }.frame(maxWidth:.infinity,alignment:.leading).padding(.top,high*0.14).padding(.bottom,high*0.2)
            }.id(lines).scrollIndicators(.never)
        case .loading:Waiting().frame(maxWidth:.infinity,maxHeight:.infinity)
        default:
            let (text,button)=l.said
            VStack(alignment:.leading,spacing:18){
                Text(tr(text)).font(.system(size:22,weight:.semibold)).fixedSize(horizontal:false,vertical:true)
                if let button {Button{l.answer()}label:{Text(tr(button)).font(.system(size:14,weight:.semibold)).foregroundStyle(Ink.onAccent).padding(.horizontal,18).padding(.vertical,9).background(Ink.accent,in:Capsule())}.buttonStyle(.plain)}
            }.frame(maxWidth:620,maxHeight:.infinity,alignment:.leading).frame(maxWidth:.infinity,alignment:.leading)
        }
    }
    private func names(_ s:Song,_ title:CGFloat)->some View {
        VStack(alignment:.leading,spacing:4){
            AlbumLink(p:p,s:s,text:s.title).font(.system(size:title,weight:.bold))
            ArtistLinks(p:p,s:s).font(.system(size:max(13,title*0.66))).opacity(0.8)
        }.lineLimit(1)
    }
    @ViewBuilder private func song(_ wide:CGFloat,_ side:Bool)->some View {
        if let song=p.now.map(p.filled),!side {
            Cover(song:song,size:56,radius:6){f.paint($0)}
            names(song,15).frame(maxWidth:wide<900 ? wide-56-56-230:wide/2-370+max(0,210-wide*0.2),alignment:.leading)
        }
    }
    private var buttons:some View {
        HStack(spacing:0){
            #if SOUND
            if f.behind {
                stageButton("chevron.left",visual.other==nil ? "Previous style  P":"Previous preset  P"){f.step(-1)}
                stageButton("chevron.right",visual.other==nil ? "Next style  N":"Next preset  N"){f.step(1)}
            }
            stageButton("waveform",f.behind ? "Show the cover’s colors  V":"Show the visualizer  V",on:f.behind){f.swap()}
            #endif
            stageButton("text.line.first.and.arrowtriangle.forward","Queue  Q",on:f.queue){f.showQueue()}
            stageButton("arrow.down.right.and.arrow.up.left","Leave full-screen lyrics  Esc"){f.close()}
        }
    }
    private func middle(_ wide:CGFloat)->some View {
        VStack(spacing:2){
            HStack(spacing:14){
                stageButton("backward.end.fill","Previous"){p.send("previous")}
                stageButton(p.playing ? "pause.fill":"play.fill",p.playing ? "Pause":"Play",22){p.toggle()}
                stageButton("forward.end.fill","Next"){p.send("next")}
            }
            Scrubber(p:p,clock:p.clock,total:p.now?.seconds ?? 0).frame(width:min(420,wide*0.4))
        }
    }
    private func controls(_ side:Bool,_ wide:CGFloat)->some View {
        VStack(alignment:.leading,spacing:10){
            #if SOUND
            if f.behind && !visual.note.isEmpty {Text(tr(visual.note)).font(Face.second).padding(.horizontal,12).padding(.vertical,8).background(.black.opacity(0.6),in:RoundedRectangle(cornerRadius:8)).frame(maxWidth:560,alignment:.leading).fixedSize(horizontal:false,vertical:true)}
            #endif
            if wide<900 {HStack(spacing:12){song(wide,side);Spacer();buttons};middle(wide).frame(maxWidth:.infinity)}   // beside the queue, or in the smallest window
            else {ZStack{HStack(spacing:12){song(wide,side);Spacer();buttons};middle(wide)}}
        }.padding(.horizontal,28).padding(.bottom,18).padding(.top,50)
        .background{LinearGradient(colors:[.clear,.black.opacity(0.7)],startPoint:.top,endPoint:.bottom)}
    }
    var body:some View {
        GeometryReader{g in
            let w=g.size.width,h=g.size.height,column:CGFloat=f.queue ? 320:0,side=w-column>=1080,art=min(440,(w-column)*0.3,h*0.5)
            let size=min(60,max(26,(w-column-(side ? art+60:0))/19)),low:CGFloat=w-column<900 ? 190:118
            ZStack(alignment:.bottom){
                if f.behind {Color.black.opacity(FullLyrics.shade)}
                else {
                    Color.black
                    if let back=f.art {Image(nsImage:back).resizable().interpolation(.high).frame(width:w,height:h).transition(.opacity).id(ObjectIdentifier(back)).accessibilityHidden(true)}
                }
                Moves{f.wake()}
                HStack(spacing:0){
                    HStack(alignment:.center,spacing:60){
                        if side,let song=p.now.map(p.filled) {
                            VStack(alignment:.leading,spacing:20){
                                Cover(song:song,size:art,radius:10){f.paint($0)}.shadow(color:.black.opacity(0.4),radius:18,y:6)
                                names(song,22)
                            }.frame(width:art)
                        }
                        words(size,h-low).frame(maxWidth:.infinity,maxHeight:.infinity)
                            .mask{LinearGradient(stops:[.init(color:.clear,location:0),.init(color:.black,location:0.1),.init(color:.black,location:0.9),.init(color:.clear,location:1)],startPoint:.top,endPoint:.bottom)}
                    }.padding(.horizontal,side ? 70:44).padding(.bottom,low)
                    if f.queue {
                        VStack(alignment:.leading,spacing:0){
                            Text("Queue").font(.system(size:16,weight:.bold)).padding(.leading,16).padding(.top,26).padding(.bottom,6).accessibilityAddTraits(.isHeader)
                            Panel(p:p).queuePane
                        }.frame(width:column).frame(maxHeight:.infinity).background(Ink.panel.opacity(0.94)).padding(.bottom,0)
                    }
                }
                controls(side,w-column).frame(width:w-column).frame(maxWidth:.infinity,alignment:.leading).opacity(f.bar ? 1:0).allowsHitTesting(f.bar).animation(still ? nil:.easeOut(duration:0.35),value:f.bar)
            }.animation(still ? nil:.easeOut(duration:0.5),value:f.art.map(ObjectIdentifier.init))
        }.foregroundStyle(.white).environment(\.colorScheme,.dark)   // a dark stage in light mode too
        .opacity(f.hides ? 0:1).allowsHitTesting(!f.hides)
    }
}
