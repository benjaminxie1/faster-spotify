import AppKit
import SwiftUI
/// Colours that can be read, a cover's colour, how pages divide small windows, page states, and pictures to hold beside the design.
func testDesign(_ p:Player,_ view:NSView,_ songs:[Object],_ capture:(String)->Void){
    var bad=[String]();func want(_ ok:Bool,_ why:@autoclosure ()->String){if !ok {bad.append(why())}}
    let turn={(s:Double) in RunLoop.main.run(until:Date()+s)}
    // Small text: at least 4.5 to 1 on everything it sits on
    func rgb(_ c:Color)->Tints.RGB {let n=NSColor(c).usingColorSpace(.sRGB)!;return .init(n.redComponent,n.greenComponent,n.blueComponent)}
    func contrast(_ a:Tints.RGB,_ b:Tints.RGB)->Double {let x=Tints.light(a),y=Tints.light(b);return (max(x,y)+0.05)/(min(x,y)+0.05)}
    /// What `c` looks like over `under`, when it lets some of that through.
    func over(_ c:Color,_ under:Tints.RGB)->Tints.RGB {under+(rgb(c)-under)*NSColor(c).usingColorSpace(.sRGB)!.alphaComponent}
    let sides=[("dark",NSAppearance.Name.darkAqua),("light",.aqua)].map{($0,NSAppearance(named:$1)!)}
    for (side,look) in sides {look.performAsCurrentDrawingAppearance{
        for (n,g) in [("window",Ink.window),("panel",Ink.panel),("surface",Ink.surface),("hover",Ink.hover),("overlay",Ink.overlay)] {
            for (m,t) in [("text",Ink.text),("second",Ink.second),("danger",Ink.danger)]+Accent.all.map({($0.id,$0.fill.color)}) {let c=contrast(rgb(t),rgb(g));want(c>=4.5,"\(side): \(m) on \(n) is \(c)")}
        }
        for a in Accent.all {for f in [a.fill,a.over] {let c=contrast(rgb(Ink.onAccent),rgb(f.color));want(c>=4.5,"\(side): text on \(a.id) is \(c)")}}
        want(contrast(rgb(Ink.faint),rgb(Ink.panel))>=4.5,"\(side): waiting lyrics are \(contrast(rgb(Ink.faint),rgb(Ink.panel)))")
        want(contrast(rgb(Ink.second),rgb(Ink.active))>=4.5,"\(side): a resting button is \(contrast(rgb(Ink.second),rgb(Ink.active)))")
    }}
    func flat(_ c:[CGFloat],_ size:Int=64,edge:Bool=false)->NSImage {
        let g=CGContext(data:nil,width:size,height:size,bitsPerComponent:8,bytesPerRow:0,space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue)!
        g.setFillColor(edge ? .black:CGColor(srgbRed:c[0],green:c[1],blue:c[2],alpha:1));g.fill(CGRect(x:0,y:0,width:size,height:size))
        if edge {g.setFillColor(CGColor(srgbRed:c[0],green:c[1],blue:c[2],alpha:1));g.fill(CGRect(x:size/5,y:size/5,width:size*3/5,height:size*3/5))}
        return NSImage(cgImage:g.makeImage()!,size:.zero)
    }
    let whole={(i:NSImage) in Tints.accent(i.cgImage(forProposedRect:nil,context:nil,hints:nil)!)!}
    for i in 0..<48 {
        let n=NSColor(hue:CGFloat(i%16)/16,saturation:[0,0.5,1][i/16],brightness:0.9,alpha:1).usingColorSpace(.sRGB)!
        let cover=whole(flat([n.redComponent,n.greenComponent,n.blueComponent]))
        for (side,look) in sides {look.performAsCurrentDrawingAppearance{
            let top=side=="dark" ? Tints.wash(cover):Tints.lightWash(cover),about=top+(rgb(Ink.window)-top)*0.45   // the line under the title starts there
            want(contrast(rgb(Ink.text),top)>=4.5,"\(side): text on wash \(i): \(contrast(rgb(Ink.text),top))");want(contrast(rgb(Ink.second),about)>=4.5,"\(side): second on wash \(i): \(contrast(rgb(Ink.second),about))")
            let bar=rgb(Tints.bar(cover));for (m,t) in [("text",Ink.text),("second",Ink.second)] {want(contrast(rgb(t),bar)>=4.5,"\(side): \(m) on the player bar \(i): \(contrast(rgb(t),bar))")}
            for a in Accent.all {let c=contrast(rgb(a.fill.color),over(a.tint.color,over(Ink.badge,top)));want(c>=4.5,"\(side): \(a.id) label in the top bar over wash \(i) is \(c)")}
        }}
    }
    let red=whole(flat([0.8,0.1,0.1],edge:true));want(red.x>red.y*3 && red.x>red.z*3,"a black border hid the red: \(red)")
    want(Tints.accent(flat([0,0,0]).cgImage(forProposedRect:nil,context:nil,hints:nil)!) != nil,"an all black cover")
    // Once per cover
    let t=Tints();t.learn("a",flat([0.1,0.6,0.2]));t.learn("a",flat([0.9,0,0]));want(t.found.isEmpty,"the colour was worked out on the main thread");turn(0.3)
    want(t.found.count==1 && t.found["a"]!.y>t.found["a"]!.x,"one colour, from the first picture: \(t.found)")
    for i in 0..<700 {t.learn("k\(i)",flat([0.1,0.6,0.2],2))};turn(0.5);want(t.asked.count<=300 && t.found.count<=300,"colours pile up: \(t.found.count)")
    // Columns
    want(Columns(300).tight && !Columns(400).tight && Columns(700,plain:true).album==0,"narrow and album columns");want(Columns(400).album==0 && Columns(400).heart==0 && Columns(700).album==196 && Columns(3000).album==360,"columns")

    // Pages, with covers made here
    let w=delegate.w!,was=w.frame,old=p.transport,tones:[[CGFloat]]=[[0.62,0.33,0.12],[0.15,0.45,0.5],[0.35,0.42,0.3],[0.55,0.55,0.58],[0.2,0.3,0.6],[0.7,0.35,0.4],[0.8,0.6,0.25],[0.3,0.2,0.4]]
    func art(_ i:Int)->String {"https://i.scdn.co/image/test\(i)"}
    for (i,c) in tones.enumerated() {Cover.cache.setObject(flat(c,424,edge:i%2==1),forKey:art(i) as NSString)}
    var fail=false,rows=songs.enumerated().map{i,s in s.merging(["album":["name":((s["album"] as! Object)["name"])!,"images":[["url":art(i)]]] as Object]){$1}}
    p.transport={let m=try! JSONSerialization.jsonObject(with:$0) as! Object
        let op=m["op"] as! String,data:Any=op=="queue" ? ["queue":rows]:op=="liked" || op=="playlist" ? ["items":rows,"more":false] as Object:rows as Any
        if op != "hold" {p.receive(fail ? ["id":m["id"]!,"error":"Can’t reach Spotify. Check your connection."]:["id":m["id"]!,"data":data])}}
    let list=Song(["id":"night","name":"Slow Sunday","kind":"playlist","owner":["Priya"],"images":[["url":art(0)]]])!
    func views(_ v:NSView)->[NSView] {[v]+v.subviews.flatMap(views)}
    func size(_ x:CGFloat,_ y:CGFloat){w.setFrame(NSRect(x:was.minX,y:was.minY,width:x,height:y),display:true);turn(0.3)}
    func pixel(_ x:CGFloat,_ y:CGFloat)->NSColor {
        let r=view.bitmapImageRepForCachingDisplay(in:view.bounds)!;view.cacheDisplay(in:view.bounds,to:r);let k=CGFloat(r.pixelsWide)/view.bounds.width
        return r.colorAt(x:Int(x*k),y:Int(y*k))!
    }
    p.showQueue=false;p.query="";p.pages=[:];p.thisMac=true;p.selected=0
    p.receive(["event":"state","data":["item":rows[1],"is_playing":true,"progress_ms":56000] as Object])
    size(1280,800);p.navigate("playlist",list);turn(0.5);capture("playlist")
    for _ in 0..<30 where Tints.shared.found[art(0)]==nil {turn(0.1)}   // worked out in the background, later on a busy Mac
    want(Tints.shared.found[art(0)] != nil,"the page's cover gave no colour");let c=pixel(sideWidth+6,4);want(c.redComponent>c.blueComponent+0.1,"no gradient at the top of the page: \(c)")
    if let l=views(view).compactMap({$0 as? NSScrollView}).max(by:{$0.frame.width<$1.frame.width}) {
        size(1280,500);l.contentView.scroll(to:NSPoint(x:0,y:360));l.reflectScrolledClipView(l.contentView);turn(0.3)
        let g=pixel(sideWidth+6,4);want(abs(g.redComponent-g.blueComponent)<0.05,"the gradient stayed when the page was scrolled: \(g)")
        // Opening or closing the queue leaves the page where it is
        for y in [200.0,0] {
            l.contentView.scroll(to:NSPoint(x:0,y:y));l.reflectScrolledClipView(l.contentView);turn(0.2)
            for _ in 0..<2 {p.openQueue();turn(0.4);want(abs(l.contentView.bounds.minY-y)<1,"the queue moved the page from \(y) to \(l.contentView.bounds.minY)")}
        }
        size(1280,800)
    }else{want(false,"no list")}
    p.openQueue();turn(0.5);capture("playlist-queue");p.showQueue=false
    testLook(p,pixel,capture,&bad)
    testThemes(p,view,pixel,capture,&bad)
    testGlide(p,capture,&bad)
    p.navigate("liked");turn(0.4);capture("liked")
    // The smallest window
    size(845,510);p.navigate("playlist",list);p.openQueue();turn(0.5);capture("small")
    want(w.contentMinSize.width<=845 && w.frame.width==845,"the smallest window needs \(w.contentMinSize) and is \(w.frame.width)");p.showQueue=false
    size(was.width,was.height)
    // States
    fail=true;p.navigate("recent");p.load(force:true);turn(0.3);want(p.rows.isEmpty && !p.pageError.isEmpty,"no error to show");capture("error")
    fail=false;rows=[];p.navigate("recent");p.load(force:true);turn(0.3);capture("empty")
    let quiet=p.transport;p.transport={_ in};p.pages=[:];p.navigate("liked");turn(0.7);want(p.busy,"not loading");capture("loading");p.transport=quiet
    // The device list, which opens in a window of its own
    let phase=p.engine
    func picker(_ name:String)->CGFloat {
        let v=NSHostingView(rootView:Panel(p:p).devices);v.frame=NSRect(origin:.zero,size:v.fittingSize);v.appearance=NSAppearance(named:.darkAqua);v.layoutSubtreeIfNeeded();turn(0.1)
        let rep=v.bitmapImageRepForCachingDisplay(in:v.bounds)!;v.cacheDisplay(in:v.bounds,to:rep);try! rep.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:FileManager.default.currentDirectoryPath+"/"+name+".png"))
        return v.frame.height
    }
    let some:[Object]=[["id":"here","name":"Mac"],["id":"k","name":"Kitchen speaker","type":"Speaker"],["id":"f","name":"Pixel 9","type":"Smartphone"]],closed:[Object]=[["id":NSNull(),"name":"Living Room","type":"Speaker","is_restricted":true,"is_playing":true],["id":"tv","name":"Bedroom TV","type":"TV","is_restricted":true]]
    p.outputs=some.compactMap(Output.init);p.localID="here";p.targetID="k";p.engine = .ready;_=picker("devices")
    p.outputs=(Array(some.prefix(2))+closed).compactMap(Output.init);want(p.outputs.count==4,"a locked device is missing");p.sought=true;_=picker("devices-locked")
    want(AirPlay.settings.absoluteString=="x-apple.systempreferences:com.apple.Sound-Settings.extension","AirPlay goes to \(AirPlay.settings)")
    // As VoiceOver reads the list, in a window of its own. Needs an unlocked screen, like every check that reads a window.
    let shown=NSWindow(contentRect:NSRect(x:0,y:0,width:334,height:478),styleMask:[.titled],backing:.buffered,defer:false);shown.isReleasedWhenClosed=false;shown.title="Devices test"
    shown.contentView=NSHostingView(rootView:Panel(p:p).devices);conceal(shown);shown.orderFrontRegardless()
    func get(_ e:AXUIElement,_ k:String)->AnyObject? {var v:AnyObject?;return AXUIElementCopyAttributeValue(e,k as CFString,&v) == .success ? v:nil}
    var read=[(el:AXUIElement,role:String,name:String)]()
    func walk(_ e:AXUIElement,_ deep:Int=0){
        read.append((e,get(e,"AXRole") as? String ?? "",["AXDescription","AXTitle","AXValue"].compactMap{get(e,$0) as? String}.filter{!$0.isEmpty}.joined(separator:", ")))
        if deep<30 {for c in get(e,"AXChildren") as? [AXUIElement] ?? [] {walk(c,deep+1)}}
    }
    for _ in 0..<30 where !read.contains(where:{$0.name.contains("Kitchen speaker")}) {
        read=[];let me=AXUIElementCreateApplication(getpid());AXUIElementSetMessagingTimeout(me,3)
        for w in get(me,"AXWindows") as? [AXUIElement] ?? [] where get(w,"AXTitle") as? String=="Devices test" {walk(w)};turn(0.15)
    }
    print("DEVICES",read.filter{!$0.name.isEmpty}.map{$0.role+" "+$0.name})
    for n in ["Living Room","Bedroom TV"] {let r=read.first{$0.name.contains(n)};want(r?.role != "AXButton" && r?.name.contains("Spotify doesn’t let other apps control this")==true,"\(n) reads as \(r?.role ?? "-") \(r?.name ?? "-")")}
    want(read.contains{$0.name.contains("Living Room") && $0.name.contains("Playing now")},"no word that it is playing")
    var opened=[URL]();let openWas=AirPlay.open;AirPlay.open={opened.append($0)}
    want(opened.isEmpty,"Sound settings opened by themselves")
    if let r=read.first(where:{$0.role=="AXButton" && $0.name.contains("AirPlay")}) {want(r.name.contains("all of the Mac’s sound"),"AirPlay reads as \(r.name)");AXUIElementPerformAction(r.el,"AXPress" as CFString);turn(0.2)} else {want(false,"no AirPlay row")}
    want(opened.map(\.absoluteString)==["x-apple.systempreferences:com.apple.Sound-Settings.extension"],"AirPlay opened \(opened)");AirPlay.open=openWas;shown.close()
    // The hint only after Refresh, and never beside a Google speaker
    let was2=p.transport;var answer=some;p.transport={let m=try! JSONSerialization.jsonObject(with:$0) as! Object;p.receive(["id":m["id"]!,"data":["devices":answer] as Object])}
    p.listDevices();want(!p.hintGoogle,"the hint shows before anyone looked for a speaker");p.listDevices(again:true);want(p.hintGoogle,"no hint after Refresh")
    answer=some+[["id":"g","name":"Nest","type":"CastAudio"]];p.listDevices(again:true);want(!p.hintGoogle,"the hint shows beside a Google speaker");p.listDevices();p.transport=was2
    // The most it can hold, in the smallest window
    for (name,phase) in [("devices-full",Engine.Phase.ready),("devices-setup",.missing)] {
        p.engine=phase;p.sought=true;p.outputs=(some+closed+(0..<9).map{["id":NSNull(),"name":"Room \($0)","is_restricted":true]}).compactMap(Output.init)
        let h=picker(name);want(h<=478,"\(name) is \(h) points high")
    }
    p.sought=false;p.engine=phase
    p.outputs=[];p.targetID="local";p.localID="";p.thisMac=false
    p.transport=old;p.pages=[:];p.query="";p.message="";p.back=[];p.forwardStack=[];p.navigate("recent");turn(0.2)
    check(bad.isEmpty,"design\n - "+bad.joined(separator:"\n - "))
}
/// The View menu's choices change every open window at once, and are kept.
func testLook(_ p:Player,_ pixel:(CGFloat,CGFloat)->NSColor,_ capture:(String)->Void,_ bad:inout [String]){
    func want(_ ok:Bool,_ why:@autoclosure ()->String){if !ok {bad.append(why())}}
    let turn={RunLoop.main.run(until:Date()+0.4)},look=Look.shared
    guard let menu=NSApp.mainMenu?.item(withTitle:"View")?.submenu,let colours=menu.item(withTitle:"Accent Color")?.submenu else{want(false,"no View menu");return}
    func pick(_ m:NSMenu,_ title:String){let i=m.indexOfItem(withTitle:title);m.performActionForItem(at:i);_=delegate.validateMenuItem(m.item(at:i)!);want(m.item(at:i)!.state == .on,"\(title) is not ticked")}
    func near(_ c:NSColor,_ n:Int)->Bool {let a=c,b=Two.hex(n);return abs(a.redComponent-b.redComponent)+abs(a.greenComponent-b.greenComponent)+abs(a.blueComponent-b.blueComponent)<0.06}
    func dot()->NSColor {pixel(sideWidth+Size.page+8,328)}
    func hue(_ c:NSColor,_ n:Int)->Bool {c.saturationComponent>0.3 && abs(c.hueComponent-Two.hex(n).hueComponent)<0.04}   // the screen's profile shifts strong colours, not their hue
    want(look.side == .dark && look.accent.id=="green" && near(pixel(4,300),0x15181C),"does not start dark and green: \(pixel(4,300))")
    pick(menu,"Light");turn();want(near(pixel(4,300),0xFFFFFF),"the sidebar stayed dark: \(pixel(4,300))");capture("light-playlist")
    p.openQueue();turn();capture("light-queue");p.showQueue=false
    pick(colours,"Pink");turn();want(hue(dot(),0xBC2468),"the play button is not pink: \(dot())");capture("light-pink")
    let keys=NSHostingView(rootView:KeysView(groups:keyLines()));keys.frame=NSRect(origin:.zero,size:keys.fittingSize);keys.layoutSubtreeIfNeeded()
    let rep=keys.bitmapImageRepForCachingDisplay(in:keys.bounds)!;keys.cacheDisplay(in:keys.bounds,to:rep);try! rep.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:FileManager.default.currentDirectoryPath+"/light-keys.png"))
    let box0=Palette(delegate.choices(),over:delegate.w),back=box0.contentView!,shot=back.bitmapImageRepForCachingDisplay(in:back.bounds)!
    back.layoutSubtreeIfNeeded();back.cacheDisplay(in:back.bounds,to:shot);try! shot.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:FileManager.default.currentDirectoryPath+"/light-palette.png"))
    // Text fields and drawing code get these through NSColor, which must keep both sides
    let ink=NSColor(Ink.text);var both=[CGFloat]();for n in [NSAppearance.Name.darkAqua,.aqua] {NSAppearance(named:n)!.performAsCurrentDrawingAppearance{both.append(ink.usingColorSpace(.sRGB)!.redComponent)}}
    want(both[0]>0.9 && both[1]<0.1,"a colour lost its light side: \(both)");box0.close()
    pick(menu,"Follow System");want(NSApp.appearance==nil,"does not follow the system")
    pick(menu,"Dark");turn();want(near(pixel(4,300),0x15181C) && hue(dot(),0xFF8AB5),"not dark and pink again: \(dot())");capture("dark-pink")
    pick(colours,"Green");turn()
    let name="local.needle.looktest",box=UserDefaults(suiteName:name)!
    let one=Look(box);one.choose(Look.Side.light);one.choose(Accent.all[2]);let two=Look(box);want(two.side == .light && two.accent==Accent.all[2],"the choice was not kept")
    box.removePersistentDomain(forName:name);look.apply()
}
/// The queue and the library glide in as one piece, old results dim, and with Reduce Motion both happen at once. Pictures halfway and after.
func testGlide(_ p:Player,_ capture:(String)->Void,_ bad:inout [String]){
    func want(_ ok:Bool,_ why:@autoclosure ()->String){if !ok {bad.append(why())}}
    let w=delegate.w!,panel=w.contentView!,turn={(s:Double) in RunLoop.main.run(until:Date()+s)}
    func picture(_ v:NSView)->NSBitmapImageRep {let r=v.bitmapImageRepForCachingDisplay(in:v.bounds)!;v.cacheDisplay(in:v.bounds,to:r);return r}
    /// How much of the window differs, from 0 to 1.
    func apart(_ a:NSBitmapImageRep,_ b:NSBitmapImageRep)->Double {
        var n=0,all=0
        for y in stride(from:0,to:a.pixelsHigh,by:9) {for x in stride(from:0,to:a.pixelsWide,by:9) {all+=1
            let c=a.colorAt(x:x,y:y)!,d=b.colorAt(x:x,y:y)!;if abs(c.redComponent-d.redComponent)+abs(c.greenComponent-d.greenComponent)+abs(c.blueComponent-d.blueComponent)>0.06 {n+=1}}}
        return Double(n)/Double(all)
    }
    let calm=NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    func play(_ name:String,_ v:NSView,still:Bool,_ act:()->Void){
        let before=picture(v);act();turn(still ? 0.02:0.07);let half=picture(v);if !still {capture("glide-"+name)};turn(0.6);let after=picture(v);if !still {capture("glide-"+name+"-after")}
        want(apart(before,after)>0.03,"\(name) changed nothing");let left=apart(half,after)
        if still {want(left<0.01,"\(name) still moves with Reduce Motion: \(left)")} else if !calm {want(left>0.003,"\(name) does not glide: \(left)")}
    }
    let calmPanel=NSHostingView(rootView:Panel(p:p).environment(\._accessibilityReduceMotion,true))
    for (still,v) in [(false,panel),(true,calmPanel as NSView)] {
        w.contentView=v;turn(0.4);w.makeFirstResponder(nil)   // or the blinking cursor counts as a change
        play("queue",v,still:still){p.showQueue=true};play("queue-away",v,still:still){p.showQueue=false}
        play("library",v,still:still){p.slim=true};play("library-back",v,still:still){p.slim=false}
        play("dim",v,still:still){p.stale=true};p.stale=false;turn(0.4)
    }
    w.contentView=panel;turn(0.3)
}
/// Sign-in and setup: a picture of every state, and that each fits the smallest window.
func testWelcome(_ p:Player,_ capture:(String)->Void){
    var bad=[String]();func want(_ ok:Bool,_ why:@autoclosure ()->String){if !ok {bad.append(why())}}
    let w=delegate.w!,was=w.frame,turn={RunLoop.main.run(until:Date()+0.1)},status=p.status
    func size(_ x:CGFloat,_ y:CGFloat){w.setFrame(NSRect(x:was.minX,y:was.minY,width:x,height:y),display:true);turn()}
    func natural<V:View>(_ v:V)->NSSize {NSHostingView(rootView:v).fittingSize}
    capture("login")
    p.askID=true;turn();capture("clientid")
    size(845,510);capture("clientid-small");want(w.frame.size==NSSize(width:845,height:510),"the smallest window became \(w.frame.size)")
    p.askID=false;turn();capture("login-small")
    p.status="Spotify didn’t answer. Check your connection and try again.";turn();capture("login-error");p.status=status
    p.connecting=true;turn();capture("login-wait");p.connecting=false
    size(was.width,was.height)
    want(natural(Masthead()).width<=845-48,"the title does not fit on one line: \(natural(Masthead()))")
    // The first-time screen, with the footer and room for an error of two lines under it
    for h:CGFloat in [510,545] {let need=natural(ClientID(p:p,art:ClientID.art(h)).frame(width:845)).height+36+31;want(need<=h,"the client ID screen needs \(need) of \(h) points")}
    // An open dialog does not keep the app from quitting. Announced, not opened, so nothing shows.
    final class Holder:NSWindow {let one=NSWindow();override var sheets:[NSWindow] {[one]}}
    let holder=Holder();NotificationCenter.default.post(name:NSWindow.willBeginSheetNotification,object:holder);turn();want(!holder.one.preventsApplicationTerminationWhenModal,"an open dialog blocks Quit")
    for (name,phase) in [("setup1",Engine.Phase.missing),("setup-download",.installing),("setup2",.needsKey),("setup-start",.starting),("setup3",.needsPairing),("setup4",.ready),("setup-error",.failed("The player quit unexpectedly (code 1)."))] {
        p.engine=phase
        let v=NSHostingView(rootView:Setup(p:p));v.frame=NSRect(origin:.zero,size:v.fittingSize);v.appearance=NSAppearance(named:.darkAqua);v.layoutSubtreeIfNeeded()
        want(v.frame.height<=510,"\(name) is \(v.frame.height) points high")
        let rep=v.bitmapImageRepForCachingDisplay(in:v.bounds)!;v.cacheDisplay(in:v.bounds,to:rep)
        try! rep.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:FileManager.default.currentDirectoryPath+"/\(name).png"))
    }
    Look.shared.choose(Look.Side.light);p.engine = .needsKey;turn();capture("light-login");p.askID=true;turn();capture("light-clientid");p.askID=false
    let v=NSHostingView(rootView:Setup(p:p));v.frame=NSRect(origin:.zero,size:v.fittingSize);v.layoutSubtreeIfNeeded()
    let rep=v.bitmapImageRepForCachingDisplay(in:v.bounds)!;v.cacheDisplay(in:v.bounds,to:rep);try! rep.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:FileManager.default.currentDirectoryPath+"/light-setup.png"))
    Look.shared.choose(Look.Side.dark);p.engine = .failed("The player quit unexpectedly (code 1).");turn()
    check(bad.isEmpty,"sign-in and setup\n - "+bad.joined(separator:"\n - "))
}
