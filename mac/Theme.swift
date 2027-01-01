// Adapted from Spotifast, MIT, see THIRD_PARTY.md.
import SwiftUI
import AppKit

// The look in one place: colours, type and sizes, then the pieces every page shares.
/// A colour with a dark and a light side. The window it is drawn in decides which.
struct Two {
    let ns:NSColor,color:Color
    init(_ dark:NSColor,_ light:NSColor){let n=NSColor(name:nil){$0.bestMatch(from:[.aqua,.darkAqua]) == .darkAqua ? dark:light};ns=n;color=Color(nsColor:n)}
    init(_ dark:Int,_ light:Int){self.init(Self.hex(dark),Self.hex(light))}
    static func hex(_ n:Int)->NSColor {NSColor(srgbRed:CGFloat(n>>16)/255,green:CGFloat(n>>8&255)/255,blue:CGFloat(n&255)/255,alpha:1)}
}
struct Accent:Equatable {
    let id:String,title:String,fill:Two,over:Two,tint:Two,bright:Color   // bright: on covers, which are dark on both sides
    init(_ id:String,_ title:String,_ dark:Int,_ darkOver:Int,_ light:Int,_ lightOver:Int){self.id=id;self.title=title;fill=Two(dark,light);over=Two(darkOver,lightOver);tint=Two(Two.hex(dark).withAlphaComponent(0.16),Two.hex(light).withAlphaComponent(0.08));bright=Color(nsColor:Two.hex(dark))}
    static func ==(a:Self,b:Self)->Bool {a.id==b.id}
    static let all=[
        Accent("green","Green",0x1ED760,0x3CE87A,0x0B7435,0x085C2A),
        Accent("blue","Blue",0x6CB2FF,0x8CC4FF,0x1A62C6,0x134D9E),
        Accent("purple","Purple",0xB79CFF,0xCAB6FF,0x7A3FD0,0x6230AB),
        Accent("pink","Pink",0xFF8AB5,0xFFA6C7,0xBC2468,0x991B53),
        Accent("orange","Orange",0xFFA24D,0xFFB774,0x9C4A00,0x7D3B00)
    ]
}
enum Ink {
    static func hex(_ n:Int)->Color {Color(nsColor:Two.hex(n))}   // for pictures, the same on both sides
    static let base=Two(0x0F1114,0xF8F9FB),sheet=Two(0x15181C,0xFFFFFF)
    static let window=base.color,panel=sheet.color,surface=Two(0x1D2127,0xEEF0F3).color,hover=Two(0x262B33,0xE3E6EB).color
    static let active=Two(0x2F353F,0xD7DBE1).color,outline=Two(0x2A3038,0xDDE1E6).color,overlay=Two(0x22272E,0xFFFFFF).color
    static let text=Two(0xF2F4F6,0x14171A).color,textHover=Two(0xFFFFFF,0x000000).color,second=Two(0xA9B1BC,0x535B66).color
    static let faint=Two(0x7D8590,0x68707B).color   // large text only: lyrics that are not being sung
    static let dim=Two(0x6E7784,0x8B939E).color   // too faint for words: only for icons and shapes
    static let danger=Two(0xF5717F,0xB92638).color,warning=Two(0xF2B85C,0x8A5A00).color,onAccent=Two(0x0A140E,0xFFFFFF).color
    static let disc=Two(NSColor(white:0,alpha:0.35),NSColor(white:1,alpha:0.65)).color,track=Two(NSColor(white:1,alpha:0.2),NSColor(white:0,alpha:0.16)).color
    static let badge=Two(Two.hex(0x0F1114).withAlphaComponent(0.75),Two.hex(0xF8F9FB).withAlphaComponent(0.92)).color   // under `tint`, so small words can be read on a page's colour
    static var tint:Color {Look.shared.accent.tint.color}
    static var accent:Color {Look.shared.accent.fill.color}
    static var accentHover:Color {Look.shared.accent.over.color}
    static var onCover:Color {Look.shared.accent.bright}
}
enum Face {
    static let greeting=Font.system(size:30,weight:.bold),section=Font.system(size:17,weight:.bold),tile=Font.system(size:14.5,weight:.bold)
    static let row=Font.system(size:14,weight:.medium),second=Font.system(size:13),label=Font.system(size:13,weight:.medium),head=Font.system(size:12),small=Font.system(size:12)
}
enum Size {
    static let topBar:CGFloat=56,playerBar:CGFloat=88,row:CGFloat=56,compactRow:CGFloat=48,page:CGFloat=24,wash:CGFloat=340
}
/// How a song table `room` points wide is divided. Rows and the line above them use the same numbers.
struct Columns:Equatable {
    static let number:CGFloat=44,cover:CGFloat=52,length:CGFloat=56,more:CGFloat=36
    let album:CGFloat,heart:CGFloat,date:CGFloat,by:CGFloat   // 0 when there is no room, or nothing to say
    let plain:Bool   // an album page: its cover and name are at the top, not in every row
    let tight:Bool   // no length and no queue button, or a title would be a few letters
    init(_ room:CGFloat,plain:Bool=false,dated:Bool=false,shared:Bool=false){self.plain=plain;date=dated && room>760 ? 112:0;by=shared && room>920 ? 130:0;tight=room<360;album=room>560 && !plain ? min(360,max(140,(room*0.28).rounded())):0;heart=room>440 ? 36:0}
}

// MARK: colour from a cover

/// The colour a cover gives its page and the player bar. Worked out once per cover, off the main thread, from the picture already loaded.
final class Tints:ObservableObject {
    static let shared=Tints()
    typealias RGB=SIMD3<Double>
    @Published private(set) var found=[String:RGB]()
    private(set) var asked=Set<String>()
    func learn(_ key:String?,_ image:NSImage){
        guard let key,!asked.contains(key),let cg=image.cgImage(forProposedRect:nil,context:nil,hints:nil) else{return}
        if asked.count>=300 {asked=[];found=[:]}
        asked.insert(key)
        Task.detached(priority:.utility){
            guard let c=Self.accent(cg) else{return}
            await MainActor.run{if self.asked.contains(key) {self.found[key]=c}}   // not for one forgotten meanwhile
        }
    }
    static func color(_ dark:RGB,_ light:RGB)->Color {let n={(c:RGB) in NSColor(srgbRed:c.x,green:c.y,blue:c.z,alpha:1)};return Two(n(dark),n(light)).color}
    static let window=RGB(15,17,20)/255,panel=RGB(21,24,28)/255,paper=RGB(248,249,251)/255,liked=RGB(80,56,200)/255
    /// Relative luminance, as WCAG counts it.
    static func light(_ c:RGB)->Double {
        let l=(0..<3).map{c[$0]<=0.04045 ? c[$0]/12.92:pow((c[$0]+0.055)/1.055,2.4)}
        return 0.2126*l[0]+0.7152*l[1]+0.0722*l[2]
    }
    /// The top of a page's gradient. Never so light that words on it get hard to read.
    static func wash(_ c:RGB)->RGB {
        var top=window+(c-window)*0.85
        while light(top)>0.15 {top*=0.97}
        return top
    }
    /// The same for a light page: never so dark.
    static func lightWash(_ c:RGB)->RGB {
        var top=paper+((c*2.4).clamped(lowerBound:.zero,upperBound:.one)-paper)*0.6
        while light(top)<0.62 {top+=(RGB(repeating:1)-top)*0.06}
        return top
    }
    static func bar(_ c:RGB?)->Color {color(c.map{panel+($0-panel)*0.12} ?? panel,c.map{RGB(repeating:1)+($0-RGB(repeating:1))*0.07} ?? RGB(repeating:1))}
    /// The most common vivid colour, brought to one lightness. Black borders and white text count little.
    static func accent(_ cg:CGImage)->RGB? {
        let n=48;var px=[UInt8](repeating:0,count:n*n*4)
        guard let c=CGContext(data:&px,width:n,height:n,bitsPerComponent:8,bytesPerRow:n*4,space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue) else{return nil}
        c.interpolationQuality = .medium;c.draw(cg,in:CGRect(x:0,y:0,width:n,height:n));c.flush()
        var weights=[Double](repeating:0,count:4096),sums=[RGB](repeating:.zero,count:4096)
        for i in stride(from:0,to:px.count,by:4) {
            let v=RGB(Double(px[i]),Double(px[i+1]),Double(px[i+2]))/255,top=v.max(),low=v.min()
            let w=(1+(top==0 ? 0:(top-low)/top)*6)*max(0.05,1-abs((top+low)/2-0.5)*1.4)
            let slot=Int(px[i]>>4)<<8 | Int(px[i+1]>>4)<<4 | Int(px[i+2]>>4)
            weights[slot]+=w;sums[slot]+=v*w
        }
        guard let best=weights.indices.max(by:{weights[$0]<weights[$1]}),weights[best]>0 else{return nil}
        let v=sums[best]/weights[best],l=(v.max()+v.min())/2
        return l<0.01 ? RGB(repeating:0.3):(v*(0.3/l)).clamped(lowerBound:.zero,upperBound:.one)
    }
}
/// How far the page is scrolled. Only the gradient watches it, so scrolling redraws nothing else.
final class PagePlace:ObservableObject {@Published var y:CGFloat=0}
/// The cover's colour behind the top of a page and its top bar. It leaves with the page's header.
struct PageWash:View {
    @ObservedObject var place:PagePlace
    @ObservedObject var tints=Tints.shared
    let cover:String?,liked:Bool,still:Bool
    var body:some View {
        let c=liked ? Tints.liked:cover.flatMap{tints.found[$0]}
        ZStack(alignment:.top){
            if let c {LinearGradient(colors:[Tints.color(Tints.wash(c),Tints.lightWash(c)),Ink.window],startPoint:.top,endPoint:.bottom).frame(height:Size.wash).offset(y:-place.y).transition(.opacity)}
        }.frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.top).animation(still ? nil:fade,value:c).allowsHitTesting(false).accessibilityHidden(true)
    }
}
/// The player bar's fill: a trace of the playing cover's colour.
struct BarFill:View {
    @ObservedObject var tints=Tints.shared
    let cover:String?,still:Bool
    var body:some View {
        let c=cover.flatMap{tints.found[$0]}
        Tints.bar(c).animation(still ? nil:.easeOut(duration:0.45),value:c)
    }
}

extension View {
    /// Keeps a panel's glide out of what is inside it: the panel moves as one piece and its content changes at once.
    /// Without this SwiftUI morphs every text that changes during the glide, and each morph leaks a copy of the font's name table.
    func rigid<V:Equatable>(_ moved:V)->some View {transaction(value:moved){$0.animation=nil}.geometryGroup()}
}

// MARK: controls

/// A frameless icon that lights up under the pointer.
struct IconButton:View {
    let name:String,title:String,active:Bool,size:CGFloat,action:()->Void
    @State private var over=false
    @Environment(\.accessibilityDifferentiateWithoutColor) private var shapes
    var body:some View {
        Button(action:action){Image(systemName:name).font(.system(size:size)).frame(width:30,height:30).contentShape(Rectangle())}
            .buttonStyle(.plain).foregroundStyle(active ? (over ? Ink.accentHover:Ink.accent):over ? Ink.text:Ink.second).onHover{over=$0}
            .help(title).accessibilityLabel(title.components(separatedBy:"  ")[0]).accessibilityAddTraits(active ? .isSelected:[])
            .overlay(alignment:.bottom){if active && shapes {Circle().fill(Ink.accent).frame(width:4,height:4).offset(y:1)}}
    }
}
func icon(_ name:String,_ title:String,_ active:Bool=false,size:CGFloat=15,action:@escaping ()->Void)->some View {
    IconButton(name:name,title:hinted(title),active:active,size:size,action:action)
}
/// Back, forward and the like: an icon on a dark disc.
struct NavButton:View {
    let name:String,title:String,action:()->Void
    @State private var over=false
    var body:some View {
        Button(action:action){Image(systemName:name).font(.system(size:14,weight:.semibold)).frame(width:32,height:32).background(Ink.disc,in:Circle()).contentShape(Circle())}
            .buttonStyle(.plain).foregroundStyle(over ? Ink.text:Ink.second).onHover{over=$0}.help(hinted(title)).accessibilityLabel(hinted(title).components(separatedBy:"  ")[0])
    }
}
/// The round play button: 56 on pages, 36 in the player bar (there in the text's colour).
struct PlayDot:View {
    let size:CGFloat
    var playing=false,light=false
    let act:()->Void
    @State private var over=false
    var body:some View {
        Button(action:act){
            Image(systemName:playing ? "pause.fill":"play.fill").font(.system(size:size*0.4)).offset(x:playing ? 0:size*0.03).foregroundStyle(light ? Ink.window:Ink.onAccent)
                .frame(width:size,height:size).background(light ? (over ? Ink.textHover:Ink.text):over ? Ink.accentHover:Ink.accent,in:Circle()).contentShape(Circle())
        }.buttonStyle(.plain).onHover{over=$0}.help(playing ? "Pause":"Play").accessibilityLabel(playing ? "Pause":"Play")
    }
}
struct Chip:View {
    let title:String,on:Bool
    var inset:CGFloat=12,tight=false   // tight: where long words share a small space
    let act:()->Void
    @State private var over=false
    var body:some View {
        Button(action:act){Text(tr(title)).font(tight ? .system(size:11,weight:.semibold):Face.label).lineLimit(1).foregroundStyle(on ? Ink.window:Ink.text).padding(.horizontal,tight ? min(inset,8):inset).frame(height:30).background(on ? Ink.text:over ? Ink.hover:Ink.surface,in:Capsule(style:.circular)).contentShape(Capsule())}
            .buttonStyle(.plain).onHover{over=$0}.accessibilityAddTraits(on ? .isSelected:[])
    }
}
/// The one main action of a sign-in or setup screen.
struct BigButton:View {
    let title:String,wide:Bool,act:()->Void
    @State private var over=false
    @Environment(\.isEnabled) private var enabled
    init(_ title:String,wide:Bool=false,act:@escaping ()->Void){self.title=title;self.wide=wide;self.act=act}
    var body:some View {
        Button(action:act){Text(tr(title)).font(.system(size:15,weight:.bold)).foregroundStyle(enabled ? Ink.onAccent:Ink.second).padding(.horizontal,31).frame(maxWidth:wide ? .infinity:nil).frame(height:wide ? 42:48).background(enabled ? (over ? Ink.accentHover:Ink.accent):Ink.active,in:Capsule(style:.circular)).contentShape(Capsule())}
            .buttonStyle(.plain).onHover{over=$0}
    }
}
/// A thin line for seeking and volume. The handle shows under the pointer; arrow keys and VoiceOver move it by `step`.
struct ThinSlider:View {
    let value:Double,label:String,spoken:String   // value is 0 to 1
    let step:(Int)->Void,drag:(Double)->Void,done:(Double)->Void
    @State private var over=false
    @State private var held=false
    @FocusState private var focus:Bool
    @Environment(\.isEnabled) private var enabled
    var body:some View {
        GeometryReader{g in
            let w=max(1,g.size.width),at=min(1,max(0,value))*w,lit=enabled && (over || held || focus),place={(x:CGFloat) in Double(min(1,max(0,x/w)))}
            ZStack(alignment:.leading){
                Capsule().fill(Ink.track).frame(height:4)
                Capsule().fill(lit ? Ink.accent:Ink.text).frame(width:at,height:4)
                if lit {Circle().fill(Ink.text).frame(width:12,height:12).offset(x:at-6)}
            }.frame(height:16).contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance:0).onChanged{held=true;drag(place($0.location.x))}.onEnded{held=false;done(place($0.location.x))})
        }.frame(height:16).onHover{over=$0}
        .focusable(enabled,interactions:.activate).focused($focus).onKeyPress(.leftArrow){step(-1);return .handled}.onKeyPress(.rightArrow){step(1);return .handled}
        .accessibilityRepresentation{Slider(value:.constant(value)){Text(tr(label))}.accessibilityLabel(tr(label)).accessibilityValue(spoken).accessibilityAdjustableAction{step($0 == .increment ? 1:-1)}}
    }
}

// MARK: pages

struct LikedCover:View {
    let size:CGFloat
    var body:some View {
        LinearGradient(colors:[Ink.hex(0x450AF5),Ink.hex(0x8E9FE5),Ink.hex(0xC4EFD9)],startPoint:.topLeading,endPoint:.bottomTrailing)
            .overlay{Image(systemName:"heart.fill").font(.system(size:size*0.4)).foregroundStyle(.white)}.frame(width:size,height:size).accessibilityHidden(true)
    }
}
/// The top of a playlist, album or artist page: cover, kind, title, a line about it, then the play button row.
/// `PageWash` behind the page draws the gradient, so give it the same cover. `title` may be any view; its font is set here.
struct PageHeader<Title:View,About:View,Actions:View>:View {
    let cover:Song?          // nil is Liked Songs
    var round=false
    let kind:String,room:CGFloat
    @ViewBuilder let title:Title
    @ViewBuilder let about:About
    @ViewBuilder let actions:Actions
    var body:some View {
        let art:CGFloat=room>720 ? 212:room>360 ? 160:104,shape=RoundedRectangle(cornerRadius:round ? art/2:6)
        VStack(alignment:.leading,spacing:20){
            HStack(alignment:.top,spacing:24){
                Group {
                    if let cover {Cover(song:cover,size:art,radius:round ? art/2:6,seen:{Tints.shared.learn(cover.cover,$0)})}
                    else {LikedCover(size:art).clipShape(shape)}
                }.background{shape.fill(.black).shadow(color:.black.opacity(0.55),radius:6)}
                VStack(alignment:.leading,spacing:6){
                    Text(tr(kind)).font(.system(size:12.5,weight:.medium))
                    title.font(.system(size:art>200 ? 56:art>150 ? 40:28,weight:.bold)).tracking(-1).lineLimit(1).minimumScaleFactor(0.45)
                    about.font(.system(size:13.5)).foregroundStyle(Ink.second).lineLimit(1)
                }.foregroundStyle(Ink.text).padding(.top,art*0.08).frame(maxWidth:.infinity,alignment:.leading)
            }
            HStack(spacing:14){actions}.frame(minHeight:56)
        }.padding(.horizontal,Size.page).padding(.top,12).padding(.bottom,14)
    }
}
/// # TITLE ALBUM and length, over a list of songs.
struct TableHead:View {
    let fit:Columns
    var body:some View {
        VStack(spacing:0){
            HStack(spacing:0){
                Text("#").frame(width:Columns.number)
                Text("TITLE").padding(.leading,fit.plain ? 0:Columns.cover).frame(maxWidth:.infinity,alignment:.leading)
                if fit.album>0 {Text("ALBUM").frame(width:fit.album,alignment:.leading)}
                if !fit.tight {Image(systemName:"clock").font(.system(size:13)).frame(width:Columns.length).padding(.leading,fit.heart).padding(.trailing,Columns.more)}
            }.font(Face.head).foregroundStyle(Ink.second).frame(height:30)
            Ink.outline.frame(height:1)
        }.padding(.horizontal,8).padding(.bottom,12).accessibilityHidden(true)   // each row says all of this
    }
}
/// A page with nothing on it.
struct EmptyState:View {
    let symbol:String,title:String,text:String
    var body:some View {
        VStack(spacing:8){
            Image(systemName:symbol).font(.system(size:34)).foregroundStyle(Ink.dim).padding(.bottom,6).accessibilityHidden(true)
            Text(tr(title)).font(.system(size:16,weight:.semibold)).foregroundStyle(Ink.text)
            if !text.isEmpty {Text(tr(text)).font(Face.second).foregroundStyle(Ink.second)}
        }.multilineTextAlignment(.center).frame(maxWidth:.infinity).padding(.top,48).padding(.horizontal,Size.page)
    }
}
/// A page that could not be loaded.
struct ErrorState:View {
    let text:String,retry:()->Void
    var body:some View {
        VStack(spacing:14){
            HStack(spacing:8){
                Image(systemName:"exclamationmark.circle").foregroundStyle(Ink.danger).accessibilityHidden(true)
                Text(tr(text)).font(Face.second).foregroundStyle(Ink.second).fixedSize(horizontal:false,vertical:true)
            }
            Chip(title:"Try again",on:false,act:retry)
        }.frame(maxWidth:.infinity).padding(.top,48).padding(.horizontal,Size.page)
    }
}
/// Shapes of the songs to come. They do not move, and appear only when a wait is long enough to notice.
struct SkeletonRows:View {
    var count=8,height=Size.row
    @State private var show=false
    var body:some View {
        Canvas{c,size in
            let share:[CGFloat]=[0.62,0.48,0.71,0.55,0.4],art=height-16
            for i in 0..<count {
                let y=CGFloat(i)*height,room=min(420,max(0,size.width-art-50))
                c.fill(Path(roundedRect:CGRect(x:12,y:y+8,width:art,height:art),cornerRadius:4),with:.color(Ink.hover))
                for (n,h) in [10.0,8].enumerated() {c.fill(Path(roundedRect:CGRect(x:art+26,y:y+height/2-CGFloat(10-n*16),width:room*share[(i*2+n)%5]*(n==0 ? 1:0.7),height:h),cornerRadius:4),with:.color(Ink.hover))}
            }
        }.frame(height:CGFloat(count)*height).opacity(show ? 0.9:0).accessibilityElement().accessibilityLabel("Loading…")
        .task{try? await Task.sleep(for:.milliseconds(300));show=true}
    }
}

// MARK: sign-in and setup

struct NumberedStep<Extra:View>:View {
    let n:Int,text:LocalizedStringKey
    @ViewBuilder let extra:Extra
    var body:some View {
        HStack(alignment:.top,spacing:10){
            Text(String(n)).font(.system(size:12,weight:.bold)).foregroundStyle(Ink.accent).frame(width:22,height:22).background(Ink.accent.opacity(0.18),in:Circle())
            VStack(alignment:.leading,spacing:7){Text(text).font(.system(size:13.5)).fixedSize(horizontal:false,vertical:true);extra}.padding(.top,2)
        }.foregroundStyle(Ink.text).frame(maxWidth:.infinity,alignment:.leading)
    }
}
extension NumberedStep where Extra==EmptyView {init(_ n:Int,_ text:LocalizedStringKey){self.init(n:n,text:text){EmptyView()}}}
extension View {
    /// A quiet text button.
    func quiet()->some View {buttonStyle(.plain).font(Face.second).foregroundStyle(Ink.second).underline()}
    /// A text field on a dark rounded ground.
    func field()->some View {textFieldStyle(.plain).font(.system(size:14)).padding(.horizontal,12).frame(height:38).background(Ink.surface,in:RoundedRectangle(cornerRadius:8)).overlay{RoundedRectangle(cornerRadius:8).stroke(Ink.outline)}}
}
