import AppKit
import SwiftUI
import Metal

private func settle(_ s:Double){RunLoop.main.run(until:Date()+s)}
private func waitFor(_ s:Double=8,_ ok:()->Bool)->Bool {let end=Date()+s;while !ok() && Date()<end {settle(0.005)};return ok()}
private func load(_ b:Brush,_ s:Style)->String {var r:String?;b.load(s){r=$0?.why ?? ""};return waitFor(15){r != nil} ? r!:"no answer"}
private func own(_ text:String)->Style {Style(id:"own.txt",name:"own",text:text,file:true)}
/// Made-up music: a beat, a bass line, a chord and some hiss.
private func tune(_ i:Int)->Float {
    let t=Double(i)/48000,beat=exp(-(t*2).truncatingRemainder(dividingBy:1)*6),hiss=Double((i &* 1103515245 &+ 12345)>>8 & 0xffff)/32768-1
    let low=0.4*beat*sin(t*380)+0.12*sin(t*690),chord=sin(t*2073)+sin(t*2764)+sin(t*4146)+0.6*sin(t*9300)
    return Float(low+0.07*chord*(0.6+0.4*sin(t*3))+0.05*hiss*(0.3+beat))
}
private func played(_ seconds:Double,_ m:inout Meter,_ l:Levels){
    for k in 0..<Int(seconds*60) {m.step(1/60,(0..<2048).map{tune(k*800+$0)},48000,l)}
}
private func picture(_ b:Brush,_ n:[Float],_ w:Int,_ h:Int)->[UInt8] {
    let t=b.target(w,h,read:true)!;var ok:Bool?;b.draw(n,t){ok=$0};_=waitFor{ok != nil}
    var px=[UInt8](repeating:0,count:w*h*4);t.getBytes(&px,bytesPerRow:w*4,from:MTLRegionMake2D(0,0,w,h),mipmapLevel:0);return ok==true ? px:[]
}
private func image(_ px:[UInt8],_ w:Int,_ h:Int)->NSImage {
    let c=CGImage(width:w,height:h,bitsPerComponent:8,bitsPerPixel:32,bytesPerRow:w*4,space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGBitmapInfo(rawValue:CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),provider:CGDataProvider(data:Data(px) as CFData)!,decode:nil,shouldInterpolate:true,intent:.defaultIntent)!
    return NSImage(cgImage:c,size:NSSize(width:w,height:h))
}
private func light(_ px:[UInt8])->Double {px.isEmpty ? 0:stride(from:0,to:px.count,by:4).reduce(0.0){$0+0.0722*Double(px[$1])+0.7152*Double(px[$1+1])+0.2126*Double(px[$1+2])}/Double(px.count/4)/255}
private func megabytes()->Double {
    var r=rusage_info_v4();withUnsafeMutablePointer(to:&r){p in p.withMemoryRebound(to:rusage_info_t?.self,capacity:1){_=proc_pid_rusage(getpid(),RUSAGE_INFO_V4,$0)}}
    return Double(r.ri_phys_footprint)/1048576
}
private func cpu()->Double {var r=rusage();getrusage(RUSAGE_SELF,&r);return Double(r.ru_utime.tv_sec+r.ru_stime.tv_sec)+Double(r.ru_utime.tv_usec+r.ru_stime.tv_usec)/1e6}

/// Part of --sound-test: the style language, every built-in style and its cost, drawn into memory. No window.
func checkStyles(_ check:(Bool,String,Any)->Void){
    guard let b=Brush() else{print("     no GPU here: styles not tested");return}
    let good="float3 style(float2 p, Song s) { return s.a; }"
    func said(_ t:String)->String {do throws(StyleError) {_=try Brush.check(t);return ""} catch {return error.why}}
    check(said(good).isEmpty && said(Style.example).isEmpty,"a plain style and the example pass",said(Style.example))
    for s in Style.builtIn {check(said(s.text).isEmpty,"\(s.name) keeps to the rules for everyone",said(s.text))}
    for (text,why) in [("","no function"),("float3 color() { return 1; }","no function"),(good+"\nvoid f() { while (true) {} }","line 2: “while”"),(good+" void f() { do {} }","“do”"),
        ("#include <x>\n"+good,"line 1: “#”"),("%:define A\n"+good,"“%:”"),("/* a\n\n*/ goto x;"+good,"line 3: “goto”"),("/* never ends "+good,"no end"),
        ("float x[[buffer(1)]];"+good,"“[[”"),("float f(int i) { float a[4]; return a[i]; }"+good,"plain number"),("float x<:<:buffer:>:>;"+good,"“<:”"),("device float *q;"+good,"“device”"),("thread float *q;"+good,"“thread”"),("texture2d<float> t;"+good,"“texture2d”"),
        ("template<int n> int f();"+good,"“template”"),("int turn0_;"+good,"“turn0_”"),("wh\\\nile(1);"+good,"“\\”"),("int a = metal::rint(1);"+good,"“metal”"),(good+"\nvoid f() { for (int i : 3) {} }","line 2: “for” needs three"),
        ("void f() { for(;;){} for(;;){} for(;;){} for(;;){} }"+good,"more than 3"),(String(repeating:" ",count:16_400)+good,"16 KB"),
        ("float f(float x) { return x > 9 ? x : f(x + 1); }\n"+good,"line 1: “f” calls itself"),("float g(float x);\nfloat f(float x) { return g(x); }\nfloat g(float x) { return f(x); }"+good,"“g” calls itself, or"),
        ("float f(float x) { float g(float); return g(x); } float g(float x) { return f(x); }"+good,"“g” calls"),("float (f)(float x) { return f(x); }"+good,"belongs to no function"),("float f(float a, float b)(float x) { return 1; }"+good,"belongs to no function")] {
        check(said(text).contains(why),"refused: "+why,said(text))
    }
    // Loops end, whatever they say
    let endless="float3 style(float2 p, Song s) { float n = 0; for (;;) { n += 1; } for (int i = 0; i >= 0;) for (int k = 0; k < 1; k *= 1) n += 1; return n == 64 + 64 * 64 ? float3(0, 1, 0) : float3(1, 0, 0); }"
    var why=load(b,own(endless)),px=picture(b,Meter().numbers,16,9);check(why.isEmpty && px[1]>250 && px[2]<5,"endless loops stop after 64 turns",(why,px.prefix(4)))
    why=load(b,own("float3 style(float2 p, Song s) { int n = 0; for (int i = 0; i < 10; i++) { if (i == 3) continue; if (i == 6) break; n++; } return n == 5 ? float3(0, 1, 0) : float3(1, 0, 0); }"));px=picture(b,Meter().numbers,16,9)
    check(why.isEmpty && px[1]>250,"ordinary loops, break and continue work as written",why)
    why=load(b,own("// one\n"+good.replacingOccurrences(of:"s.a",with:"s.nope")));check(why.hasPrefix("line 2: ") && why.contains("nope"),"a mistake is shown with its line",why)
    check(b.ready,"and the style before it stays usable","")
    why=load(b,own("float3 style(float2 p, Song s) { return log(-1 - abs(p.x)) / 0.0; }"));px=picture(b,Meter().numbers,16,9);check(!px.isEmpty,"nonsense numbers still draw something",why)
    why=load(b,own("float3 style(float2 p, Song s) { float n = 0; for (;;) for (;;) n += clouds(p + n); return n; }"));check(why.contains("slow") && b.tried<256*144,"far too slow is refused before it is drawn large",(why,b.tried))
    why=load(b,own("float3 style(float2 p, Song s) { float a[9]; for (int i = 0; i < 64; i++) a[i * 999] = i; return a[int(p.x * 1e6)]; }"));check(why.contains("plain number"),"writing outside an array is refused",why);check(!load(b,own(good)).contains("could"),"and the next style works","")

    // Every style: draws, moves with the music, is quick
    let l=Levels();var line=[String](),worst=0.0
    for s in Style.builtIn {
        why=load(b,s);var m=Meter();m.step(1/60,nil,48000,l);let silent=picture(b,m.numbers,320,200);played(2,&m,l);let loud=picture(b,m.numbers,320,200)
        let moved=zip(silent,loud).reduce(0){$0+abs(Int($1.0)-Int($1.1))}/max(1,loud.count)
        check(why.isEmpty && light(loud)>0.01 && light(loud)<0.75 && moved>0,"\(s.name) draws",(why,light(silent),light(loud),moved))
        let t=b.target(2560,1440)!;var times=[Double]()
        for _ in 0..<24 {var ok:Bool?;b.draw(m.numbers,t){ok=$0};_=waitFor{ok != nil};times.append(b.spent*1000)}
        let ms=times.sorted()[12];worst=max(worst,ms);line.append(String(format:"%@ %.1f",s.name,ms))
    }
    print("     GPU ms for a picture of 2560 x 1440: "+line.joined(separator:", "));check(worst<12,"every style fits in a 60th of a second",worst)
    // Calm: brightness never changes quickly, and the music does not matter
    _=load(b,Style.builtIn.last!);var m=Meter(),before=0.0,jump=0.0;for i in 0..<120 {m.step(0.1,nil,48000,l);let v=light(picture(b,m.numbers,64,40));if i>0 {jump=max(jump,abs(v-before))};before=v};check(jump<0.01,"Calm never flashes",jump)
    // Beats: two a second at most, on any sound
    var beats=0;m=Meter();for k in 0..<600 {let was=m.numbers[20];m.step(1/60,(0..<2048).map{k%6<3 ? tune($0)*1.6:Float($0)*0},48000,l);if m.numbers[20]>was {beats+=1}};check(beats<=20,"at most two beats a second",beats)
    // Colours
    func cover(_ c:[NSColor])->NSImage {NSImage(size:NSSize(width:60,height:60),flipped:false){r in for (i,k) in c.enumerated() {k.setFill();NSRect(x:0,y:CGFloat(i)*60/CGFloat(c.count),width:60,height:60).fill()};return true}}
    let red=coverColors(cover([.systemRed,.systemBlue])),gray=coverColors(cover([.darkGray,.black]))
    check(red.count==3 && red[0..<2].contains{$0.x>$0.z*1.5} && red[0..<2].contains{$0.z>$0.x*1.5},"colours come from the cover",red);check(gray.count==3 && gray.allSatisfy{abs($0.x-$0.z)<0.25 && $0.max()>0.3},"a black and white cover stays pale",gray)
    let t0=cpu();for k in 0..<600 {m.step(1/60,(0..<2048).map{tune(k*800+$0)},48000,l)};let made=cpu();for k in 0..<600 {for i in 0..<2048 {_=tune(k*800+i)}};print(String(format:"     the numbers for a picture: %.3f ms",((made-t0)-(cpu()-made))/600*1000))
}

/// VISUAL_COST=memory with --test: opened, taken through every style and closed, again and again. What is left must not grow.
/// Each step has its own pool, as each event has in the running app; without that the test itself would hold every picture.
private func keepsMemory(_ f:FakeSound,_ s:Sound)->Bool {
    func rest(_ t:Double){let end=Date()+t;while Date()<end {autoreleasepool{settle(0.05)}}}
    func regions(_ title:String){
        guard ProcessInfo.processInfo.environment["VISUAL_REGIONS"] != nil else{return}
        let t=Process();t.executableURL=URL(fileURLWithPath:"/usr/bin/footprint");t.arguments=["\(getpid())"];print("REGIONS",title);fflush(stdout);try? t.run();t.waitUntilExit()
    }
    let v=visual,born=Date();rest(3);while megabytes()>60 && Date().timeIntervalSince(born)<40 {rest(0.5)}   // launch needs more for a while
    let before=megabytes();var left=[Double](),blocks=[Int]();weak var brush:Brush?;weak var stage:Stage?;var gone=true
    print(String(format:"MEMORY before %.0f MB",before));regions("before")
    for round in 1...6 {
        autoreleasepool{v.show()};rest(0.5);f.play(0.3);s.check();brush=v.brush;stage=v.stage;var most=0.0
        for st in Style.builtIn {autoreleasepool{v.pick(st)};let end=Date()+5;while v.shown != st.id && Date()<end {rest(0.05)};rest(0.3);most=max(most,megabytes())}
        if round==6 {regions("open")}
        autoreleasepool{v.close()};let shut=Date()
        // macOS takes the pictures' memory back when it likes, the last 12 MB up to 40 seconds later: wait for that, but not for ever.
        rest(2);while megabytes()>before+8 && Date().timeIntervalSince(shut)<45 {rest(0.5)}
        let took=Date().timeIntervalSince(shut);gone=gone && brush==nil && stage==nil;left.append(megabytes());blocks.append(liveBlocks())
        print(String(format:"MEMORY round %d: open %.0f MB, closed %.0f MB after %.0f s, %d blocks",round,most,left.last!,took,blocks.last!))
    }
    regions("closed")
    // The first round loads Metal and the views once and for all, so growth counts from the second.
    let grown=(left[5]-left[1])/4,more=(blocks[5]-blocks[1])/4,ok=gone && grown<2 && more<1500 && left.allSatisfy{$0<=before+15}
    print(String(format:"%@ visualizer memory: %+.1f MB and %+d blocks for each opening, %+.0f MB at the end, layer and GPU objects %@",ok ? "PASS":"FAIL",grown,more,left[5]-before,gone ? "gone":"STILL THERE"));return ok
}

/// VISUAL_COST=1 with --test: only measures, with the real display link and made-up sound, before any other test has used memory.
func costVisual()->Int32? {   // the exit status, or nil: an ordinary run
    guard ProcessInfo.processInfo.environment["VISUAL_COST"] != nil else{return nil}
    let p=player,v=visual,d=UserDefaults(suiteName:"local.benjaminx.Needle.cost.\(getpid())")!,f=FakeSound(),s=Sound(p,f,d);s.pid={7};f.signal=tune
    p.transport={_ in};p.receive(["event":"ready"]);p.engine = .ready;p.thisMac=true
    p.now=Song(["id":"spotify:track:v1","name":"Night Crossing","artists":[["name":"June Hollow"]],"duration_ms":194000]);p.playing=true
    v.defaults=d;d.set(true,forKey:"visualOK");d.set("Bars",forKey:"visualStyle");v.calmly={false};v.listen={s};v.rest=0.5
    if ProcessInfo.processInfo.environment["VISUAL_COST"]=="memory" {return keepsMemory(f,s) ? 0:1}
    settle(2);let start=megabytes();let c0=cpu();settle(3);let rest=(cpu()-c0)/3*100;print(String(format:"COST before: %.0f MB, %.1f%% of a core",start,rest))
    v.show();_=waitFor{v.shown=="Bars"};f.play(0.5);s.check()
    for st in Style.builtIn {
        v.pick(st);_=waitFor{v.shown==st.id};settle(1);let c=cpu(),n=v.drawn,t=Date();var gpu=0.0
        for _ in 0..<30 {settle(0.1);gpu+=(v.brush?.spent ?? 0)/30}
        let s=Date().timeIntervalSince(t),fps=Double(v.drawn-n)/s
        print(String(format:"COST %@: %.0f a second, CPU %.1f%% of a core, GPU %.1f%% (%.2f ms), %.0f MB",st.name,fps,(cpu()-c)/s*100,gpu*fps*100,gpu*1000,megabytes()))
    }
    p.playing=false;settle(0.5);var c=cpu(),n=v.drawn;settle(3);print(String(format:"COST paused: %d pictures, CPU %.1f%%, %.0f MB",v.drawn-n,(cpu()-c)/3*100,megabytes()))
    p.playing=true;v.close();settle(3);c=cpu();n=v.drawn;settle(3);print(String(format:"COST closed: %d pictures, CPU %.1f%%, %.0f MB",v.drawn-n,(cpu()-c)/3*100,megabytes()))
    return 0
}

/// Part of --test: the visualizer over the hidden window, its keys, when it stops, and pictures.
func testVisual(_ capture:(String)->Void){
    let suite="local.benjaminx.Needle.visual.\(getpid())",d=UserDefaults(suiteName:suite)!;defer{d.removePersistentDomain(forName:suite)}
    let p=player,v=visual,w=delegate.w!,f=FakeSound(),s=Sound(p,f,d);s.pid={7};f.signal=tune;f.volume=p.volume
    func key(_ code:UInt16,_ c:String="",_ flags:NSEvent.ModifierFlags=[])->Bool {v.key(NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:flags,timestamp:0,windowNumber:w.windowNumber,context:nil,characters:c,charactersIgnoringModifiers:c,isARepeat:false,keyCode:code)!)}
    var bad=[String]();func want(_ ok:Bool,_ why:@autoclosure ()->String){if !ok {bad.append(why())}}
    let engine=p.engine,was=(p.now,p.playing),kept=v.defaults
    let others=Visual.others;Visual.others=[];defer{Visual.others=others}
    v.defaults=d;defer{v.defaults=kept}   // not the real settings: another copy may be under test at the same time
    var visible=true,reduced=false;let seen=v.seen,calmly=v.calmly,spoken=v.spoken,listen=v.listen
    v.seen={visible};v.calmly={reduced};v.spoken={false};v.listen={s};v.rest=0.4;p.engine = .ready;p.playing=true
    let mac=p.thisMac;p.thisMac=true
    let art=NSImage(size:NSSize(width:120,height:120),flipped:false){r in
        NSGradient(colors:[NSColor(red:0.95,green:0.35,blue:0.2,alpha:1),NSColor(red:0.35,green:0.12,blue:0.6,alpha:1)])!.draw(in:r,angle:60);NSColor(red:0.1,green:0.75,blue:0.8,alpha:1).setFill();NSBezierPath(ovalIn:NSRect(x:30,y:25,width:55,height:55)).fill();return true}
    Cover.cache.setObject(art,forKey:"https://i.scdn.co/image/visual" as NSString,cost:16384)
    p.now=Song(["id":"spotify:track:v1","name":"Night Crossing","artists":[["name":"June Hollow"]],"album":["name":"First Light","images":[["url":"https://i.scdn.co/image/visual"]]],"duration_ms":194000])
    try? FileManager.default.removeItem(at:v.folder)
    let start=megabytes()
    want(!v.open && v.brush==nil,"something exists before it is opened");want(!key(123),"a key was taken while closed")
    delegate.toggleVisual();settle(0.4);want(v.open && v.asking && v.style.id==Style.calm,"the first time does not ask");want(f.log.isEmpty,"it listened before the answer");want(v.bar,"the controls faded during the question")
    guard v.brush != nil else{print("VISUAL no GPU");v.close();return}
    /// The layer the GPU draws into does not show up in pictures of a view, so put the same picture there as an image.
    func shot(_ name:String){
        guard let b=v.brush,let stage=v.stage else{return}
        autoreleasepool{   // or 30 MB for each picture stay until the whole test ends
        let px=picture(b,v.meter.numbers,1820,1236),i=NSImageView(frame:stage.bounds);i.image=image(px,1820,1236);i.imageScaling = .scaleAxesIndependently;stage.addSubview(i);settle(0.05);capture(name);i.removeFromSuperview()
        }
    }
    shot("visual-ask");v.agree(true);want(waitFor{v.shown==v.style.id && v.style.id=="Bars"},"the first style is \(v.style.name)")
    func go(_ seconds:Double){let end=Date()+seconds;while Date()<end {f.play(0.02);settle(0.018)}}
    settle(0.1);want(f.log==["open 7"] && s.big,"it does not listen: \(f.log)");s.check();go(0.6);s.check();go(1)
    want(v.meter.numbers[19]>0.1,"the music does not reach the picture: \(v.meter.numbers[19]) \(s.state)")
    want(!v.bar,"the controls do not fade");shot("visual-quiet");v.wake();settle(0.5);v.wake();go(0.1);want(v.bar,"the mouse does not bring them back");shot("visual-bars")
    // Pace and cost with the real display link
    let n0=v.drawn,c0=cpu(),t0=Date();go(2);let spent=Date().timeIntervalSince(t0),rate=Double(v.drawn-n0)/spent,work=(cpu()-c0)/spent*100
    print(String(format:"VISUAL %.1f pictures a second, %.1f%% of a core, GPU %.2f ms a picture, %.0f MB more than before it was opened",rate,work,(v.brush?.spent ?? 0)*1000,megabytes()-start))
    want(rate>20 && rate<61.5,"\(rate) pictures a second")
    // Left and right go through all styles
    var names=[v.style.name];for _ in 1..<v.styles.count {want(key(124),"right arrow not taken");want(waitFor{v.shown==v.style.id},"\(v.style.name) did not load: \(v.error)");s.check();go(0.25);names.append(v.style.name);shot("visual-"+v.style.name.lowercased())}
    want(Set(names).count==Style.builtIn.count && names.count>=9,"styles \(names)");want(v.style.id==Style.calm && !s.big,"Calm listens");_=key(123);want(v.style.name=="Lights","left arrow went to \(v.style.name)");_=waitFor{v.shown==v.style.id};want(s.big,"it no longer listens")
    want(d.string(forKey:"visualStyle")=="Lights","the choice is not kept")
    // Stops
    func stopped(_ why:String){settle(0.15);let n=v.drawn;settle(0.25);want(v.drawn==n && v.stage?.ticking==false && !s.big && !f.running,"still busy when \(why): \(v.drawn-n) pictures, listening \(f.running)")}
    func runs(_ why:String){settle(0.2);let n=v.drawn;settle(0.25);want(v.drawn>n && s.big,"does not go on after \(why)")}
    visible=false;NotificationCenter.default.post(name:NSWindow.didChangeOcclusionStateNotification,object:w);stopped("covered");visible=true;NotificationCenter.default.post(name:NSWindow.didChangeOcclusionStateNotification,object:w);runs("being covered")
    p.playing=false;stopped("paused");want(v.bar,"no controls while paused");let n1=v.drawn;_=key(123);_=waitFor{v.shown==v.style.id};settle(0.2);want(v.drawn>n1 && v.drawn<n1+4,"a new style while paused drew \(v.drawn-n1) pictures");stopped("paused with a new style");p.playing=true;runs("a pause")
    // Keys
    let old=p.transport;var sent=[String]();p.engine = .missing;p.transport={b in let m=try! JSONSerialization.jsonObject(with:b) as! Object;sent.append(m["op"] as! String)}
    let row=p.selected;want(key(49," ") && sent.count==1,"Space sent \(sent)");want(key(36,"\r") && key(125) && sent.count==1 && p.selected==row,"Return or an arrow reached the list behind");p.transport=old;p.engine = .ready;p.playing=true
    want(!key(46,"m") && v.open,"M is taken");want(!key(37,"l") && !v.open,"L does not make way for the lyrics");want(v.brush==nil && !s.big && !f.running,"closed, but not gone")
    delegate.toggleVisual();want(v.open && !v.asking,"asks again");_=waitFor{v.shown==v.style.id};var n2=v.drawn;settle(0.3);want(v.drawn>n2,"opened again, but it draws nothing");want(key(53) && !v.open,"Escape does not close it");delegate.toggleVisual();want(key(9,"v") && !v.open,"V does not close it")
    delegate.toggleVisual();v.close();delegate.toggleVisual();_=waitFor{v.shown==v.style.id};settle(0.2);n2=v.drawn;settle(0.3);want(v.drawn>n2 && v.stage != nil,"closed and opened at once, it draws nothing");v.close()
    // Another engine's place
    Visual.others=[Visual.Other(style:Style(id:"other",name:"Other",text:"",file:false),view:{_ in AnyView(Color.gray)})]
    delegate.toggleVisual();v.styles.first{$0.id=="other"}.map(v.pick);settle(0.3);want(v.style.id=="other" && v.shown=="other" && v.stage==nil && v.going && s.big,"another engine: \(v.style.id), going \(v.going), listening \(s.big)")
    p.playing=false;settle(0.2);want(!v.going && !s.big,"another engine is not told to rest");p.playing=true
    v.pick(Style.builtIn[0]);n2=v.drawn;want(waitFor{v.drawn>n2+5},"no picture after another engine");v.close();Visual.others=[]
    // Own styles
    delegate.toggleVisual();v.openFolder();want(v.styles.last?.name=="Example" && v.styles.last?.file==true,"the example is not listed: \(v.styles.map{$0.id})")
    v.pick(v.styles.last!);want(waitFor{v.shown=="Example.txt"},"the example does not run: \(v.error)");s.check();go(1.5);v.wake();go(0.5);shot("visual-example")
    func write(_ t:String){try! t.write(to:v.folder.appendingPathComponent("Mine.txt"),atomically:true,encoding:.utf8)}
    write("float3 style(float2 p, Song s) {\n  return s.oops;\n}");want(waitFor{v.styles.contains{$0.id=="Mine.txt"}},"a new file is not noticed")
    v.pick(v.styles.first{$0.id=="Mine.txt"}!);want(waitFor{!v.error.isEmpty},"no error for a broken style");_=waitFor{v.shown==v.style.id};want(v.style.id==Style.calm && v.error.hasPrefix("Mine.txt: line 2") && v.note==v.error,"broken: \(v.style.name), \(v.error)");shot("visual-broken")
    write("float3 style(float2 p, Song s) {\n  return s.a;\n}");want(waitFor{v.shown=="Mine.txt"} && v.error.isEmpty,"a mended file is not picked up: \(v.error)")
    write("while");want(waitFor{v.error.contains("while")},"breaking the style on the screen: \(v.error)")
    try! Data([0xff,0xfe,0x00,0xd8]).write(to:v.folder.appendingPathComponent("Binary.txt"));_=waitFor{v.styles.contains{$0.id=="Binary.txt"}};v.styles.first{$0.id=="Binary.txt"}.map(v.pick);want(waitFor{v.error.hasPrefix("Binary.txt")},"a file that is no text: \(v.error)")
    // What VoiceOver sees: only the visualizer, every control named
    func get(_ e:AXUIElement,_ k:String)->AnyObject? {var x:AnyObject?;return AXUIElementCopyAttributeValue(e,k as CFString,&x) == .success ? x:nil}
    var all=[(role:String,name:String)]();func walk(_ e:AXUIElement){
        let role=get(e,"AXRole") as? String ?? "";if role=="AXApplication" {return};if !(get(e,"AXSubrole") as? String ?? "").hasSuffix("Button") {all.append((role,["AXDescription","AXTitle"].compactMap{get(e,$0) as? String}.first{!$0.isEmpty} ?? ""))}
        for c in get(e,"AXChildren") as? [AXUIElement] ?? [] {walk(c)}
    }
    v.rest=60;v.wake()
    for _ in 0..<20 where !all.contains(where:{$0.name.hasPrefix("Close visualizer")}) {settle(0.15);all=[];let me=AXUIElementCreateApplication(getpid());AXUIElementSetMessagingTimeout(me,3);for x in get(me,"AXWindows") as? [AXUIElement] ?? [] where get(x,"AXTitle") as? String=="Faster Spotify" {walk(x)}}
    let press=all.filter{["AXButton","AXMenuButton","AXPopUpButton","AXTextField","AXSlider"].contains($0.role)};want(press.count>=8 && press.allSatisfy{!$0.name.isEmpty} && !press.contains{$0.role=="AXTextField"},"controls \(press)")
    #if LYRICS
    // Behind the words
    v.pick(v.styles[2]);_=waitFor{v.shown==v.style.id};full.fill={_ in};full.spoken={false};full.rest=60;let box=full.kept;full.kept=d
    func big(_ c:String,_ code:UInt16=0)->Bool {full.key(NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[],timestamp:0,windowNumber:w.windowNumber,context:nil,characters:c,charactersIgnoringModifiers:c,isARepeat:false,keyCode:code)!)}
    lyrics.keep(true);lyrics.shelf.keep(p.now!.key,["syncedLyrics":(0..<30).map{String(format:"[00:%02d.00]",$0*2)+["Paper boats on a silver stream","Count the lanterns, one by one","Hold the kite until it sings"][$0%3]}.joined(separator:"\n")]);settle(0.1);lyrics.turn(true);p.elapsed=21
    full.toggle();want(full.open && full.behind && v.open && v.words,"F does not put the words over the visualizer");settle(0.5);want(lyrics.current != nil,"no words: \(lyrics.page)");s.check();go(0.8);shot("full-visual")
    let before=v.style.name;want(big("n") && waitFor{v.shown==v.style.id} && v.style.name != before,"N does not go on");_=big("p");_=waitFor{v.shown==v.style.id};want(v.style.name==before,"P does not go back: \(v.style.name)")
    want(big("v") && !full.behind && !v.open && full.open && !s.big,"V does not go back to the cover");settle(0.3);capture("full-from-visual");_=big("v");want(full.behind && v.open,"V does not bring the visualizer")
    want(big("",53) && !full.open && v.open && !v.words,"Esc does not leave the visualizer as it was");v.close();full.toggle();want(full.behind && v.open,"the choice is not kept");_=big("f");want(!full.open && !v.open,"something stays open")
    lyrics.turn(false);lyrics.keep(false);full.kept=box;delegate.toggleVisual();v.rest=60
    #endif
    // Reduce Motion
    v.pick(v.styles[2]);_=waitFor{v.shown==v.style.id};reduced=true;v.motion();_=waitFor{v.shown==v.style.id};want(v.style.id==Style.calm && !s.big && v.note.contains("Reduce Motion"),"Reduce Motion shows \(v.style.name)");_=key(124);want(v.style.id==Style.calm,"and lets \(v.style.name) through");shot("visual-calm")
    v.close();delegate.toggleVisual();want(v.style.id==Style.calm && !v.asking,"opened with Reduce Motion: \(v.style.name)");reduced=false
    p.ready=false;settle(0.05);want(!v.open,"signing out leaves it open");p.ready=true
    settle(0.5);print(String(format:"VISUAL closed again: %.0f MB more than before",megabytes()-start))
    try? FileManager.default.removeItem(at:v.folder);v.seen=seen;v.calmly=calmly;v.spoken=spoken;v.listen=listen;v.rest=3;p.engine=engine;p.thisMac=mac;p.now=was.0;p.playing=was.1
    check(bad.isEmpty,"visualizer\n - "+bad.joined(separator:"\n - "))
}
