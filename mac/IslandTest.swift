import SwiftUI
import AppKit
import Combine
/// The island on invented screens: where it goes, growing and shrinking, what lets clicks through, and that it rests. Hidden. Reports every failure.
func testIsland(_ p:Player,_ songs:[Object]){
    var bad=0,sent=[String]()
    func want(_ ok:Bool,_ why:String,_ got:@autoclosure ()->Any=""){if ok {print("ok",why)} else {bad+=1;print("FAIL",why,"-",got())}}
    let old=p.transport,settle={(t:Double) in RunLoop.main.run(until:Date()+t)}
    p.transport={
        let m=try! JSONSerialization.jsonObject(with:$0) as! Object,op=m["op"] as! String
        sent.append(op=="seek" ? op+" "+(m["value"] as! String):op)
        p.receive(["id":m["id"]!,"data":op=="saved" ? ["saved":[Bool](repeating:false,count:(m["value"] as! String).split(separator:",").count)] as Object:songs as Any])
    }
    func state(_ i:Int?,_ at:Int=50,_ playing:Bool=true){
        var d:Object=["is_playing":playing,"progress_ms":at*1000];if let i {d["item"]=songs[i]}
        p.receive(["event":"state","data":d]);settle(0.05)
    }
    typealias Screen=IslandPlace.Screen
    let mac=Screen(frame:NSRect(x:0,y:0,width:1512,height:982),notch:NSRect(x:663.5,y:950,width:185,height:32),menu:32)
    let desk=Screen(frame:NSRect(x:1512,y:-98,width:1920,height:1080),notch:nil,menu:24),bare=Screen(frame:desk.frame,notch:nil,menu:0)

    // Where it goes
    for (name,s) in [("a notch",mac),("no notch",desk),("no notch and no menu bar",bare),("a screen left of the main one",Screen(frame:NSRect(x:-1280,y:200,width:1280,height:800),notch:nil,menu:30))] {
        guard let g=IslandPlace([s]) else{want(false,"a place on "+name);continue}
        want(s.frame.contains(g.rest) && s.frame.contains(g.open) && !g.rest.isEmpty,name+": stays on its screen",g)
        want(g.open.contains(g.rest) && g.open.maxY==g.rest.maxY && g.open.midX==g.rest.midX && g.open.height>g.rest.height+100,name+": grows down from its own place",g)
        want(abs(g.rest.midX-s.frame.midX)<=1,name+": in the middle",g)
        if let n=s.notch {
            want(g.rest.maxY==s.frame.maxY && g.rest.minY==n.minY && g.rest.minX<=n.minX-n.height && g.rest.maxX>=n.maxX+n.height,"joined to the notch, with room on both sides of it",g)
            want(g.rest.width<=n.width+2*n.height+6,"and hides little of the menu bar",g.rest)
        }else{
            want(g.rest.maxY<s.frame.maxY && s.frame.maxY-g.rest.minY<=max(24,s.menu),name+": covers nothing under the menu bar",g.rest);want(g.rest.width<80,name+": a small pill",g.rest)
        }
    }
    let tall=IslandPlace([Screen(frame:NSRect(x:0,y:0,width:1728,height:1117),notch:NSRect(x:759,y:1079,width:210,height:38),menu:38)])
    want(tall?.rest.height==38 && tall?.notch==38,"another notch size",tall as Any)
    want(IslandPlace([])==nil,"no screen, no place")
    want(IslandPlace([desk,mac])==IslandPlace([mac]) && IslandPlace([mac,desk])==IslandPlace([mac]),"of two screens, the one with the notch")
    want(IslandPlace([desk])?.rest.minX ?? 0>1512,"with the lid closed, the other screen")
    want(IslandPlace([mac])?.spaces.contains(.fullScreenAuxiliary)==true && IslandPlace([desk])?.spaces.contains(.fullScreenAuxiliary)==false,"in full screen only beside a notch")
    want(IslandPlace.screens().count==NSScreen.screens.count,"reads the real screens",IslandPlace.screens())

    // Off, on, and remembered
    let item=NSApp.mainMenu!.item(withTitle:"Window")!.submenu!.items.first{$0.action==#selector(Delegate.toggleIsland)}
    want(item.map(keySign)=="⇧⌘I","in the Window menu with ⇧⌘I",item as Any)
    let suite="local.benjaminx.Needle.islandtest\(getpid())",real=Island.store;UserDefaults.standard.removePersistentDomain(forName:suite)
    Island.store=UserDefaults(suiteName:suite)!
    want(!Player().island,"off until it is turned on")
    want(!p.island && delegate.island==nil,"and nothing is made before")
    p.mock=false;p.island=true;want(Player().island,"on is remembered");p.island=false;want(!Player().island,"off is remembered");p.mock=true
    Island.store=real;UserDefaults.standard.removePersistentDomain(forName:suite)

    state(nil);delegate.toggleIsland();settle(0.1)
    guard let first=delegate.island else{want(false,"the menu makes the island");p.transport=old;check(false,"\(bad) island checks");return}
    want(p.island && !first.isVisible && first.contentView is IslandHost==false,"nothing loaded, nothing shown")
    var screens=[mac],at=NSPoint(x:200,y:200),down=false,still=true
    func ready(){first.screens={screens};first.pointer={at};first.pressed={down};first.still={still}}
    ready();state(1);let i=first,g=IslandPlace([mac])!,s=i.state
    want(i.isVisible && i.frame==g.rest,"a song brings it, at rest beside the notch",i.frame)
    want(i.alphaValue==0 && !NSApp.isActive,"hidden in tests")
    want(!i.canBecomeKey && !i.canBecomeMain && i.styleMask.contains(.nonactivatingPanel) && i.level.rawValue>NSWindow.Level.mainMenu.rawValue,"never takes the keyboard, and lies over the menu bar")
    state(nil);want(!i.isVisible && i.contentView==nil,"gone when nothing is loaded");state(1)

    // Hover
    func mouse(_ t:NSEvent.EventType)->NSEvent {NSEvent.enterExitEvent(with:t,location:.zero,modifierFlags:[],timestamp:0,windowNumber:i.windowNumber,context:nil,eventNumber:0,trackingNumber:0,userData:nil)!}
    let on=NSPoint(x:g.rest.minX+5,y:982),off=NSPoint(x:200,y:200),low=NSPoint(x:g.open.midX,y:g.open.minY+20)   // `on` is the very top edge
    func enter(){i.contentView?.mouseEntered(with:mouse(.mouseEntered))};func leave(){i.contentView?.mouseExited(with:mouse(.mouseExited))}
    want(i.contentView?.trackingAreas.contains{$0.options.isSuperset(of:[.activeAlways,.mouseEnteredAndExited,.inVisibleRect])}==true,"watches the pointer while another app is in front")
    at=on;enter();settle(0.05);want(!s.open,"not at once");at=off;leave();settle(0.25);want(!s.open && i.work==nil,"passing over does not open it",s.open)
    at=on;enter();settle(0.25);want(s.open && i.frame==g.open,"staying opens it",i.frame)
    at=low;settle(0.4);leave();settle(0.4);want(s.open,"stays open under the pointer")
    at=off;leave();want(s.open,"leaving gives a moment");at=low;enter();settle(0.4);want(s.open,"and coming back keeps it")
    at=off;leave();settle(0.4);want(!s.open && i.frame==g.rest,"leaving closes it",i.frame)
    at=on;enter();settle(0.25);down=true;at=off;leave();settle(1);want(s.open,"a drag that leaves the island keeps it open")
    down=false;i.sendEvent(NSEvent.mouseEvent(with:.leftMouseUp,location:.zero,modifierFlags:[],timestamp:0,windowNumber:i.windowNumber,context:nil,eventNumber:0,clickCount:1,pressure:0)!);settle(0.4);want(!s.open,"letting go outside closes it")
    at=on;enter();settle(0.25);at=off;leave();settle(0.1);down=true;settle(0.35);want(s.open,"a button held elsewhere may be a drag: waits");down=false;settle(0.6);want(!s.open && i.frame==g.rest && i.work==nil,"and closes after it, though no mouse-up comes here",(s.open,i.frame))
    still=false;at=on;enter();settle(0.6);want(s.open,"with motion too");at=low;leave();at=off;leave();settle(0.35);want(!s.open && i.frame==g.open,"the window waits for the motion",i.frame)
    at=low;enter();settle(0.5);want(!s.open && i.frame==g.rest,"and what is already clear does not open it again",i.frame)
    want(i.work==nil,"then nothing is waiting");still=true

    // Pictures, and what is clear
    func picture(_ name:String?=nil,_ look:NSAppearance.Name = .darkAqua)->NSBitmapImageRep {
        let v=i.contentView!;i.appearance=NSAppearance(named:look);settle(0.1);let r=v.bitmapImageRepForCachingDisplay(in:v.bounds)!;v.cacheDisplay(in:v.bounds,to:r)
        if let name {
            // On a desktop of the same look, with the menu bar and the notch, so the joint can be seen
            let k=CGFloat(2),size=NSSize(width:460,height:210),b=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:Int(size.width*k),pixelsHigh:Int(size.height*k),bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
            b.size=size;NSGraphicsContext.saveGraphicsState();NSGraphicsContext.current=NSGraphicsContext(bitmapImageRep:b)
            let light=look == .aqua;(light ? NSColor(white:0.8,alpha:1):NSColor(white:0.25,alpha:1)).setFill();NSRect(origin:.zero,size:size).fill()
            let top=screens[0].frame.maxY,bar=max(24,screens[0].menu);(light ? NSColor(white:0.93,alpha:1):NSColor(white:0.14,alpha:1)).setFill();NSRect(x:0,y:size.height-bar,width:size.width,height:bar).fill()
            let x=i.frame.midX-size.width/2,y=top-size.height
            r.draw(in:i.frame.offsetBy(dx:-x,dy:-y),from:.zero,operation:.sourceOver,fraction:1,respectFlipped:false,hints:nil)
            if let n=screens[0].notch {NSColor(red:0.35,green:0,blue:0.1,alpha:1).setFill();NSBezierPath(roundedRect:n.offsetBy(dx:-x,dy:-y),xRadius:8,yRadius:8).fill()}   // tinted: where nothing can be seen
            NSGraphicsContext.restoreGraphicsState()
            try! b.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:FileManager.default.currentDirectoryPath+"/"+name+".png"))
        }
        i.appearance=NSAppearance(named:.darkAqua);return r
    }
    func clear(_ r:NSBitmapImageRep,_ x:Int,_ y:Int)->Bool {(r.colorAt(x:x,y:y)?.alphaComponent ?? 1)<0.02}
    func corners(_ r:NSBitmapImageRep)->[Bool] {let w=r.pixelsWide-1,h=r.pixelsHigh-1;return [clear(r,0,0),clear(r,w,0),clear(r,0,h),clear(r,w,h)]}
    let key="https://i.scdn.co/image/island"
    Cover.cache.setObject(NSImage(size:NSSize(width:96,height:96),flipped:false){r in NSGradient(starting:.systemOrange,ending:.systemPurple)!.draw(in:r,angle:60);return true},forKey:key as NSString)
    var song=songs[1];song["album"]=["name":"First Light","images":[["url":key]]] as Object
    p.receive(["event":"state","data":["item":song,"is_playing":true,"progress_ms":56000] as Object]);settle(0.2)
    for (look,name) in [(NSAppearance.Name.aqua,"light"),(.darkAqua,"dark")] {
        for (list,where0) in [([mac],"notch"),([desk],"pill")] {
            screens=list;NotificationCenter.default.post(name:NSApplication.didChangeScreenParametersNotification,object:nil)
            let q=IslandPlace(list)!;want(i.frame==q.rest,"moves with the screens: "+where0,i.frame)
            var r=picture("island-\(where0)-rest-\(name)",look);want(corners(r)==(list[0].notch==nil ? [true,true,true,true]:[false,false,true,true]) && !clear(r,r.pixelsWide/2,r.pixelsHigh/2),"\(where0) at rest: clear outside its shape, so clicks pass",corners(r))
            i.grow();r=picture("island-\(where0)-open-\(name)",look);want(i.frame==q.open && corners(r)==(list[0].notch==nil ? [true,true,true,true]:[false,false,true,true]),"\(where0) open: the same",corners(r));i.shrink()
            want(i.frame==q.rest,"and it gives the room back",i.frame)
        }
    }
    p.receive(["event":"state","data":["item":song,"is_playing":false,"progress_ms":56000] as Object]);settle(0.05)
    _=picture("island-pill-paused");screens=[mac];NotificationCenter.default.post(name:NSApplication.didChangeScreenParametersNotification,object:nil);_=picture("island-notch-paused")
    i.grow();screens=[];NotificationCenter.default.post(name:NSApplication.didChangeScreenParametersNotification,object:nil);want(i.frame==g.open,"no screen for a moment: waits");i.shrink();screens=[mac]
    i.grow();NotificationCenter.default.post(name:NSApplication.didChangeScreenParametersNotification,object:nil);want(!s.open && i.frame==g.rest,"a screen change closes it")

    // Rest: no redraw, no waiting, no animation
    func moving()->[String] {
        func walk(_ l:CALayer)->[String] {(l.animationKeys() ?? [])+(l.sublayers ?? []).flatMap(walk)}
        return i.contentView?.layer.map(walk) ?? []
    }
    var told=0;let count=s.objectWillChange.sink{told+=1}
    func busy(){for n in 0..<20 {p.elapsed=60+n;p.query="a\(n)";p.selected=n%8;settle(0.01)};p.query="";settle(0.1)}
    state(1,56,false);told=0;busy();want(told==0 && i.work==nil && moving().isEmpty,"paused: nothing redraws, waits or moves",(told,moving()))
    state(1,56,true);told=0;busy();_=picture("island-again");want(told==0 && i.work==nil && moving().isEmpty,"playing at rest: the same",(told,moving()))
    i.grow();settle(0.1);told=0;let one=picture().tiffRepresentation;busy();want(told==0 && moving().isEmpty,"open: only the clock's views know the time",(told,moving()));p.elapsed=170;want(picture().tiffRepresentation != one,"and they show it");i.shrink()
    state(2);want(s.song?.title=="Slow Motion","follows the song");state(1);_=count

    // Read and pressed as VoiceOver would, but from inside: the accessibility service itself answers nothing while the Mac is locked
    typealias Item=(el:NSObject,role:String,name:String,value:String)
    func read()->[Item] {
        var all=[Item]()
        func get(_ o:NSObject,_ k:String)->Any? {let k=NSSelectorFromString(k);return o.responds(to:k) ? o.perform(k)?.takeUnretainedValue():nil}
        func walk(_ o:NSObject,_ deep:Int=0){
            let v=get(o,"accessibilityValueDescription") ?? get(o,"accessibilityValue")
            all.append((o,get(o,"accessibilityRole") as? String ?? "",[get(o,"accessibilityLabel"),get(o,"accessibilityTitle")].compactMap{$0 as? String}.first{!$0.isEmpty} ?? "",v.map{"\($0)"} ?? ""))
            if deep<20 {for c in get(o,"accessibilityChildren") as? [NSObject] ?? [] {walk(c,deep+1)}}
        }
        if let v=i.contentView {walk(v)};return all
    }
    func find(_ name:String)->Item? {for _ in 0..<10 {if let x=read().first(where:{$0.name==name}) {return x};settle(0.1)};return nil}
    func press(_ name:String,up:Bool=false)->[String] {
        sent=[];guard let x=find(name) else{return ["no "+name]}
        let act=NSSelectorFromString(up ? "accessibilityPerformIncrement":"accessibilityPerformPress")
        guard x.el.responds(to:act) else{return ["can't press "+name]}
        typealias Do=@convention(c)(NSObject,Selector)->Bool
        _=unsafeBitCast(x.el.method(for:act),to:Do.self)(x.el,act);settle(0.2);return sent
    }
    NSApp.setValue(true,forAccessibility:"AXEnhancedUserInterface");settle(0.3)   // SwiftUI names nothing until something asks to read it
    let small=find("Island player");want(small?.role=="AXButton" && small?.value=="Night Crossing, June Hollow, Playing","VoiceOver reads it at rest",(small as Any,read().map{$0.role+" "+$0.name}))
    _=press("Island player");want(s.open,"and opens it")
    want(press("Previous")==["previous"],"Previous",sent);want(press("Next")==["next"],"Next",sent);want(press("Pause")==["pause"],"Pause",sent)
    state(1,50,false);want(press("Play")==["resume"],"Play",sent);state(1)
    want(find("Position")?.role=="AXSlider" && press("Position",up:true)==["seek 55000"],"the line, five seconds a step",sent)
    want(!read().contains{$0.name=="Like"},"no heart without permission")
    p.canEdit=true;p.objectWillChange.send();settle(0.4);want(press("Like").first=="like" && s.liked==true,"Like",sent)
    want(find("Unlike") != nil,"and then Unlike");_=picture("island-liked")
    let nameless=read().filter{["AXButton","AXSlider","AXImage","AXUnknown"].contains($0.role) && $0.name.isEmpty};want(nameless.isEmpty && read().count>5,"every control has a name",nameless)
    delegate.w.orderOut(nil);_=press("Night Crossing, June Hollow");want(delegate.w.isVisible,"the title opens the main window")
    // The line under the mouse
    if let host=i.contentView {
        func drag(_ t:NSEvent.EventType,_ x:CGFloat){i.sendEvent(NSEvent.mouseEvent(with:t,location:NSPoint(x:x,y:host.bounds.height-32-8-48-7-8),modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:i.windowNumber,context:nil,eventNumber:0,clickCount:1,pressure:1)!);settle(0.05)}
        i.grow();sent=[];at=low;drag(.leftMouseDown,100);drag(.leftMouseDragged,150);want(sent.isEmpty,"dragging the line asks nothing yet",sent);drag(.leftMouseDragged,host.bounds.midX);drag(.leftMouseUp,host.bounds.midX)
        want(sent==["seek 97000"],"letting go seeks to the middle",sent)
    }
    p.canEdit=false;p.objectWillChange.send();settle(0.1);want(s.liked==nil,"the heart goes with the permission");at=off

    // Off again
    i.sendEvent(NSEvent.mouseEvent(with:.rightMouseDown,location:NSPoint(x:9,y:9),modifierFlags:[],timestamp:0,windowNumber:i.windowNumber,context:nil,eventNumber:0,clickCount:1,pressure:1)!);settle(0.1)
    want(!p.island && delegate.island==nil && !i.isVisible,"right-click turns it off, and nothing is left")
    told=0;state(2);want(s.song?.title != "Slow Motion","not even listening",s.song?.title as Any)
    delegate.toggleIsland();settle(0.1);want(delegate.island?.isVisible==true,"back with the menu, with the song");p.ready=false;settle(0.1);want(delegate.island?.isVisible==false,"gone when signed out");p.ready=true;delegate.toggleIsland()
    want(NSApp.windows.allSatisfy{$0.alphaValue==0 || !$0.isVisible} && !NSApp.isActive,"nothing was shown")
    p.transport=old;check(bad==0,"\(bad) island checks")
}
private extension NSApplication {
    func setValue(_ on:Bool,forAccessibility name:String){
        let set=NSSelectorFromString("accessibilitySetValue:forAttribute:")
        if responds(to:set) {perform(set,with:on as NSNumber,with:name)}
    }
}
