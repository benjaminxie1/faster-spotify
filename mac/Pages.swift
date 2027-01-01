// Home and the tiles are adapted from Spotifast (src/ui/home.rs, collection.rs, theme.rs), MIT, see THIRD_PARTY.md.
import SwiftUI
import AppKit

/// Every page in one table: its name, and what it says when there is nothing on it.
struct Place {let id:String,title:String;var symbol="music.note",empty="Nothing here yet",hint=""}
let places=[
    Place(id:"home",title:"Home",symbol:"house",hint:"Songs you play and albums you save show up here."),
    Place(id:"recent",title:"Recently played",symbol:"clock",empty:"Nothing played yet",hint:"Songs you play show up here."),
    Place(id:"history",title:"Recently played",symbol:"clock",empty:"Nothing here yet",hint:"Songs you play on this Mac show up here."),
    Place(id:"liked",title:"Liked Songs",symbol:"heart",empty:"No liked songs yet",hint:"Songs you like show up here."),
    Place(id:"albums",title:"Albums",symbol:"square.stack",empty:"No albums yet",hint:"Albums you save on Spotify show up here."),
    Place(id:"lists",title:"Playlists",symbol:"music.note.list",empty:"No playlists yet",hint:"Playlists you make or follow show up here."),
    Place(id:"playlist",title:"Playlist",empty:"No songs here"),
    Place(id:"album",title:"Album",empty:"No songs to play on this album"),
    Place(id:"artist",title:"Artist",symbol:"music.mic",empty:"Nothing found for this artist"),
    Place(id:"shows",title:"Podcasts",symbol:"mic",empty:"No podcasts yet",hint:"Podcasts you follow on Spotify show up here."),
    Place(id:"show",title:"Podcast",symbol:"mic",empty:"No episodes to play"),
    Place(id:"files",title:"Local files",symbol:"folder",empty:"No music files yet",hint:"Add a folder to play the music in it. The files stay where they are."),
    Place(id:"filealbums",title:"Local files",symbol:"square.stack",empty:"No albums yet",hint:"Albums in your folders show up here."),
    Place(id:"fileartists",title:"Local files",symbol:"music.mic",empty:"No artists yet",hint:"Artists in your folders show up here."),
    Place(id:"fileset",title:"Local files",symbol:"folder",empty:"These files are gone"),
    Place(id:"queue",title:"Queue"),
    Place(id:"search",title:"Search",symbol:"magnifyingglass",empty:"Nothing found",hint:"Check the spelling, or try fewer words.")
]
func place(_ id:String)->Place {places.first{$0.id==id} ?? places[1]}   // in English: what draws it translates

/// An artist of a song or album. The id is empty when unknown.
struct Credit:Equatable {let name:String,id:String}
extension Song {
    /// Its album, or the podcast of an episode, as a page to open. Nil when unknown.
    var record:Song? {
        guard !albumID.isEmpty else{return nil}
        var o:Object=["id":albumID,"name":album,"kind":kind=="episode" ? "show":kind=="file" ? "fileset":"album"];o["artwork"]=cover;return Song(o)
    }
    var known:[Song] {credits.filter{!$0.id.isEmpty}.compactMap{Song(["id":$0.id,"name":$0.name,"kind":kind=="file" ? "fileset":"artist"])}}
    /// Spotify's queue and lists take only what Spotify has.
    var queues:Bool {kind != "file"}
}

/// A titled run of `Player.rows`. A page without parts is one plain list.
struct Part:Equatable {
    enum Look {case picks,rows,shelf,grid}   // picks: two columns of small covers
    let title:String,start:Int,count:Int,look:Look
    var all:String?   // the page that shows everything
    var range:Range<Int> {start..<start+count}
}
extension Page {
    init(_ data:Any?,_ op:String){
        let d=data as? Object
        func list(_ any:Any?,_ kind:String?=nil)->[Song] {
            if let ready=any as? [Song] {return ready}
            return (any as? [Object] ?? []).compactMap(Song.init).map{var s=$0;if let kind {s.kind=kind};return s}
        }
        var rows=list(data as? [Object] ?? d?["items"] ?? d?["queue"],["albums":"album","lists":"playlist","shows":"show"][op]),parts=[Part]()
        if op=="artist" {
            for (title,more,look) in [("Songs",list(d?["songs"]),.rows),("Albums",list(d?["albums"],"album"),.grid)] as [(String,[Song],Part.Look)] where !more.isEmpty {
                parts.append(Part(title:title,start:rows.count,count:more.count,look:look));rows+=more
            }
        }
        if op=="search",let d {   // only when there is more than songs
            for (title,more,look) in [("Songs",list(d["songs"]),.rows),("Local files",list(d["files"]),.rows),("Podcasts",list(d["shows"],"show"),.shelf),("Episodes",list(d["episodes"],"episode"),.rows)] as [(String,[Song],Part.Look)] where !more.isEmpty {
                parts.append(Part(title:title,start:rows.count,count:more.count,look:look));rows+=more
            }
        }
        if op=="history" {parts=Diary.days(rows)}
        self.init(rows:rows,more:d?["more"] as? Bool ?? false,at:Date(),parts:parts,about:(d?[op] as? Object).flatMap(Song.init))
    }
}

/// Pages whose rows open other pages.
let shelves=["lists","albums","shows","filealbums","fileartists"]
extension Player {
    /// The album, artist or podcast this page is about.
    var about:Song? {["album","artist","show","fileset"].contains(section) ? playlist:nil}
    /// Rows are songs, or things that open.
    func isSong(_ i:Int)->Bool {rows.indices.contains(i) && !["playlist","album","artist","liked","show","fileset"].contains(rows[i].kind) && !shelves.contains(section)}
    func open(_ s:Song){if s.kind=="liked" {navigate("liked")} else {navigate(["album","artist","show","fileset"].contains(s.kind) ? s.kind:"playlist",s)}}
    /// What the page's play button does, or nil when it has none.
    var playPage:(()->Void)? {
        switch section {
        case "home","albums","lists","shows","filealbums","fileartists":return nil
        case "playlist" where order.on:return {self.play(0)}   // what is shown, in that order
        case "playlist","album":
            let key=(section=="album" ? "album:":"")+(playlist?.key ?? "")
            return {self.send("list",key)}
        default:return {self.play(0)}
        }
    }
    /// Song i and what follows it on the page, up to the end of its part. A whole list can be thousands; one request takes 200.
    func rest(_ i:Int)->ArraySlice<Song> {rows[i..<min(rows.count,i+200,parts.first{$0.range.contains(i)}?.range.upperBound ?? rows.count)]}
    /// The player on this Mac may report songs without the ids of their artist and album. A list that was opened usually has them.
    func filled(_ s:Song)->Song {
        guard s.albumID.isEmpty && s.artistID.isEmpty && s.kind != "file" else{return s}
        if let f=lastFilled,f.key==s.key {return f}
        let same={(o:Song) in o.key==s.key && o.kind==s.kind && !(o.albumID.isEmpty && o.artistID.isEmpty)}
        guard let found=rows.first(where:same) ?? pages.values.lazy.compactMap({$0.rows.first(where:same)}).first else{return s}
        var full=s;full.albumID=found.albumID;full.artistID=found.artistID;full.credits=found.credits;full.album=found.album
        lastFilled=full;return full
    }
    /// The selected row, for the Go menu.
    var picked:Song? {rows.indices.contains(selected) && !stale ? rows[selected]:nil}

    /// Arrow keys. Lists move by one, covers also sideways. False: the key means nothing here.
    func move(_ x:Int,_ y:Int)->Bool {
        defer{picks.plain()}
        func within(_ i:Int,_ n:Int)->Int {max(0,min(n-1,i))}
        guard let n=parts.firstIndex(where:{$0.range.contains(selected)}) else{
            if y==0 {return false}
            selected=within(selected+y,rows.count);return true
        }
        let part=parts[n],at=selected-part.start
        if x != 0 {
            if part.look == .rows {return false}
            selected=part.start+within(at+x,part.count);return true
        }
        func wide(_ p:Part)->Int {p.look == .rows ? 1:p.look == .grid ? max(1,columns):p.look == .picks ? max(1,pickColumns):p.count}
        let w=wide(part),next=at+y*w
        if (0..<part.count).contains(next) {selected=part.start+next}
        else if y>0 && at/w<(part.count-1)/w {selected=part.range.upperBound-1}   // a shorter last row
        else if parts.indices.contains(n+y) {
            let to=parts[n+y],v=wide(to),column=min(at%w,v-1)
            selected=to.start+within((y>0 ? 0:(to.count-1)/v*v)+column,to.count)
        }
        return true
    }

    /// The albums of what played last, or the song itself when its album is unknown. Liked Songs and playlists fill what is left of eight.
    func quickPicks(_ songs:[Song],_ lists:[Song]=[])->[Song] {
        var picks=[Song]()
        for s in songs where picks.count<8 {
            var pick=s.record ?? s
            if pick.kind=="album" {pick.credits=s.credits;pick.artistID=s.artistID;pick.artist=s.artist}
            if !picks.contains(where:{$0.key==pick.key}) {picks.append(pick)}
        }
        if picks.isEmpty && lists.isEmpty {return []}
        for s in [Song(["id":"liked","name":tr("Liked Songs"),"kind":"liked"])!]+lists.prefix(8) where picks.count<8 {picks.append(s)}
        return picks
    }
    /// Home is put together from pages that have their own entry, so what is saved for those shows at once.
    /// `select` is the place to come back to; it holds until the listener moves.
    func openHome(select:Int,force:Bool){
        let g=generation, ops=["recent","albums","lists"]
        var have=[String:Page](),waiting=Set<String>(),placed=0
        let all=ops+["news"]   // new episodes come last, so they never push anything down
        for op in all {have[op]=pages[op+":0"]}
        func draw(){
            var list=[Song](),new=[Part]()
            for op in all {
                let page=have[op]?.rows ?? []
                if op=="recent" && have[op]==nil && waiting.contains(op) {continue}   // tiles that fill up first would move later
                let some=op=="recent" ? quickPicks(page,have["lists"]?.rows ?? []):Array(page.prefix(12))
                if some.isEmpty {continue}
                new.append(Part(title:["albums":"Your albums","lists":"Your playlists","news":"New episodes"][op] ?? place(op).title,start:list.count,count:some.count,look:op=="recent" ? .picks:.shelf,all:op=="news" ? "shows":op));list+=some
            }
            let moved=selected != placed && rows.indices.contains(selected) ? rows[selected]:nil
            let part=parts.first{$0.range.contains(selected)}?.title   // an album can be a quick pick and saved too
            if parts != new {parts=new}
            if rows != list {rows=list}
            let to=moved.flatMap{m in new.first{$0.title==part}?.range.first{list[$0].key==m.key}} ?? max(0,min(list.count-1,select))
            if moved==nil {placed=to}
            if selected != to {selected=to}
            let wait = !waiting.isEmpty && list.isEmpty
            if busy != wait {busy=wait}
        }
        more=false;selected=0
        guard ready else{rows=[];parts=[];return}
        waiting=Set(ops.filter{op in force || have[op].map{Date().timeIntervalSince($0.at)>=(freshFor[op] ?? 60)} ?? true})
        draw();opened+=1
        /// Asked for after the rest of Home, so it never makes that wait. A failure is not worth a message.
        func news(){
            guard waiting.isEmpty,have["news"].map({Date().timeIntervalSince($0.at)>=(freshFor["news"] ?? 60)}) ?? true else{return}
            send("news","0"){r in
                guard r["error"]==nil else{return}
                let page=Page(r["data"],"news"),same=have["news"]?.rows==page.rows
                have["news"]=page;self.keep(page,"news:0")
                if g==self.generation && !same {draw()}
            }
        }
        news()
        for op in ops where waiting.contains(op) {
            send(op,"0"){r in
                let err=r["error"] as? String
                if err==nil {let page=Page(r["data"],op);have[op]=page;self.keep(page,op+":0")}
                guard g==self.generation else{return}
                waiting.remove(op);draw();if err==nil {news()}
                if let err,self.pageError != err {self.pageError=err;self.message=err}   // once, though three can fail
            }
        }
    }
    /// Brings the selection into view, and the page's first title with it.
    func reveal(_ reader:ScrollViewProxy){
        let first=parts.first.map{$0.look != .rows && $0.look != .grid && $0.range.contains(selected)} ?? false
        if selected>0 {reader.scrollTo(selected)}
        if selected==0 || first {reader.scrollTo(-1,anchor:.top)}
    }
}

func greeting(_ hour:Int=Calendar.current.component(.hour,from:Date()))->String {
    tr((5..<12).contains(hour) ? "Good morning":(12..<18).contains(hour) ? "Good afternoon":"Good evening")
}
/// A name that opens its page.
struct NameLink:View {
    let text:String,hint:String,go:()->Void
    @State private var over=false
    var body:some View {
        // After this click is over: the row underneath takes it too, and must select itself before the page changes.
        Button{RunLoop.main.perform(inModes:[.common],block:go)}label:{Text(text).underline(over).contentShape(Rectangle())}
            .buttonStyle(.plain).onHover{over=$0}.help(tr(hint))
    }
}
struct ArtistLinks:View {
    let p:Player,s:Song
    var body:some View {
        if s.known.isEmpty {Text(s.artist)}
        else {
            HStack(spacing:0){
                ForEach(Array(s.credits.enumerated()),id:\.offset){i,c in
                    if i>0 {Text(", ")}
                    if let page=s.known.first(where:{$0.key==c.id}) {NameLink(text:c.name,hint:"Go to artist"){p.open(page)}}
                    else {Text(c.name)}
                }
            }
        }
    }
}
struct AlbumLink:View {
    let p:Player,s:Song,text:String
    var body:some View {
        if let page=s.record {NameLink(text:text,hint:page.kind=="show" ? "Go to podcast":"Go to album"){p.open(page)}} else {Text(text)}
    }
}
/// The same, for context menus and for VoiceOver's actions.
struct GoTo:View {
    let p:Player,s:Song
    var body:some View {
        let artists=s.known
        ForEach(Array(artists.enumerated()),id:\.offset){_,a in
            Button(artists.count==1 ? tr("Go to artist"):tr("Go to artist: %@",a.title)){p.open(a)}
        }
        if let page=s.record {Button(page.kind=="show" ? "Go to podcast":"Go to album"){p.open(page)}}
        CopyLink(p:p,s:s)
    }
}

/// A cover with its name. Like SongRow, redrawn only when something compared here changes; `p` is for actions only.
struct Card:View,Equatable {
    static let art:CGFloat=128,pad:CGFloat=10,gap:CGFloat=2
    let p:Player
    let i:Int,s:Song,current:Bool,selected:Bool,still:Bool
    var wide=false   // a quick pick: small cover, name beside it
    @State private var over=false
    nonisolated static func ==(a:Self,b:Self)->Bool {a.wide==b.wide && a.i==b.i && a.s==b.s && a.current==b.current && a.selected==b.selected && a.still==b.still}
    var song:Bool {s.kind=="track" || s.kind=="episode"}
    var plays:Bool {s.kind != "liked" && s.kind != "show"}
    func press(){if let n=p.row(of:s,i) {p.selected=n;p.enter()}}
    func start(){p.play(s,i)}
    var name:some View {Text(s.title).font(.system(size:wide ? 14.5:14,weight:wide ? .bold:.medium)).foregroundStyle(current ? Ink.accent:Ink.text)}
    var body:some View {
        Group {
            if wide {
                HStack(spacing:12){
                    if s.kind=="liked" {LikedCover(size:60)} else {Cover(song:s,size:60,radius:0)}
                    name.lineLimit(2)
                    Spacer(minLength:0)
                    if over && plays {PlayDot(size:40,act:start).padding(.trailing,8).transition(.opacity)}
                }.background(selected ? Ink.active:over ? Ink.hover:Ink.surface).clipShape(RoundedRectangle(cornerRadius:6))
            }else{
                VStack(alignment:.leading,spacing:3){
                    Cover(song:s,size:Self.art,radius:6).overlay(alignment:.bottomTrailing){if over && plays {PlayDot(size:40,act:start).shadow(color:.black.opacity(0.35),radius:5,y:2).padding(8).transition(.opacity)}}.padding(.bottom,6)
                    name
                    Text(s.artist.isEmpty ? " ":s.artist).font(.system(size:13)).foregroundStyle(Ink.second)
                }.lineLimit(1).frame(width:Self.art,alignment:.leading).padding(Self.pad)
                .background(selected ? Ink.surface:Ink.hover.opacity(over ? 0.6:0),in:RoundedRectangle(cornerRadius:8))
            }
        }.contentShape(Rectangle())
        .onTapGesture(perform:press).onHover{over=$0}.animation(still ? nil:quick,value:over)
        .contextMenu{
            if plays {Button("Play"){p.play(s,i)}}
            if song {Button("Add to queue"){p.send("add",s.entry)}}
            GoTo(p:p,s:s);CopyDetails(p:p,s:s)
        }.carried(p,s)
        .accessibilityElement(children:.ignore).accessibilityLabel([s.title,s.artist].filter{!$0.isEmpty}.joined(separator:", "))
        .accessibilityValue(current ? "Now playing":"").accessibilityAddTraits(selected ? [.isButton,.isSelected]:.isButton)
        .accessibilityAction(.default,press)
        .accessibilityActions{
            if song {Button("Add to queue"){p.send("add",s.entry)}} else if plays {Button("Play"){p.play(s,i)}}
            GoTo(p:p,s:s)
        }
    }
}
/// A page made of titled parts: Home's rows of covers, an artist's songs and albums.
struct Parts<Row:View>:View {
    let p:Player,still:Bool,row:(Int,Song)->Row
    @State private var tiles=2   // quick picks side by side
    func song(_ s:Song)->Bool {s.kind=="track" || s.kind=="episode"}
    func cards(_ part:Part,wide:Bool=false)->some View {
        ForEach(part.range.clamped(to:p.rows.indices),id:\.self){i in
            let s=p.rows[i]
            Card(p:p,i:i,s:s,current:song(s) ? s.key==p.now?.key:p.now != nil && p.source==s.kind+":"+s.key,selected:i==p.selected,still:still,wide:wide).equatable().id(i)
        }
    }
    var body:some View {
        VStack(alignment:.leading,spacing:0){
            ForEach(p.parts,id:\.title){part in
                if part.look != .picks {HStack(alignment:.firstTextBaseline){   // the greeting is their title
                    Text(tr(part.title)).font(Face.section).foregroundStyle(Ink.text).accessibilityAddTraits(.isHeader)
                    Spacer()
                    if let all=part.all {
                        NameLink(text:tr("Show all"),hint:tr("Show all of %@",tr(part.title))){p.navigate(all)}.font(.system(size:12,weight:.medium)).foregroundStyle(soft)
                            .accessibilityLabel(tr("Show all, %@",tr(part.title)))
                    }
                }.padding(.horizontal,24).padding(.top,14).padding(.bottom,4)}
                switch part.look {
                case .picks:
                    LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:10),count:tiles),spacing:10){cards(part,wide:true)}
                        .onGeometryChange(for:Int.self){max(2,min(4,Int($0.size.width/300)))}action:{tiles=$0;p.pickColumns=$0}
                        .padding(.horizontal,24).padding(.top,2).padding(.bottom,10)
                case .rows:VStack(spacing:0){ForEach(part.range.clamped(to:p.rows.indices),id:\.self){i in row(i,p.rows[i]).carried(p,p.rows[i]).id(i)}}.padding(.horizontal,Size.page)
                case .shelf:
                    ScrollView(.horizontal,showsIndicators:false){LazyHStack(spacing:Card.gap){cards(part)}.padding(.horizontal,24-Card.pad)}
                case .grid:
                    LazyVGrid(columns:[GridItem(.adaptive(minimum:Card.art+2*Card.pad),spacing:Card.gap,alignment:.leading)],alignment:.leading,spacing:Card.gap){cards(part)}
                        .onGeometryChange(for:Int.self){max(1,Int(($0.size.width+Card.gap)/(Card.art+2*Card.pad+Card.gap)))}action:{p.columns=$0}
                        .padding(.horizontal,24-Card.pad)
                }
            }
        }.padding(.bottom,16)
    }
}
