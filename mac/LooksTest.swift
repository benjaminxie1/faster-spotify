import AppKit
import SwiftUI
/// Themes that stay readable whatever is chosen, theme files, the accent from the cover, one-line lists, type, and the player bar's visualizer.
/// Runs inside testDesign: a playlist with covers is open and a song plays.
func testThemes(_ p:Player,_ view:NSView,_ pixel:(CGFloat,CGFloat)->NSColor,_ capture:(String)->Void,_ bad:inout [String]){
    var bad2=[String]();func want(_ ok:Bool,_ why:@autoclosure ()->String){if !ok {bad2.append(why())}}
    let turn={(s:Double) in RunLoop.main.run(until:Date()+s)},look=Look.shared,w=delegate.w!
    func save(_ v:some View,_ name:String,dark:Bool=true){
        let h=NSHostingView(rootView:v);h.appearance=NSAppearance(named:dark ? .darkAqua:.aqua);h.frame=NSRect(origin:.zero,size:h.fittingSize);h.layoutSubtreeIfNeeded();turn(0.1)
        let r=h.bitmapImageRepForCachingDisplay(in:h.bounds)!;h.cacheDisplay(in:h.bounds,to:r);try! r.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:FileManager.default.currentDirectoryPath+"/"+name+".png"))
    }
    func near(_ c:NSColor,_ n:Int)->Bool {let b=Two.hex(n);return abs(c.redComponent-b.redComponent)+abs(c.greenComponent-b.greenComponent)+abs(c.blueComponent-b.blueComponent)<0.06}

    // Any four colours
    var seed=UInt64(11);func any()->Int {seed=seed &* 6364136223846793005 &+ 1442695040888963407;return Int(seed>>40)}
    var all=[(0xFFFFFF,0xFFFFFF,0x000000,0x000000),(0,0,0xFFFFFF,0xFFFFFF),(0,0,0,0),(0x808080,0x808080,0x808080,0x808080),(0xFFFF00,0x0000FF,0xFF00FF,0x00FFFF)];for _ in 0..<150 {all.append((any(),any(),any(),any()))}
    let covers:[RGB]=(0..<24).map{i in let c=NSColor(hue:CGFloat(i%8)/8,saturation:[0,0.5,1][i/8],brightness:0.9,alpha:1).usingColorSpace(.sRGB)!;return RGB(c.redComponent,c.greenComponent,c.blueComponent)}
    for (i,c) in all.enumerated() {for dark in [true,false] {
        let s=Shades(Scheme(name:"x",dark:dark,background:c.0,surface:c.1,text:c.2,accent:c.3)),a=s.accent(rgb(c.3)),name="theme \(i) \(dark ? "dark":"light")"
        for (n,g) in [("window",s.window),("panel",s.panel),("surface",s.surface),("hover",s.hover),("overlay",s.overlay)] {
            for (m,t) in [("text",s.text),("second",s.second),("danger",s.danger),("warning",s.warning),("accent",a)] {want(contrast(t,g)>=4.5,"\(name): \(m) on \(n) is \(contrast(t,g))")}
        }
        want(contrast(s.second,s.active)>=4.5,"\(name): a resting button");want(contrast(s.faint,s.panel)>=4.5,"\(name): waiting lyrics")
        for f in [a,s.over(a)] {want(contrast(Shades.onAccent(dark),f)>=4.5,"\(name): on the accent is \(contrast(Shades.onAccent(dark),f))")}
        want(dark ? s.text.sum()>s.window.sum():s.text.sum()<s.window.sum(),"\(name): \(dark ? "dark":"light") text on its own side")
    }}
    let plain=Shades(.plain(true));want(hex(plain.window)==0x0F1114 && hex(plain.text)==0xF2F4F6 && hex(plain.accent(rgb(0x1ED760)))==0x1ED760,"colours that can be read are left alone")
    for c in covers {for (s,k) in [(Shades.night,c),(.day,c*0.5)] {let a=s.accent(k);want(contrast(a,s.surface)>=4.5 && contrast(Shades.onAccent(s.dark),a)>=4.5,"an accent from a cover: \(c)")}}

    // Files
    func read(_ t:String)->Result<Scheme,Error> {Result{try Scheme(Data(t.utf8),name:"file")}}
    if case .success(let s)=read(##"{"base":"light","name":"Sand","colors":{"window":"#FFF8E0","text":"#332211FF","accent":"#aa3300","sidebar":"#123456"}}"##) {
        want(s==Scheme(id:s.id,name:"Sand",dark:false,background:0xFFF8E0,surface:Scheme.plain(false).surface,text:0x332211,accent:0xAA3300),"read as \(s)")
        var back=try? Scheme(s.file,name:"");back?.id=s.id;want(back==s,"written and read again: \(back as Any)")
    }else{want(false,"a good file is refused")}
    want((try? read(##"{"colors":{}}"##).get())?.dark==true && (try? read(##"{"colors":{}}"##).get())?.name=="file","no base is dark")
    for t in ["","[]","{}",##"{"base":"blue","colors":{}}"##,##"{"base":1,"colors":{}}"##,##"{"colors":{"text":"red"}}"##,##"{"colors":{"text":"#12345"}}"##,##"{"colors":{"text":7}}"##] {if case .success=read(t) {want(false,"took \(t)")}}
    if case .failure(let e)=read(##"{"colors":{"text":"red"}}"##) {want((e as? Scheme.Trouble)?.why.contains("red")==true,"does not say what is wrong")}
    if case .success=read(##"{"colors":{}}"##+String(repeating:" ",count:70000)) {want(false,"took a huge file")}

    // Kept, and per side
    let suite="local.needle.themetest",box=UserDefaults(suiteName:suite)!;box.removePersistentDomain(forName:suite)
    let one=Look(box),sand=Scheme(name:"Sand",dark:false,background:0xFFF8E0,surface:0xF0E4C0,text:0x332211,accent:0xAA3300),plum=Scheme(name:"Plum",dark:true,background:0x1B1022,surface:0x2C1B38,text:0xF0E6F6,accent:0xE08CFF)
    one.add(sand);one.add(plum);one.choose(compact:true);one.choose(.serif);one.choose(size:2);let two=Look(box)
    want(two.themes==[sand,plum] && two.theme(true)==plum && two.theme(false)==sand,"themes not kept: \(two.themes)");want(two.accent == .own && two.compact && two.face == .serif && two.size==2,"choices not kept")
    want(hex(two.paint.dark.window)==0x1B1022 && hex(two.paint.light.window)==0xFFF8E0,"not both sides");two.use(plum,dark:false);want(two.theme(false)==sand,"a dark theme for the light side")
    two.remove(plum);want(two.theme(true)==nil && two.accent == .own && two.paint.dark==Shades.night,"removed");two.remove(sand);want(two.accent==Accent.all[0] && !two.themed && Look(box).themes.isEmpty,"none left");box.removePersistentDomain(forName:suite)

    // On the screen
    let was=w.frame,playing=p.now;func side(_ n:Int,_ why:String){want(near(pixel(4,300),n),"\(why): \(pixel(4,300))")}
    look.add(plum);look.add(sand);turn(0.4);side(hex(look.paint.dark.panel),"the sidebar is not plum");capture("theme-plum")
    var new=plum;new.background=0x10251A;let s0=look.stamp;look.change(new);new.surface=0x1C3A2A;look.change(new);want(look.stamp==s0,"every step of the picker repaints");turn(0.4);want(look.stamp==s0+1,"repainted \(look.stamp-s0) times");side(hex(look.paint.dark.panel),"a change is not shown")
    look.choose(Look.Side.light);turn(0.4);side(hex(look.paint.light.panel),"the light side is not sand");capture("theme-sand")
    func rows(_ name:String,dark:Bool=true){
        let all=Settings.look();want(all.count>=8,"\(all.count) rows")
        save(VStack(alignment:.leading,spacing:14){ForEach(all){r in VStack(alignment:.leading,spacing:6){Text(r.title).font(Face.row);if !r.note.isEmpty {Text(r.note).settingNote()};r.control}}}.padding(20).frame(width:SettingsView.width).background(Ink.window).foregroundStyle(Ink.text).tint(Ink.accent),name,dark:dark)
        for r in all where !r.below {let n=NSHostingView(rootView:r.control).fittingSize.width;want(n<=300,"\(r.title) is \(n) wide")}
        for r in all where r.below {let n=NSHostingView(rootView:r.control).fittingSize.width;want(n<=SettingsView.width-76,"\(r.title) is \(n) wide")}
    }
    rows("looks-light",dark:false);look.choose(Look.Side.dark);turn(0.3);rows("looks-dark")
    save(SchemeEditor(look:look,s:new).frame(width:472),"looks-editor")
    look.remove(new);look.remove(sand);turn(0.3);side(0x15181C,"not the app's own colours again")

    // The accent from the cover: changes with the song and rebuilds nothing
    guard let menu=NSApp.mainMenu?.item(withTitle:"View")?.submenu,let colours=menu.item(withTitle:"Accent Color")?.submenu else{want(false,"no menu");return}
    func pick(_ m:NSMenu,_ title:String){let i=m.indexOfItem(withTitle:title);guard i>=0 else{want(false,"no \(title)");return};m.performActionForItem(at:i);_=delegate.validateMenuItem(m.item(at:i)!)}
    want(!delegate.validateMenuItem(colours.item(withTitle:"From the Theme")!),"a theme's accent without a theme")
    pick(colours,"From the Cover");for _ in 0..<30 where LiveGlow.shared.tone==nil {turn(0.1)}
    let first=LiveGlow.shared.tone?.bright,stamp=look.stamp;want(first != nil,"no colour from the cover");turn(0.3);let dot=pixel(sideWidth+Size.page+8,328);capture("accent-cover")
    if let other=p.rows.first(where:{$0.cover != nil && $0.cover != p.now?.cover}) {
        p.now=other;if let u=other.cover,let i=Cover.cache.object(forKey:u as NSString) {Tints.shared.learn(u,i)}
        for _ in 0..<30 where LiveGlow.shared.tone?.bright==first {turn(0.1)}
        turn(0.3);let dot2=pixel(sideWidth+Size.page+8,328);want(LiveGlow.shared.tone?.bright != first && look.stamp==stamp,"another song: the same colour, or a rebuild")
        want(abs(dot.redComponent-dot2.redComponent)>0.05 || abs(dot.greenComponent-dot2.greenComponent)>0.05 || abs(dot.blueComponent-dot2.blueComponent)>0.05,"the play button kept its colour: \(dot) \(dot2)");p.now=playing
    }else{want(false,"no other cover")}
    pick(colours,"Green");turn(0.3);want(look.accent.id=="green","not green again")

    // One line a song
    func views(_ v:NSView)->[NSView] {[v]+v.subviews.flatMap(views)}
    func high()->CGFloat {views(view).compactMap({$0 as? NSScrollView}).max(by:{$0.frame.width<$1.frame.width})?.documentView?.frame.height ?? 0}
    let tall=high();pick(menu,"Compact Track List");turn(0.4);let low=high();want(look.compact && menu.item(withTitle:"Compact Track List")?.state == .on,"not ticked")
    let less=CGFloat(p.rows.count)*26;want(abs(tall-low-less)<2,"\(p.rows.count) songs went from \(tall) to \(low) points");capture("compact");look.choose(Look.Side.light);turn(0.3);capture("compact-light");look.choose(Look.Side.dark)
    // Type: the longest texts in the smallest window
    look.choose(size:3);look.choose(.mono);p.openQueue();turn(0.4);w.setFrame(NSRect(x:was.minX,y:was.minY,width:845,height:510),display:true);turn(0.4);capture("type-mono-large")
    want(w.contentMinSize.width<=845 && w.frame.width==845,"large type needs \(w.contentMinSize)");pick(menu,"Compact Track List");look.choose(.serif);turn(0.4);capture("type-serif-large");want(Size.row==56,"rows are \(Size.row)")
    rows("looks-large");look.choose(.rounded);look.choose(size:0);p.showQueue=false;w.setFrame(was,display:true);turn(0.4);capture("type-rounded-small")
    look.choose(.standard);look.choose(size:1);turn(0.3)

    #if SOUND
    // The player bar's visualizer
    let d=UserDefaults(suiteName:suite)!,f=FakeSound();d.removePersistentDomain(forName:suite);var s=Sound(p,f,d);s.pid={7};f.volume=p.volume
    let kept=(strip.listen,strip.calm,p.engine,p.thisMac,p.playing);var calm=false,visible=true;strip.calm={calm};strip.seen={_ in visible};strip.listen={s};p.engine = .ready;p.thisMac=true;p.playing=true
    want(strip.style == .off && StripStage.shown==nil,"it is not off at first");strip.style = .spectrum;turn(0.3)
    want(!s.strip && f.log.isEmpty && StripStage.shown?.running==false,"it listened before macOS was asked: \(f.log)")
    want(Settings.bar().count==3 && Settings.bar()[0].note.contains("permission"),"the settings do not say why: \(Settings.bar()[0].note)");strip.style = .off;turn(0.2);want(StripStage.shown==nil,"something stays when it is off")
    d.set(true,forKey:"soundAllowed");s=Sound(p,f,d);s.pid={7};sound=s;strip.style = .spectrum
    func go(_ seconds:Double){let end=Date()+seconds;while Date()<end {f.play(0.02);turn(0.018)}}
    turn(0.3);want(s.strip && f.log==["open 7"],"it does not listen: \(f.log)");s.check();go(0.5);s.check();go(0.8);capture("bar-spectrum")
    let n=StripStage.shown?.drawn ?? 0;go(1);let rate=(StripStage.shown?.drawn ?? 0)-n;want(rate>12 && rate<40,"\(rate) pictures in a second")
    strip.style = .wave;go(0.4);capture("bar-wave");strip.plain=true;go(0.2);capture("bar-accent");strip.plain=false
    func rests(_ why:String){turn(0.25);let n=StripStage.shown?.drawn ?? 0;go(0.2);want((StripStage.shown?.drawn ?? 0)==n && !s.strip && !f.running,"still busy when \(why)")}
    func runs(_ why:String){turn(0.2);let n=StripStage.shown?.drawn ?? 0;s.check();go(0.5);want((StripStage.shown?.drawn ?? 0)>n && s.strip,"does not go on after \(why)")}
    p.playing=false;rests("paused");p.playing=true;runs("a pause");p.thisMac=false;rests("another device plays");p.thisMac=true;runs("another device")
    visible=false;NotificationCenter.default.post(name:NSWindow.didChangeOcclusionStateNotification,object:w);rests("covered");visible=true;NotificationCenter.default.post(name:NSWindow.didChangeOcclusionStateNotification,object:w);runs("being covered")
    calm=true;NSWorkspace.shared.notificationCenter.post(name:NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,object:nil);rests("Reduce Motion is on");calm=false
    strip.style = .off;turn(0.2);want(StripStage.shown?.window==nil && StripStage.shown?.running != true && !f.running,"switched off, but not gone")
    for c in covers {for (dark,x) in [(true,Shades.night),(false,.day)] {let bar=Tints.barColor(c,dark),k=dark ? c:c*0.8,m=mix(bar,k,Strip.share(k,bar,x));want(contrast(x.second,m)>=4.5,"words over \(c): \(contrast(x.second,m))")}}
    strip.listen=kept.0;strip.calm=kept.1;strip.seen={hidden || $0.isVisible};p.engine=kept.2;p.thisMac=kept.3;p.playing=kept.4;sound=nil;d.removePersistentDomain(forName:suite)
    #endif
    bad+=bad2
}
