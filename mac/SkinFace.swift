// Adapted from Spotifast, MIT, see THIRD_PARTY.md: where everything sits in Winamp's three windows, and how they are put together.
import AppKit

/// Something in the window that can be used. The mouse, the hover labels and VoiceOver all go by this list.
struct SkinPart:Equatable {
    enum Kind:Equatable {case button,slide(Double,thumb:Int),rise(Double),row(Int)}   // rise: an upright slider
    let id:String,at:Area,name:String
    var kind=Kind.button,on:Bool?,says=""   // says: the value, in words
    /// The hover label: what it does and its shortcut.
    var tip:String {hinted(name)}
    var spoken:String {tr(name.components(separatedBy:"  ")[0])}
}
/// A line of text that is drawn in the system's font over the picture, at the screen's own sharpness.
struct Words:Equatable {let text:String,at:Area,size:Double,colour:UInt32;var right=false,offset=0.0}

/// Everything the picture depends on. It is drawn from this and a skin alone, so the cards can be drawn anywhere and a test can compare pixels.
struct SkinFace:Equatable {
    struct Line:Equatable {let text:String,seconds:Int}
    static let wide=275,high=116,bar=14,tallest=116+29*20
    static let pixels=(x:24,y:43,w:76,h:16), small=(x:79,y:5,w:38,h:5)   // the picture of the sound, also rolled up
    // windows
    var shade=false,eq=false,eqShade=false,list=false,listShade=false,listHigh=174,active=true,top=true,size=2
    // what plays
    var title="",said:String?,ticker=0,loaded=false,playing=false,busy=false,seconds=0,total=0,left=false,volume=70,shuffle=false,repeats=false,talk=false
    var seek:Double?
    // sound
    var eqOn=false,gains=[Double](repeating:0,count:10),picture=0   // 0 bars, 1 wave, 2 nothing
    // the list
    var lines=[Line](),scroll=0,picked=Set<Int>()
    var pressed:String?

    var stopped:Bool {!loaded || (!playing && seconds==0)}
    var mainHigh:Int {shade ? Self.bar:Self.high}
    var eqHigh:Int {eq ? (eqShade ? Self.bar:Self.high):0}
    var listTall:Int {list ? (listShade ? Self.bar:listHigh):0}
    var height:Int {mainHigh+eqHigh+listTall}
    var eqTop:Int {mainHigh}
    var listTop:Int {mainHigh+eqHigh}
    var place:Double {seek ?? (total>0 ? min(1,Double(seconds)/Double(total)):0)}
    var fits:Int {(listHigh-58)/13}
    var most:Int {max(0,lines.count-fits)}
    private var travel:Int {listHigh-58-18}
    var handle:Area {Area(260,20+(most==0 ? 0:min(scroll,most)*travel/most),8,18)}
    /// How far down the list a handle at `y` (from the list's top) means.
    func scrolled(_ y:Int)->Int {most==0 ? 0:max(0,min(most,Int((Double(y-29)/Double(travel)*Double(most)).rounded())))}
    static let bands=(0..<10).map{Area(78+18*$0,38,14,63)}
    static let cells=[(48,26),(60,26),(78,26),(90,26)]
    /// The line under the title: a slider's news while it moves, else the song.
    var words:String {
        if let seek,total>0 {return tr("Seek to: %@/%@ (%lld%%)",stamp(Int(seek*Double(total))),stamp(total),Int((seek*100).rounded()))}
        return said ?? (loaded ? title+(total>0 ? " (\(stamp(total)))":""):"Faster Spotify")
    }
    static let room=31   // letters that fit
    var long:Bool {words.count>Self.room}

    // MARK: what can be used
    func parts()->[SkinPart] {
        var all=[SkinPart]()
        func add(_ id:String,_ a:Area,_ name:String,_ kind:SkinPart.Kind = .button,on:Bool?=nil,_ says:String=""){all.append(SkinPart(id:id,at:a,name:name,kind:kind,on:on,says:says))}
        let time=tr("%@ of %@",stamp(seconds),stamp(total)),can=loaded && total>0
        add("menu",Area(6,3,9,9),"Mini player options")
        add("minimize",Area(244,3,9,9),"Hide mini player  ⇧⌘M")
        add("shade",Area(254,3,9,9),shade ? "Show the whole player":"Roll up to the title bar")
        add("close",Area(264,3,9,9),"Hide mini player  ⇧⌘M")
        if shade {
            add("picture",Area(79,5,38,5),"Change what the display shows")
            add("time",Area(127,4,30,6),"Time passed or time left",.button,left ? "-"+stamp(max(0,total-seconds)):stamp(seconds))
            for (id,x,w,name) in Self.keys {add(id,Area(x,2,w,10),name)}
            if can {add("position",Area(226,4,17,7),"Position",.slide(place,thumb:3),time)}
        }else{
            add("options",Area(10,25,8,8),"Mini player options")
            add("top",Area(10,33,8,7),"Always on top",on:top)
            add("info",Area(10,40,8,7),"Open the song’s album")
            add("size",Area(10,47,8,8),"Size: 1x, 2x, 3x, 4x",.button,"\(size)x")
            add("display",Area(10,55,8,7),"Display and equalizer menu")
            add("time",Area(36,26,63,13),"Time passed or time left",.button,left ? "-"+stamp(max(0,total-seconds)):stamp(seconds))
            add("picture",Area(24,43,76,16),"Change what the display shows")
            add("volume",Area(107,57,68,13),"Volume",.slide(Double(volume)/100,thumb:14),"\(volume)%")
            add("eq",Area(219,58,23,12),"Equalizer",on:eq)
            add("list",Area(242,58,23,12),"Playlist",on:list)
            if can {add("position",Area(16,72,248,10),"Position",.slide(place,thumb:29),time)}
            add("previous",Area(16,88,23,18),"Previous  ⌃⌘←")
            add("play",Area(39,88,23,18),playing ? "Play from the start":"Play  ⌘P")
            add("pause",Area(62,88,23,18),playing ? "Pause  ⌘P":"Play  ⌘P")
            add("stop",Area(85,88,23,18),"Stop")
            add("next",Area(108,88,22,18),"Next  ⌃⌘→")
            add("open",Area(136,89,22,16),"Show Faster Spotify  ⌥Space")
            add("shuffle",Area(164,89,47,15),"Shuffle  ⌃⌘H",on:shuffle)
            add("repeat",Area(211,89,27,15),"Repeat  ⌃⌘R",on:repeats)
            add("about",Area(253,91,13,15),"Show Faster Spotify  ⌥Space")
        }
        if eq {
            let y=eqTop
            add("eqShade",Area(254,y+3,9,9),eqShade ? "Show the whole equalizer":"Roll up the equalizer")
            add("eqClose",Area(264,y+3,9,9),"Close the equalizer")
            if eqShade {add("eqVolume",Area(61,y+4,97,7),"Volume",.slide(Double(volume)/100,thumb:3),"\(volume)%")}
            else {
                add("eqOn",Area(14,y+18,26,12),"Equalizer on or off",on:eqOn)
                add("eqFlat",Area(40,y+18,32,12),"Set every band to 0")
                add("eqPresets",Area(217,y+18,44,12),"Equalizer presets")
                for i in gains.indices.prefix(10) {
                    let g=gains[i],said=g==0 ? "0":String(format:"%+.1f",g)
                    add("band\(i)",Self.bands[i].down(y),Self.bandName(i),.rise(max(0,min(1,(g+12)/24))),tr("%@ decibels",said))
                }
            }
        }
        if list {
            let y=listTop
            add("listShade",Area(254,y+3,9,9),listShade ? "Show the whole playlist":"Roll up the playlist")
            add("listClose",Area(264,y+3,9,9),"Close the playlist")
            if !listShade {
                let low=y+listHigh-38
                for i in 0..<max(0,min(fits,lines.count-scroll)) {
                    let l=lines[scroll+i]
                    add("row\(scroll+i)",Area(12,y+20+13*i,243,13),"",.row(scroll+i),on:picked.contains(scroll+i),l.text+", "+stamp(l.seconds))
                }
                if most>0 {var a=handle;a.y+=y;add("scroll",a,"Scroll the playlist")}
                add("add",Area(14,low+8,22,18),"Find songs to add")
                add("select",Area(72,low+8,22,18),"Select songs")
                add("more",Area(101,low+8,22,18),"Album and artist of the selected song")
                add("lists",Area(231,low+8,22,18),"Play one of your playlists")
                for (i,k) in Self.keys.enumerated() {add("list."+k.id,Area(128+10*i,low+22,10,10),k.name)}
                add("grip",Area(255,low+18,20,20),"Drag to change the playlist’s height")
            }
        }
        return all
    }
    /// The small buttons, which are painted into the skin: in the rolled-up bar and at the foot of the playlist.
    static let keys:[(id:String,x:Int,w:Int,name:String)]=[("previous",169,7,"Previous  ⌃⌘←"),("play",176,10,"Play  ⌘P"),("pause",186,9,"Play or Pause  ⌘P"),("stop",195,9,"Stop"),("next",204,10,"Next  ⌃⌘→"),("open",215,10,"Show Faster Spotify  ⌥Space")]
    static func bandName(_ i:Int)->String {
        #if SOUND
        let n=Bands.names[min(i,Bands.names.count-1)];return n.hasSuffix("k") ? tr("%@ kilohertz",String(n.dropLast())):tr("%@ hertz",n)
        #else
        return ""
        #endif
    }

    // MARK: drawing
    func paint(_ s:Skin)->(picture:Bitmap,words:[Words]) {
        var b=Bitmap(Self.wide,height,0xff000000 | s.back),over=[Words]()
        if shade {bar(s,&b)} else {main(s,&b,&over)}
        if eq {equalizer(s,&b)}
        if list {playlist(s,&b,&over)}
        cut(s.shapes[shade ? "windowshade":"normal"],&b,0)
        if eq {cut(s.shapes[eqShade ? "equalizerws":"equalizer"],&b,eqTop)}
        return (b,over)
    }
    private func cut(_ shape:Skin.Shape?,_ b:inout Bitmap,_ y:Int){
        guard let shape else{return}
        for i in shape.inside.indices where !shape.inside[i] && (y*275+i)<b.px.count {b.px[y*275+i]=0}
    }
    private func put(_ s:Skin,_ b:inout Bitmap,_ sheet:Sheet,_ x:Int,_ y:Int,_ w:Int,_ h:Int,_ tx:Int,_ ty:Int,in clip:Area?=nil){b.put(s.sheet(sheet),Area(x,y,w,h),tx,ty,in:clip)}
    private func write(_ s:Skin,_ b:inout Bitmap,_ t:String,_ x:Int,_ y:Int,_ room:Int){
        let font=s.sheet(.text)
        for (i,c) in t.prefix(max(0,room)).enumerated() {let (col,row)=Skin.cell(c) ?? (3,2);b.put(font,Area(col*5,row*6,5,6),x+i*5,y)}
    }
    private func down(_ id:String)->Bool {pressed==id}
    private func corner(_ s:Skin,_ b:inout Bitmap){
        put(s,&b,.titlebar,0,down("menu") ? 9:0,9,9,6,3)
        put(s,&b,.titlebar,9,down("minimize") ? 9:0,9,9,244,3)
        put(s,&b,.titlebar,down("shade") ? 9:0,shade ? 27:18,9,9,254,3)
        put(s,&b,.titlebar,18,down("close") ? 9:0,9,9,264,3)
    }
    private func main(_ s:Skin,_ b:inout Bitmap,_ over:inout [Words]){
        put(s,&b,.main,0,0,275,116,0,0)
        put(s,&b,.titlebar,27,active ? 0:15,275,14,0,0);corner(s,&b)
        put(s,&b,.titlebar,304,0,8,43,10,22)
        for (id,x,y,h,ty,lit) in [("options",304,47,8,25,false),("top",312,55,7,33,top),("info",320,62,7,40,false),("size",328,69,8,47,size>1),("display",336,77,7,55,false)] where lit || down(id) {put(s,&b,.titlebar,x,y,8,h,10,ty)}
        put(s,&b,.playpaus,playing ? 0:stopped ? 18:9,0,9,9,26,28)
        put(s,&b,.playpaus,busy ? 39:36,0,3,9,24,28)
        put(s,&b,.monoster,29,12,27,12,212,41)
        put(s,&b,.monoster,0,stopped ? 12:0,29,12,239,41)
        // Time. Newer skins have a sheet with an empty cell and a minus sign; for the others Winamp took the minus from the middle of the 2.
        let more=s.has(.nums_ex),digits:Sheet=more ? .nums_ex:.numbers
        let shown=left && total>0 ? max(0,total-seconds):seconds,at=seek.map{Int($0*Double(total))} ?? shown
        let m=min(99,at/60),d=stopped ? [10,10,10,10]:[m/10,m%10,at%60/10,at%60%10]
        for (v,c) in zip(d,Self.cells) {put(s,&b,digits,v*9,0,9,13,c.0,c.1)}
        let minus=left && total>0 && !stopped
        if more {put(s,&b,digits,minus ? 99:90,0,9,13,36,26)} else {put(s,&b,digits,minus ? 20:9,6,5,1,38,32)}
        // The song
        let t=words
        if Skin.covers(t) {
            if long {let strip=Array(t+"  ***  ");write(s,&b,String((0..<Self.room).map{strip[(ticker+$0)%strip.count]}),111,27,Self.room)}
            else {write(s,&b,t,111,27,Self.room)}
        }else{over.append(Words(text:long ? t+"     "+t:t,at:Area(111,25,154,10),size:8,colour:s.normal,offset:long ? Double(ticker%(t.count+5))/Double(t.count+5):0))}
        if picture<2 {
            let p=Self.pixels;b.fill(p.x,p.y,p.w,p.h,s.vis[0])
            for y in stride(from:0,to:p.h,by:2) {for x in stride(from:0,to:p.w,by:2) {b.fill(p.x+x,p.y+y,1,1,s.vis[1])}}
        }
        // Sliders
        put(s,&b,.volume,0,15*((volume*27+50)/100),68,13,107,57)
        put(s,&b,.volume,down("volume") ? 0:15,422,14,11,107+(volume*54+50)/100,58)
        put(s,&b,.balance,9,0,38,13,177,57);put(s,&b,.balance,15,422,14,11,189,58)   // in the middle, always: our sound has no balance
        put(s,&b,.posbar,0,0,248,10,16,72)
        if loaded && total>0 {put(s,&b,.posbar,down("position") ? 278:248,0,29,10,16+Int((place*219).rounded()),72)}
        // Buttons
        for (id,x,w,tx) in [("previous",0,23,16),("play",23,23,39),("pause",46,23,62),("stop",69,23,85),("next",92,22,108)] {put(s,&b,.cbuttons,x,down(id) ? 18:0,w,18,tx,88)}
        put(s,&b,.cbuttons,114,down("open") ? 16:0,22,16,136,89)
        put(s,&b,.shufrep,28,(shuffle ? 30:0)+(down("shuffle") ? 15:0),47,15,164,89)
        put(s,&b,.shufrep,0,(repeats ? 30:0)+(down("repeat") ? 15:0),28,15,210,89)
        put(s,&b,.shufrep,down("eq") ? 46:0,eq ? 73:61,23,12,219,58)
        put(s,&b,.shufrep,down("list") ? 69:23,list ? 73:61,23,12,242,58)
    }
    private func bar(_ s:Skin,_ b:inout Bitmap){
        put(s,&b,.titlebar,27,active ? 29:42,275,14,0,0);corner(s,&b)
        if picture<2 {let p=Self.small;b.fill(p.x,p.y,p.w,p.h,s.vis[0])}
        if !stopped {
            let back=left && total>0,t=(back ? "-":" ")+stamp(seek.map{Int($0*Double(total))} ?? (back ? max(0,total-seconds):seconds))
            write(s,&b,t,127,4,6)
        }
        put(s,&b,.titlebar,0,36,17,7,226,4)
        if loaded && total>0 {put(s,&b,.titlebar,place<0.33 ? 17:place<0.67 ? 20:23,36,3,7,226+Int((place*14).rounded()),4)}
    }
    private func equalizer(_ s:Skin,_ b:inout Bitmap){
        let y=eqTop
        if eqShade {
            put(s,&b,.eq_ex,0,active ? 0:15,275,14,0,y)
            put(s,&b,.eq_ex,volume<34 ? 1:volume<67 ? 4:7,30,3,7,61+(volume*94+50)/100,y+4)
            put(s,&b,.eq_ex,14,30,3,7,184,y+4)
            if down("eqShade") {put(s,&b,.eq_ex,1,47,9,9,254,y+3)}
            put(s,&b,.eq_ex,11,down("eqClose") ? 47:38,9,9,264,y+3);return
        }
        put(s,&b,.eqmain,0,0,275,116,0,y);put(s,&b,.eqmain,0,active ? 134:149,275,14,0,y)
        if down("eqShade") {put(s,&b,.eq_ex,1,38,9,9,254,y+3)}
        put(s,&b,.eqmain,0,down("eqClose") ? 125:116,9,9,264,y+3)
        put(s,&b,.eqmain,(eqOn ? 69:10)+(down("eqOn") ? 118:0),119,26,12,14,y+18)
        put(s,&b,.eqmain,down("eqFlat") ? 154:36,119,32,12,40,y+18)
        put(s,&b,.eqmain,224,down("eqPresets") ? 176:164,44,12,217,y+18)
        func fader(_ v:Double,_ a:Area,_ held:Bool){
            let f=Int((v*27).rounded())
            put(s,&b,.eqmain,13+f%14*15,164+f/14*65,14,63,a.x,a.y+y)
            put(s,&b,.eqmain,0,held ? 176:164,11,11,a.x+1,a.y+y+Int(((1-v)*52).rounded()))
        }
        fader(0.5,Area(21,38,14,63),false)   // the preamp: ours follows the bands by itself
        let v=gains.prefix(10).map{max(0,min(1,($0+12)/24))}
        for (i,x) in v.enumerated() {fader(x,Self.bands[i],down("band\(i)"))}
        // The curve, in the colour the skin gives each height
        put(s,&b,.eqmain,0,294,113,19,86,y+17);put(s,&b,.eqmain,0,314,113,1,86,y+26)
        guard v.count==10 else{return}
        var last:Int?
        for x in 0...108 {
            let i=min(8,x/12),u=Double(x-i*12)/12,p=[v[max(0,i-1)],v[i],v[i+1],v[min(9,i+2)]]
            let a=2*p[1]+(p[2]-p[0])*u,c=(2*p[0]-5*p[1]+4*p[2]-p[3])*u*u,e=(3*p[1]-p[0]-3*p[2]+p[3])*u*u*u
            let row=Int(((1-max(0,min(1,(a+c+e)/2)))*18).rounded()),from=last ?? row;last=row
            for r in min(row,from)...max(row,from) {put(s,&b,.eqmain,115,294+r,1,1,88+x,y+17+r)}
        }
    }
    private func playlist(_ s:Skin,_ b:inout Bitmap,_ over:inout [Words]){
        let y=listTop
        if listShade {
            put(s,&b,.pledit,72,42,25,14,0,y)
            for x in stride(from:25,to:225,by:25) {put(s,&b,.pledit,72,57,25,14,x,y)}
            put(s,&b,.pledit,99,active ? 42:57,50,14,225,y)
            if down("listShade") {put(s,&b,.pledit,150,42,9,9,254,y+3)}
            if down("listClose") {put(s,&b,.pledit,52,42,9,9,264,y+3)}
            if loaded {
                let t=stamp(seconds),x=245-5*t.count;write(s,&b,t,x,y+4,t.count)
                if Skin.covers(title) {write(s,&b,title,5,y+4,(x-10)/5)} else {over.append(Words(text:title,at:Area(5,y+2,x-10,10),size:8,colour:s.normal))}
            }
            return
        }
        let t=active ? 0:21
        put(s,&b,.pledit,0,t,25,20,0,y)
        for x in [25,50,75] {put(s,&b,.pledit,127,t,25,20,x,y,in:Area(25,y,62,20))}
        for x in [187,212,237] {put(s,&b,.pledit,127,t,25,20,x,y,in:Area(187,y,63,20))}
        put(s,&b,.pledit,26,t,100,20,87,y);put(s,&b,.pledit,153,t,25,20,250,y)
        let middle=Area(0,y+20,275,listHigh-58),low=y+listHigh-38
        for r in stride(from:middle.y,to:middle.y+middle.h,by:29) {put(s,&b,.pledit,0,42,12,29,0,r,in:middle);put(s,&b,.pledit,31,42,20,29,255,r,in:middle)}
        put(s,&b,.pledit,0,72,125,38,0,low);put(s,&b,.pledit,126,72,150,38,125,low)
        b.fill(12,middle.y,243,middle.h,s.back)
        for i in 0..<max(0,min(fits,lines.count-scroll)) {
            let n=scroll+i,l=lines[n],row=Area(12,middle.y+13*i,243,13),c=n==0 && loaded ? s.current:s.normal
            if picked.contains(n) {b.fill(row.x,row.y,row.w,row.h,s.chosen)}
            let time=l.seconds>0 ? stamp(l.seconds):"",w=time.isEmpty ? 0:8+time.count*5
            over.append(Words(text:l.text,at:Area(15,row.y,237-w,13),size:9,colour:c))
            if !time.isEmpty {over.append(Words(text:time,at:Area(252-w,row.y,w,13),size:9,colour:c,right:true))}
        }
        let h=handle;put(s,&b,.pledit,down("scroll") ? 61:52,53,8,18,h.x,h.y+y)
        if down("listShade") {put(s,&b,.pledit,62,42,9,9,254,y+3)}
        if down("listClose") {put(s,&b,.pledit,52,42,9,9,264,y+3)}
        let sum=lines.reduce(0){$0+$1.seconds},some=picked.reduce(0){$0+(lines.indices.contains($1) ? lines[$1].seconds:0)}
        write(s,&b,stamp(some)+"/"+stamp(sum),132,low+10,18)
        if !stopped {write(s,&b,stamp(seconds),191,low+23,6)}
    }

    // MARK: a whole picture, for cards and tests
    /// The window at `scale`, with sharp pixels and its texts.
    func image(_ s:Skin,_ scale:Int)->CGImage? {
        let (b,over)=paint(s),w=b.w*scale,h=b.h*scale
        guard let pic=b.image,let c=CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:0,space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else{return nil}
        c.interpolationQuality = .none;c.draw(pic,in:CGRect(x:0,y:0,width:w,height:h))
        c.translateBy(x:0,y:CGFloat(h));c.scaleBy(x:1,y:-1)
        Self.draw(over,c,CGFloat(scale))
        return c.makeImage()
    }
    /// Draws into a context whose y goes down.
    static func draw(_ all:[Words],_ c:CGContext,_ scale:CGFloat){
        let was=NSGraphicsContext.current;defer{NSGraphicsContext.current=was}
        NSGraphicsContext.current=NSGraphicsContext(cgContext:c,flipped:true)
        for w in all {
            let box=CGRect(x:CGFloat(w.at.x)*scale,y:CGFloat(w.at.y)*scale,width:CGFloat(w.at.w)*scale,height:CGFloat(w.at.h)*scale)
            let style=NSMutableParagraphStyle();style.alignment=w.right ? .right:.natural;style.lineBreakMode=w.offset>0 || w.text.contains("     ") ? .byClipping:.byTruncatingTail
            let colour=NSColor(srgbRed:CGFloat(w.colour>>16 & 255)/255,green:CGFloat(w.colour>>8 & 255)/255,blue:CGFloat(w.colour & 255)/255,alpha:1)
            let font=w.right ? NSFont.monospacedDigitSystemFont(ofSize:w.size*scale,weight:.regular):NSFont.systemFont(ofSize:w.size*scale)
            let t=NSAttributedString(string:w.text,attributes:[.font:font,.foregroundColor:colour,.paragraphStyle:style])
            let high=ceil(t.size().height),wide=style.lineBreakMode == .byClipping ? max(box.width,t.size().width*2):box.width
            c.saveGState();c.clip(to:box)
            t.draw(with:CGRect(x:box.minX-w.offset*t.size().width/2,y:box.midY-high/2,width:wide,height:high),options:[.usesLineFragmentOrigin,.truncatesLastVisibleLine])
            c.restoreGState()
        }
    }
}

/// The small moving picture, in the skin's own colours: 19 bars with peaks, or the wave.
struct SkinPicture {
    static let bars=19
    private(set) var high=[Double](repeating:0,count:bars),peak=[Double](repeating:0,count:bars)
    /// `x` is from 0 to 1 for the bars.
    mutating func step(_ x:[Float]){
        for i in 0..<Self.bars {
            let v=i<x.count ? Double(max(0,min(1,x[i]))):0
            high[i]=max(v,high[i]-0.07);peak[i]=max(high[i],peak[i]-0.02)
        }
    }
    func bars(_ colours:[UInt32],small:Bool)->Bitmap {
        var b=ground(colours,small)
        let step=b.w/Self.bars
        for i in 0..<Self.bars {
            let top=b.h-Int((high[i]*Double(b.h)).rounded())
            for y in top..<b.h {b.fill(i*step,y,step-1,1,colours[2+(small ? y*3+2:y)])}
            let p=b.h-Int((peak[i]*Double(b.h)).rounded())
            if p<b.h {b.fill(i*step,p,step-1,1,colours[23])}
        }
        return b
    }
    func wave(_ x:[Float],_ colours:[UInt32],small:Bool)->Bitmap {
        var b=ground(colours,small),last:Int?
        for i in 0..<b.w {
            let at=i*576/b.w,v=at<x.count && x[at].isFinite ? Double(max(-1,min(1,x[at]))):0
            let y=max(0,min(b.h-1,Int((Double(b.h-1)*(1-v)/2).rounded()))),from=last ?? y;last=y
            b.fill(i,min(y,from),1,abs(y-from)+1,colours[18+(small ? 0:min(4,abs(y*2-b.h+1)*5/b.h))])
        }
        return b
    }
    private func ground(_ c:[UInt32],_ small:Bool)->Bitmap {
        var b=small ? Bitmap(38,5,c[0] | 0xff000000):Bitmap(76,16,c[0] | 0xff000000)
        if !small {for y in stride(from:0,to:16,by:2) {for x in stride(from:0,to:76,by:2) {b.fill(x,y,1,1,c[1])}}}
        return b
    }
}
