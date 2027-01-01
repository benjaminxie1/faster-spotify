// What a playlist page offers beyond its songs follows Spotifast's behaviour (docs/_guide/using-spotifast.md), MIT, see THIRD_PARTY.md.
import SwiftUI
import AppKit

// MARK: Descriptions
/// Spotify writes descriptions with HTML entities and, in its own playlists, links.
enum Blurb {
    static func plain(_ s:String)->String {
        guard s.contains("&") else{return s}
        var out="",rest=s[...]
        let names=["amp":"&","lt":"<","gt":">","quot":"\"","apos":"'","nbsp":" "]
        while let a=rest.firstIndex(of:"&") {
            out+=rest[..<a];rest=rest[a...]
            guard let end=rest.prefix(10).firstIndex(of:";") else{out.append("&");rest=rest.dropFirst();continue}
            let n=rest[rest.index(after:a)..<end].lowercased()
            let code=n.hasPrefix("#x") ? UInt32(n.dropFirst(2),radix:16):n.hasPrefix("#") ? UInt32(n.dropFirst()):nil
            guard let text=names[n] ?? code.flatMap(UnicodeScalar.init).map({String(Character($0))}) else{out.append("&");rest=rest.dropFirst();continue}
            out+=text;rest=rest[rest.index(after:end)...]
        }
        return out+rest
    }
    /// Where a link may lead: a Spotify page, or a page on the web. Anything else stays plain text.
    static func safe(_ s:String)->URL? {
        if let l=SongLink(s) {return URL(string:l.address)}
        guard let u=URL(string:s),["https","http"].contains(u.scheme?.lowercased() ?? ""),u.host?.isEmpty==false,u.user==nil else{return nil}
        return u
    }
    static let finder=try? NSDataDetector(types:NSTextCheckingResult.CheckingType.link.rawValue)
    static func text(_ html:String)->AttributedString {
        var out=AttributedString(),link:URL?,rest=html[...]
        func add(_ s:Substring){
            let words=plain(String(s));var part=AttributedString(words)
            func mark(_ r:Range<AttributedString.Index>,_ u:URL){part[r].link=u;part[r].foregroundColor=Ink.accent}
            if let link {mark(part.startIndex..<part.endIndex,link)}
            else {
                for m in finder?.matches(in:words,range:NSRange(words.startIndex...,in:words)) ?? [] {
                    if let u=m.url,u.scheme != "mailto",let to=safe(u.absoluteString),let r=Range(m.range,in:words),let a=Range(r,in:part) {mark(a,to)}
                }
            }
            out+=part
        }
        while let a=rest.firstIndex(of:"<") {
            guard let b=rest[a...].firstIndex(of:">"),let first=rest[rest.index(after:a)...].first,first.isLetter || first=="/" else{add(rest[...a]);rest=rest[rest.index(after:a)...];continue}
            add(rest[..<a])
            let tag=String(rest[rest.index(after:a)..<b]),low=tag.lowercased()
            if low=="/a" {link=nil}
            else if low.first=="a",low.dropFirst().first?.isWhitespace==true,let r=tag.range(of:"href=",options:.caseInsensitive) {
                let v=tag[r.upperBound...],q=v.first
                let to=q=="\"" || q=="'" ? v.dropFirst().prefix{$0 != q}:v.prefix{$0 != " "}
                link=safe(plain(String(to)))
            }else if low.hasPrefix("br") || low=="/p" {out+=AttributedString(" ")}
            rest=rest[rest.index(after:b)...]
        }
        add(rest);return out
    }
}
extension Player {
    /// A link in a description: Spotify's open here, others in the browser.
    func openLink(_ u:URL){
        guard let to=Blurb.safe(u.absoluteString) else{return}
        guard let l=SongLink(to.absoluteString) else{web.openPage(to);return}
        if l.kind=="track" {search(l.address);load()} else {_=follow(l.address)}
    }

    // MARK: A playlist's own page
    /// The newest details, then the songs again. What is on screen stays until both are there.
    func refreshPage(){
        guard ready,section=="playlist",let list=playlist,edit?.midway != true else{return}
        let mine=opened
        say("Refreshing…")
        helper("about",list.key){[weak self] r in
            guard let self,mine==self.opened,self.playlist?.key==list.key else{return}
            if let err=r["error"] as? String {self.say(err);return}
            if let new=(r["data"] as? Object).flatMap(Song.init) {self.playlist=new}
            self.forget("playlist:\(list.key):");self.order.doubt("playlist:"+list.key)
            self.message=self.pageError;self.load(select:self.selected,quiet:true)
        }
    }
    /// nil when it can't be known or changed: an own playlist would be deleted, not unfollowed.
    func follows(_ s:Song)->Bool? {
        guard canEdit,s.kind=="playlist",!s.mine,let all=library.rows["lists"],!all.isEmpty else{return nil}
        return all.contains{$0.key==s.key}
    }
    func follow(_ s:Song,_ on:Bool){
        guard follows(s)==(!on) else{return}
        let was=library.rows["lists"]!
        library.rows["lists"]=on ? [s]+was:was.filter{$0.key != s.key}
        objectWillChange.send()
        helper(on ? "follow":"unfollow",s.key){[weak self] r in
            guard let self else{return}
            if let err=r["error"] as? String {self.library.rows["lists"]=was;self.objectWillChange.send();self.say(err);return}
            self.forget("lists:")
            let name=tr("“%@”",s.title)
            if on {self.say(tr("Added %@ to your library",name),for:2.5)} else {self.edit?.offer(tr("Removed %@ from your library",name)){[weak self] in self?.follow(s,true)}}
        }
    }
    /// Name, description and who can see it. Only what changed is sent; all of it comes back when Spotify refuses.
    func change(_ s:Song,name:String,detail:String,visible:Bool?){
        guard let e=edit else{return}
        let name=name.trimmingCharacters(in:.whitespacesAndNewlines),detail=detail.split(whereSeparator:\.isNewline).joined(separator:" ").trimmingCharacters(in:.whitespaces)
        var new=Object()
        if !name.isEmpty && name != s.title {new["name"]=name}
        if detail != Blurb.plain(s.detail) {new["description"]=detail}
        if let visible,visible != s.visible {new["public"]=visible}
        guard !new.isEmpty,let d=try? JSONSerialization.data(withJSONObject:new) else{return}
        func show(_ title:String,_ detail:String,_ visible:Bool?){e.update(s.key){$0.title=title;$0.detail=detail;$0.visible=visible};objectWillChange.send()}
        show(new["name"]==nil ? s.title:name,new["description"]==nil ? s.detail:detail,new["public"]==nil ? s.visible:visible)
        e.batches+=1
        helper("plEdit",s.key+":"+String(decoding:d,as:UTF8.self)){[weak self] r in
            e.batches-=1
            guard let self else{return}
            if let err=r["error"] as? String {show(s.title,s.detail,s.visible);self.say(err);return}
            self.forget("lists:");self.say("Saved",for:2.5)
        }
    }

    // MARK: Copying words
    func copyWords(_ text:String){clipboard.clearContents();clipboard.setString(text,forType:.string);say("Copied",for:2.5)}
}
enum CopyWords {
    static let all:[(title:String,menu:String,text:(Song)->String)]=[
        ("Title","Title",{$0.title}),("Artists","Artists",{$0.artist}),("Artist and title","Artist and Title",{[$0.artist,$0.title].filter{!$0.isEmpty}.joined(separator:" - ")})]
}
struct CopyDetails:View {
    let p:Player,s:Song
    var body:some View {
        if s.kind=="track" || s.kind=="file" {
            Menu("Copy details"){ForEach(CopyWords.all,id:\.title){w in Button(tr(w.title)){p.copyWords(w.text(s))}}}
        }
    }
}
/// What can be done with a playlist as a whole: on its page, and for its row in the sidebar.
struct ListMenu:View {
    let p:Player,s:Song
    var page=false
    var body:some View {
        if s.mine && p.canEdit {Button("Edit details…"){p.editing=s}}
        if page {Button("Refresh"){p.refreshPage()}}
        if let on=p.follows(s) {Button(on ? "Remove from library":"Add to library"){p.follow(s,!on)}}
        let pinned=p.library.order.pinned(s)
        if p.library.rows[SideOrder.op(s)]?.contains(where:{$0.key==s.key})==true {Button(pinned ? "Unpin":"Pin to top"){p.library.order.pin(s,!pinned)}}
        if page {CopyLink(p:p,s:s)}
    }
}
struct ListMore:View {
    let p:Player,s:Song
    var body:some View {
        Menu{ListMenu(p:p,s:s,page:true)}label:{Image(systemName:"ellipsis").font(.system(size:17,weight:.medium)).foregroundStyle(soft).frame(width:30,height:30).contentShape(Rectangle())}
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().help("More for this playlist").accessibilityLabel("More for this playlist")
    }
}
struct EditDetails:View {
    let p:Player,s:Song
    @State private var name=""
    @State private var detail=""
    @State private var visible=false
    static let most=300   // characters Spotify takes
    var empty:Bool {name.trimmingCharacters(in:.whitespaces).isEmpty || detail.count>Self.most}
    func save(){guard !empty else{return};p.editing=nil;p.change(s,name:name,detail:detail,visible:visible==(s.visible ?? false) ? nil:visible)}
    var body:some View {
        VStack(alignment:.leading,spacing:12){
            Text("Edit playlist").font(.system(size:18,weight:.bold)).foregroundStyle(Ink.text).accessibilityAddTraits(.isHeader)
            TextField("Name",text:$name,prompt:Text("Name").foregroundStyle(soft)).field().onSubmit(save)
            TextField("Description",text:$detail,prompt:Text("Description").foregroundStyle(soft),axis:.vertical).textFieldStyle(.plain).font(.system(size:14)).lineLimit(3...5)
                .padding(.horizontal,12).padding(.vertical,10).background(Ink.surface,in:RoundedRectangle(cornerRadius:8)).overlay{RoundedRectangle(cornerRadius:8).stroke(Ink.outline)}
            Text(tr("%lld of %lld characters",detail.count,Self.most)).font(Face.small).monospacedDigit().foregroundStyle(detail.count>Self.most ? Ink.danger:soft)
            Toggle("Public: others can find it and see it on your profile",isOn:$visible).font(Face.second).foregroundStyle(Ink.text)
            HStack(spacing:8){
                Spacer()
                Chip(title:"Cancel",on:false){p.editing=nil}.keyboardShortcut(.cancelAction)
                Chip(title:"Save",on:true,act:save).keyboardShortcut("s").disabled(empty).opacity(empty ? 0.5:1)
            }
        }.padding(24).frame(width:400).background(panel).tinted().onAppear{name=s.title;detail=Blurb.plain(s.detail);visible=s.visible ?? false}
    }
}

// MARK: Dates
extension Song {
    /// "2026" from the day, month or year Spotify knows.
    var year:String {String(date.prefix(4))}
    private static func format(_ n:Int)->DateFormatter {let d=DateFormatter();d.locale=Locale(identifier:"en_US_POSIX");d.timeZone=TimeZone(secondsFromGMT:0);d.dateFormat=String("yyyy-MM-dd".prefix(n));d.isLenient=false;return d}
    /// "Oct 5, 2026", or as much of it as Spotify knows.
    var released:String {
        var style=Date.FormatStyle(timeZone:TimeZone(secondsFromGMT:0)!)
        if date.count==10,let d=Self.format(10).date(from:date) {style=style.year().month(.abbreviated).day();return d.formatted(style)}
        if date.count==7,let d=Self.format(7).date(from:date) {style=style.year().month(.abbreviated);return d.formatted(style)}
        return year
    }
}

// MARK: The cover, large
struct CoverTouch:ViewModifier {
    let p:Player?,s:Song?
    func body(content:Content)->some View {
        if let p,let s,s.cover != nil {
            Button{p.bigCover=s}label:{content.contentShape(Rectangle())}.buttonStyle(.plain).help("Show the cover large").accessibilityLabel("Show the cover large").carried(p,s)
        }else{content}
    }
}
struct BigCover:View {
    let p:Player,s:Song
    var body:some View {
        GeometryReader{g in
            let side=max(200,min(640,min(g.size.width,g.size.height)-96))
            ZStack{
                Color.black.opacity(0.72)
                Cover(song:s,size:side,radius:8).shadow(color:.black.opacity(0.6),radius:24,y:8)
            }.contentShape(Rectangle()).onTapGesture{p.bigCover=nil}
        }.accessibilityElement(children:.ignore).accessibilityLabel(tr("Cover of %@",s.title)).accessibilityAddTraits([.isButton,.isModal]).accessibilityHint("Closes the cover").accessibilityAction{p.bigCover=nil}
    }
}
/// What these parts put over the window: questions, the large cover and what is being dragged.
struct ListSheets:ViewModifier {
    @ObservedObject var p:Player
    func body(content:Content)->some View {
        content
            .background{Color.clear.sheet(isPresented:Binding(get:{p.editing != nil},set:{if !$0 {p.editing=nil}})){if let s=p.editing {EditDetails(p:p,s:s)}}}
            .background{Color.clear.sheet(isPresented:Binding(get:{p.picks.ask != nil},set:{if !$0 {p.picks.ask=nil}})){if let a=p.picks.ask {AskAdd(p:p,a:a)}}}
            .overlay{CarryTag(c:p.carry).ignoresSafeArea()}
            .overlay{if let s=p.bigCover {BigCover(p:p,s:s).ignoresSafeArea()}}
    }
}
