import SwiftUI
import AppKit
import Combine
// Lyrics for the playing song, from lrclib.net. Off until the listener turns it on.
// To leave it out of a build, delete this file, LyricsShelf.swift, FullLyrics.swift, LyricsTest.swift and the `extras` line in ui.sh.

/// Timed lyrics in LRC form: "[01:02.50]text", several stamps allowed on one line.
struct LRC {
    struct Line:Equatable {let at:Double;var text:String}   // empty text: a break in the singing
    static func parse(_ raw:String)->[Line] {
        var shift=0.0,found=[Line]()
        for one in raw.split(whereSeparator:\.isNewline) {
            var rest=one.drop{$0.isWhitespace || $0=="\u{FEFF}"},times=[Double]()
            while rest.first=="[",let end=rest.firstIndex(of:"]") {
                let tag=rest[rest.index(after:rest.startIndex)..<end]
                if let t=time(tag) {times.append(t)}
                else if times.isEmpty,tag.lowercased().hasPrefix("offset:"),let ms=Double(tag.dropFirst(7).trimmingCharacters(in:.whitespaces)),abs(ms)<600_000 {shift=ms/1000}
                else {break}   // a name tag, or words in brackets
                rest=rest[rest.index(after:end)...].drop{$0.isWhitespace}
            }
            let text=rest.replacing(#/<\d+:\d+(?:[.:]\d+)?>/#,with:"").trimmingCharacters(in:.whitespaces)   // stamps for single words
            for t in times {found.append(Line(at:t,text:text))}
        }
        // A positive offset shows the words sooner. Lines with one time, such as a translation, are shown together.
        var lines=[Line]()
        for (_,l) in found.enumerated().sorted(by:{($0.element.at,$0.offset)<($1.element.at,$1.offset)}) {
            let at=max(0,l.at-shift)
            if let last=lines.last,last.at==at {if !l.text.isEmpty {lines[lines.count-1].text+=(last.text.isEmpty ? "":"\n")+l.text}}
            else if l.text.isEmpty,lines.last?.text.isEmpty==true {continue}
            else {lines.append(Line(at:at,text:l.text))}
        }
        return lines.contains{!$0.text.isEmpty} ? lines:[]
    }
    private static func time(_ s:Substring)->Double? {
        guard let m=s.wholeMatch(of:#/\s*(\d{1,3}):([0-5]?\d)(?:[.:](\d{1,3}))?\s*/#) else{return nil}
        return Double(m.1)!*60+Double(m.2)!+(m.3.flatMap{Double("0."+$0)} ?? 0)
    }
}
final class Lyrics:ObservableObject {
    enum Page:Equatable {case off,idle,podcast,loading,wait,synced([LRC.Line]),plain([String]),instrumental,missing,failed(String)}
    @Published private(set) var page=Page.idle
    @Published private(set) var current:Int?       // the line being sung
    @Published var following=true                  // false once the listener scrolls away
    @Published private(set) var on:Bool
    let p:Player
    private let defaults:UserDefaults?
    var base=URL(string:hidden ? "http://127.0.0.1:9":"https://lrclib.net")!   // a test can never reach the real one
    var seen={hidden || delegate.w.occlusionState.contains(.visible)}
    /// Runs something later and gives back how to cancel it.
    var later:(Double,@escaping ()->Void)->()->Void={s,f in
        let t=Timer(timeInterval:s,repeats:false){_ in f()};t.tolerance=min(0.03,s/10);RunLoop.main.add(t,forMode:.common);return {t.invalidate()}
    }
    var gap=0.5                                    // seconds between requests, so skipping through songs stays polite
    let shelf:LyricsShelf                          // those kept on this Mac
    @Published private(set) var keeps:Bool
    private var saved=[(key:String,page:Page)]()   // the last 20 songs, newest last
    private var song:Song?,failed:String?          // the key of a song that is not tried again by itself
    private var task:URLSessionDataTask?,ask=0
    private var next=0.0,blocked=false             // no request before `next`; blocked: because the server said so
    private var cancelLine:(()->Void)?,cancelAsk:(()->Void)?
    private var open=false,watch=Set<AnyCancellable>(),panel:AnyCancellable?
    private lazy var session:URLSession={
        let c=URLSessionConfiguration.ephemeral;c.urlCache=nil;c.httpCookieStorage=nil;c.timeoutIntervalForRequest=12;c.httpMaximumConnectionsPerHost=1
        // The app's name and version, and one fixed language, so nothing tells listeners apart.
        c.httpAdditionalHeaders=["User-Agent":"Faster Spotify/"+(Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "0"),"Accept-Language":"en"]
        return URLSession(configuration:c)
    }()
    /// The words that fill the window need them too, see FullLyrics.swift.
    var big=false {didSet{if big != oldValue {show(big || p.showLyrics)}}}
    init(_ p:Player,defaults:UserDefaults?=nil,shelf:LyricsShelf=LyricsShelf(LyricsShelf.place)){
        self.p=p;self.defaults=defaults;self.shelf=shelf;on=defaults?.bool(forKey:"lyrics") ?? false
        keeps=defaults?.bool(forKey:"lyricsKeep") ?? false   // off for those who said yes before the question spoke of keeping them
        panel=p.$showLyrics.removeDuplicates().sink{[weak self] in if let self {self.show($0 || self.big)}}
    }
    static let keepNote="Lyrics you have seen are kept on this Mac, up to %@."
    static func size(_ n:Int)->String {ByteCountFormatter.string(fromByteCount:Int64(n),countStyle:.file)}
    func keep(_ on:Bool){keeps=on;defaults?.set(on,forKey:"lyricsKeep");if !on {shelf.clear()}}
    /// What is in memory too, so clearing means clearing.
    func forget(){saved=[]}
    func turn(_ on:Bool){
        self.on=on;defaults?.set(on,forKey:"lyrics")
        if on && defaults != nil && defaults!.object(forKey:"lyricsKeep")==nil {keep(true)}   // the question says so
        if !on {halt();saved=[];failed=nil}
        sync()
    }
    private func show(_ on:Bool){
        guard on != open else{return}
        open=on;watch=[]
        guard on else{halt();return}
        // Published values are sent before they are stored, so look one turn later.
        p.$now.map{_ in}.merge(with:p.$playing.map{_ in},p.clock.moved).receive(on:DispatchQueue.main).sink{[weak self] in self?.sync()}.store(in:&watch)
        NotificationCenter.default.publisher(for:NSWindow.didChangeOcclusionStateNotification).sink{[weak self] _ in self?.sync()}.store(in:&watch)
        following=true;failed=nil;sync()
    }
    private func halt(){
        cancelLine?();cancelLine=nil;cancelAsk?();cancelAsk=nil
        ask+=1;task?.cancel();task=nil
    }
    private func put(_ new:Page){if page != new {page=new}}

    // MARK: what to show
    /// Looks at the player again: which song, and where in it. Safe to call at any time.
    func sync(){
        guard open else{return}
        guard on else{put(.off);return}
        if song?.key != p.now?.key {halt();failed=nil;current=nil;following=true}
        song=p.now
        guard let song else{put(.idle);return}
        guard song.kind != "episode" else{put(.podcast);return}
        if song.artist.isEmpty || song.bare {put(.missing);return}   // a file without tags: its name alone finds nothing, and is nobody's business
        guard seen() else{halt();return}   // behind other windows: no timers, no requests
        if let i=saved.firstIndex(where:{$0.key==song.key}) {
            let hit=saved.remove(at:i);saved.append(hit);put(hit.page);follow()
        }else if task==nil,cancelAsk==nil,keeps,let o=shelf.read(song.key) {
            remember(song,Self.read(o));put(saved.last!.page);follow()
        }else if failed != song.key && task==nil && cancelAsk==nil {request(song)}
    }
    /// Finds the line for this moment and sleeps until the next one.
    private func follow(){
        cancelLine?();cancelLine=nil
        guard case .synced(let lines)=page else{return}
        let at=p.clock.place(p.playing)+0.005   // a timer may be a hair early
        let i=lines.lastIndex{$0.at<=at}
        if current != i {current=i}
        let n=(i ?? -1)+1
        if p.playing && n<lines.count {cancelLine=later(lines[n].at-at+0.005){[weak self] in self?.cancelLine=nil;self?.sync()}}
    }
    func seek(_ i:Int){
        guard case .synced(let lines)=page,lines.indices.contains(i) else{return}
        following=true;p.clock.set(lines[i].at);p.send("seek",String(Int((lines[i].at*1000).rounded(.up))))
    }
    func retry(){failed=nil;sync()}
    /// What to say when there are no words, and on the button under it.
    var said:(text:String,button:String?) {
        switch page {
        case .off:(tr("Lyrics come from lrclib.net, which gets each song’s title, artist, album and length.")+" "+tr(Self.keepNote,Self.size(shelf.most)),"Turn on lyrics")
        case .idle:("Play a song to see its lyrics.",nil)
        case .podcast:("No lyrics for podcasts.",nil)
        case .wait:("lrclib.net is busy. Lyrics will load in a moment.",nil)
        case .instrumental:("This song is instrumental.",nil)
        case .missing:("No lyrics found for this song.",nil)
        case .failed(let why):(why,"Try again")
        case .loading,.synced,.plain:("",nil)
        }
    }
    func answer(){if page == .off {turn(true)} else {retry()}}

    // MARK: lrclib.net
    private func request(_ s:Song,search:Bool=false){
        let wait=next-p.clock.time()
        if wait>0 {
            put(blocked ? .wait:.loading)
            cancelAsk=later(wait){[weak self] in self?.cancelAsk=nil;self?.request(s,search:search)};return
        }
        blocked=false;put(.loading);ask+=1
        let mine=ask
        var c=URLComponents(url:base.appendingPathComponent(search ? "api/search":"api/get"),resolvingAgainstBaseURL:false)!
        var q=["track_name":search ? Self.plain(s.title):s.title,"artist_name":s.lead]
        if !search {
            if !s.album.isEmpty {q["album_name"]=s.album}
            if (1...3600).contains(s.seconds) {q["duration"]=String(s.seconds)}
        }
        c.queryItems=q.sorted{$0.key<$1.key}.map{URLQueryItem(name:$0.key,value:$0.value)}
        c.percentEncodedQuery=c.percentEncodedQuery?.replacingOccurrences(of:"+",with:"%2B")   // servers read a bare + as a space
        next=p.clock.time()+gap
        task=session.dataTask(with:c.url!){[weak self] data,reply,_ in DispatchQueue.main.async{
            guard let self,mine==self.ask else{return}   // for a song that is over
            self.task=nil;self.next=self.p.clock.time()+self.gap
            let http=reply as? HTTPURLResponse,json=data.flatMap{try? JSONSerialization.jsonObject(with:$0)}
            switch http?.statusCode {
            case 200 where search:if let list=json as? [Object] {let o=Self.best(list,s);self.keep(s,o.map(Self.read) ?? .missing,o);return}
            case 200:if let one=json as? Object {self.keep(s,Self.read(one),one);return}
            case 404:
                if search {self.keep(s,.missing)} else {self.request(s,search:true)}
                return
            case 429,503:
                // As long as the server asks, and a little more, so that waiting apps do not all return at once.
                let told=http?.value(forHTTPHeaderField:"Retry-After").flatMap(Double.init) ?? 60
                self.next=self.p.clock.time()+max(1,told)*Double.random(in:1.02...1.3);self.blocked=true
                self.request(s,search:search);return
            default:break
            }
            self.failed=s.key;self.put(.failed(http==nil ? "Can’t reach lrclib.net. Check your connection.":"Lyrics aren’t available right now."))
        }}
        task?.resume()
    }
    private func remember(_ s:Song,_ page:Page){saved.append((s.key,page));if saved.count>20 {saved.removeFirst()}}
    private func keep(_ s:Song,_ page:Page,_ found:Object?=nil){
        remember(s,page);if keeps,page != .missing,let found {shelf.keep(s.key,found)}
        sync()
    }
    private static func read(_ o:Object)->Page {
        if o["instrumental"] as? Bool==true {return .instrumental}
        let timed=LRC.parse(o["syncedLyrics"] as? String ?? "")
        if !timed.isEmpty {return .synced(timed)}
        let text=(o["plainLyrics"] as? String ?? "").trimmingCharacters(in:.whitespacesAndNewlines)
        return text.isEmpty ? .missing:.plain(text.split(omittingEmptySubsequences:false,whereSeparator:\.isNewline).map{$0.trimmingCharacters(in:.whitespaces)})
    }
    /// The same song in another spelling: same title and artist, and a length within 3 seconds. Timed lyrics first.
    static func best(_ list:[Object],_ s:Song)->Object? {
        func off(_ o:Object)->Double {abs(((o["duration"] as? NSNumber)?.doubleValue ?? -99)-Double(s.seconds))}
        func rank(_ o:Object)->Double {off(o)+(o["syncedLyrics"] is String ? 0:10)}
        return list.filter{off($0)<=3 && same($0["trackName"],s.title) && same($0["artistName"],s.lead)}.min{rank($0)<rank($1)}
    }
    private static func same(_ a:Any?,_ b:String)->Bool {
        func bare(_ s:String)->String {
            let s=plain(s).folding(options:[.caseInsensitive,.diacriticInsensitive,.widthInsensitive],locale:nil),letters=s.filter{$0.isLetter || $0.isNumber}
            return letters.isEmpty ? s:letters
        }
        return (a as? String).map{bare($0)==bare(b)} ?? false
    }
    /// Without "feat. …" and "2011 Remaster". "Live" and "Remix" stay: those are other recordings.
    static func plain(_ title:String)->String {
        let t=title.replacing(#/(?i)\s*[(\[](?:feat\.?|ft\.?|featuring|with)\s[^)\]]*[)\]]/#,with:"")
            .replacing(#/(?i)\s*(?:-\s+|[(\[])(?:\d{4}\s+)?(?:digital(?:ly)?\s+)?remaster(?:ed)?(?:\s+version)?(?:\s+\d{4})?[)\]]?\s*$/#,with:"")
        return t.isEmpty ? title:t
    }
}
let lyrics=Lyrics(player,defaults:player.mock ? nil:.standard)   // made on first use

extension Delegate {@objc func toggleLyrics(){if !repeating {player.showLyrics.toggle()}}}

/// Tells when the listener scrolls, by wheel, trackpad or scroll bar. Scrolling by the app itself does not count.
struct Scrolled:NSViewRepresentable {
    let act:()->Void
    final class Spot:NSView {
        var act:(()->Void)?
        override func viewDidMoveToWindow(){
            NotificationCenter.default.removeObserver(self)
            guard window != nil,let s=enclosingScrollView else{return}
            for n in [NSScrollView.willStartLiveScrollNotification,NSScrollView.didLiveScrollNotification] {NotificationCenter.default.addObserver(self,selector:#selector(moved),name:n,object:s)}
        }
        @objc func moved(){act?()}
    }
    func makeNSView(context:Context)->Spot {let v=Spot();v.act=act;return v}
    func updateNSView(_ v:Spot,context:Context){v.act=act}
}
private struct LyricsLine:View,Equatable {
    let l:Lyrics
    let i:Int,text:String,now:Bool,still:Bool
    nonisolated static func ==(a:Self,b:Self)->Bool {a.i==b.i && a.text==b.text && a.now==b.now && a.still==b.still}
    var body:some View {
        Button{l.seek(i)}label:{
            Text(text.isEmpty ? "♪":text).font(.system(size:17,weight:.bold)).foregroundStyle(now ? Ink.text:Ink.faint)
                .multilineTextAlignment(.leading).fixedSize(horizontal:false,vertical:true)
                .frame(maxWidth:.infinity,alignment:.leading).padding(.vertical,6).contentShape(Rectangle())
                .animation(still ? nil:fade,value:now)
        }.buttonStyle(.plain).accessibilityLabel(text.isEmpty ? tr("Music"):text).accessibilityHint("Plays from this line")
        .accessibilityAddTraits(now ? .isSelected:[])
    }
}
struct LyricsPane:View {
    @ObservedObject var l:Lyrics
    @Environment(\.accessibilityReduceMotion) var still
    func note(_ text:String,_ button:String?=nil,_ act:@escaping ()->Void={})->some View {
        VStack(alignment:.leading,spacing:14){
            Text(tr(text)).foregroundStyle(soft).fixedSize(horizontal:false,vertical:true)
            if let button {Button(action:act){Text(tr(button)).fontWeight(.semibold).foregroundStyle(Ink.onAccent).padding(.horizontal,14).padding(.vertical,7).background(accent,in:Capsule())}.buttonStyle(.plain)}
            Spacer()
        }.frame(maxWidth:.infinity,alignment:.leading)
    }
    func timed(_ lines:[LRC.Line])->some View {
        ScrollViewReader{reader in
            let go={(glides:Bool) in
                guard l.following else{return}
                withAnimation(still || !glides ? nil:.easeInOut(duration:0.4)){reader.scrollTo(l.current ?? 0,anchor:UnitPoint(x:0.5,y:l.current==nil ? 0:0.35))}
            }
            ScrollView{
                VStack(alignment:.leading,spacing:0){
                    ForEach(lines.indices,id:\.self){i in LyricsLine(l:l,i:i,text:lines[i].text,now:i==l.current,still:still).equatable().id(i)}
                }.padding(.bottom,40).background{Scrolled{if l.following {l.following=false}}}
            }.scrollIndicators(.never)
            .onAppear{DispatchQueue.main.async{go(false)}}
            .onChange(of:l.current){go(true)}
            .onChange(of:l.following){go(true)}
            .overlay(alignment:.bottom){
                if !l.following {
                    Button{l.following=true}label:{Text("Back to current line").font(.system(size:12,weight:.semibold)).padding(.horizontal,13).padding(.vertical,8).foregroundStyle(Ink.window).background(Ink.text,in:Capsule())}
                        .buttonStyle(.plain).padding(.bottom,8).transition(.opacity)
                }
            }.animation(still ? nil:fade,value:l.following)
        }.id(lines.map{$0.text})   // a new song gets a new list
    }
    @ViewBuilder var content:some View {
        switch l.page {
        case .loading:Waiting().frame(maxWidth:.infinity,maxHeight:.infinity)
        case .synced(let lines):timed(lines)
        case .plain(let lines):
            ScrollView{
                VStack(alignment:.leading,spacing:7){
                    ForEach(lines.indices,id:\.self){i in Text(lines[i]).font(.system(size:15,weight:.medium)).fixedSize(horizontal:false,vertical:true).accessibilityHidden(lines[i].isEmpty)}
                }.frame(maxWidth:.infinity,alignment:.leading).padding(.bottom,16)
            }.id(lines).scrollIndicators(.never)
        default:let (text,button)=l.said;note(text,button){l.answer()}
        }
    }
    var body:some View {
        VStack(alignment:.leading,spacing:12){
            content
            if l.on {
                HStack{Text("From lrclib.net");Spacer();Button("Turn off"){l.turn(false)}.buttonStyle(.plain).underline().accessibilityLabel("Turn off lyrics")}
                    .font(.caption).foregroundStyle(soft)
            }
        }.padding(.horizontal,16).padding(.top,6).padding(.bottom,14)   // its title and close button are in Panel.sidePane
    }
}
