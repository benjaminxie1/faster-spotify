import AppKit
import SwiftUI
import Darwin

private func megabytes()->Double {
    var r=rusage_info_v4();withUnsafeMutablePointer(to:&r){p in p.withMemoryRebound(to:rusage_info_t?.self,capacity:1){_=proc_pid_rusage(getpid(),RUSAGE_INFO_V4,$0)}}
    return Double(r.ri_phys_footprint)/1048576
}
/// MILK_REAL=FOLDER with --test: MilkDrop in the app's own hidden window, from the first question to the last megabyte, at 640 x 360 and with the
/// presets that MILK_PICKS names, one path a line. FOLDER holds presets.zip and textures.zip. With MILK_LIBRARY=FILE another library and any presets do.
func playMilk(_ capture:(String)->Void)->Int32? {   // the exit status, or nil: an ordinary run
    let env=ProcessInfo.processInfo.environment;guard let at=env["MILK_REAL"].map({URL(fileURLWithPath:$0)}) else{return nil}
    let picks=((try? String(contentsOfFile:env["MILK_PICKS"] ?? "",encoding:.utf8)) ?? "").split(separator:"\n").map(String.init)
    var bad=0;func check(_ ok:Bool,_ what:String,_ got:@autoclosure ()->Any=""){print(ok ? "ok  ":"FAIL",what,ok ? "":got());if !ok {bad+=1}}
    func rest(_ t:Double){let end=Date()+t;while Date()<end {autoreleasepool{RunLoop.main.run(until:Date()+0.02)}}}
    func wait(_ s:Double,_ ok:()->Bool)->Bool {let end=Date()+s;while !ok() && Date()<end {rest(0.02)};return ok()}
    let suite="local.benjaminx.Needle.milk.\(getpid())",d=UserDefaults(suiteName:suite)!,p=player,v=visual,w=delegate.w!,f=FakeSound(),s=Sound(p,f,d);s.pid={7}
    f.signal={i in let t=Double(i)/48000,beat=exp(-(t*2).truncatingRemainder(dividingBy:1)*5);return Float(0.45*beat*sin(t*364)+0.06*(sin(t*1382)+sin(t*1741)+sin(t*4146)))}
    let box=FileManager.default.temporaryDirectory.appendingPathComponent("milk-real-\(getpid())");defer{try? FileManager.default.removeItem(at:box);d.removePersistentDomain(forName:suite)}
    func local(_ q:Parcel)->Parcel {let u=at.appendingPathComponent(q.file);return Parcel(file:q.file,url:u,bytes:q.bytes,tree:env["MILK_LIBRARY"]==nil ? q.tree:(try? Zip(u).tree()) ?? "")}
    d.set(picks,forKey:"milkStars");d.set(picks.first,forKey:"milkLast");let m=Milk(box,Parcel.all.map(local),library:env["MILK_LIBRARY"].map{URL(fileURLWithPath:$0)} ?? Milk.library,d);m.mostPixels=640*360
    p.transport={_ in};p.receive(["event":"ready"]);p.engine = .ready;p.thisMac=true
    p.now=Song(["id":"spotify:track:v1","name":"Night Crossing","artists":[["name":"June Hollow"]],"duration_ms":194000]);p.playing=true
    v.defaults=d;d.set(true,forKey:"visualOK");v.calmly={false};v.spoken={false};v.listen={s};v.rest=60;Visual.others=[Milk.other(m)]
    func key(_ c:String,_ code:UInt16=0,_ flags:NSEvent.ModifierFlags=[]){_=v.key(NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:flags,timestamp:0,windowNumber:w.windowNumber,context:nil,characters:c,charactersIgnoringModifiers:c,isARepeat:false,keyCode:code)!)}
    /// The helper's picture is on the GPU and not in pictures of a view, so the same one goes there as an image.
    func shot(_ name:String){autoreleasepool{
        func find(_ x:NSView)->MilkStage? {x as? MilkStage ?? x.subviews.lazy.compactMap(find).first}
        guard let q=m.picture,let stage=find(w.contentView!) else{check(false,"\(name): nothing to see");return}
        IOSurfaceLock(q,.readOnly,nil);let row=IOSurfaceGetBytesPerRow(q),wide=IOSurfaceGetWidth(q),high=IOSurfaceGetHeight(q),px=Data(bytes:IOSurfaceGetBaseAddress(q),count:row*high);IOSurfaceUnlock(q,.readOnly,nil)
        let c=CGImage(width:wide,height:high,bitsPerComponent:8,bitsPerPixel:32,bytesPerRow:row,space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGBitmapInfo(rawValue:CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),provider:CGDataProvider(data:px as CFData)!,decode:nil,shouldInterpolate:true,intent:.defaultIntent)!
        let i=NSImageView(frame:stage.bounds);i.image=NSImage(cgImage:c,size:stage.bounds.size);i.imageScaling = .scaleAxesIndependently;stage.addSubview(i);rest(0.05);capture(name);i.removeFromSuperview()
    }}
    rest(3);let before=megabytes();v.show();v.pick(v.styles.last!);rest(0.3);check(m.state == .ask && m.shelf.state == .missing,"MilkDrop asks first",m.state);
    var t=Date();key("\r",36);_=wait(60){m.state == .ready};print(String(format:"     fetched from this Mac, checked and opened in %.1f s",Date().timeIntervalSince(t)));check(m.state == .ready,"the presets have the pinned contents",(m.state,m.shelf.state))
    guard m.state == .ready else{print("FAIL milk");return 1}
    print("     \(m.presets.items.count) presets, \(picks.count) chosen");m.presets.starsOnly=true
    var names=[String](),most=0
    for k in 0..<picks.count {
        let from=m.drawn,start=Date();_=wait(8){m.drawn>=from+90 || m.helper==nil && m.drawn>from};t=Date();s.check();f.play(0.1)
        let n=m.drawn-from;names.append(m.name);most=max(most,m.helper?.bytes ?? 0)
        print(String(format:"     %d. %d pictures in %.1f s, the last %.1f ms, %.0f%% of the pixels, helper %.0f MB: %@ %@",k+1,n,t.timeIntervalSince(start),Double(m.micros)/1000,m.share*100,Double(m.helper?.bytes ?? 0)/1e6,m.name,m.note))
        check(n>=60 && m.state == .ready,"it plays",(n,m.state,m.note))
        if k<picks.count-1 {key("n")}
    }
    check(Set(names).count==picks.count,"N went through all of them",names)
    key("f",3,.command);rest(0.5);let field=w.firstResponder is NSTextView;check(m.listing && field,"Command F opens the search, ready to type in",(m.listing,field))
    let want=names[0],word=String(want.split(separator:" ").max{$0.count<$1.count} ?? "a");if field {for c in word {key(String(c))}} else {m.presets.search(word)};rest(0.3)
    check(m.presets.query==word && !m.presets.found.isEmpty,"what is typed finds presets",(m.presets.query,word));let first=m.presets.found.first.map{m.presets.items[$0].name};key("\r",36);check(m.name==first,"Return plays the first",m.name);var n=m.drawn;check(wait(8){m.drawn>=n+30},"and it plays",m.note)
    key("",53);rest(0.2);check(!m.listing && v.open && !(w.firstResponder is NSTextView),"Escape closes the search");n=m.drawn;p.playing=false;rest(0.3);n=m.drawn;rest(0.3);check(m.drawn==n,"a pause stops the pictures",m.drawn-n);p.playing=true;check(wait(5){m.drawn>n+5},"and music goes on")
    let id=m.helper?.pid ?? 0,open=megabytes();t=Date();key("",53);check(!v.open && wait(2){kill(id,0) != 0},"Escape closes it and the helper is gone");_=wait(45){megabytes()<=before+8}
    print(String(format:"     app %.0f MB before, %.0f open, %.0f closed after %.0f s, %.0f of it in use; helper at most %.0f MB",before,open,megabytes(),Date().timeIntervalSince(t),{var s=malloc_statistics_t();malloc_zone_statistics(nil,&s);return Double(s.size_in_use)/1e6}(),Double(most)/1e6));check(megabytes()<=before+25,"what the first use leaves behind stays small",megabytes()-before);let warm=megabytes()   // the visualizer, the network and the search field themselves; it must not grow, see below
    for k in 0..<(Int(env["MILK_ROUNDS"] ?? "") ?? 3) {
        autoreleasepool{v.show()};_=wait(5){m.state == .ready};let from=m.drawn;_=wait(5){m.drawn>=from+60};let open=megabytes();autoreleasepool{v.close()};rest(6);print(String(format:"     again %d: open %.0f MB, closed %.0f MB, %d blocks",k+1,open,megabytes(),liveBlocks()))
    }
    check(megabytes()<=warm+3,"using it again leaves nothing more behind",megabytes()-warm)
    // Pictures last: each leaves memory of its own
    v.show();v.wake();_=wait(5){m.state == .ready};m.presets.starsOnly=true
    for name in ["milk-real-1","milk-real-2"] {key("n");var from=m.drawn;_=wait(8){m.drawn>=from+120};shot(name);print("     \(name).png: \(m.name)");if name.hasSuffix("2") {key("f",3,.command);rest(0.4);from=m.drawn;_=wait(5){m.drawn>=from+20};shot("milk-real-search")}}
    v.close();check(wait(2){m.helper==nil && m.state == .ask},"closed again")
    check(!w.isVisible || w.alphaValue==0,"no window was shown");print(bad==0 ? "PASS milk in the app":"FAIL milk in the app: \(bad)");return bad==0 ? 0:1
}

/// --milk-test: downloads, presets, helper, timing and its place in the visualizer, with files made here and fake-projectm.c in the library's place.
/// Run from this folder. Offline, silent, and no window is ever put on screen.
func runMilkTest()->Never {
    setbuf(stdout,nil);signal(SIGPIPE,SIG_IGN)
    var bad=0
    func check(_ ok:Bool,_ what:String,_ got:@autoclosure ()->Any=""){print(ok ? "ok  ":"FAIL",what,ok ? "":got());if !ok {bad+=1}}
    func settle(_ s:Double){RunLoop.main.run(until:Date().addingTimeInterval(s))}
    func wait(_ s:Double=8,_ done:()->Bool)->Bool {let end=Date().addingTimeInterval(s);while !done() && Date()<end {settle(0.005)};return done()}
    let f=FileManager.default,here=URL(fileURLWithPath:f.currentDirectoryPath),box=f.temporaryDirectory.appendingPathComponent("milk-\(getpid())")
    try! f.createDirectory(at:box,withIntermediateDirectories:true);defer{try? f.removeItem(at:box)}
    func quit()->Never {try? f.removeItem(at:box);print(bad==0 ? "PASS milk":"FAIL milk: \(bad)");exit(bad==0 ? 0:1)}
    @discardableResult func sh(_ c:String,_ dir:URL)->String {
        let p=Process(),o=Pipe();p.executableURL=URL(fileURLWithPath:"/bin/bash");p.arguments=["-c",c];p.currentDirectoryURL=dir;p.standardOutput=o;p.standardError=o
        try! p.run();let d=o.fileHandleForReading.readDataToEndOfFile();p.waitUntilExit();return String(decoding:d,as:UTF8.self).trimmingCharacters(in:.whitespacesAndNewlines)
    }
    let suite="milk-test-\(getpid())",defaults=UserDefaults(suiteName:suite)!;defer{defaults.removePersistentDomain(forName:suite)}

    // An archive made by git itself, as GitHub's are
    let repo=box.appendingPathComponent("repo")
    func put(_ path:String,_ text:String){let u=repo.appendingPathComponent(path);try! f.createDirectory(at:u.deletingLastPathComponent(),withIntermediateDirectories:true);try! Data(text.utf8).write(to:u)}
    put("README.md","no preset");put("Fractal/Deep/Red — Ünï.milk","color 1 0 0");put("Fractal/Green.milk","color 0 1 0");put("Fractal.milk","color 0 0 1")
    put("Waves/crash one.milk","crash");put("Waves/hang.milk","hang");put("Waves/bad.milk","bad");put("Waves/White long.milk","color 1 1 1\n"+String(repeating:"// a long comment\n",count:5000));put("Waves/empty.milk","");put("Waves/slow.milk","slow");put("Waves/heavy.milk","color 1 1 0\nheavy");put("Waves/stuck.milk","stuck")
    put("textures/run.jpg","not really a picture");chmod(repo.appendingPathComponent("textures/run.jpg").path,0o755)
    func pack(_ dir:URL,_ name:String)->(zip:URL,tree:String) {
        let zip=box.appendingPathComponent(name)
        let tree=sh("export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null; git init -q . 2>/dev/null; git add -A && git -c user.name=t -c user.email=t@t commit -qm t; git archive --format=zip --prefix=pack-123/ -o '\(zip.path)' HEAD && git rev-parse 'HEAD^{tree}'",dir)
        return (zip,tree)
    }
    let (zip,tree)=pack(repo,"presets.zip")
    guard let z=try? Zip(zip) else{check(false,"a zip from git opens",tree);quit()}
    check((try? z.tree())==tree && tree.count==40,"the contents have the ID git gives them",(tree,(try? z.tree()) ?? "none"))
    check(z.entries.count==13,"every file is listed",z.entries.map(\.name))
    var text=[String:String]();for e in z.entries {text[e.name]=(try? z.read(e)).map{String(decoding:$0,as:UTF8.self)}}
    check(text["pack-123/Fractal/Deep/Red — Ünï.milk"]=="color 1 0 0" && text["pack-123/Waves/White long.milk"]?.utf8.count==12+5000*18,"files come out as they went in",text["pack-123/Waves/White long.milk"]?.count ?? -1)
    // Damage anywhere must end in an error, never in a crash or a wrong file that passes
    let whole=try! Data(contentsOf:zip);let names=z.entries.map{$0.name.drop{$0 != "/"}};var seed=UInt64(7),passed=0
    func dice(_ n:Int)->Int {seed=seed &* 6364136223846793005 &+ 1442695040888963407;return Int(seed>>33)%n}
    for i in 0..<3000 {
        var d=whole
        if i%3==0 {d=d.prefix(dice(d.count))} else {for _ in 0..<(1+dice(4)) {d[(i%3==1 ? d.count-1-dice(1200):dice(d.count))]=UInt8(dice(256))}}
        if d != whole,let z=try? Zip(d),let t=try? z.tree(),t==tree,z.entries.map({$0.name.drop{$0 != "/"}}) != names {passed+=1}   // the outer folder does not count, git does not know it
    }
    check(passed==0,"3,000 damaged archives: no crash, no wrong contents accepted",passed)

    // Downloads, from files standing in for the web
    let lib=box.appendingPathComponent("made.dylib"),said=sh("clang -dynamiclib -Os fake-projectm.c -framework OpenGL -o '\(lib.path)' && clang -dynamiclib -DOLD -Os fake-projectm.c -framework OpenGL -o '\(lib.path).old'",here)
    check(f.fileExists(atPath:lib.path+".old"),"the stand-in library compiles",said)
    let pics=box.appendingPathComponent("pics");try! f.createDirectory(at:pics.appendingPathComponent("textures"),withIntermediateDirectories:true)
    for n in ["a.jpg",".hidden.jpg","script.sh"] {try! Data("x".utf8).write(to:pics.appendingPathComponent("textures/"+n))}
    let (picZip,picTree)=pack(pics,"pics.zip")
    func parcels(_ tree:String,_ size:Int?=nil)->[Parcel] {[Parcel(file:Parcel.presets.file,url:zip,bytes:size ?? whole.count,tree:tree),Parcel(file:Parcel.textures.file,url:picZip,bytes:400,tree:picTree)]}
    func failed(_ s:MilkShelf)->String? {if case .failed(let w)=s.state {return w};return nil}
    func over(_ s:MilkShelf)->Bool {s.state == .ready || failed(s) != nil}
    var n=0
    func shelf(_ p:[Parcel])->MilkShelf {n+=1;return MilkShelf(box.appendingPathComponent("shelf\(n)"),p)}
    let good=shelf(parcels(tree));settle(0.2)
    check(good.state == .missing && !f.fileExists(atPath:good.folder.path),"nothing is fetched until asked")
    good.fetch();_=wait{over(good)}
    check(good.state == .ready,"two downloads arrive and pass their checks",good.state)
    check((try? f.contentsOfDirectory(atPath:good.textures.path))==["a.jpg"],"only pictures are unpacked",(try? f.contentsOfDirectory(atPath:good.textures.path)) ?? [])
    check(!(try! f.contentsOfDirectory(atPath:good.folder.path)).contains{$0.hasSuffix(".part")},"no half files are left")
    check(MilkShelf(good.folder,parcels(tree)).state == .ready,"they are still there next time")
    check(MilkShelf(good.folder,parcels(String(repeating:"0",count:40))).state == .missing,"a newer version of the presets is asked for")
    for (what,p) in [("wrong presets",parcels(String(repeating:"0",count:40))),("a file far too large",parcels(tree,10))] {
        let s=shelf(p);s.fetch();_=wait{over(s)}
        let left=((try? f.contentsOfDirectory(atPath:s.folder.path)) ?? []).filter{!$0.hasSuffix(".ok") && ($0.hasSuffix(".part") || !f.fileExists(atPath:s.folder.appendingPathComponent($0+".ok").path))}
        check(failed(s)?.contains("not what was expected")==true && left.isEmpty,"\(what) is refused and deleted",(s.state,left))
    }
    let gone=shelf([Parcel(file:"x",url:box.appendingPathComponent("nothing"),bytes:5,tree:"")]);gone.fetch();_=wait{over(gone)};check(failed(gone) != nil,"a missing file says so",gone.state)
    let stopped=shelf(parcels(tree));stopped.fetch();stopped.cancel();settle(0.3);check(stopped.state == .missing,"cancel stops it",stopped.state)
    for p in Parcel.all {check(p.url.scheme=="https" && p.url.host=="codeload.github.com" && p.url.lastPathComponent.count==40 && p.tree.count==40,"\(p.file): https, a fixed commit and its contents")}
    check(Milk.others.count==(f.fileExists(atPath:Milk.library.path) ? 1:0),"MilkDrop is offered only when the library came with the app",Milk.others.count)

    // The list
    let list=Presets(defaults),items=Presets.list(z);list.fill(z,items)
    func at(_ s:String)->Int {list.items.firstIndex{$0.name==s}!}
    check(list.items.count==11 && list.items[at("Red — Ünï")].group=="Fractal › Deep","presets have names and groups",list.items.map(\.path))
    list.search("RED uni");check(list.found==[at("Red — Ünï")],"search: any order, no case, no accents",list.found);list.search("waves long");check(list.found==[at("White long")],"search looks at folders too");list.search("zzz");check(list.found.isEmpty,"search can find nothing");list.search("");check(list.found.count==11,"an empty search shows all")
    var seen=[Int]();for _ in 0..<11 {let i=list.step(1)!;list.go(i);seen.append(i)};check(seen==Array(0..<11) && list.step(1)==0,"next goes through all and starts over",seen)
    check(list.back()==9,"previous goes back the way we came");list.arrive(9);check(list.back()==8,"and further back")
    list.star(2);list.star(4);list.starsOnly=true;check(list.found==[2,4] && Presets(defaults).stars.count==2,"favourites are kept and can be shown alone")
    list.arrive(2);check((0..<50).allSatisfy{_ in list.random()==4},"random stays among the favourites and never repeats the last");check(list.step(1)==4 && list.step(-1)==4,"so do next and previous")
    list.blame(4);check(list.step(1)==2 && list.random()==2,"a broken preset is not chosen again");list.starsOnly=false;list.star(2);list.star(4)
    list.search("");list.point(-1);check(list.at==0,"the arrows stop at the top");list.point(1);list.point(1);check(list.at==2,"and go down");list.search("w");check(list.at==0,"a new search starts at its first");list.search("")
    check(Presets.poor.count==120 && Presets.mark("a")==0xe40c292c,"the list of poor presets is whole",Presets.poor.count)
    let many=Presets(defaults),big=(0..<9795).map{i in items[i%11]};many.fill(z,big);let t0=Date();for q in ["w","wa","wav","waves lo"] {many.search(q)};let took=Date().timeIntervalSince(t0)/4*1000
    print(String(format:"     search among 9,795: %.1f ms",took));check(took<30,"search keeps up with typing",took)

    // The whole of it, with the real helper
    let m=Milk(box.appendingPathComponent("milk"),parcels(tree),library:lib,defaults);m.saving={false}   // whatever this Mac is set to
    var clock=0.0,sound=Float(0.5),shown:IOSurfaceRef?,asks=0,runs=[Bool]()
    m.show={shown=$0};m.run={runs.append($0)};m.size=CGSize(width:321,height:201);m.patience=1.5;m.linger=0.3;m.seconds=1000;m.steady=5
    m.hear={since in asks+=1;return (since == .max ? 100:since+800,since == .max ? []:[Float](repeating:sound,count:800))}
    /// One picture, some milliseconds later by the made-up clock.
    func frame(_ ms:Double=17)->Bool {   // or, for a preset that is new, its trial and then the picture
        let was=m.drawn;for _ in 0..<12 where m.drawn==was {clock+=ms/1000;m.tick(clock);_=wait(3){m.helper?.busy != true}};return m.drawn>was
    }
    /// The trial only, or whatever else comes next.
    func once(){clock+=0.017;m.tick(clock);_=wait(3){m.helper?.busy != true}}
    func look()->(top:[Int],bottom:[Int]) {
        guard let s=shown else{return ([],[])}
        IOSurfaceLock(s,.readOnly,nil);defer{IOSurfaceUnlock(s,.readOnly,nil)}
        let b=IOSurfaceGetBaseAddress(s).assumingMemoryBound(to:UInt8.self),row=IOSurfaceGetBytesPerRow(s),h=IOSurfaceGetHeight(s)
        func p(_ y:Int)->[Int] {(0..<3).map{Int(b[y*row+40+2-$0])}}
        return (p(4),p(h-5))
    }
    func alive(_ id:pid_t)->Bool {kill(id,0)==0}
    m.open();m.going=true;settle(0.1);check(m.state == .ask && m.shelf.state == .missing && m.helper==nil,"opening it asks first and fetches nothing")
    m.agree();_=wait{m.state == .ready};check(m.state == .ready,"after yes it downloads and opens",(m.state,m.shelf.state))
    guard m.state == .ready else{quit()}
    func pick(_ s:String){m.play(m.presets.items.firstIndex{$0.name==s}!)}
    pick("Red — Ünï");check(frame(),"the first picture arrives");let first=look()
    check(first.top==[255,0,0],"the top of the preset is the top of the picture",first);check(abs((first.bottom.first ?? 0)-128)<3,"the sound reaches it",first)
    check(shown.map{IOSurfaceGetWidth($0)==320 && IOSurfaceGetHeight($0)==200} ?? false,"sizes are even")
    sound=0;_=frame();check(look().bottom==[0,0,0],"silence too",look());pick("Green");_=frame();check(look().top==[0,255,0],"another preset, another picture",look());check(m.name=="Green","and its name")
    pick("White long");check(frame() && look().top==[255,255,255],"a preset larger than a pipe holds",look())
    m.size=CGSize(width:5120,height:2880);check(frame() && IOSurfaceGetWidth(shown!)*IOSurfaceGetHeight(shown!)<=Int(m.mostPixels),"a 5K screen is not drawn in full");m.size=CGSize(width:320,height:200)

    m.size=CGSize(width:1920,height:1080);for _ in 0..<30 {_=frame()}
    print(String(format:"     helper with the stand-in at 1080p: %.1f MB, %.2f ms a picture",Double(m.helper!.bytes)/1e6,Double(m.micros)/1000));m.size=CGSize(width:320,height:200)
    // Pace
    var before=m.drawn;for _ in 0..<240 {clock+=1/240;m.tick(clock);_=wait(1){m.helper?.busy != true}};check((56...62).contains(m.drawn-before),"a 240 Hz screen still gets 60 a second",m.drawn-before)
    m.saving={true};check(m.fps==30,"half as many in Low Power Mode",m.fps);m.saving={false}
    defaults.set(30,forKey:"milkFPS");before=m.drawn;for _ in 0..<120 {clock+=1/120;m.tick(clock);_=wait(1){m.helper?.busy != true}};check((28...31).contains(m.drawn-before),"or 30, if set",m.drawn-before);defaults.removeObject(forKey:"milkFPS")
    before=asks;m.tick(clock+1);m.tick(clock+2);m.tick(clock+3);check(asks==before+1,"it never asks for a second picture before the first is there",asks-before);clock+=3;_=wait{m.helper?.busy != true}
    // Nothing while hidden or paused, and the helper goes
    let id=m.helper!.pid;m.going=false;before=m.drawn;let asked=asks;for _ in 0..<20 {clock+=0.017;m.tick(clock);settle(0.002)};check(m.drawn==before && asks==asked && runs.last==false,"hidden or paused: no pictures, no clock",m.drawn-before)
    check(alive(id) && m.helper != nil,"a short pause keeps the helper");_=wait(2){m.helper==nil && !alive(id)};check(m.helper==nil && !alive(id),"a longer one ends it")
    shown=nil;m.going=true;check(frame() && look().top==[255,255,255],"and it comes back with the same preset",look())
    let going=m.helper!.pid;m.going=false;settle(0.1);m.going=true;settle(0.5);check(m.helper?.pid==going && alive(going),"going on in time keeps it")
    // Changing by itself. From here on only a pick reaches the three that go wrong
    for s in ["crash one","hang","slow","heavy","stuck"] {m.presets.blame(m.presets.items.firstIndex{$0.name==s}!)}
    pick("bad");once();check(m.drawn>0 && look().top==[255,255,255],"a bad preset never reaches the picture",look());check(m.note.contains("bad") && m.name != "bad" && m.presets.broken.contains("Waves/bad.milk"),"one that can’t be drawn is skipped and named",(m.note,m.name))
    m.seconds=1;pick("Green");_=frame();let start=m.name;var changed=0.0;while m.name==start && changed<200 {_=frame();changed+=1};check((55...64).contains(changed),"another preset after its time",changed)
    pick("Green");_=frame();m.lock();let kept=m.name;for _ in 0..<150 {_=frame()};check(m.name==kept,"a locked preset stays",m.name);m.lock();m.seconds=1000
    func press(_ c:String,_ code:UInt16=0,_ flags:NSEvent.ModifierFlags=[],held:Bool=false)->Bool {m.key(NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:flags,timestamp:0,windowNumber:0,context:nil,characters:c,charactersIgnoringModifiers:c,isARepeat:held,keyCode:code)!)}
    check(press("n") && m.name != kept && press("p") && m.name==kept && press("x") && m.name != kept && press("d") && m.starred && press("d") && !m.starred && !press("f") && press("k") && m.locked && press("k") && !m.locked,"keys: next, previous, random, favourite, keep",m.name)
    let held=m.name;check(press("n",held:true) && m.name==held,"a key held down changes no more");check(!press("l") && !press("r") && !press("n",0,.command) && !press("q"),"L, R and the rest stay with the app")
    check(press("f",3,.command) && m.listing,"Command F opens the search");m.presets.search("green");check(press("",36) && m.name=="Green" && press("",125) && m.presets.at==0,"Return plays the first found",m.name)
    check(!m.key(NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[],timestamp:0,windowNumber:0,context:nil,characters:"n",charactersIgnoringModifiers:"n",isARepeat:false,keyCode:45)!,typing:true) && m.name=="Green","letters typed into the search are only letters",m.name);check(press("",53) && !m.listing && m.presets.query=="" && !press("",53),"Escape closes the search, then it is the visualizer's")

    // Those the GPU can't keep up with: judged small and out of sight
    typealias A=MilkHelper.Answer;func cost(_ small:Int,_ large:Int,_ px:Double)->Double {(Milk.cost(A(surface:nil,failed:false,micros:large,small:small),px)*1e4).rounded()/10}
    check(cost(1000,9000,129600)==9 && cost(1000,9000,1036800)==72 && cost(4000,4000,2e6)==4 && cost(1000,9000,14400)==1,"a trial tells what a large picture takes",(cost(1000,9000,129600),cost(1000,9000,1036800)))
    m.size=CGSize(width:1920,height:1080);pick("Green");_=frame();check(m.share==1 && IOSurfaceGetWidth(shown!)==1920,"a quick preset gets all pixels",m.share)
    let was=m.drawn;pick("slow");once();check(m.note.contains("slow") && m.note.contains("too slow") && m.name != "slow" && m.drawn==was,"a slow one is skipped before it is ever drawn large",(m.note,m.name,m.drawn-was))
    pick("stuck");once();check(m.note.contains("too slow") && m.drawn==was,"so is one that is slow at any size",m.note)
    pick("heavy");_=frame();check(m.name=="heavy" && m.share<=0.25 && IOSurfaceGetWidth(shown!)<=960 && look().top==[255,255,0],"one in between starts with fewer pixels",(m.share,m.name,m.note))
    pick("Green");_=frame();check(m.share==1 && IOSurfaceGetWidth(shown!)==1920,"and the next has all of them again",m.share);m.size=CGSize(width:320,height:200)

    // The library keeps a little of every preset
    pick("Green");_=frame();pick("Red — Ünï");_=frame();let fat=m.helper!.pid,room=m.most;m.most=1;_=frame();check(m.helper?.pid==fat,"no fresh start in the middle of a preset");pick("Green");check(frame() && m.helper?.pid != fat && look().top==[0,255,0] && !alive(fat),"a helper that has grown is replaced with the next preset",look());m.most=room

    // Presets that go wrong
    pick("Green");_=frame();let old=m.helper!.pid
    pick("crash one");clock+=0.017;m.tick(clock);_=wait{m.helper==nil};check(m.state == .ready && m.note.contains("can’t be drawn") && m.name != "crash one" && !alive(old),"a crash ends the helper, not the app",(m.state,m.note))
    check(defaults.stringArray(forKey:"milkBroken")==nil,"one crash alone blames no preset for good");pick("Green");for _ in 0..<6 {_=frame()};check(look().top==[0,255,0],"the next preset plays",look())
    check(defaults.stringArray(forKey:"milkBroken")==["Waves/crash one.milk"],"it does once others play well",defaults.stringArray(forKey:"milkBroken") ?? [])
    pick("hang");let hung=m.helper!.pid;clock+=0.017;let since=Date();m.tick(clock);check(Date().timeIntervalSince(since)<0.05,"waiting never blocks the app");_=wait{m.helper==nil};let waited=Date().timeIntervalSince(since);settle(0.1)
    check(waited>1.4 && waited<2.5 && !alive(hung) && m.note.contains("too slow"),"one that hangs is ended",(waited,m.note))
    for i in 0..<3 {pick(i%2==0 ? "crash one":"hang");clock+=0.017;m.tick(clock);_=wait{m.helper==nil}};check(m.state == .failed("MilkDrop stopped three times in a row."),"three in a row and it gives up",m.state)
    m.again();_=wait{m.state == .ready};check(m.state == .ready,"until asked to try again");pick("Green");_=frame()
    let last=m.helper!.pid;m.close();_=wait(2){!alive(last)};check(!alive(last) && m.presets.items.isEmpty && m.state == .ask,"closing gives everything back")
    // A helper whose app is gone must not stay
    let orphan=try! MilkHelper(lib,m.shelf.textures);check(alive(orphan.pid),"a helper waits quietly");settle(0.5);func used()->UInt64 {var u=rusage_info_v4();_=withUnsafeMutablePointer(to:&u){$0.withMemoryRebound(to:rusage_info_t?.self,capacity:1){proc_pid_rusage(orphan.pid,RUSAGE_INFO_V4,$0)}};return u.ri_user_time+u.ri_system_time}
    let cpu=used();settle(0.5);check(cpu>0 && used()==cpu,"and uses no processor time",used()-cpu);orphan.stop()
    let lone=sh("{ sleep 0.3; } | '\(MilkHelper.program.path)' '\(lib.path)' /nowhere; echo $?",here);check(lone=="0","it ends when its input does",lone)

    let stuck=sh("python3 -c \"import struct,sys;t=b'hang';sys.stdout.buffer.write(struct.pack('7I',0x4b4c494d,64,64,60,len(t),0,0)+t)\" | '\(MilkHelper.program.path)' '\(lib.path)' /nowhere; echo $?",here);check(stuck=="90","even in the middle of a preset that hangs",stuck)

    // What a hostile preset can reach
    let secret=f.homeDirectoryForCurrentUser.appendingPathComponent(".milk-test-\(getpid())");try! Data("secret".utf8).write(to:secret);defer{try? f.removeItem(at:secret)}
    func one(_ library:URL,_ text:String,_ env:[String:String]=[:])->String {
        var end="";let h:MilkHelper
        do{h=try MilkHelper(library,m.shelf.textures,environment:env)}catch{return "no start"}
        h.answer={shown=$0.surface;end="drew"};h.ended={end="\($0)"};h.ask(.init(width:64,height:64,preset:Data(text.utf8)),patience:5);_=wait{end != ""};h.stop();return end
    }
    check(one(lib,"peek \(secret.path)")=="drew" && look().top==[0,255,0],"sandbox: no home, no writing, no network, no new process, no signals",look());try? f.removeItem(at:secret)
    check(one(box.appendingPathComponent("none"),"").contains("started (3)"),"no library: says so");check(one(zip,"").contains("started (3)"),"not a library: says so")
    check(one(URL(fileURLWithPath:lib.path+".old"),"").contains("started (4)"),"a library without a function we need: says so");check(one(lib,"",["MILK_NOGL":"1"]).contains("graphics"),"no graphics: says so")

    // The sound feed reads what the equalizer's callback wrote
    let tone=Tone.make(),b=Buffers([2],[2],512);func play(_ v:Float){for i in 0..<1024 {b.input[0][i]=v};b.render(tone)}
    play(0.25);var got=Milk.newest(tone,.max);check(got.end==512 && got.sound.isEmpty,"sound: starts from now");play(0.5);got=Milk.newest(tone,got.end,lift:2);check(got.end==1024 && got.sound==[Float](repeating:1,count:512),"sound: exactly what is new, at full volume",got.sound.count)
    check(Milk.newest(tone,got.end).sound.isEmpty,"sound: nothing twice");for _ in 0..<40 {play(0.1)};got=Milk.newest(tone,got.end);check(got.sound.count==2048,"sound: not more than a picture needs",got.sound.count);tone.pointee.reset([Double](repeating:0,count:Bands.size),Wiring(),shape:false);check(Milk.newest(tone,got.end).end==0,"sound: a new route starts over")

    // In the visualizer: picked like any style, asked first, told when to rest, gone when closed
    let p=player,v=Visual(p,defaults),sounds=Sound(p,FakeSound(),defaults),kept2=Visual.others;v.folder=box.appendingPathComponent("styles")
    var calm=false,visible=true;v.window={nil};v.seen={visible};v.calmly={calm};v.spoken={false};v.listen={sounds};p.ready=true;p.playing=true
    let mine=Milk(box.appendingPathComponent("host"),parcels(tree),library:lib,defaults);mine.saving={false};mine.linger=0.3;mine.size=CGSize(width:320,height:200);Visual.others=[Milk.other(mine)];defer{Visual.others=kept2}
    func hit(_ c:String,_ code:UInt16=0,_ flags:NSEvent.ModifierFlags=[])->Bool {v.key(NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:flags,timestamp:0,windowNumber:0,context:nil,characters:c,charactersIgnoringModifiers:c,isARepeat:false,keyCode:code)!)}
    func choose(){v.pick(v.styles.first{$0.id==Milk.id}!)}
    v.show()
    if v.brush != nil {
        check(v.styles.last?.name=="MilkDrop" && mine.state == .ask && mine.helper==nil && !f.fileExists(atPath:mine.shelf.folder.path),"it is one more style, and nothing of it exists before it is picked",v.styles.map(\.name))
        choose();check(v.asking && v.style.id==Style.calm,"the visualizer's own warning comes first");v.agree(true);choose()
        check(v.style.id==Milk.id && v.shown==Milk.id && mine.state == .ask && mine.shelf.state == .missing,"then MilkDrop asks for its download",(v.style.id,mine.state));settle(0.2);check(mine.shelf.state == .missing,"and waits for the answer")
        v.pick(Style.builtIn[0]);choose();check(hit("\r",36),"Return says yes");_=wait{mine.state == .ready};check(mine.state == .ready && mine.drawing,"it opens after the download and plays",(mine.state,v.going))
        func one()->Bool {let was=mine.drawn;for _ in 0..<12 where mine.drawn==was {clock+=0.017;mine.tick(clock);_=wait(3){mine.helper?.busy != true}};return mine.drawn>was}
        mine.presets.search("green");mine.play(mine.presets.found[0]);check(one(),"a picture comes");let id=mine.helper!.pid
        p.playing=false;settle(0.05);check(!mine.drawing,"a pause stops it");_=wait(2){!alive(id)};check(!alive(id),"and then the helper goes");p.playing=true;settle(0.05);check(mine.drawing && one(),"music brings it back")
        visible=false;v.update();check(!mine.drawing,"out of sight it stops");visible=true;v.update();check(mine.drawing,"and goes on")
        check(hit("n") && mine.name != "Green" && v.style.id==Milk.id,"N is the next preset");check(hit("f",3,.command) && mine.listing,"Command F the search");check(hit("",53) && !mine.listing && v.open,"Escape first closes that")
        let there=mine.helper?.pid ?? 0;check(there>0 && hit("",124) && v.style.id != Milk.id,"an arrow goes to the next style",v.style.id);_=wait(2){!alive(there)};check(mine.helper==nil && !alive(there) && mine.presets.items.isEmpty && mine.state == .ask,"and MilkDrop has ended")
        choose();_=wait{mine.state == .ready};_=one();check(mine.state == .ready && mine.helper != nil,"back again without a question",mine.state)
        let motion=mine.helper!.pid;calm=true;v.motion();_=wait(2){!alive(motion)};check(v.style.id==Style.calm && !alive(motion),"Reduce Motion ends it");choose();check(v.style.id==Style.calm && mine.state == .ask,"and keeps it off");calm=false;v.motion()
        choose();_=wait{mine.state == .ready};_=one();let end=mine.helper!.pid;check(!hit("l") && !v.open,"L closes the visualizer, for the lyrics");_=wait(2){!alive(end)};check(!alive(end) && mine.state == .ask && mine.picture==nil,"closing ends the helper")
        v.show();check(v.style.id==Milk.id,"it is remembered");_=wait{mine.state == .ready};mine.remove();settle(0.2);check(mine.state == .ask && mine.shelf.state == .missing && !f.fileExists(atPath:mine.shelf.folder.path),"removing the presets leaves nothing")
        mine.agree();v.close();settle(0.5);check(mine.shelf.state == .missing && mine.state == .ask,"closing ends a download")
        Visual.others=[];v.show();check(!v.styles.contains{$0.id==Milk.id} && v.style.id != Milk.id,"without the library nothing of it is there");v.close()
    } else {print("     no GPU here: its place in the visualizer not tested")}

    // What the listener sees. Drawn into pictures; no window is opened.
    _=NSApplication.shared
    func picture<V:View>(_ v:V,_ name:String,_ s:NSSize=NSSize(width:900,height:600)){
        let h=NSHostingView(rootView:v);h.frame=NSRect(origin:.zero,size:s);h.appearance=NSAppearance(named:.darkAqua)
        let w=NSWindow(contentRect:h.frame,styleMask:.borderless,backing:.buffered,defer:true);w.contentView=h;settle(0.3);h.layoutSubtreeIfNeeded()
        let r=h.bitmapImageRepForCachingDisplay(in:h.bounds)!;h.cacheDisplay(in:h.bounds,to:r)
        if let to=ProcessInfo.processInfo.environment["MILK_PICTURES"] {try! r.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:to+"/\(name).png"))}
        check(!w.isVisible,"\(name): no window was shown");w.contentView=nil
    }
    let ask=Milk(box.appendingPathComponent("ask"),library:lib,defaults);picture(MilkView(m:ask),"milk-ask");check(ask.shelf.state == .missing,"looking at the question fetches nothing")
    m.open();_=wait{m.state == .ready};pick("Green");m.star();m.listing=true;picture(ZStack(alignment:.bottom){Color.black;MilkBar(m:m,p:m.presets).padding(20)},"milk-list");m.close();m.remove();settle(0.2);check(!f.fileExists(atPath:m.shelf.folder.path) && m.shelf.state == .missing,"deleting the download leaves nothing")
    defaults.removePersistentDomain(forName:suite)
    quit()
}
