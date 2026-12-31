import SwiftUI
import AppKit
import ImageIO

let accent=Color(red:0.12,green:0.84,blue:0.38)
let panel=Color(white:0.085)
let ground=Color(white:0.055)
let line=Color.white.opacity(0.075)
var sideWidth:CGFloat {player.slim ? 76:188}
let queueWidth:CGFloat=236
/// One set of timings: panels glide, things fade, hovers are quick.
let glide=Animation.timingCurve(0.3,0,0,1,duration:0.24), fade=Animation.easeOut(duration:0.16), quick=Animation.easeOut(duration:0.1)
let barHeight:CGFloat=54, searchInset:CGFloat=109   // the launch screen's search field uses these too
let soft=Color(white:0.70)
struct Cover:View {
    let song:Song?
    var size:CGFloat=42
    var radius:CGFloat=4
    @State private var photo:NSImage?
    static let cache:NSCache<NSString,NSImage>={
        let c=NSCache<NSString,NSImage>();c.countLimit=88;c.totalCostLimit=4*1024*1024;return c
    }()
    static let session:URLSession={
        let c=URLSessionConfiguration.ephemeral;c.urlCache=nil;c.httpMaximumConnectionsPerHost=4;c.timeoutIntervalForRequest=8
        if soaking {c.protocolClasses=[FakeArt.self]}
        return URLSession(configuration:c)
    }()
    var body:some View{
        ZStack{
            if let photo=song?.cover.flatMap({Self.cache.object(forKey:$0 as NSString)}) ?? photo {Image(nsImage:photo).resizable().scaledToFill()}
            else {
                let x=Double(song?.key.utf8.last ?? 0)
                LinearGradient(colors:[Color(hue:(x*0.17).truncatingRemainder(dividingBy:1),saturation:0.5,brightness:0.64),Color(white:0.13)],startPoint:.topLeading,endPoint:.bottomTrailing)
                Image(systemName:"music.note").font(.system(size:size*0.41)).foregroundStyle(.white.opacity(0.8))
            }
        }.frame(width:size,height:size).clipShape(RoundedRectangle(cornerRadius:radius)).accessibilityHidden(true)
        .task(id:song?.cover){
            photo=nil
            guard let key=song?.cover,let url=URL(string:key),url.scheme=="https",let host=url.host,host.hasSuffix(".scdn.co") || host.hasSuffix(".spotifycdn.com") || host.hasSuffix(".spotify.com") else{return}
            if let image=Self.cache.object(forKey:key as NSString){photo=image;return}
            guard let (bytes,_)=try? await Self.session.data(from:url),!Task.isCancelled,bytes.count<4000000,
                  let src=CGImageSourceCreateWithData(bytes as CFData,nil),
                  let cg=CGImageSourceCreateThumbnailAtIndex(src,0,[kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceThumbnailMaxPixelSize:112] as CFDictionary) else{return}
            let image=NSImage(cgImage:cg,size:.zero)
            Self.cache.setObject(image,forKey:key as NSString,cost:cg.bytesPerRow*cg.height);photo=image
        }
    }
}
struct LibraryIcon:View {
    let id:String
    var size:CGFloat=40
    var body:some View {
        let colors:[Color]=switch id {
        case "liked":[Color(red:0.27,green:0.12,blue:0.89),Color(red:0.69,green:0.86,blue:0.80)]
        case "recent":[Color(red:0.02,green:0.33,blue:0.29),Color(red:0.14,green:0.73,blue:0.47)]
        case "lists":[Color(red:0.82,green:0.28,blue:0.16),Color(red:0.96,green:0.64,blue:0.44)]
        default:[Color(red:0.11,green:0.22,blue:0.52),Color(red:0.37,green:0.68,blue:0.87)]
        }
        return ZStack {
            LinearGradient(colors:colors,startPoint:.topLeading,endPoint:.bottomTrailing)
            Image(systemName:["recent":"clock.arrow.circlepath","liked":"heart.fill","lists":"music.note.list","queue":"text.line.first.and.arrowtriangle.forward","search":"magnifyingglass"][id]!)
                .font(.system(size:size*0.44,weight:.semibold))
        }.frame(width:size,height:size).clipShape(RoundedRectangle(cornerRadius:5))
    }
}
struct Setup:View {
    @ObservedObject var p:Player
    @State private var key=""
    @State private var error=""
    @State private var saving=false
    var step:Int {
        switch p.engine {case .missing,.installing:return 1;case .needsKey:return 2;case .starting,.needsPairing:return 3;case .ready:return 4;case .failed:return 0}
    }
    func line(_ n:Int,_ title:String)->some View {
        HStack(spacing:10){
            Image(systemName:step>n ? "checkmark.circle.fill":"\(n).circle"+(step==n ? ".fill":"")).foregroundStyle(step>=n ? accent:soft)
            Text(title).fontWeight(step==n ? .bold:.regular).foregroundStyle(step==n ? .white:soft)
        }.font(.system(size:15))
    }
    var body:some View {
        VStack(alignment:.leading,spacing:14){
            HStack{Text("Play music on this Mac").font(.system(size:22,weight:.heavy));Spacer()
                Button("Close"){p.showSetup=false}.keyboardShortcut(.cancelAction)}
            Text("Faster Spotify plays through Soloist, Spotify’s official lightweight player. You only set this up once.").foregroundStyle(soft).fixedSize(horizontal:false,vertical:true)
            line(1,"Install Soloist")
            if step==1 {
                if p.engine == .installing {HStack{ProgressView().controlSize(.small);Text("Downloading from Spotify…")}}
                else {Button("Download from Spotify (about 11 MB)"){p.installEngine()}.buttonStyle(.borderedProminent)}
                Text("Updates itself, because Spotify’s builds expire after 90 days.").font(.callout).foregroundStyle(soft)
            }
            line(2,"Add your Soloist key")
            if step==2 {
                Link("Create a key on Spotify’s site ↗",destination:URL(string:"https://developer.spotify.com/dashboard/soloist")!)
                HStack{
                    SecureField("Paste your key",text:$key).textFieldStyle(.roundedBorder).onSubmit(save)
                    Button("Save",action:save).disabled(key.isEmpty || saving)
                }
                Text("Soloist stores the key on this Mac. Don’t share it.").font(.callout).foregroundStyle(soft)
            }
            line(3,"Pair it with your phone, once")
            if step==3 {
                if p.engine == .starting {HStack{ProgressView().controlSize(.small);Text("Starting…")}}
                else {
                    Text("On your phone, on the same Wi-Fi: open Spotify, play any song, tap the devices icon and pick **\(Engine.deviceName)**.").fixedSize(horizontal:false,vertical:true)
                    Text("If macOS asks to find devices on your local network, choose Allow. Not showing up? Turn off any VPN.").font(.callout).foregroundStyle(soft).fixedSize(horizontal:false,vertical:true)
                    Button("Use a different key"){p.soloist.forgetKey()}.buttonStyle(.plain).foregroundStyle(soft).underline()
                }
            }
            if step==4 {Label("Ready. Music now plays on this Mac.",systemImage:"checkmark.circle.fill").foregroundStyle(accent).font(.headline)}
            if case .failed(let why)=p.engine {
                Text(why).foregroundStyle(.orange).fixedSize(horizontal:false,vertical:true)
                HStack{
                    Button("Try again"){p.startEngine()}
                    Button("Reinstall"){p.installEngine()}
                    Button("Use a different key"){p.soloist.forgetKey()}
                }
            }
            if !error.isEmpty {Text(error).foregroundStyle(.orange)}
        }.padding(24).frame(width:440).preferredColorScheme(.dark).tint(accent)
    }
    func save(){
        guard !saving else{return}
        saving=true;error=""
        p.saveEngineKey(key){err in saving=false;error=err ?? "";if err==nil {key=""}}
    }
}
struct Pill:View {
    let text:String
    init(_ text:String){self.text=text}
    var body:some View {Text(text).font(.system(size:15,weight:.bold)).padding(.horizontal,31).padding(.vertical,15).foregroundStyle(.black).background(accent,in:Capsule())}
}
/// Spotify lets each person use their own free app entry. Asked for once, before the first sign-in.
struct ClientID:View {
    @ObservedObject var p:Player
    @State private var id=""
    @State private var error=""
    @State private var opened=false
    func row(_ n:Int,_ title:String,_ text:LocalizedStringKey)->some View {
        HStack(alignment:.firstTextBaseline,spacing:10){
            Image(systemName:"\(n).circle.fill").foregroundStyle(accent).accessibilityHidden(true)
            VStack(alignment:.leading,spacing:3){
                Text(title).fontWeight(.bold)
                Text(text).foregroundStyle(soft).fixedSize(horizontal:false,vertical:true)
            }
        }
    }
    var body:some View {
        VStack(alignment:.leading,spacing:12){
            Text("Spotify gives each listener a free key. You only do this once.").foregroundStyle(soft).frame(maxWidth:.infinity).padding(.bottom,6)
            row(1,"Create an app on Spotify’s site","Any name works. Tick **Web API**, and paste **\(p.web.redirect)** as the redirect URI.")
            Button(opened ? "Address copied. Open again":"Copy address and open Spotify’s site"){
                NSPasteboard.general.clearContents();NSPasteboard.general.setString(p.web.redirect,forType:.string)
                NSWorkspace.shared.open(URL(string:"https://developer.spotify.com/dashboard/create")!);opened=true
            }.padding(.leading,28)
            row(2,"Paste its client ID","It’s on the app’s page after you save.")
            HStack{
                TextField("Client ID",text:$id).textFieldStyle(.roundedBorder).onSubmit(save)
                PasteButton(payloadType:String.self){if let text=$0.first {DispatchQueue.main.async{id=text;save()}}}
            }.padding(.leading,28)
            if !error.isEmpty {Text(error).foregroundStyle(.orange).padding(.leading,28)}
            Button(action:save){Pill("Connect Spotify")}.buttonStyle(.plain).disabled(id.isEmpty).opacity(id.isEmpty ? 0.5:1).keyboardShortcut(.defaultAction).frame(maxWidth:.infinity).padding(.top,8)
            if !p.mock && p.web.ownID != nil {Button("Keep the one I have"){p.askID=false}.buttonStyle(.plain).foregroundStyle(soft).underline().frame(maxWidth:.infinity)}
        }.font(.system(size:14)).tint(accent).frame(width:420).padding(.top,14)
    }
    func save(){
        guard p.web.useClientID(id) else{error="A client ID is 32 letters and numbers. Check that you copied all of it.";return}
        p.start()
    }
}
struct Scrubber:View {
    let p:Player
    @ObservedObject var clock:Clock
    let total:Int
    @State private var seek:Double?
    var body:some View {
        HStack{
            Text(stamp(Int(seek ?? Double(clock.seconds))))
            Slider(value:Binding(get:{seek ?? Double(min(total,clock.seconds))},set:{seek=$0}),in:0...Double(max(1,total)),onEditingChanged:{drag in
                if !drag,let v=seek {p.elapsed=Int(v);p.send("seek",String(Int(v*1000)));seek=nil}
            }).controlSize(.small).tint(.white).disabled(total==0)
            .accessibilityLabel("Position").accessibilityValue("\(stamp(clock.seconds)) of \(stamp(total))")
            .accessibilityAdjustableAction{way in p.nudgeSeek(way == .increment ? 5 : -5)}
            Text(stamp(total))
        }.font(.caption).monospacedDigit().foregroundStyle(soft)
    }
}
struct VolumeSlider:View {
    @ObservedObject var p:Player
    @State private var drag:Double?
    var body:some View {
        Slider(value:Binding(get:{drag ?? Double(p.volume)},set:{drag=$0}),in:0...100,onEditingChanged:{on in
            if !on,let v=drag {p.changeVolume(Int(v));drag=nil}
        }).controlSize(.small).frame(width:83).tint(.white).help("Player volume · \(p.volume)%")
        .accessibilityLabel("Volume").accessibilityValue("\(p.volume)%")
        .accessibilityAdjustableAction{way in p.nudgeVolume(way == .increment ? 10 : -10)}
    }
}
/// Appears only when a wait is long enough to notice.
struct Waiting:View {
    @State private var show=false
    var body:some View {
        ProgressView().controlSize(.small).opacity(show ? 1:0).task{try? await Task.sleep(for:.milliseconds(300));show=true}
    }
}
func icon(_ name:String,_ title:String,_ active:Bool=false,action:@escaping ()->Void)->some View{
    Button(action:action){Image(systemName:name).frame(width:25,height:26).contentShape(Rectangle())}
    .buttonStyle(.plain).foregroundStyle(active ? accent : Color.white.opacity(0.78)).help(title).accessibilityLabel(title.components(separatedBy:"  ")[0])
    .accessibilityAddTraits(active ? .isSelected:[]).overlay(alignment:.bottom){if active {Circle().fill(accent).frame(width:3,height:3).offset(y:2)}}
}
/// One song or playlist. Redrawn only when something it shows changes, so what it draws must come from the values compared here.
/// `p` is for actions only.
struct SongRow:View,Equatable {
    let p:Player
    let i:Int,s:Song,number:Int
    let current:Bool,selected:Bool,hovered:Bool,lists:Bool,album:Bool,still:Bool
    @Binding var hover:Int?
    let unfocus:()->Void
    nonisolated static func ==(a:Self,b:Self)->Bool {
        a.i==b.i && a.s==b.s && a.number==b.number && a.current==b.current && a.selected==b.selected && a.hovered==b.hovered
            && a.lists==b.lists && a.album==b.album && a.still==b.still
    }
    var spoken:String {
        ([s.title,s.artist]+(lists ? []:[s.album,stamp(s.seconds)])).filter{!$0.isEmpty}.joined(separator:", ")
    }
    var body:some View {
        HStack(spacing:9){
            Button{p.play(i)}label:{
                Group {
                    if current || hovered || selected {
                        Image(systemName:current ? "waveform" : "play.fill").foregroundStyle(current ? accent : .white)
                    }else{Text(String(number)).monospacedDigit().foregroundStyle(soft)}
                }.frame(width:22,height:42).contentShape(Rectangle())
            }.buttonStyle(.plain).help("Play")
            HStack(spacing:11){
                    Cover(song:s)
                    VStack(alignment:.leading,spacing:3){
                        Text(s.title).font(.system(size:14,weight:.medium)).foregroundStyle(current ? accent : .white)
                        if !s.artist.isEmpty {Text(s.artist).foregroundStyle(soft).font(.system(size:12))}
                    }.lineLimit(1).frame(maxWidth:.infinity,alignment:.leading)
                    if !lists && album {
                        Text(s.album).font(.system(size:12)).foregroundStyle(soft).lineLimit(1).frame(width:145,alignment:.leading)
                    }
                }.frame(height:56).contentShape(Rectangle())
            .onTapGesture(count:2){if !lists{p.play(i)}}
            .simultaneousGesture(TapGesture().onEnded{
                unfocus()
                if lists {p.navigate("playlist",s)}else{p.selected=i}
            })
            .contextMenu{
                Button("Play"){p.play(i)}
                if !lists {Button("Add to queue"){p.send("add",s.key)}}
            }
            if !lists {
                icon("text.badge.plus","Add to queue"){p.send("add",s.key)}.opacity(hovered || selected ? 1:0)
                Text(stamp(s.seconds)).font(.system(size:12)).monospacedDigit().foregroundStyle(soft).frame(width:42)
            }
        }.padding(.horizontal,9).background(.white.opacity(selected ? 0.075 : hovered ? 0.045 : 0),in:RoundedRectangle(cornerRadius:5)).animation(still ? nil:quick,value:hovered).onHover{on in if on {hover=i}else if hover==i {hover=nil}}
        .accessibilityElement(children:.ignore).accessibilityLabel(spoken).accessibilityValue(current ? "Now playing":"")
        .accessibilityAddTraits(selected ? [.isButton,.isSelected]:.isButton)
        .accessibilityAction{p.selected=i;p.enter()}
        .accessibilityActions{
            if lists {Button("Play"){p.play(i)}}
            else {Button("Add to queue"){if p.canQueue(i) {p.send("add",s.key)}}}
        }
    }
}
struct Panel:View {
    @ObservedObject var p:Player
    @Environment(\.accessibilityReduceMotion) var still
    @State var width:CGFloat=910
    var roomForAlbum:Bool {width-sideWidth-(p.showQueue ? queueWidth:0)>=560}
    @FocusState var focus:Bool
    @State var hover:Int?
    @State var sidebarHover:String?
    @State var picker=false
    var pageTitle:String {p.section=="playlist" ? (p.playlist?.title ?? "Playlist") : names[p.section] ?? "Songs"}
    var pages:Bool {p.section=="liked" || p.section=="playlist"}
    let names=["recent":"Recently played","liked":"Liked Songs","lists":"Playlists","queue":"Queue","search":"Songs"]
    func open(_ tab:String){p.navigate(tab);focus=false}
    var bar:some View {
        HStack(spacing:0){
            icon("sidebar.left",p.slim ? "Open library  ⌃⌘S":"Close library  ⌃⌘S"){p.slim.toggle()}
            Spacer().frame(width:8)
            icon("chevron.left","Back  ⌘["){p.history(-1)}.disabled(p.back.isEmpty)
            icon("chevron.right","Forward  ⌘]"){p.history(1)}.disabled(p.forwardStack.isEmpty)
            Spacer().frame(width:10)
            HStack(spacing:9){
                Image(systemName:"magnifyingglass").font(.system(size:13,weight:.medium)).foregroundStyle(soft)
                TextField("What do you want to play?",text:Binding(get:{p.query},set:{if p.query != $0 {p.search($0);p.load(0.23)}}))
                    .textFieldStyle(.plain).font(.system(size:14)).focused($focus).onSubmit{p.enter()}
                if !p.query.isEmpty {icon("xmark","Clear search"){p.search("");p.load()}}
                else {Text("⌘K").font(.system(size:11,weight:.medium)).foregroundStyle(.white.opacity(0.35))}
            }.padding(.horizontal,12).frame(height:34).background(.white.opacity(focus ? 0.09:0.055),in:RoundedRectangle(cornerRadius:8))
        }.padding(.horizontal,16).frame(height:barHeight)
    }
    /// Icons are centred 38 pt from the edge whether the library is open or closed, so only the labels come and go.
    func sideRow(_ symbol:String,_ name:String)->some View {
        HStack(spacing:12){
            Image(systemName:symbol).font(.system(size:14,weight:.medium)).frame(width:16)
            Text(name).font(.system(size:13,weight:.medium)).fixedSize().opacity(p.slim ? 0:1).animation(still ? nil:fade,value:p.slim)
        }.padding(.leading,20).frame(minWidth:0,maxWidth:.infinity,alignment:.leading).frame(height:36).clipped().contentShape(Rectangle())
    }
    var sidebar:some View {
        VStack(alignment:.leading,spacing:2){
            Spacer().frame(height:barHeight-2)
            ForEach(["recent","liked","lists"],id:\.self){id in
                let on=p.section==id || (id=="lists" && p.section=="playlist")
                Button{open(id)}label:{
                    sideRow(["recent":"clock","liked":"heart","lists":"music.note.list"][id]!,names[id]!).foregroundStyle(on ? .white : soft)
                        .background(.white.opacity(on ? 0.09 : sidebarHover==id ? 0.045 : 0),in:RoundedRectangle(cornerRadius:8))
                        .animation(still ? nil:quick,value:sidebarHover==id)
                }.buttonStyle(.plain).onHover{over in sidebarHover=over ? id:nil}.help(p.slim ? names[id]!:"").accessibilityLabel(names[id]!)
            }
            Spacer()
            if !p.mock {
                Group {
                    if !p.thisMac {sideRow("hifispeaker","On "+p.outputName).help("Playing on "+p.outputName)}
                    else if p.engine == .starting {sideRow("hourglass","Starting player…").help("Starting player…")}
                    else if p.engine != .ready {Button{p.showSetup=true}label:{sideRow("wrench.adjustable","Set up playback…").foregroundStyle(accent)}.buttonStyle(.plain).help("Set up playback…").accessibilityLabel("Set up playback")}
                }.foregroundStyle(soft)
            }
        }.padding(.horizontal,10).padding(.bottom,10).frame(width:sideWidth).background(panel)
    }
    var heading:some View {
        HStack(spacing:10) {
            Text(pageTitle).font(.system(size:24,weight:.bold)).tracking(-0.5).lineLimit(1)
            Spacer()
            if pages && (p.offset>0 || p.more) {
                icon("chevron.left","Previous page"){p.offset-=50;p.load()}.disabled(p.offset==0)
                icon("chevron.right","Next page"){p.offset+=50;p.load()}.disabled(!p.more)
            }
            if p.section != "lists" {
                Button{if p.section=="playlist",let key=p.playlist?.key {p.send("list",key)}else{p.play(0)}}label:{Image(systemName:"play.fill").font(.system(size:14)).offset(x:1).foregroundStyle(.black).frame(width:36,height:36).background(accent,in:Circle())}.buttonStyle(.plain).disabled(p.rows.isEmpty).help("Play").accessibilityLabel("Play")
            }
        }.padding(.horizontal,24).padding(.top,18).padding(.bottom,14)
    }
    func row(_ i:Int,_ s:Song)->some View {
        SongRow(p:p,i:i,s:s,number:i+1+(pages ? p.offset:0),current:p.now?.key==s.key,selected:i==p.selected,hovered:i==hover,
                lists:p.section=="lists",album:roomForAlbum,still:still,hover:$hover,unfocus:{focus=false}).equatable()
    }
    var results:some View {
        VStack(spacing:0){
            heading
            if !p.message.isEmpty {HStack{Text(p.message);Spacer();icon("xmark","Dismiss"){p.dismiss()}}.foregroundStyle(accent).padding(.horizontal,22)}
            line.frame(height:1).padding(.horizontal,24).padding(.bottom,6)
            ScrollViewReader{reader in
                ScrollView{
                    LazyVStack(spacing:0){
                        ForEach(Array(p.rows.enumerated()),id:\.offset){i,s in row(i,s).id(i)}
                    }.padding(.horizontal,14).opacity(p.stale ? 0.45:1).allowsHitTesting(!p.stale)
                    .animation(still ? nil:fade.delay(p.stale ? 0.15:0),value:p.stale)
                }.onChange(of:p.selected){_,i in reader.scrollTo(i)}.onChange(of:p.opened){reader.scrollTo(p.selected)}
                .overlay{
                    if p.busy {Waiting()}
                    else if p.rows.isEmpty && p.message.isEmpty {Text(p.section=="search" ? "No songs found" : "Nothing here yet").foregroundStyle(soft)}
                }
            }
        }
    }
    var devices:some View {
        VStack(alignment:.leading,spacing:15){
            HStack{Text("Connect to a device").font(.headline);Spacer();icon("arrow.clockwise","Refresh"){p.listDevices()}}
            if p.outputs.isEmpty {Text(p.listing ? "Looking for devices…":"No devices found. Open Spotify on a device and refresh.").foregroundStyle(soft)}
            ForEach(p.outputs){device in
                Button {p.output(device);picker=false}label:{
                    HStack{Image(systemName:device.id==p.localID ? "desktopcomputer":"hifispeaker")
                        Text(device.id==p.localID ? "This Mac":device.name).lineLimit(1)
                        Spacer()
                        if device.id==p.targetID {Image(systemName:"checkmark")}
                    }.foregroundStyle(device.id==p.targetID ? accent:.white).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
            if p.engine != .ready {
                Divider()
                Button("Set up playback on this Mac…"){picker=false;p.showSetup=true}.buttonStyle(.plain).foregroundStyle(accent)
            }
        }.padding(19).frame(width:285).preferredColorScheme(.dark)
    }
    func smallSong(_ s:Song)->some View {
        HStack{
            Cover(song:s,size:34)
            VStack(alignment:.leading,spacing:2){
                Text(s.title).fontWeight(.medium)
                Text(s.artist).foregroundStyle(soft).font(.caption)
            }.lineLimit(1)
            Spacer()
        }.padding(.vertical,4)
    }
    var queuePane:some View {
        VStack(alignment:.leading,spacing:10){
            HStack{Text("Queue").font(.title3.bold());Spacer();icon("arrow.clockwise","Refresh"){p.reloadQueue()};icon("xmark","Close queue"){p.showQueue=false}}
            if let s=p.now {Text("Now playing").bold().padding(.top,10);smallSong(s).foregroundStyle(accent)}
            Text("Next up").bold().padding(.top,9)
            if p.queueLoading {ProgressView().controlSize(.small)}
            else if p.queue.isEmpty {Text("Your queue is empty").foregroundStyle(soft)}
            ScrollView{
                LazyVStack(alignment:.leading,spacing:3){
                    ForEach(Array(p.queue.enumerated()),id:\.offset){_,song in smallSong(song)}
                }
            }
        }.padding(16).frame(width:235)
    }
    var controls:some View {
        ZStack{
            HStack{
                if let song=p.now {
                    Cover(song:song,size:46)
                    VStack(alignment:.leading,spacing:4) {
                        Text(song.title).fontWeight(.semibold)
                        Text(song.artist).foregroundStyle(soft).font(.callout)
                    }.lineLimit(1).frame(maxWidth:150,alignment:.leading)
                }
                Spacer()
                icon("text.line.first.and.arrowtriangle.forward","Queue",p.showQueue){p.openQueue()}
                icon("pip","Mini player  ⇧⌘M",p.mini){p.mini.toggle()}
                icon("desktopcomputer","Output · "+p.outputName,!p.thisMac){p.listDevices();picker=true}
                    .popover(isPresented:$picker,arrowEdge:.top){devices}
                icon(p.volume==0 ? "speaker.slash.fill":"speaker.wave.2.fill",p.volume==0 ? "Unmute":"Mute"){p.changeVolume(p.volume==0 ? p.lastVolume:0)}
                VolumeSlider(p:p)
            }
            VStack(spacing:4){
                HStack(spacing:16){
                    icon("shuffle","Shuffle",p.shuffle){p.send("shuffle",String(!p.shuffle))}
                    icon("backward.end.fill","Previous"){p.send("previous")}
                    Button{p.toggle()}label:{Image(systemName:p.playing ? "pause.fill":"play.fill").foregroundStyle(.black).frame(width:34,height:34).background(.white,in:Circle())}.buttonStyle(.plain).help("Play or pause  ⌘P").accessibilityLabel(p.playing ? "Pause":"Play")
                    icon("forward.end.fill","Next"){p.send("next")}
                    icon(p.mode=="track" ? "repeat.1":"repeat","Repeat",p.mode != "off"){p.send("repeat",p.mode=="off" ? "context" : p.mode=="context" ? "track":"off")}
                }.font(.system(size:16))
                Scrubber(p:p,clock:p.clock,total:p.now?.seconds ?? 0)
            }.frame(width:310)
        }.padding(.horizontal,16).frame(height:76).background(panel)
    }
    var login:some View {
        VStack(spacing:0) {
            Spacer()
            ZStack{
                ForEach(0..<3,id:\.self){i in
                    LibraryIcon(id:["lists","recent","liked"][i],size:96).shadow(color:.black.opacity(0.26),radius:10)
                        .rotationEffect(.degrees([Double(-16),16,0][i])).offset(x:[CGFloat(-76),76,0][i],y:i==2 ? -12:0)
                }
            }.padding(.bottom,28)
            Text("Listen with Spotify").font(.system(size:38,weight:.heavy)).tracking(-1.2)
            if p.askID && !p.connecting {ClientID(p:p)} else {
                Text(p.status=="Sign in to Spotify" ? "Connect your Premium account to play music on this Mac." : p.status).font(.system(size:15)).foregroundStyle(soft).padding(.top,10).padding(.bottom,25)
                if p.connecting {
                    HStack{ProgressView().controlSize(.small);Button("Cancel"){p.stop()}.buttonStyle(.plain)}
                }else{
                    Button {p.start()} label:{Pill("Connect Spotify")}.buttonStyle(.plain).keyboardShortcut(.defaultAction)
                    if !p.mock && p.web.ownID != nil {
                        Button("Use a different client ID"){p.askID=true}.buttonStyle(.plain).foregroundStyle(soft).underline().padding(.top,14)
                    }
                }
            }
            Spacer()
            Text("Music plays right here. Needs Spotify Premium.").font(.callout).foregroundStyle(soft).padding(.bottom,24)
        }.frame(maxWidth:.infinity)
    }
    var body:some View {
        VStack(spacing:0){
            if p.ready {
                HStack(spacing:0){
                    sidebar
                    line.frame(width:1)
                    VStack(spacing:0){
                        bar
                        line.frame(height:1)
                        HStack(spacing:0){results;
                            if p.showQueue {HStack(spacing:0){line.frame(width:1);queuePane}.transition(.move(edge:.trailing))}
                        }.clipped()
                    }
                }
                .animation(still ? nil:glide,value:p.slim).animation(still ? nil:glide,value:p.showQueue)
                line.frame(height:1)
                controls
            }else{login}
        }.frame(minWidth:845,maxWidth:.infinity,minHeight:478,maxHeight:.infinity)
        .onGeometryChange(for:CGFloat.self){$0.size.width}action:{width=$0}
        .background(ground).ignoresSafeArea().preferredColorScheme(.dark).tint(accent)
        .sheet(isPresented:$p.showSetup){Setup(p:p)}
        .onChange(of:p.notice){AccessibilityNotification.Announcement(p.message).post()}
        .onAppear {focus=p.ready}
        .onChange(of:p.ready){_,ready in focus=ready}
        .onReceive(NotificationCenter.default.publisher(for:Notification.Name("FocusNeedle"))){_ in focus=true}
    }
}
