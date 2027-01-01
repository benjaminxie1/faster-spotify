import SwiftUI
import AppKit
import ImageIO

// Short names for DESIGN.md's colours; the rest of the look is in Theme.swift.
var accent:Color {Ink.accent}
var panel:Color {Ink.panel}
var ground:Color {Ink.window}
var line:Color {Ink.outline}
var soft:Color {Ink.second}
var sideWidth:CGFloat {player.slim ? 76:240}
let queueWidth:CGFloat=280
/// One set of timings: panels glide, things fade, hovers are quick.
let glide=Animation.timingCurve(0.3,0,0,1,duration:0.24), fade=Animation.easeOut(duration:0.16), quick=Animation.easeOut(duration:0.1)
let barHeight=Size.topBar, searchInset:CGFloat=152, searchWidth:CGFloat=440   // the launch screen's search field uses these too
struct Cover:View {
    let song:Song?
    var size:CGFloat=42
    var radius:CGFloat=4
    var seen:((NSImage)->Void)?   // told the picture once it is there
    @State private var photo:NSImage?
    static let cache:NSCache<NSString,NSImage>={
        let c=NSCache<NSString,NSImage>();c.countLimit=88;c.totalCostLimit=6*1024*1024;return c
    }()
    static let session:URLSession={
        let c=URLSessionConfiguration.ephemeral;c.urlCache=nil;c.httpMaximumConnectionsPerHost=4;c.timeoutIntervalForRequest=8
        if soaking {c.protocolClasses=[FakeArt.self]}
        return URLSession(configuration:c)
    }()
    /// Lists use Spotify's 64 px picture. The same picture at 300 or 640 px has the same address but for this part.
    var url:String? {
        guard size>60,let small=song?.cover else{return song?.cover}
        if small.hasPrefix("file:") {return small+(size>150 ? "#640":"#300")}
        let (code,wide)=size>150 ? ("0000b273","640"):("00001e02","300")
        return small.replacingOccurrences(of:"ab67616d00004851",with:"ab67616d"+code).replacingOccurrences(of:"mosaic.scdn.co/60/",with:"mosaic.scdn.co/"+wide+"/")
    }
    var body:some View{
        ZStack{
            if let photo=url.flatMap({Self.cache.object(forKey:$0 as NSString)}) ?? photo {Image(nsImage:photo).resizable().scaledToFill()}
            else {
                Ink.hover
                Image(systemName:"music.note").font(.system(size:min(64,size*0.38))).foregroundStyle(Ink.dim)
            }
        }.frame(width:size,height:size).clipShape(RoundedRectangle(cornerRadius:radius,style:radius*2<size ? .continuous:.circular)).accessibilityHidden(true)
        .onDisappear{photo=nil}   // lazy lists keep rows that scrolled away; the cache decides what stays
        .task(id:url){
            photo=nil
            guard let key=url else{return}
            if await !load(key,as:key),let small=song?.cover,small != key,!Task.isCancelled {_=await load(small,as:key)}
        }
    }
    @MainActor private func load(_ address:String,as key:String) async->Bool {
            if let url=URL(string:address),url.isFileURL {
                if let image=Self.cache.object(forKey:key as NSString){photo=image;seen?(image);return true}
                guard let cg=await Self.inside(url,size),!Task.isCancelled else{return false}
                return keep(cg,key)
            }
            guard let url=URL(string:address),url.scheme=="https",let host=url.host,host.hasSuffix(".scdn.co") || host.hasSuffix(".spotifycdn.com") || host.hasSuffix(".spotify.com") else{return false}
            if let image=Self.cache.object(forKey:key as NSString){photo=image;seen?(image);return true}
            guard let (bytes,_)=try? await Self.session.data(from:url),!Task.isCancelled,bytes.count<4000000,
                  let src=CGImageSourceCreateWithData(bytes as CFData,nil),
                  let cg=CGImageSourceCreateThumbnailAtIndex(src,0,[kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceThumbnailMaxPixelSize:Int(max(56,size)*2)] as CFDictionary) else{return false}
            return keep(cg,key)
    }
    @MainActor private func keep(_ cg:CGImage,_ key:String)->Bool {
        let image=NSImage(cgImage:cg,size:.zero)
        Self.cache.setObject(image,forKey:key as NSString,cost:cg.bytesPerRow*cg.height);photo=image;seen?(image);return true
    }
}
struct Scrubber:View {
    let p:Player
    @ObservedObject var clock:Clock
    let total:Int
    @State private var seek:Double?
    func time(_ s:Int,_ side:Alignment)->some View {Text(stamp(s)).font(.system(size:11.5)).monospacedDigit().foregroundStyle(soft).fixedSize().frame(width:40,alignment:side)}
    var body:some View {
        HStack(spacing:8){
            time(seek.map{Int($0*Double(total))} ?? clock.seconds,.trailing)
            ThinSlider(value:seek ?? Double(min(total,clock.seconds))/Double(max(1,total)),label:"Position",spoken:tr("%@ of %@",stamp(clock.seconds),stamp(total)),
                       step:{p.nudgeSeek($0*5)},drag:{seek=$0},done:{let s=$0*Double(total);p.elapsed=Int(s);p.send("seek",String(Int(s*1000)));seek=nil}).disabled(total==0)
            time(total,.leading)
        }
    }
}
struct VolumeSlider:View {
    @ObservedObject var p:Player
    @State private var drag:Double?
    var body:some View {
        ThinSlider(value:drag ?? Double(p.volume)/100,label:"Volume",spoken:"\(p.volume)%",step:{p.nudgeVolume($0*10)},drag:{drag=$0},done:{p.changeVolume(Int(($0*100).rounded()));drag=nil})
            .frame(width:92).help("Player volume · \(p.volume)%")
    }
}
/// Appears only when a wait is long enough to notice.
struct Waiting:View {
    @State private var show=false
    var body:some View {
        ProgressView().controlSize(.small).opacity(show ? 1:0).task{try? await Task.sleep(for:.milliseconds(300));show=true}
    }
}
/// One song or playlist. Redrawn only when something it shows changes, so what it draws must come from the values compared here.
/// `p` is for actions only.
struct SongRow:View,Equatable {
    let p:Player
    let i:Int,s:Song,number:Int
    let current:Bool,playing:Bool,selected:Bool,hovered:Bool,lists:Bool,fit:Columns,still:Bool
    static var drawn=0   // for the tests
    var group=0   // how many songs are selected with it, when it is one of several
    let edit:RowEdit?
    @Binding var hover:Int?
    let unfocus:()->Void
    nonisolated static func ==(a:Self,b:Self)->Bool {
        a.i==b.i && a.s==b.s && a.number==b.number && a.current==b.current && a.playing==b.playing && a.selected==b.selected && a.hovered==b.hovered
            && a.lists==b.lists && a.fit==b.fit && a.still==b.still && a.edit==b.edit && a.group==b.group
    }
    func play(){p.play(s,i)}
    var spoken:String {
        ([s.title,s.artist]+(lists ? []:[s.album,stamp(s.seconds),fit.by>0 && !s.by.isEmpty ? tr("added by %@",s.by):"",fit.date>0 && s.added>0 ? tr("added %@",addedText(s.added)):""])).filter{!$0.isEmpty}.joined(separator:", ")
    }
    var low:Bool {!lists && Look.shared.compact}   // one line, without a cover
    var tall:CGFloat {lists ? Size.tall:Size.row}
    @ViewBuilder private var names:some View {
        Text(s.title).font(Face.row).foregroundStyle(current ? accent:Ink.text).layoutPriority(low ? 1:0)
        if !s.artist.isEmpty {Group{if hovered && !lists {ArtistLinks(p:p,s:s)}else{Text(s.artist)}}.font(Face.second).foregroundStyle(soft)}   // links only under the mouse
    }
    var body:some View {
        let _=Self.drawn+=1
        HStack(spacing:0){
            Button{if current {p.toggle()}else{play()}}label:{
                Group {
                    if hovered {Image(systemName:playing ? "pause.fill":s.kind=="show" ? "chevron.right":"play.fill").font(.system(size:14)).foregroundStyle(Ink.text)}
                    else if playing {Image(systemName:"waveform").font(.system(size:15)).foregroundStyle(accent)}
                    else {Text(String(number)).font(.system(size:14)).monospacedDigit().foregroundStyle(current ? accent:soft)}
                }.frame(width:Columns.number,height:tall).contentShape(Rectangle())
            }.buttonStyle(.plain).help(playing ? "Pause":s.kind=="show" ? "Open":"Play")
            HStack(spacing:0){
                    if !fit.plain && !low {Cover(song:s,size:40).padding(.leading,2).frame(width:52,alignment:.leading)}
                    Group{if low {HStack(alignment:.firstTextBaseline,spacing:10){names}} else {VStack(alignment:.leading,spacing:2){names}}}
                        .lineLimit(1).padding(.trailing,12).frame(maxWidth:.infinity,alignment:.leading)
                    if !lists && fit.album>0 {
                        Group{if hovered {AlbumLink(p:p,s:s,text:s.album)}else{Text(s.album)}}.font(Face.second).foregroundStyle(soft).lineLimit(1).padding(.trailing,12).frame(width:fit.album,alignment:.leading)
                    }
                    if fit.by>0 {Text(s.by).font(Face.second).foregroundStyle(soft).lineLimit(1).padding(.trailing,12).frame(width:fit.by,alignment:.leading)}
                    if fit.date>0 {Text(addedText(s.added)).font(Face.second).foregroundStyle(soft).lineLimit(1).frame(width:fit.date,alignment:.leading)}
                }.frame(height:tall).contentShape(Rectangle())
            .onTapGesture(count:2){if !lists && p.picks.flags().intersection([.command,.shift]).isEmpty{play()}}
            .simultaneousGesture(TapGesture().onEnded{
                unfocus()
                if lists {p.open(s)}else{p.picks.click(i)}
            })
            .contextMenu{
                if group>1 {PickMenu(p:p,n:group,own:edit?.own==true)} else {
                Button(s.kind=="show" ? "Open":"Play"){play()}
                if !lists {if s.queues {Button("Add to queue"){p.send("add",s.entry)}};if let edit {RowMenu(r:edit,i:i,s:s)}}
                GoTo(p:p,s:s);CopyDetails(p:p,s:s)
                }
            }
            if !lists && !fit.tight {
                if fit.heart>0 {
                    Group {if let edit {heart(edit.liked,edit.liked ? "Unlike":"Like"){edit.e.like(s)}.opacity(hovered || selected || edit.liked ? 1:0)} else {Color.clear.frame(height:1)}}.frame(width:fit.heart)
                }
                Text(stamp(s.seconds)).font(Face.second).monospacedDigit().foregroundStyle(soft).frame(width:Columns.length)
                if s.queues {icon("text.badge.plus","Add to queue"){p.send("add",s.entry)}.frame(width:Columns.more).opacity(hovered || selected ? 1:0)} else {Color.clear.frame(width:Columns.more,height:1)}
            }
        }.padding(.horizontal,8).background(selected ? Ink.second.opacity(hovered ? 0.2:0.12):hovered ? Ink.hover.opacity(0.7):.clear,in:RoundedRectangle(cornerRadius:6)).animation(still ? nil:quick,value:hovered).onHover{on in if on {hover=i}else if hover==i {hover=nil}}
        .accessibilityElement(children:.ignore).accessibilityLabel(spoken).accessibilityValue([current ? tr("Now playing"):"",edit?.liked==true ? tr("Liked"):""].filter{!$0.isEmpty}.joined(separator:", "))
        .accessibilityAddTraits(selected ? [.isButton,.isSelected]:.isButton)
        .accessibilityAction{if let n=p.row(of:s,i) {p.selected=n;p.enter()}}
        .accessibilityActions{
            if group>1 {PickMenu(p:p,n:group,own:edit?.own==true,spoken:true)}
            if lists {Button(s.kind=="show" ? "Open":"Play"){play()}}
            else {if s.queues {Button("Add to queue"){if p.canQueue(i) {p.send("add",s.entry)}}};if let edit {RowMenu(r:edit,i:i,s:s,spoken:true)}}
            GoTo(p:p,s:s)
        }
    }
}
struct MenuRow:ButtonStyle {
    struct Row:View {
        let c:ButtonStyleConfiguration
        @State private var over=false
        var body:some View {c.label.background(over || c.isPressed ? Ink.hover:.clear,in:RoundedRectangle(cornerRadius:6)).contentShape(Rectangle()).onHover{over=$0}}
    }
    func makeBody(configuration c:Configuration)->some View {Row(c:c)}
}
struct Panel:View {
    @ObservedObject var look=Look.shared   // see Tinted
    @ObservedObject var p:Player
    @Environment(\.accessibilityReduceMotion) var still
    @State var width:CGFloat=910
    @State var scroll=PagePlace()
    /// What a page has to itself, without its margins.
    var room:CGFloat {width-sideWidth-(p.sidePane ? queueWidth:0)-2*Size.page}
    /// Songs in lists that have a cover start with it; `PageWash` takes its colour.
    var headed:Bool {p.section=="liked" || (["playlist","album","artist","show","fileset"].contains(p.section) && p.playlist != nil)}
    @FocusState var focus:Bool
    @State var hover:Int?
    @State var picker=false
    var pageTitle:String {(p.section=="playlist" ? p.playlist:p.about)?.title ?? (p.section=="home" ? greeting():tr(place(p.section).title))}
    var pages:Bool {["history","liked","playlist","albums","album","shows","show"].contains(p.section)}
    var bar:some View {
        HStack(spacing:8){
            NavButton(name:"sidebar.left",title:p.slim ? "Open library  ⌃⌘S":"Close library  ⌃⌘S"){p.slim.toggle()}
            NavButton(name:"chevron.left",title:"Back  ⌘["){p.history(-1)}.disabled(p.back.isEmpty)
            NavButton(name:"chevron.right",title:"Forward  ⌘]"){p.history(1)}.disabled(p.forwardStack.isEmpty)
            HStack(spacing:9){
                Image(systemName:"magnifyingglass").font(.system(size:14,weight:.medium)).foregroundStyle(soft)
                TextField("What do you want to play?",text:Binding(get:{p.query},set:{if p.query != $0,!p.follow($0) {p.search($0);p.load(0.23)}}),prompt:Text("What do you want to play?").foregroundStyle(soft))
                    .textFieldStyle(.plain).font(.system(size:14)).focused($focus).onSubmit{p.enter()}
                if !p.query.isEmpty {icon("xmark","Clear search",size:12){p.search("");p.load()}.padding(.trailing,-8)}
                else {Text("⌘K").font(.system(size:11,weight:.medium)).foregroundStyle(soft).accessibilityHidden(true)}
            }.padding(.horizontal,12).frame(height:34).background(Ink.surface,in:Capsule(style:.circular)).overlay{if focus {Capsule(style:.circular).strokeBorder(Ink.active)}}.frame(maxWidth:searchWidth).padding(.leading,8)
            Spacer(minLength:0)
            SleepBadge(s:sleeper)
            UpdateBadge(u:updates,wide:room>620)
            if !p.thisMac && !p.targetID.isEmpty && !p.local {
                Button{p.listDevices();picker=true}label:{
                    HStack(spacing:5){Image(systemName:"hifispeaker").font(.system(size:12));if room>620 {Text(p.playingOn).font(.system(size:12.5,weight:.medium)).lineLimit(1)}}
                        .foregroundStyle(accent).padding(.horizontal,9).frame(height:27).background(Ink.tint,in:Capsule()).background(Ink.badge,in:Capsule()).contentShape(Capsule())
                }.buttonStyle(.plain).frame(maxWidth:220).fixedSize(horizontal:true,vertical:false).help(p.playingOn).accessibilityLabel(p.playingOn)
            }
        }.padding(.horizontal,Size.page).frame(height:barHeight)
    }
    /// Icons are centred 38 pt from the edge whether the library is open or closed, so only the labels come and go.
    func sideRow(_ symbol:String,_ name:String)->some View {
        HStack(spacing:12){
            Image(systemName:symbol).font(.system(size:14,weight:.medium)).frame(width:16)
            Text(tr(name)).font(.system(size:13,weight:.medium)).fixedSize().opacity(p.slim ? 0:1).animation(still ? nil:fade,value:p.slim)
        }.padding(.leading,22).frame(minWidth:0,maxWidth:.infinity,alignment:.leading).frame(height:36).clipped().contentShape(Rectangle())
    }
    var sidebar:some View {
        VStack(alignment:.leading,spacing:2){
            Spacer().frame(height:barHeight-2)
            LibrarySide(p:p,library:p.library,spot:p.spot,source:p.now==nil ? "":p.source,slim:p.slim,still:still,search:{focus=true},open:{page,item in p.navigate(page,item);focus=false}).equatable()
            if p.offerEdit {SignAgain(p:p,slim:p.slim).padding(.top,8)}
            if !p.mock {
                Group {
                    if !p.thisMac {if p.targetID.isEmpty {sideRow("hifispeaker",p.onDevice).help(p.playingOn)}}   // else the top bar says it
                    else if p.engine == .starting {sideRow("hourglass","Starting player…").help("Starting player…")}
                    else if p.engine != .ready {Button{p.showSetup=true}label:{sideRow("wrench.adjustable","Set up playback…").foregroundStyle(accent)}.buttonStyle(.plain).help("Set up playback…").accessibilityLabel("Set up playback")}
                }.foregroundStyle(soft)
            }
        }.padding(.horizontal,8).padding(.bottom,8).frame(width:sideWidth).background(Ink.panel)
    }
    /// "8 songs, 27 min", or which songs of a longer list these are.
    var count:String {
        guard !p.rows.isEmpty,!p.order.on || p.order.complete else{return ""}   // not a count of what happens to be loaded
        if p.more || p.offset>0 {return tr("Songs %lld–%lld",p.offset+1,p.offset+p.rows.count)}
        let m=(p.order.on ? p.order.seconds:p.rows.reduce(0){$0+$1.seconds})/60
        let songs=songCount(p.rows.count)
        return m==0 ? songs:tr("%@, %@",songs,m<60 ? tr("%lld min",m):tr("%lld hr %lld min",m/60,m%60))
    }
    @ViewBuilder var turns:some View {
        if pages && (p.offset>0 || p.more) {
            icon("chevron.left","Previous page"){p.offset-=50;p.load()}.disabled(p.offset==0)
            icon("chevron.right","Next page"){p.offset+=50;p.load()}.disabled(!p.more)
        }
    }
    func playDot(_ size:CGFloat,_ play:@escaping ()->Void)->some View {PlayDot(size:size,act:play).disabled(!p.isSong(0)).opacity(p.isSong(0) ? 1:0.5)}
    @ViewBuilder var heading:some View {
        if headed {
            let own=p.section=="liked" ? nil:p.playlist
            PageHeader(cover:own,round:p.section=="artist",kind:p.section=="liked" ? "Playlist":place(p.section).title,room:room,touch:p,
                       title:{if let e=p.edit,e.own {ListTitle(e:e,title:pageTitle,renaming:e.renaming,mine:e.mine)} else {Text(pageTitle).accessibilityAddTraits(.isHeader)}},
                       about:{
                if p.section=="album",let a=p.about {HStack(spacing:0){ArtistLinks(p:p,s:a).fontWeight(.semibold).foregroundStyle(Ink.text);if !a.year.isEmpty {if !a.artist.isEmpty {Text(" • ")};Text(a.year).help(a.released).accessibilityLabel(a.released)};if !count.isEmpty {Text((a.artist.isEmpty && a.year.isEmpty ? "":" • ")+count)}}}
                else if p.section=="show" {Text(p.about?.artist ?? "")}
                else if p.section != "artist" {Text([own?.artist ?? "",count].filter{!$0.isEmpty}.joined(separator:" • "))}
            }){
                if let play=p.playPage {playDot(56,play)}
                if p.section != "show" {icon("shuffle","Shuffle  ⌃⌘H",p.shuffle,size:21){p.send("shuffle",String(!p.shuffle))}}
                Spacer()
                if p.section=="playlist",let own {ListMore(p:p,s:own)}
                if p.order.here {ListTools(o:p.order)}
                turns
            }
            if p.section=="show" || p.section=="playlist",let text=p.playlist?.detail,!text.isEmpty {About(Blurb.text(text)).id(text).environment(\.openURL,OpenURLAction{p.openLink($0);return .handled})}
        }else{
            HStack(spacing:10) {
                Text(pageTitle).font(Face.greeting).tracking(-0.5).lineLimit(1).foregroundStyle(Ink.text).accessibilityAddTraits(.isHeader)
                Spacer()
                turns
                if let play=p.playPage {playDot(40,play)}
            }.padding(.horizontal,Size.page).padding(.top,14).padding(.bottom,p.section=="home" ? 12:18)
            if p.section=="recent" || p.section=="history" {DiaryHead(p:p,d:p.diary,section:p.section)}
            if filePages.contains(p.section) {FilesHead(p:p,f:p.files,section:p.section)}
        }
    }
    @ViewBuilder func row(_ i:Int,_ s:Song,_ fit:Columns)->some View {
        let current=p.now?.key==s.key
        if s.kind=="episode" {EpisodeRow(p:p,i:i,s:s,current:current,playing:current && p.playing,selected:i==p.selected,hovered:i==hover,show:p.section != "show",still:still,hover:$hover,unfocus:{focus=false}).equatable()}
        else {SongRow(p:p,i:i,s:s,number:i+1+(pages ? p.offset:0),current:current,playing:current && p.playing,selected:i==p.selected || p.picks.has(s),hovered:i==hover,
                lists:shelves.contains(p.section),fit:fit,still:still,group:p.picks.has(s) ? p.picks.count:0,
                edit:s.kind=="track" ? p.edit.map{RowEdit(e:$0,liked:$0.liked(s.key),own:$0.own,lists:$0.listsVersion,list:p.playlist?.key ?? "")}:nil,hover:$hover,unfocus:{focus=false}).equatable()}
    }
    @ViewBuilder var pageState:some View {
        if p.order.on && !p.busy && p.pageError.isEmpty {EmptyState(symbol:"magnifyingglass",title:p.order.needle.isEmpty ? place(p.section).empty:"No songs found",text:p.order.needle.isEmpty ? "":tr("Nothing in this list matches “%@”.",p.order.needle))}
        else if p.busy {if p.section=="home" || p.section=="artist" {Waiting().padding(.top,48)} else {SkeletonRows(height:p.section=="show" ? EpisodeRow.height:shelves.contains(p.section) ? Size.tall:Size.row)}}
        else if !p.pageError.isEmpty {ErrorState(text:p.pageError){p.load(force:true)}}
        else {let a=place(p.section);EmptyState(symbol:a.symbol,title:a.empty,text:a.hint)}
    }
    var results:some View {
        let fit=Columns(room,plain:p.section=="album",dated:p.order.dated,shared:p.order.shared),rows=p.rows
        return VStack(spacing:0){
            if !p.message.isEmpty && !(p.rows.isEmpty && p.message==p.pageError) {
                HStack(spacing:8){Text(tr(p.message)).font(Face.second).foregroundStyle(Ink.text);if let e=p.edit,e.canUndo {Button("Undo"){e.undoRemove()}.buttonStyle(.plain).font(Face.label).foregroundStyle(accent).keyboardShortcut("z").disabled(e.renaming).help(hinted("Undo  ⌘Z"))};if let e=p.edit,e.canRedo {Button("Redo"){e.redoRemove()}.buttonStyle(.plain).font(Face.label).foregroundStyle(accent).keyboardShortcut("z",modifiers:[.command,.shift]).disabled(e.renaming).help(hinted("Redo  ⇧⌘Z"))};Spacer();icon("xmark","Dismiss",size:12){p.dismiss()}}
                    .padding(.leading,14).padding(.trailing,6).frame(minHeight:38).background(Ink.overlay,in:RoundedRectangle(cornerRadius:8)).padding(.horizontal,Size.page).padding(.bottom,6)
            }
            if p.order.here {ListLine(o:p.order,count:rows.count)}
            ScrollViewReader{reader in
                ScrollView{
                    VStack(spacing:0){
                        Color.clear.frame(height:0).id(-1)
                        heading
                        Group {
                            if p.rows.isEmpty {pageState}
                            else if !p.parts.isEmpty {Parts(p:p,still:still){row($0,$1,fit)}}
                            else {
                                VStack(spacing:0){
                                    if p.order.here {OrderHead(o:p.order,fit:fit)} else if !shelves.contains(p.section) && p.section != "show" {TableHead(fit:fit)}
                                    LazyVStack(spacing:0){
                                        ForEach(rows.indices,id:\.self){i in row(i,rows[i],fit).id(i).onAppear{p.order.saw(i)}}   // numbers, not pairs: the list may be thousands long
                                    }.modifier(Reorder(p:p,e:p.edit.flatMap{$0.own ? $0:nil}))
                                }.padding(.horizontal,Size.page).padding(.bottom,Size.page)
                            }
                        }.allowsHitTesting(!p.stale)
                        .animation(still ? nil:fade.delay(p.stale ? 0.15:0)){$0.opacity(p.stale ? 0.45:1)}   // only the dimming, never the rows' text
                    }
                }
                // The first row brings the page's header back, unless the pointer picked it.
                .onChange(of:p.selected){if p.selected != 0 || hover != 0 {p.reveal(reader)}}
                .onChange(of:p.opened){p.reveal(reader)}
                .onChange(of:hover){if hover != nil {p.edit?.wantLists()}}
                .onScrollGeometryChange(for:CGFloat.self){max(0,min(Size.wash,$0.contentOffset.y+$0.contentInsets.top))}action:{_,y in scroll.y=y}
            }
        }
    }
    func device(_ d:Output)->some View {
        let on=d.id==p.targetID,here=d.id==p.localID
        return Button{p.output(d);picker=false}label:{
            HStack(spacing:14){
                Image(systemName:here ? "laptopcomputer":d.symbol).font(.system(size:18)).frame(width:24)
                VStack(alignment:.leading,spacing:3){
                    Text(here ? tr("This Mac"):d.name).font(Face.row).foregroundStyle(on ? accent:Ink.text)
                    Text(tr(on ? "Listening on this device":here ? "Play here":d.kind.isEmpty ? "Speaker":d.kind.replacingOccurrences(of:"_",with:" ").capitalized)).font(Face.small).foregroundStyle(on ? accent:soft)
                }.lineLimit(1)
                Spacer()
                if on {Circle().fill(accent).frame(width:8,height:8)}
            }.foregroundStyle(on ? accent:Ink.text).padding(.horizontal,12).frame(height:52)
        }.buttonStyle(MenuRow()).accessibilityAddTraits(on ? .isSelected:[])
    }
    var devices:some View {
        VStack(alignment:.leading,spacing:2){
            HStack{Text("Connect to a device").font(.system(size:16,weight:.bold)).foregroundStyle(Ink.text).accessibilityAddTraits(.isHeader);Spacer()
                if p.listing {ProgressView().controlSize(.small).frame(width:30,height:30)}else{icon("arrow.clockwise","Refresh",size:13){p.listDevices(again:true)}}}.padding(.leading,6).padding(.bottom,2)
            if p.outputs.isEmpty {Text(p.listing ? "Looking for devices…":"No devices found. Open Spotify on another device, then refresh.").font(Face.second).foregroundStyle(soft).padding(6).fixedSize(horizontal:false,vertical:true)}
            let list=VStack(spacing:2){ForEach(p.outputs){d in if d.locked {LockedRow(d:d)} else {device(d)}}}
            if Output.tall(p.outputs) {ScrollView{list}.frame(height:Output.room)} else {list}
            if p.hintGoogle {GoogleHint()}
            if p.engine == .ready {line.frame(height:1).padding(.vertical,6);AirPlayRow{picker=false}}   // it moves what this Mac plays
            if p.engine != .ready {
                line.frame(height:1).padding(.vertical,6)
                Button{picker=false;p.showSetup=true}label:{Label("Set up playback on this Mac…",systemImage:"laptopcomputer").font(Face.row).foregroundStyle(accent).padding(.horizontal,12).frame(maxWidth:.infinity,minHeight:40,alignment:.leading)}.buttonStyle(MenuRow())
            }
        }.padding(12).frame(width:334).background(Ink.overlay)
    }
    func smallSong(_ s:Song,now:Bool=false)->some View {
        HStack(spacing:10){
            Cover(song:s,size:36).overlay{if now && p.playing {RoundedRectangle(cornerRadius:4).fill(.black.opacity(0.43)).overlay{Image(systemName:"waveform").font(.system(size:15)).foregroundStyle(Ink.onCover)}}}
            VStack(alignment:.leading,spacing:2){
                Text(s.title).font(Face.row).foregroundStyle(now ? accent:Ink.text)
                ArtistLinks(p:p,s:s).font(Face.second).foregroundStyle(soft)
            }.lineLimit(1).frame(maxWidth:.infinity,alignment:.leading)
            if s.seconds>0 {Text(stamp(s.seconds)).font(Face.second).monospacedDigit().foregroundStyle(soft)}
        }.padding(.horizontal,8).frame(height:Size.compactRow).contentShape(Rectangle()).contextMenu{GoTo(p:p,s:s);CopyDetails(p:p,s:s)}.carried(p,s).accessibilityElement(children:.combine)
    }
    func paneTabs(tight:Bool=false)->some View {
        HStack(spacing:tight ? 4:8){
            Chip(title:"Queue",on:p.showQueue,tight:tight){if !p.showQueue {p.openQueue()}}
            #if LYRICS
            Chip(title:"Lyrics",on:p.showLyrics,tight:tight){p.showLyrics=true}
            #endif
        }.fixedSize()
    }
    /// The right panel: Queue and Lyrics take turns in it.
    var sidePane:some View {
        VStack(spacing:0){
            HStack(spacing:8){
                ViewThatFits(in:.horizontal){paneTabs();paneTabs(tight:true)}   // two long words in some languages
                Spacer(minLength:0)
                if p.showQueue {icon("arrow.clockwise","Refresh",size:13){p.reloadQueue()}}
                #if LYRICS
                if p.showLyrics {icon("arrow.up.left.and.arrow.down.right","Full-screen lyrics  F",size:13){full.toggle()}}
                #endif
                icon("xmark",p.showQueue ? "Close queue":"Close lyrics",size:14){p.showQueue=false;p.showLyrics=false}
            }.padding(.leading,16).padding(.trailing,10).frame(height:barHeight)
            if p.showQueue {queuePane}
            #if LYRICS
            if p.showLyrics {LyricsPane(l:lyrics)}
            #endif
        }.frame(width:queueWidth).frame(maxHeight:.infinity,alignment:.top).background(panel)
    }
    func paneTitle(_ text:String)->some View {Text(tr(text)).font(.system(size:14,weight:.semibold)).foregroundStyle(Ink.text).padding(.leading,4).padding(.bottom,4).accessibilityAddTraits(.isHeader)}
    var queuePane:some View {
        ScrollView{
            LazyVStack(alignment:.leading,spacing:0){
                if let s=p.now {paneTitle("Now playing");smallSong(s,now:true).padding(.bottom,14)}
                if !p.queue.isEmpty {
                    paneTitle("Next up")
                    ForEach(Array(p.queue.enumerated()),id:\.offset){_,song in smallSong(song)}
                }
                else if p.queueLoading {SkeletonRows(count:6,height:Size.compactRow)}
                else {EmptyState(symbol:"text.line.first.and.arrowtriangle.forward",title:"Your queue is empty",text:p.local ? "Files that play next show up here.":"Songs you add to the queue show up here.")}
            }.padding(.horizontal,12).padding(.top,6).padding(.bottom,16)
        }
    }
    var nowPlaying:some View {
        HStack(spacing:12){
            if let song=p.now.map(p.filled) {
                Cover(song:song,size:56,radius:6,seen:{Tints.shared.learn(song.cover,$0)})
                VStack(alignment:.leading,spacing:3) {
                    AlbumLink(p:p,s:song,text:song.title).font(Face.row).foregroundStyle(Ink.text)
                    ArtistLinks(p:p,s:song).font(Face.small).foregroundStyle(soft)
                }.lineLimit(1).contentShape(Rectangle()).carried(p,song).contextMenu{GoTo(p:p,s:song);CopyDetails(p:p,s:song);Menu("Sleep timer"){SleepMenu(s:sleeper)}}
                if let e=p.edit,song.kind=="track" {heart(e.liked(song.key),e.liked(song.key) ? "Unlike current song  ⇧⌘D":"Like current song  ⇧⌘D"){e.like(song)}}
            }else{
                Cover(song:nil,size:56,radius:6)
                VStack(alignment:.leading,spacing:3) {
                    Text("Nothing playing").font(Face.row)
                    Text("Pick a song or a playlist").font(Face.small)
                }.lineLimit(1).foregroundStyle(soft)
            }
        }.padding(.leading,4)
    }
    /// Behind the player bar's controls.
    @ViewBuilder var barVisual:some View {
        #if SOUND
        BarVisual(s:strip,v:visual,cover:p.now?.cover,on:p.playing && p.thisMac && !p.local)
        #endif
    }
    /// The bar's right end: its icons and the volume. With every extra built in it just fits beside the controls in the smallest window.
    static let extrasWidth:CGFloat={
        var icons:CGFloat=4
        #if LYRICS
        icons+=1
        #endif
        #if SOUND
        icons+=1
        #endif
        return icons*34+92
    }()
    var controls:some View {
        let side=max(Self.extrasWidth,min(420,max(200,width*0.3))),track=max(120,min(620,width-32-2*side-120))
        return ZStack{
            HStack(spacing:0){
                nowPlaying.frame(width:side,alignment:.leading)
                Spacer(minLength:0)
                HStack(spacing:4){
                #if SOUND
                icon("slider.vertical.3","Equalizer and visualizer  ⌥⌘E"){Sound.toggle()}
                #endif
                #if LYRICS
                icon("quote.bubble","Lyrics  ⌘L",p.showLyrics){p.showLyrics.toggle()}
                #endif
                icon("text.line.first.and.arrowtriangle.forward","Queue  ⌥⌘U",p.showQueue){p.openQueue()}
                if p.local {icon("arrow.uturn.backward","Back to Spotify"){p.files.back()}}   // other devices can't play a file
                else {icon(p.thisMac ? "hifispeaker":"hifispeaker.fill",tr("Output · %@",p.outputLabel),!p.thisMac){p.listDevices();picker=true}
                    .popover(isPresented:$picker,arrowEdge:.top){devices.presentationBackground(Ink.overlay)}}
                icon(p.volume==0 ? "speaker.slash":p.volume<34 ? "speaker.wave.1":p.volume<67 ? "speaker.wave.2":"speaker.wave.3",p.volume==0 ? "Unmute  ⌃⌘M":"Mute  ⌃⌘M"){p.changeVolume(p.volume==0 ? p.lastVolume:0)}
                VolumeSlider(p:p)
                icon("pip",p.mini ? "Hide mini player  ⇧⌘M":"Show mini player  ⇧⌘M"){p.mini.toggle()}
                }
            }
            VStack(spacing:6){
                HStack(spacing:10){
                    let talk=p.now?.kind=="episode"   // shuffle and repeat mean nothing for one
                    if talk {icon("gobackward.15","Back 15 seconds  ⌥⌘←"){p.nudgeSeek(-15)}}
                    else {icon("shuffle","Shuffle  ⌃⌘H",p.shuffle){p.send("shuffle",String(!p.shuffle))}}
                    icon("backward.end.fill","Previous  ⌘←",size:16){p.send("previous")}
                    PlayDot(size:36,playing:p.playing,light:true){p.toggle()}
                    icon("forward.end.fill","Next  ⌘→",size:16){p.send("next")}
                    if talk {icon("goforward.15","Forward 15 seconds  ⌥⌘→"){p.nudgeSeek(15)}}
                    else {icon(p.mode=="track" ? "repeat.1":"repeat",p.mode=="track" ? "Repeat one  ⌃⌘R":p.mode=="context" ? "Repeat all  ⌃⌘R":"Repeat  ⌃⌘R",p.mode != "off"){p.send("repeat",p.mode=="off" ? "context" : p.mode=="context" ? "track":"off")}}
                }
                Scrubber(p:p,clock:p.clock,total:p.now?.seconds ?? 0)
            }.frame(width:track+96).offset(y:2)
        }.padding(.horizontal,16).frame(height:Size.playerBar).background{barVisual}.background{BarFill(cover:p.now?.cover,still:still)}
        .overlay(alignment:.top){line.frame(height:1).padding(.horizontal,16)}
    }
    var body:some View {
        VStack(spacing:0){
            if p.ready && !p.askID {
                HStack(spacing:0){
                    sidebar
                    VStack(spacing:0){bar;results}.rigid([p.slim,p.sidePane])
                        .background{PageWash(place:scroll,cover:headed && p.section != "liked" ? p.playlist?.cover:nil,liked:p.section=="liked",still:still)}.clipped()   // the colour is outside, so it follows the panels' edges
                    if p.sidePane {sidePane.rigid([p.slim,p.sidePane]).transition(.move(edge:.trailing)).zIndex(1)}   // over the page while it leaves
                }.clipped()
                .animation(still ? nil:glide,value:p.slim).animation(still ? nil:glide,value:p.sidePane)
                controls
            }else{Welcome(p:p)}
        }.frame(minWidth:845,maxWidth:.infinity,minHeight:478,maxHeight:.infinity)
        .onGeometryChange(for:CGFloat.self){$0.size.width}action:{width=$0}
        .tinted().background(ground).ignoresSafeArea()
        #if SOUND
        .modifier(VisualCover(v:visual))
        #endif
        .modifier(ListSheets(p:p))
        #if LYRICS
        .modifier(FullCover(f:full))
        #endif
        .sheet(isPresented:$p.showSetup){Setup(p:p)}
        .background{if let e=p.edit {Color.clear.sheet(isPresented:Binding(get:{e.creating != nil},set:{if !$0 {e.creating=nil}})){NewList(e:e)}}}
        .onChange(of:p.notice){AccessibilityNotification.Announcement(tr(p.message)).post()}
        .onAppear {focus=p.ready}
        .onChange(of:p.ready){_,ready in focus=ready}
        .onReceive(NotificationCenter.default.publisher(for:Notification.Name("FocusNeedle"))){_ in focus=true}
    }
}
