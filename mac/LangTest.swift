import AppKit
import SwiftUI
// --lang-test: the app in the language after -AppleLanguages, hidden, with made-up songs. Fails on English words left over
// (as VoiceOver reads them), on names that were translated, on wrong plurals and on text too wide for the smallest window.
// The pictures lang-*.png are for looking at.
func testLang(_ view:NSView){
    setbuf(stdout,nil)
    let p=player,w=delegate.w!,lang=Bundle.main.preferredLocalizations.first ?? "-"
    let asked=UserDefaults.standard.stringArray(forKey:"AppleLanguages")?.first ?? "-"
    var bad=[String](),seenTexts=Set<String>();func want(_ ok:Bool,_ why:@autoclosure ()->String){if !ok {bad.append(why())}}
    want(asked.hasPrefix(lang),"asked for \(asked), got \(lang)")
    let table=((Bundle.main.url(forResource:"Localizable",withExtension:"loctable").flatMap{NSDictionary(contentsOf:$0)}?[lang] as? Object ?? [:]).compactMapValues{$0 as? String}).filter{$0.key != $0.value}
    if lang != "en" {want(table.count>200,"only \(table.count) texts in \(lang)")}
    let forms=table.keys.filter{$0.contains("%") && $0.contains{$0.isLetter}}.compactMap{k->(String,NSRegularExpression)? in
        let words=k.replacingOccurrences(of:"%lld",with:"").replacingOccurrences(of:"%@",with:"");guard words.contains(where:{$0.isLetter}) else{return nil}
        let r="^"+NSRegularExpression.escapedPattern(for:k).replacingOccurrences(of:"%lld",with:"[0-9]+").replacingOccurrences(of:"%@",with:".+").replacingOccurrences(of:"%%",with:"%")+"$"
        return (try? NSRegularExpression(pattern:r)).map{(k,$0)}
    }
    let whole=Set(table.values)
    // Songs with the names of controls: they must stay as they are.
    let names=["Home","Queue","Search","Library","Songs","Play","Next","Artist"]
    func song(_ i:Int,_ extra:Object=[:])->Object {
        ["id":"spotify:track:test\(i)","name":names[i],"artists":[["name":["Album","June Hollow"][i%2],"id":"ar\(i)"]],"album":["name":["Repeat","First Light"][i%2],"id":"al\(i)"],"duration":["secs":181+13*i]].merging(extra){$1}
    }
    let songs=names.indices.map{song($0)},allowed=Set(names+["Album","Repeat","Spotify","Faster Spotify","Kitchen"])
    var long:[Object]?,held=[Any]()
    p.transport={
        let m=try! JSONSerialization.jsonObject(with:$0) as! Object,op=m["op"] as! String;var data:Any=songs
        if op=="devices" {data=["local":"local","selected":"k","devices":[["id":"local","name":"Faster Spotify","volume_percent":67],["id":"k","name":"Kitchen","type":"Speaker","volume_percent":40],["id":"t","name":"Home","type":"Game_Console"]]] as Object}
        if ["liked","playlist"].contains(op) {data=["items":songs,"more":false,"name":"Songs","own":true,"mine":true] as Object}
        if op=="liked",let long {   // a list of 120 songs whose second page waits
            if (m["value"] as? String)?.hasSuffix("0") == true,(m["value"] as! String) != "0" {held.append(m["id"]!);return}
            data=["items":long,"more":true,"total":1200] as Object
        }
        if op=="queue" {data=["queue":songs]}
        if op=="lists" {data=songs.map{$0.merging(["kind":"playlist","own":true]){$1}}}
        p.receive(["id":m["id"]!,"data":data])
    }
    func turn(_ t:Double=0.25){RunLoop.main.run(until:Date()+t)}
    func save(_ v:NSView,_ name:String){
        v.layoutSubtreeIfNeeded();let r=v.bitmapImageRepForCachingDisplay(in:v.bounds)!;v.cacheDisplay(in:v.bounds,to:r)
        try! r.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:FileManager.default.currentDirectoryPath+"/lang-\(lang)-\(name).png"))
    }
    /// Everything VoiceOver can say in a view. Read from inside the app: with a locked screen macOS lists no windows to outside readers.
    func spoken(_ root:NSView)->[String] {
        var out=[String](),seen=Set<ObjectIdentifier>()
        let actions=NSSelectorFromString("accessibilityCustomActions"),children=NSSelectorFromString("accessibilityChildren")
        func walk(_ o:Any){
            let e=o as AnyObject;guard seen.insert(ObjectIdentifier(e)).inserted,!(e is NSWindow),!(e is NSApplication) else{return}
            func text(_ s:String){if e.responds(to:Selector(s)),let v=e.perform(Selector(s))?.takeUnretainedValue() as? String,!v.isEmpty {out.append(v)}}
            for s in ["accessibilityLabel","accessibilityTitle","accessibilityHelp","accessibilityValueDescription","accessibilityValue","accessibilityPlaceholderValue"] {text(s)}
            if e.responds(to:actions) {for a in e.perform(actions)?.takeUnretainedValue() as? [NSAccessibilityCustomAction] ?? [] {out.append(a.name)}}
            if e is NSScroller {return}
            if e.responds(to:children) {for c in e.perform(children)?.takeUnretainedValue() as? [Any] ?? [] {walk(c)}}
        }
        walk(root);return out
    }
    func english(_ s:String)->String? {
        #if MILK
        if s==Parcel.credit {return nil}   // the words that the curator asks for
        #endif
        let s=s.components(separatedBy:"  ")[0]
        if whole.contains(s) && table[s]==nil {return nil}   // Dutch for "or" is "of"
        for part in [s]+s.components(separatedBy:", ") where !allowed.contains(part) {
            if table[part] != nil {return part}
            if part.components(separatedBy:", ").contains(where:whole.contains) {continue}   // Dutch "Afspelen of pauzeren" looks like "0:56 of 3:14"
            // "0:56 of 3:14" was a pattern; a sentence that fits its own translation too is fine.
            if let k=forms.first(where:{$0.1.firstMatch(in:part,range:NSRange(part.startIndex...,in:part)) != nil})?.0,!s.contains(where:{!$0.isASCII && $0.isLetter}) {return k+" ("+part+")"}
        }
        return nil
    }
    var unread=[String](),main=[String]()
    func look(_ name:String,_ v:NSView?=nil,least:Int=3){
        turn();save(v ?? view,name)
        var all=spoken(v ?? view);for _ in 0..<(unread.isEmpty ? 15:0) where all.count<least {turn(0.15);all=spoken(v ?? view)}
        if all.count<least {unread.append(name)};if name=="home" {main=all};seenTexts.formUnion(all)
        // The drawings above the title are hidden from VoiceOver, but this reader sees the names macOS gives them, which are English where macOS has no other.
        let drawn=["login","clientid","waiting"].contains(name) ? NSImage(systemSymbolName:"music.note.list",accessibilityDescription:nil)?.accessibilityDescription:nil
        for s in Set(all) where s != drawn {if let e=english(s) {want(false,"\(name): still English: \(e)")}}
    }
    /// A view of its own, in a hidden window so that it can be read.
    func alone<V:View>(_ name:String,_ v:V,most:NSSize,least:Int=3){
        let h=NSHostingView(rootView:v),n=NSPanel(contentRect:NSRect(origin:.zero,size:h.fittingSize),styleMask:[.titled],backing:.buffered,defer:true)
        want(h.fittingSize.width<=most.width && h.fittingSize.height<=most.height,"\(name) needs \(h.fittingSize), has \(most)")
        n.isReleasedWhenClosed=false;n.animationBehavior = .none;n.contentView=h;conceal(n);n.orderFront(nil)
        look(name,h,least:least);n.close()
    }
    func natural<V:View>(_ v:V)->NSSize {NSHostingView(rootView:v).fittingSize}

    DispatchQueue.main.async {
        // SwiftUI describes its views only once somebody outside has asked.
        let me=AXUIElementCreateApplication(getpid());var any:AnyObject?;AXUIElementCopyAttributeValue(me,"AXRole" as CFString,&any);AXUIElementSetAttributeValue(me,"AXEnhancedUserInterface" as CFString,kCFBooleanTrue)
        // Numbers and names
        let counted=[1,2,5,21,22].map{tr("%lld songs",$0)},right:[String:[String]]=[
            "en":["1 song","2 songs","5 songs","21 songs","22 songs"],"de":["1 Song","2 Songs","5 Songs","21 Songs","22 Songs"],
            "ru":["1 трек","2 трека","5 треков","21 трек","22 трека"],"pl":["1 utwór","2 utwory","5 utworów","21 utworów","22 utwory"],
            "cs":["1 skladba","2 skladby","5 skladeb","21 skladeb","22 skladeb"],"ja":["1曲","2曲","5曲","21曲","22曲"]]
        if let r=right[lang] {want(counted==r,"plurals: \(counted)")}
        want([1,2,5,21,22].map{tr("%lld songs",$0)}.enumerated().allSatisfy{$1.contains(String([1,2,5,21,22][$0]))},"a count without its number: \(counted)")
        let gone=tr("Removed all %lld copies of %@",3,"“Home”");want(gone.contains("3") && gone.contains("“Home”"),"removed: \(gone)")
        want(tr("%lld songs",1234).contains("1234"),"a big number changed: \(tr("%lld songs",1234))")
        want(tr("Spotify said no")=="Spotify said no","an error from Spotify changed")
        want(natural(Masthead()).width<=845-48,"the title is \(natural(Masthead()).width) points wide")
        func side(_ s:String,_ size:CGFloat,_ weight:NSFont.Weight,_ room:CGFloat){let n=(tr(s) as NSString).size(withAttributes:[.font:NSFont.systemFont(ofSize:size,weight:weight)]).width;want(n<=room,"“\(tr(s))” is \(Int(n)) of \(Int(room)) points in the library")}
        for s in ["Set up playback…","Starting player…","On This Mac","On Choose device"] {side(s,13,.medium,240-16-50)}
        for s in ["Home","Search"] {side(s,15,.bold,240-16-54)}
        for s in ["Recently played","Liked Songs"] {side(s,14,.medium,240-16-16-44-12)}
        let head=(tr("Play music on this Mac") as NSString).size(withAttributes:[.font:NSFont.systemFont(ofSize:22,weight:.heavy)]).width*0.8+natural(Chip(title:"Not now",on:false){}).width;want(head<=440-48-16,"the setup title needs \(Int(head)) points")
        let filters=natural(LibraryFilters(library:p.library)).width;want(filters<=216,"the library's filters need \(Int(filters)) of 216 points")
        let kinds=natural(FilesHead(p:p,f:p.files,section:"files").pick(true)).width;want(kinds<=845-240-280-48-4,"the kinds of files need \(Int(kinds)) of 273 points")
        #if LYRICS
        // What paddings and icons leave for the two words at their smaller size
        let tabs=(["Queue","Lyrics"].map{(tr($0) as NSString).size(withAttributes:[.font:NSFont.systemFont(ofSize:11,weight:.semibold)]).width}.reduce(0,+)),room=CGFloat(280-26-60-20-32);want(tabs<=room,"Queue and Lyrics need \(Int(tabs)) of \(Int(room)) points")
        #endif

        // Sign-in and setup
        w.setContentSize(NSSize(width:845,height:510));let small=w.frame.size
        look("login");p.askID=true;look("clientid")
        for h:CGFloat in [510,545,570] {let n=natural(ClientID(p:p,art:ClientID.art(h)).frame(width:845)).height+36+31;want(n<=h,"the client ID screen needs \(n) of \(h) points")}
        p.askID=false;p.connecting=true;p.status="Allow Spotify access in your browser";look("waiting");p.connecting=false;p.status="Sign in to Spotify"
        for (n,phase) in [("setup1",Engine.Phase.missing),("setup-load",.installing),("setup2",.needsKey),("setup-start",.starting),("setup3",.needsPairing),("setup4",.ready),("setup-error",.failed("The player stopped."))] {p.engine=phase;alone(n,Setup(p:p),most:NSSize(width:440,height:510))}

        // The pages, in the smallest window
        p.slim=false;p.mini=true;p.thisMac=false;p.engine = .missing
        p.receive(["event":"ready"]);p.receive(["event":"state","data":["item":songs[1],"is_playing":true,"progress_ms":56000] as Object])
        p.listDevices();turn();p.navigate("home");look("home");p.navigate("recent");look("recent");p.navigate("lists");look("lists");p.navigate("albums");look("albums")
        want(!unread.isEmpty || seenTexts.contains{$0.hasPrefix("Home, ")},"a song called Home is not there under its name")
        p.canEdit=true;p.navigate("liked");look("liked");p.canEdit=false
        p.navigate("playlist",Song(["id":"spotify:playlist:x","name":"Songs","type":"playlist","own":true] as Object));p.canEdit=true;p.playlist?.own=true;p.playlist?.mine=true;look("playlist");p.canEdit=false
        // Sorting and finding: while the list loads, when that fails, and the headings of a wide window
        let day=ISO8601DateFormatter();func ago(_ d:Int)->String {day.string(from:Date()-Double(d)*86400)}
        long=(0..<50).map{i in var o=song(i%8);o["id"]="long\(i)";o["added_at"]=ago([0,1,3,400][i%4]);o["added_by"]=["Kitchen","Home"][i%2];return o}
        p.pages=[:];p.navigate("liked");turn();let o=p.order;o.press(.added);o.openFind();o.search("e");look("sorting");want(o.progress != nil,"the list does not say how far it is")
        for id in held {p.receive(["id":id,"error":"Spotify said no"])};look("sort-failed");want(!o.failed.isEmpty,"the list does not say what failed")
        for by in Order.By.allCases {if by != .added {o.press(by)};alone("heads-\(by.rawValue)",OrderHead(o:o,fit:Columns(1000,dated:true,shared:true)).frame(width:1000),most:NSSize(width:1000,height:60))
            func room(_ b:Order.By)->CGFloat {natural(OrderHead(o:o,fit:Columns(1000,dated:true,shared:true)).head(b).font(Face.head)).width}
            want(room(.added)<=110,"the heading \(by.name) needs \(Int(room(.added))) of 110 points");want(room(.album)<=138,"the album heading needs \(Int(room(.album))) points")
            want(room(.title)+16+room(.artist)<=16+149/0.7,"title and artist need \(Int(room(.title)+16+room(.artist))) of 165 points, more than shrinking helps")
        }
        let who=natural(Text("ADDED BY").font(Face.head)).width;want(who<=128,"ADDED BY needs \(Int(who)) of 128 points")
        want((lang=="en") == (addedText(Int(Date().timeIntervalSince1970)-3*86400)=="3 days ago"),"three days ago: \(addedText(Int(Date().timeIntervalSince1970)-3*86400))")
        var told=Song(songs[0])!;told.added=Int(Date().timeIntervalSince1970)-3*86400;told.by="Kitchen"
        let said=SongRow(p:p,i:0,s:told,number:1,current:false,playing:false,selected:false,hovered:false,lists:false,fit:Columns(1000,dated:true,shared:true),still:true,edit:nil,hover:.constant(nil),unfocus:{}).spoken
        want(english(said)==nil && said.contains(tr("added by %@","Kitchen")),"a row reads \(said)")
        for k in ["track","album","artist","playlist","episode"] {var s=told;s.kind=k;s.key="abc\(k)";alone("link-"+k,CopyLink(p:p,s:s),most:NSSize(width:500,height:60),least:1)}
        o.search("zzzz");look("sort-none");o.closeFind();o.choose(nil);long=nil;p.pages=[:]
        // The island, at rest and grown
        let spot=IslandState(IslandPlace([.init(frame:NSRect(x:0,y:0,width:1440,height:900),notch:nil,menu:24)])!);spot.song=Song(songs[1]);spot.playing=true;spot.liked=true
        for open in [false,true] {spot.open=open;alone("island-\(open ? "open":"rest")",IslandView(s:spot,p:p,grow:{},shrink:{}).frame(width:372,height:138),most:NSSize(width:372,height:138),least:open ? 3:1)}
        p.navigate("artist",Song(["id":"spotify:artist:x","name":"Album","type":"artist"] as Object));look("artist")
        p.rows=[];p.navigate("search");look("search")
        p.openQueue();look("queue");p.queue=[];look("queue-empty")
        #if LYRICS
        p.showQueue=false;p.showLyrics=true;look("lyrics");p.showLyrics=false
        #endif
        // Podcasts and files on this Mac
        let show=Song(["id":"sh1","name":"Songs","kind":"show","owner":[tr("%lld episodes",3)]] as Object)!
        p.showQueue=false;p.library.filter="shows";p.navigate("shows");look("shows");p.navigate("show",show);look("show");p.library.filter="lists"
        want(Song.length(3900)==tr("%lld hr %lld min",1,5) && (lang=="en") == Song(["id":"e","name":"x","kind":"episode","date":"2026-12-24","duration_ms":60000] as Object)!.facts.hasPrefix("Dec 24, 2026"),"the date of an episode: \(Song(["id":"e","name":"x","kind":"episode","date":"2026-12-24","duration_ms":60000] as Object)!.facts)")
        for f in ["files","filealbums","fileartists"] {p.navigate(f);look(f)}
        let now=p.now;p.now=Song(["id":"ep1","name":"Queue","kind":"episode","duration_ms":3000000] as Object);look("talk");p.local=true;p.queue=[];p.showQueue=true;look("file-queue");p.showQueue=false;p.local=false;p.now=now
        alone("locked",LockedRow(d:Output(["name":"Kitchen","type":"Speaker","is_restricted":true,"is_playing":true] as Object)!).frame(width:300),most:NSSize(width:300,height:130),least:1)
        alone("about",About(text:String(repeating:"Kitchen ",count:200)).frame(width:500),most:NSSize(width:500,height:200))
        // The palette: every command under its name in this language, found by it
        p.navigate("home");let all=delegate.choices(),lists=Set(p.library.rows.values.joined().map{$0.title})
        want(all.count>25,"only \(all.count) commands")
        for c in all {
            if !lists.contains(c.title),let e=english(c.title) {want(false,"palette: still English: \(e)")}
            if let e=english(c.detail.components(separatedBy:" • ")[0]) {want(false,"palette: still English: \(e)")}
            want(Choice.find(c.title,in:all).contains{$0.title==c.title},"the palette does not find \(c.title)")
        }
        for n in ["Shuffle","Next","Volume Up"] {let typed=String(tr(n).lowercased().prefix(4)),hit=Choice.find(typed,in:all).map{$0.title};want(hit.contains(tr(n)),"typing \(typed) finds \(hit)")}
        let palette=Palette(all,over:w);palette.orderFront(nil);turn();save(palette.contentView!,"palette");seenTexts.formUnion([palette.title,palette.field.placeholderString ?? "",palette.empty.stringValue])
        for x in [palette.title,palette.field.placeholderString ?? "",palette.empty.stringValue] {if let e=english(x) {want(false,"palette: still English: \(e)")}}
        let hint=((palette.field.placeholderString ?? "") as NSString).size(withAttributes:[.font:palette.field.font!]).width;want(hint<=palette.field.frame.width,"the palette's hint needs \(Int(hint)) points");palette.close()
        #if SOUND
        // The visualizer over the smallest window: the question, the controls, and why only Calm is shown
        let mine=UserDefaults(suiteName:"local.benjaminx.Needle.langtest.visual")!,v=Visual(p,mine);v.listen={Sound(p,FakeSound(),mine)}
        for (n,still) in [("visual-ask",false),("visual",false),("visual-still",true)] {
            v.calmly={still};v.show();if n=="visual" {v.agree(false)};if still {v.pick(Style.builtIn[0])}
            alone(n,VisualView(v:v,p:p).frame(width:845,height:510),most:NSSize(width:845,height:510));for x in v.styles where !x.file {if let e=english(x.shown) {want(false,"style: still English: \(e)")}};v.close()
        }
        #if MILK
        let milk=Milk(FileManager.default.temporaryDirectory.appendingPathComponent("milk-lang-\(getpid())"),library:URL(fileURLWithPath:"/none"),mine)
        alone("milk-ask",MilkOffer(m:milk,s:milk.shelf),most:NSSize(width:440,height:400));alone("milk-list",MilkList(m:milk,p:milk.presets),most:NSSize(width:400,height:290))
        want(milk.shelf.state == .missing,"MilkDrop fetches without being asked");alone("milk-bar",MilkBar.buttons(milk).frame(width:320),most:NSSize(width:320,height:60))
        #endif
        mine.removePersistentDomain(forName:"local.benjaminx.Needle.langtest.visual")
        #endif
        p.navigate("search");p.openQueue();p.showQueue=false;p.message="Added to queue";look("message");p.message=""
        alone("devices",Panel(p:p).devices,most:NSSize(width:334,height:480))
        alone("newlist",NewList(e:p.edit ?? Edit(p)),most:NSSize(width:600,height:480))
        want(w.frame.size==small,"the smallest window became \(w.frame.size)")
        for g in Settings.groups {SettingsWindow.model.find=tr(g.title);alone("settings-"+g.title.prefix(4).lowercased(),SettingsView(m:SettingsWindow.model).frame(height:640),most:NSSize(width:560,height:640))};SettingsWindow.model.find=""
        if let f=KeysWindow.open {f.close()};alone("keys",KeysView(groups:keyLines()),most:NSSize(width:770,height:760))
        #if SOUND
        let d=UserDefaults(suiteName:"local.benjaminx.Needle.langtest")!;let s=Sound(p,FakeSound(),d);alone("sound",SoundView(s:s,levels:s.levels),most:NSSize(width:600,height:700));d.removePersistentDomain(forName:"local.benjaminx.Needle.langtest")
        #endif
        // The menus, which are read without opening them
        func titles(_ m:NSMenu)->[String] {m.items.flatMap{[$0.title]+($0.submenu.map(titles) ?? [])}}
        NSApp.mainMenu!.items.forEach{$0.submenu?.update()}
        for s in Set(titles(NSApp.mainMenu!)) {if let e=english(s) {want(false,"menu: still English: \(e)")}}
        print("READ",seenTexts.count,"texts;",counted.joined(separator:", "),"|",gone)
        if CommandLine.arguments.contains("--hold") {print(seenTexts.sorted().joined(separator:"\n"))}
        // Not a pass: with a locked screen macOS may keep everything to itself.
        if !unread.isEmpty {bad.append("NOT READ, so leftover English is unchecked: "+unread.joined(separator:" "))}
        // The songs hide these words from the search for English, so the controls must have been read in this language.
        if unread.isEmpty {for n in ["Home","Search","Library","Next"] {want(main.contains{$0==tr(n) || $0.hasPrefix(tr(n)+", ")},"nothing is called \(tr(n)) (\(n))")}}
        for b in NSOrderedSet(array:bad).array {print(" -",b)}
        print(bad.isEmpty ? "PASS \(lang)":"FAIL \(lang)");exit(bad.isEmpty ? 0:1)
    }
}
