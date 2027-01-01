// Adapted from Spotifast (src/ui/sidebar.rs), MIT, see THIRD_PARTY.md.
import SwiftUI
import AppKit

/// What the sidebar lists. Its own object, so a page that loads or a song that starts does not go through hundreds of rows.
/// Playlists and the first albums are the same arrays as the saved pages, not copies.
final class Library:ObservableObject {
    @Published var filter="lists" {didSet{if filter != oldValue {load()}}}
    @Published var rows=["lists":[Song](),"albums":[Song](),"shows":[Song]()]
    @Published var failed=""
    @Published var loading=false
    private var more=[String:Bool](),started=Date.distantPast,asked=Set<String>()
    weak var p:Player?
    lazy var order=SideOrder(self)   // sorting and pins, see Shelf.swift
    private var then=[String:[()->Void]]()
    init(_ p:Player){self.p=p}
    func clear(){filter="lists";rows=["lists":[],"albums":[],"shows":[]];asked=[];failed="";loading=false;more=[:];then=[:]}
    /// Asks once; later changes come from the pages that load the same lists.
    func load(force:Bool=false){
        failed=""
        defer{order.follow()}
        guard let p,p.ready,force || p.pages[filter+":0"]==nil || !asked.contains(filter) else{return}
        if !force,let page=p.pages[filter+":0"] {asked.insert(filter);learn(page,filter+":0");return}
        ask(filter,0)
    }
    /// A playlist was made or renamed. Before the first load there is nothing to correct.
    func changed(){if asked.contains("lists") {ask("lists",0)}}
    func reachedEnd(){if more[filter]==true && !loading {ask(filter,rows[filter]!.count)}}
    /// Reads the rest of a section when its order needs all of it, or for `done`.
    func complete(_ section:String?=nil,_ done:(()->Void)?=nil){
        let op=section ?? filter
        if let done {if more[op]==true {then[op,default:[]].append(done)} else {done();return}}
        if more[op]==true && !loading && (done != nil || order.whole(op)) {ask(op,rows[op]!.count)}
    }
    private func ask(_ op:String,_ offset:Int){
        guard let p else{return}
        loading=true
        p.send(op,String(offset)){[weak self] r in
            guard let self else{return}
            self.loading=false
            if let err=r["error"] as? String {if self.filter==op {self.failed=err};self.then[op]=nil;return}
            self.asked.insert(op)
            let page=Page(r["data"],op)
            if offset==0 {p.keep(page,op+":0")}   // comes back through learn
            else {self.more[op]=page.more;let had=Set(self.rows[op]!.map{$0.key});self.rows[op]!+=page.rows.filter{!had.contains($0.key)}}
            if self.more[op]==true && !page.rows.isEmpty && (self.order.whole(op) || self.then[op] != nil) {self.ask(op,self.rows[op]!.count)}
            else if let run=self.then.removeValue(forKey:op) {for f in run {f()}}
        }
    }
    /// A page of playlists, albums or podcasts arrived, from here or from anywhere else.
    func learn(_ page:Page,_ key:String){
        guard ["lists:0","albums:0","shows:0"].contains(key) else{return}
        let op=String(key.dropLast(2))
        if op != "lists" {
            if !page.rows.isEmpty && Array(rows[op]!.prefix(page.rows.count))==page.rows {return}   // keep the later pages
            more[op]=page.more
        }
        if rows[op]! != page.rows {rows[op]=page.rows}
    }
}
extension Player {
    /// The page on screen, in the form `source` uses.
    var spot:String {["playlist","album","show","fileset"].contains(section) ? section+":"+(playlist?.key ?? ""):section}
}

/// Home and Search. Icons sit 38 pt from the edge, open or closed.
private struct NavRow:View {
    let title:String,symbol:String,on:Bool,slim:Bool,still:Bool,act:()->Void
    @State private var over=false
    var body:some View {
        Button(action:act){
            HStack(spacing:13){
                Image(systemName:symbol).font(.system(size:18,weight:.medium)).frame(width:22)
                Text(tr(title)).font(.system(size:15,weight:.bold)).fixedSize().opacity(slim ? 0:1).animation(still ? nil:fade,value:slim)
            }.foregroundStyle(on || over ? Ink.text:Ink.second).padding(.leading,19).frame(minWidth:0,maxWidth:.infinity,alignment:.leading).frame(height:40).clipped().contentShape(Rectangle())
        }.buttonStyle(.plain).onHover{over=$0}.help(slim ? tr(title):"").accessibilityLabel(tr(title)).accessibilityAddTraits(on ? .isSelected:[])
    }
}
private struct SideRow<Art:View>:View {
    let title:String,detail:String,on:Bool,playing:Bool,slim:Bool,still:Bool
    let act:()->Void,play:(()->Void)?
    var spot:(Carry,String,Bool)?   // where songs can be dropped: see DropSpot
    @ViewBuilder let art:Art
    @State private var over=false
    var body:some View {
        // The first click of two opens the page, the second plays it.
        Button{if let play,clicks()==2 {play()} else {act()}}label:{
            HStack(spacing:12){
                art.clipShape(RoundedRectangle(cornerRadius:6))
                HStack(spacing:6){
                    VStack(alignment:.leading,spacing:3){
                        Text(title).font(.system(size:14,weight:.medium)).foregroundStyle(playing ? Ink.accent:Ink.text)
                        Text(detail).font(.system(size:12.5)).foregroundStyle(Ink.second)
                    }.lineLimit(1)
                    Spacer(minLength:0)
                    if playing {Image(systemName:"speaker.wave.2.fill").font(.system(size:12)).foregroundStyle(Ink.accent)}
                }.opacity(slim ? 0:1).animation(still ? nil:fade,value:slim)
            }.padding(.horizontal,8).frame(minWidth:0,maxWidth:.infinity,alignment:.leading).frame(height:60).clipped().contentShape(Rectangle())
            .background(on ? Ink.surface:Ink.hover.opacity(over ? 0.6:0),in:RoundedRectangle(cornerRadius:6))
        }.buttonStyle(.plain)
        .overlay{if let spot {DropSpot(c:spot.0,id:spot.1,takes:spot.2)}}
        .overlay(alignment:.leading){
            if over && !slim,let play {PlayDot(size:28,act:play).padding(.leading,16)}
            else if slim && playing {Capsule().fill(Ink.accent).frame(width:3,height:20)}   // the green name is hidden
        }
        .onHover{over=$0}.animation(still ? nil:quick,value:over).help(slim ? title:"")
        .accessibilityElement(children:.ignore).accessibilityLabel(title+", "+detail.replacingOccurrences(of:" •",with:",")).accessibilityValue(playing ? "Now playing":"")
        .accessibilityAddTraits(on ? [.isButton,.isSelected]:.isButton).accessibilityAction(.default,act)
        .accessibilityActions{if let play {Button("Play",action:play)}}
    }
}
/// The rows. Compared before they are gone through, since the window redraws for many other reasons.
struct LibraryRows:View,Equatable {
    let p:Player
    @ObservedObject var library:Library
    static var built=0   // for the tests
    let spot:String,source:String,slim:Bool,still:Bool,open:(String,Song?)->Void
    nonisolated static func ==(a:Self,b:Self)->Bool {a.spot==b.spot && a.source==b.source && a.slim==b.slim && a.still==b.still}
    var body:some View {
        let kind=["albums":"album","shows":"show"][library.filter] ?? "playlist",rows=library.order.rows(library.filter)
        ScrollView(showsIndicators:false){
            LazyVStack(spacing:0){
                if kind=="playlist" {
                    SideRow(title:tr("Liked Songs"),detail:tr("Playlist"),on:spot=="liked",playing:source=="liked",slim:slim,still:still,act:{open("liked",nil)},play:{p.playLiked()},spot:(p.carry,"liked",true)){LikedCover(size:44)}
                    SideRow(title:tr("Recently played"),detail:tr("History"),on:spot=="recent",playing:source=="recent",slim:slim,still:still,act:{open("recent",nil)},play:nil){
                        Image(systemName:"clock").font(.system(size:18,weight:.medium)).foregroundStyle(Ink.text).frame(width:44,height:44).background(Ink.active)
                    }
                    SideRow(title:tr("Local files"),detail:tr("On this Mac"),on:spot.hasPrefix("file"),playing:source.hasPrefix("file"),slim:slim,still:still,act:{open("files",nil)},play:nil){
                        Image(systemName:"folder").font(.system(size:18,weight:.medium)).foregroundStyle(Ink.text).frame(width:44,height:44).background(Ink.active)
                    }
                }
                ForEach(rows,id:\.key){s in
                    let id=kind+":"+s.key,_=Self.built+=1
                    let play={if kind=="show" {p.playShow(s.key)} else {p.send("list",(kind=="album" ? "album:":"")+s.key)}}
                    SideRow(title:s.title,detail:tr(place(kind).title)+(s.artist.isEmpty ? "":" • "+s.artist),on:spot==id,playing:source==id,slim:slim,still:still,act:{open(kind,s)},play:play,spot:(p.carry,id,kind=="playlist" && s.own)){Cover(song:s,size:44,radius:6)}
                        .contextMenu{Button("Play",action:play);ListMenu(p:p,s:s);GoTo(p:p,s:s)}
                        .modifier(Lift(p:p,load:{.side(s)},always:true))
                        .accessibilityActions{ListMenu(p:p,s:s);Button("Move up"){library.order.step(s,-1)};Button("Move down"){library.order.step(s,1)}}
                        .onAppear{if s.key==rows.last?.key {library.reachedEnd()}}
                }
                if library.loading && rows.isEmpty {Waiting().padding(.top,12)}
                else if !slim && !library.failed.isEmpty {
                    VStack(alignment:.leading,spacing:6){
                        Text(tr(library.failed)).foregroundStyle(Ink.second).fixedSize(horizontal:false,vertical:true)
                        Button("Try again"){library.load(force:true)}.buttonStyle(.plain).foregroundStyle(Ink.accent)
                    }.font(.system(size:13)).frame(maxWidth:.infinity,alignment:.leading).padding(8)
                }
                else if !slim && rows.isEmpty {
                    Text(tr(["album":"No saved albums yet","show":"No podcasts yet"][kind] ?? (library.order.mine && library.rows["lists"]?.isEmpty==false ? "No playlists by you":"No playlists yet"))).font(.system(size:13)).foregroundStyle(Ink.second).frame(maxWidth:.infinity,alignment:.leading).padding(8)
                }
            }
        }
    }
}
/// Home, Search and the library. Compared first, like the rows: a new song or a key in the search field changes nothing here.
struct LibrarySide:View,Equatable {
    let p:Player
    @ObservedObject var library:Library
    static var drawn=0   // for the tests
    let spot:String,source:String,slim:Bool,still:Bool,search:()->Void,open:(String,Song?)->Void
    nonisolated static func ==(a:Self,b:Self)->Bool {a.spot==b.spot && a.source==b.source && a.slim==b.slim && a.still==b.still}
    var body:some View {
        let _=Self.drawn+=1
        VStack(alignment:.leading,spacing:0){
            NavRow(title:"Home",symbol:"house",on:spot=="home",slim:slim,still:still){open("home",nil)}
            NavRow(title:"Search",symbol:"magnifyingglass",on:spot=="search",slim:slim,still:still,act:search)
            Ink.outline.frame(height:1).padding(.horizontal,4).padding(.vertical,10)
            if !slim {
                VStack(alignment:.leading,spacing:10){
                    HStack(spacing:9){
                        Image(systemName:"books.vertical").font(.system(size:16,weight:.medium)).foregroundStyle(Ink.second).accessibilityHidden(true)
                        NameLink(text:tr("Library"),hint:["albums":"Show all albums","shows":"Show all podcasts"][library.filter] ?? "Show all playlists"){open(library.filter,nil)}
                            .font(.system(size:15,weight:.bold)).foregroundStyle(Ink.text)
                        Spacer(minLength:0)
                        SideOrderMenu(library:library)
                    }.padding(.leading,8).frame(width:sideWidth-16)
                    LibraryFilters(library:library).padding(.leading,8)
                }.padding(.bottom,10).fixedSize().transition(.opacity)
            }
            LibraryRows(p:p,library:library,spot:spot,source:source,slim:slim,still:still,open:open).equatable()
        }
        .task{   // the window is up, and the page it opened on goes first
            guard !p.mock else{return}
            try? await Task.sleep(for:.milliseconds(400));library.load()
        }
    }
}
/// Playlists, Albums, Podcasts: smaller where the three words are long.
struct LibraryFilters:View {
    @ObservedObject var library:Library
    func chips(_ tight:Bool)->some View {
        HStack(spacing:tight ? 2:5){ForEach([("lists","Playlists"),("albums","Albums"),("shows","Podcasts")],id:\.0){id,title in Chip(title:title,on:library.filter==id,inset:tight ? 5:8,tight:tight){library.filter=id}}}.fixedSize()
    }
    var body:some View {ViewThatFits(in:.horizontal){chips(false);chips(true)}.frame(maxWidth:216,alignment:.leading)}
}
