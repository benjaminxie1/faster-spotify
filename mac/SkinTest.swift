import AppKit
import SwiftUI
import Compression
import QuartzCore
// --skin-test: reading skins, good, broken and hostile; then the real window, hidden, with clicks and keys; then the shelf and its cards.
// Every skin in here is made here. Pictures land in the folder named by SKIN_PICTURES, or here.

/// The same numbers in every run.
private struct Dice:RandomNumberGenerator {
    var s:UInt64
    mutating func next()->UInt64 {s &+= 0x9e3779b97f4a7c15;var z=s;z=(z ^ (z>>30)) &* 0xbf58476d1ce4e5b9;z=(z ^ (z>>27)) &* 0x94d049bb133111eb;return z ^ (z>>31)}
}
private func le(_ v:Int,_ n:Int)->[UInt8] {(0..<n).map{UInt8(truncatingIfNeeded:v>>(8*$0))}}
/// A bitmap file around rows that are ready.
private func bmp(_ w:Int,_ h:Int,_ bits:Int,_ body:[UInt8],kind:Int=0,table:[UInt32]=[],masks:[Int]=[],used:Int=0)->[UInt8] {
    let extra=masks.flatMap{le($0,4)}+table.flatMap{le(Int($0),4)},at=54+extra.count
    return [0x42,0x4d]+le(at+body.count,4)+le(0,4)+le(at,4)+le(40,4)+le(w,4)+le(h,4)+le(1,2)+le(bits,2)+le(kind,4)+le(body.count,4)+le(0,8)+le(used,4)+le(0,4)+extra+body
}
private func bmp(_ b:Bitmap)->[UInt8] {
    var body=[UInt8]()
    for y in (0..<b.h).reversed() {for x in 0..<b.w {body+=le(Int(b.px[y*b.w+x] & 0xffffff),3)};body+=[UInt8](repeating:0,count:(4-b.w*3%4)%4)}
    return bmp(b.w,b.h,24,body)
}
private func squeeze(_ d:[UInt8])->[UInt8] {
    var out=[UInt8](repeating:0,count:d.count+4096);let n=compression_encode_buffer(&out,out.count,d,d.count,nil,COMPRESSION_ZLIB);return Array(out[..<n])
}
private func zip(_ files:[(name:String,data:[UInt8])],deflate:Bool=true,note:[UInt8]=[],flags:Int=0,claim:Int?=nil)->Data {
    var out=[UInt8](),list=[UInt8]()
    for f in files {
        let pack=deflate && !f.data.isEmpty,body=pack ? squeeze(f.data):f.data,name=Array(f.name.utf8),at=out.count
        let middle=le(20,2)+le(flags,2)+le(pack ? 8:0,2)+le(0,8)+le(body.count,4)+le(claim ?? f.data.count,4)+le(name.count,2)+le(0,2)
        out+=le(0x04034b50,4)+middle+name+body
        list+=le(0x02014b50,4)+le(20,2)+middle+le(0,2)+le(0,2)+le(0,2)+le(0,4)+le(at,4)+name
    }
    let at=out.count
    return Data(out+list+le(0x06054b50,4)+le(0,4)+le(files.count,2)+le(files.count,2)+le(list.count,4)+le(at,4)+le(note.count,2)+note)
}
/// A whole skin: every sheet is the built-in one with its colours turned.
private func full(_ turn:(UInt32)->UInt32={($0 & 0xff)<<16 | $0 & 0xff00 | ($0>>16) & 0xff},_ more:[(name:String,data:[UInt8])]=[],folder:String="")->[(name:String,data:[UInt8])] {
    Sheet.allCases.map{s in var b=SkinArt.skin.sheet(s);for i in b.px.indices {b.px[i]=turn(b.px[i])};return (folder+s.rawValue+".bmp",bmp(b))}+more
}
private final class SkinDrag:NSObject,NSDraggingInfo {
    let draggingPasteboard:NSPasteboard
    init(_ urls:[URL]){draggingPasteboard=NSPasteboard(name:NSPasteboard.Name("skins\(UUID().uuidString)"));super.init();draggingPasteboard.clearContents();draggingPasteboard.writeObjects(urls as [NSURL])}
    var draggingDestinationWindow:NSWindow? {nil}
    var draggingSourceOperationMask:NSDragOperation {.copy}
    var draggingLocation:NSPoint {.zero}
    var draggedImageLocation:NSPoint {.zero}
    var draggedImage:NSImage? {nil}
    var draggingSource:Any? {nil}
    var draggingSequenceNumber:Int {1}
    func slideDraggedImage(to p:NSPoint){}
    var draggingFormation=NSDraggingFormation.default,animatesToDestination=false,numberOfValidItemsForDrop=1
    func enumerateDraggingItems(options:NSDraggingItemEnumerationOptions,for v:NSView?,classes:[AnyClass],searchOptions:[NSPasteboard.ReadingOptionKey:Any],using b:@escaping (NSDraggingItem,Int,UnsafeMutablePointer<ObjCBool>)->Void){}
    var springLoadingHighlight:NSSpringLoadingHighlight {.none}
    func resetSpringLoading(){}
}
func testSkins(){RunLoop.main.perform{runSkinTest()}}   // not on the main queue, so what is put on it can run while this waits
private func runSkinTest(){
    setbuf(stdout,nil)
    var bad=0
    func check(_ ok:Bool,_ what:String,_ got:@autoclosure ()->Any="",line:Int=#line){print(ok ? "ok  ":"FAIL",what,ok ? "":"line \(line): \(got())");if !ok {bad+=1}}
    func settle(_ s:Double=0.05){RunLoop.main.run(until:Date()+s)}
    @discardableResult func wait(_ s:Double=4,_ ok:()->Bool)->Bool {let end=Date()+s;while !ok() && Date()<end {settle(0.02)};return ok()}
    func refused(_ d:Data)->SkinError? {do {_=try Skin.read(d,"x");return nil} catch {return error}}
    let fm=FileManager.default,pictures=ProcessInfo.processInfo.environment["SKIN_PICTURES"] ?? fm.currentDirectoryPath
    func save(_ c:CGImage?,_ name:String){
        guard let c,let d=NSBitmapImageRep(cgImage:c).representation(using:.png,properties:[:]) else{check(false,"no picture of "+name);return}
        try? d.write(to:URL(fileURLWithPath:pictures+"/skin-"+name+".png"))
    }

    // MARK: bitmaps
    let r:UInt32=0xffff0000,g:UInt32=0xff00ff00,b:UInt32=0xff0000ff,k:UInt32=0xff000000,w:UInt32=0xffffffff
    var flag=Bitmap(3,2);flag.px=[r,g,b,w,k,r]
    check(Bitmap(bmp:bmp(flag))==flag,"24 bits",Bitmap(bmp:bmp(flag)) as Any)
    let four=bmp(3,2,32,[w,k,r,r,g,b].flatMap{le(Int($0),4)});check(Bitmap(bmp:four)==flag,"32 bits")
    check(Bitmap(bmp:bmp(3,-2,32,[r,g,b,w,k,r].flatMap{le(Int($0),4)}))==flag,"top row first")
    func five(_ c:UInt32)->[UInt8] {le(Int(c>>19 & 31)<<10 | Int(c>>11 & 31)<<5 | Int(c>>3 & 31),2)}
    func six(_ c:UInt32)->[UInt8] {le(Int(c>>19 & 31)<<11 | Int(c>>10 & 63)<<5 | Int(c>>3 & 31),2)}
    check(Bitmap(bmp:bmp(3,2,16,[w,k,r].flatMap(five)+[0,0]+[r,g,b].flatMap(five)+[0,0]))==flag,"16 bits, five each")
    check(Bitmap(bmp:bmp(3,2,16,[w,k,r].flatMap(six)+[0,0]+[r,g,b].flatMap(six)+[0,0],kind:3,masks:[0xf800,0x7e0,0x1f]))==flag,"16 bits with masks")
    let table=[k,r,g,b,w]
    check(Bitmap(bmp:bmp(3,2,8,[4,0,1,0,1,2,3,0],table:table,used:5))==flag,"256 colours, a short table",Bitmap(bmp:bmp(3,2,8,[4,0,1,0,1,2,3,0],table:table,used:5)) as Any)
    check(Bitmap(bmp:bmp(3,2,4,[0x40,0x10,0,0,0x12,0x30,0,0],table:table+[UInt32](repeating:0,count:11)))==flag,"16 colours")
    var two=Bitmap(10,1);for i in [0,2,9] {two.px[i]=w}
    check(Bitmap(bmp:bmp(10,1,1,[0xa0,0x40,0,0],table:[k,w]))==two,"2 colours")
    check(Bitmap(bmp:bmp(3,2,8,[1,4,1,0,1,1,0,0, 0,3,1,2,3,0,0,1],kind:1,table:table,used:5))==flag,"run lengths, 8 bits",Bitmap(bmp:bmp(3,2,8,[1,4,1,0,1,1,0,0, 0,3,1,2,3,0,0,1],kind:1,table:table,used:5)) as Any)
    check(Bitmap(bmp:bmp(3,2,4,[2,0x40,1,0x10,0,0, 0,3,0x12,0x30,0,1],kind:2,table:table+[UInt32](repeating:0,count:11)))==flag,"run lengths, 4 bits",Bitmap(bmp:bmp(3,2,4,[2,0x40,1,0x10,0,0, 0,3,0x12,0x30,0,1],kind:2,table:table+[UInt32](repeating:0,count:11))) as Any)
    let old:[UInt8]=[0x42,0x4d]+le(0,8)+le(26,4)+le(12,4)+le(3,2)+le(2,2)+le(1,2)+le(24,2)+Array(bmp(flag)[54...])
    check(Bitmap(bmp:old)==flag,"the header of OS/2")
    let cut=Bitmap(bmp:Array(bmp(flag).dropLast(12)));check(cut?.w==3 && cut?.px[3]==w && cut?.px[0]==k,"a file that ends too soon is black there",cut as Any)
    check(Bitmap(bmp:bmp(100000,2,24,[1,2,3]))==nil && Bitmap(bmp:bmp(3,Int(Int32.min),24,[1,2,3]))==nil && Bitmap(bmp:bmp(0,0,24,[1]))==nil && Bitmap(bmp:bmp(3,2,7,[1]))==nil && Bitmap(bmp:[])==nil && Bitmap(bmp:Array("BM".utf8))==nil,"impossible sizes are refused")
    let wide=Bitmap(bmp:bmp(8192,8192,24,[1,2,3]));check(wide?.w==Bitmap.used.w && wide?.h==Bitmap.used.h,"a huge one costs no more than a normal one",(wide?.w,wide?.h))

    // MARK: archives
    for (deflate,name) in [(false,"stored"),(true,"deflated")] {
        let s=try? Skin.read(zip(full(),deflate:deflate),"a");check(Sheet.allCases.allSatisfy{s?.has($0)==true} && s?.sheet(.main).px[0]==0xff443a34,"reads a \(name) skin",s?.sheet(.main).px[0] as Any)
    }
    check((try? Skin.read(zip(full(folder:"My Skin\\Deep/").map{($0.name.uppercased(),$0.data)},note:Array("made with care".utf8)),"a"))?.has(.pledit)==true,"capitals, folders and a comment at the end")
    let twice=try? Skin.read(zip([("main.bmp",bmp(Bitmap(4,4,r))),("b/MAIN.BMP",bmp(Bitmap(4,4,g)))]),"a");check(twice?.sheet(.main).px[0]==g,"of two with one name, the last")
    check(twice?.sheet(.cbuttons)==SkinArt.skin.sheet(.cbuttons) && twice?.has(.cbuttons)==false,"what is missing comes from the built-in skin")
    check(Sheet.allCases.allSatisfy{SkinArt.skin.has($0)},"and that one has everything")
    let digits=try? Skin.read(zip([("nums_ex.bmp",bmp(Bitmap(108,13,r))),("volume.bmp",bmp(Bitmap(68,433,b)))]),"a");check(digits?.sheet(.numbers).px[0]==r && digits?.sheet(.balance).px[0]==b,"digits and balance borrow from the skin's own first")
    check(refused(Data("hello".utf8)) == .unreadable && refused(Data()) == .unreadable,"not an archive")
    check(refused(zip([("readme.txt",[1])])) == .empty,"no pictures");check(refused(zip([("skin.xml",[1]),("player.png",[1])])) == .modern,"a modern skin says so");check(refused(zip([("a.wms",[1])])) == .media,"a Windows Media Player skin says so")
    check(refused(zip([("main.bmp",bmp(flag))],flags:1)) == .empty,"locked with a password");check(refused(zip([("main.bmp",bmp(flag))],claim:2_000_000_000)) == .empty,"claims two gigabytes")
    check(refused(Data(count:Skin.most+1)) == .big,"too large a file")
    let bomb=zip([("main.bmp",[UInt8](repeating:0,count:60_000_000))]+[("cbuttons.bmp",bmp(flag))]),start=Date();check((try? Skin.read(bomb,"a"))?.has(.main)==false && Date().timeIntervalSince(start)<1,"one that swells to 60 MB is left out",Date().timeIntervalSince(start))
    let crowd=zip((0..<3000).map{_ in ("main.bmp",bmp(flag))},deflate:false),begun=Date();check((try? Skin.read(crowd,"a"))?.has(.main)==true && Date().timeIntervalSince(begun)<1,"3,000 files with one name are read once",Date().timeIntervalSince(begun))

    // MARK: text files
    func texts(_ n:String,_ t:String)->Skin {try! Skin.read(zip([("main.bmp",bmp(flag)),(n,Array(t.utf8))]),"a")}
    let p1=texts("PLEDIT.TXT","\u{feff}[Text]\r\nNormal = #00FF00\r\nCurrent=FFFFFFzz\r\nNormalBG=#12\r\nSelectedBG=#é12345\r\nFont=Arial\r\n[Other]\r\nNormal=#111111")
    check(p1.normal==0xff00 && p1.current==0xffffff && p1.back==0 && p1.chosen==0xff,"playlist colours, and what can't be read keeps its own",(p1.normal,p1.current,p1.back,p1.chosen))
    let v1=texts("viscolor.txt","1,2,3, // ground\n\n 4 ,\t5,6\nnothing\n300,999999999999999999,7\n").vis
    check(v1[0]==0x010203 && v1[1]==0x040506 && v1[3]==Skin.plainVis[3] && v1.count==24,"colours of the picture",v1.prefix(4))
    let box=texts("region.txt","; a\n[Normal]\nNumPoints=4, 4\nPointList=0,0 275,0 275,50 0,50, 10,60, 20,60, 20,70, 10,70\n[WindowShade]\nNumPoints=4\nPointList=0,0,1,0,1,1,0,1\n[Equalizer]\nNumPoints=4\nPointList=0,0 275,0 275,116 0,116\n[EqualizerWS]\nNumPoints=3,-5,99999999999999999999\nPointList=0,0,275,0")
    check(box.shapes["normal"]?.has(0,0)==true && box.shapes["normal"]?.has(274,49)==true && box.shapes["normal"]?.has(0,50)==false && box.shapes["normal"]?.has(15,65)==true && box.shapes["normal"]?.has(20,65)==false,"two polygons make a shape")
    check(box.shapes["windowshade"]==nil && box.shapes["equalizer"]==nil && box.shapes["equalizerws"]==nil,"a window nobody could see keeps its rectangle",box.shapes.keys)
    var ring=SkinFace();let holed=ring.paint(box).picture;check(holed.at(0,0) != 0 && holed.at(100,55)==0 && holed.at(12,62) != 0,"outside the shape nothing is drawn")
    check(Skin.covers("Beyoncé – “Halo” (Ünïcödé) [4:21] ŁÓDŹ ＡＢ") && !Skin.covers("東京") && !Skin.covers("Привет"),"what the small font can show")
    check(Skin.cell("b")! == (1,0) && Skin.cell("7")! == (7,1) && Skin.cell("#")! == (30,1) && Skin.cell("Ö")! == (1,2) && Skin.cell("ö")! == (1,2),"and where")

    // MARK: a stranger with bad intentions
    var dice=Dice(s:20261231);let t0=Date()
    let good=[UInt8](zip(full({$0},[("pledit.txt",Array("[Text]\nNormal=#00FF00".utf8)),("viscolor.txt",Array("1,2,3\n4,5,6".utf8)),("region.txt",Array("[Normal]\nNumPoints=4\nPointList=0,0 275,0 275,100 0,100".utf8))]),deflate:false))
    let small=[UInt8](zip([("main.bmp",bmp(3,2,8,[1,4,1,0,1,1,0,0,0,3,1,2,3,0,0,1],kind:1,table:table,used:5)),("text.bmp",bmp(flag)),("region.txt",Array("[Normal]\nNumPoints=4\nPointList=0,0 275,0 275,100 0,100".utf8))]))
    var read=0,busy=SkinFace();busy.eq=true;busy.list=true;busy.loaded=true;busy.total=200;busy.title="A";busy.lines=[.init(text:"a",seconds:3)]
    for i in 0..<2500 {
        var d=i%10==0 ? good:small
        switch Int.random(in:0..<4,using:&dice) {
        case 0:d=Array(d.prefix(Int.random(in:0...d.count,using:&dice)))
        case 1:let a=Int.random(in:0..<d.count,using:&dice),z=min(d.count,a+Int.random(in:1...40,using:&dice));d.removeSubrange(a..<z)
        case 2:let a=max(0,d.count-Int.random(in:1...400,using:&dice));for j in a..<d.count where Bool.random(using:&dice) {d[j]=UInt8.random(in:0...255,using:&dice)}
        default:for _ in 0..<Int.random(in:1...30,using:&dice) {d[Int.random(in:0..<d.count,using:&dice)]=[0,255,127,128,1].randomElement(using:&dice)!}
        }
        autoreleasepool{if let s=try? Skin.read(Data(d),"x") {read+=1;_=busy.paint(s)}}
    }
    check(read>200 && read<2500,"2,500 damaged skins, none harmful (\(read) could still be worn)",read)
    var shown=0
    let seeds=[bmp(flag),four,old,bmp(3,2,8,[1,4,1,0,1,1,0,0,0,3,1,2,3,0,0,1],kind:1,table:table,used:5),bmp(3,2,4,[2,0x40,1,0x10,0,0,0,3,0x12,0x30,0,1],kind:2,table:table),bmp(3,2,16,[1,2,3,4,5,6,7,8,9,10,11,12],kind:3,masks:[0xf800,0x7e0,0x1f]),bmp(10,1,1,[0xa0,0x40,0,0],table:[k,w])]
    for i in 0..<20000 {
        var d=seeds[i%seeds.count]
        for _ in 0..<Int.random(in:1...6,using:&dice) {d[Int.random(in:0..<d.count,using:&dice)]=Bool.random(using:&dice) ? UInt8.random(in:0...255,using:&dice):[0,255,127,128].randomElement(using:&dice)!}
        if i%3==0 {let at=Int.random(in:14..<min(54,d.count),using:&dice);for j in at..<min(at+4,d.count) {d[j]=[0,255,128].randomElement(using:&dice)!}}
        autoreleasepool{if let x=Bitmap(bmp:d) {shown+=1;if x.w>Bitmap.used.w || x.h>Bitmap.used.h || x.px.count != x.w*x.h {check(false,"a bitmap larger than allowed",(x.w,x.h))}}}
    }
    check(shown>2000,"20,000 damaged bitmaps",shown)
    let bits=["[","]","Normal","=","NumPoints","PointList","\n","\r\n",",","-","9999999999999999999999","1"," ","#","ffffff","é","\0","[Normal]\n","[Equalizer]\n","4","275","-2147483648","\u{202e}","\u{301}","NumPoints=4\n","PointList=1,2 3,4 5,6 100,100\n"]
    for _ in 0..<3000 {let t=(0..<40).map{_ in bits.randomElement(using:&dice)!}.joined();_=Skin.regions(t);_=Skin.colours(t);_=Skin("x",[:],["pledit.txt":t])}
    let many=Date();_=Skin.regions("[Normal]\n"+String(repeating:"NumPoints=8192\nPointList="+(0..<9000).map{"\($0%275),\($0*7%116)"}.joined(separator:" ")+"\n",count:30));check(Date().timeIntervalSince(many)<2,"a shape with endless corners is soon done",Date().timeIntervalSince(many))
    print("ok   3,000 damaged text files;",String(format:"%.1f s for all of it",Date().timeIntervalSince(t0)))

    // MARK: the picture
    var f=SkinFace();f.title="June Hollow - Night Crossing";f.loaded=true;f.playing=true;f.seconds=75;f.total=214;f.eq=true;f.list=true;f.eqOn=true;f.gains=[6,5,4,2,0,-2,-3,0,3,6];f.shuffle=true
    f.lines=(0..<12).map{.init(text:"\($0+1). "+["June Hollow - Night Crossing","Meridian - Paper Lanterns","東京事変 - 閃光少女","Ellis Park - A very long title that will not fit into the list"][$0%4],seconds:200+$0)};f.picked=[1,2]
    save(f.image(SkinArt.skin,2),"all")
    var h=f;h.shade=true;h.eqShade=true;h.listShade=true;save(h.image(SkinArt.skin,2),"rolled");h=f;h.active=false;h.pressed="play";h.playing=false;h.left=true;h.eq=false;h.list=false;h.title="東京事変 - 閃光少女";save(h.image(SkinArt.skin,2),"paused")
    save(f.image(try! Skin.read(zip(full()),"a"),2),"turned")
    check(f.height==116+116+174 && h.height==116,"as high as its parts")
    for s in [f,h,{var x=f;x.shade=true;return x}(),{var x=f;x.eqShade=true;x.listShade=true;return x}(),{var x=f;x.listHigh=SkinFace.tallest;return x}(),{var x=f;x.listHigh=116;return x}()] {
        let all=s.parts()
        check(all.allSatisfy{$0.at.x>=0 && $0.at.y>=0 && $0.at.x+$0.at.w<=275 && $0.at.y+$0.at.h<=s.height},"every control is inside")
        check(Set(all.map(\.id)).count==all.count && all.allSatisfy{q in if case .row=q.kind {return !q.says.isEmpty};return !q.tip.isEmpty && !q.spoken.isEmpty && !q.spoken.contains("⌘")},"and has a name",all.filter{$0.tip.isEmpty}.map(\.id))
        for (i,a) in all.enumerated() {for c in all[(i+1)...] where a.at.x<c.at.x+c.at.w && c.at.x<a.at.x+a.at.w && a.at.y<c.at.y+c.at.h && c.at.y<a.at.y+a.at.h && ![a.id,c.id].contains("scroll") {check(false,"\(a.id) and \(c.id) overlap")}}
    }
    // Hover labels name shortcuts that are real
    var keys=Set([summon.sign]);func walk(_ m:NSMenu){for i in m.items {if !i.keyEquivalent.isEmpty {keys.insert(keySign(i))};if let s=i.submenu {walk(s)}}};walk(NSApp.mainMenu!)
    let hints=f.parts().compactMap{q in q.name.range(of:"  ").map{String(q.name[$0.upperBound...])}};check(hints.count>8 && hints.allSatisfy(keys.contains),"the shortcuts in hover labels exist",hints.filter{!keys.contains($0)})
    ring.loaded=true;ring.title=String(repeating:"abc",count:20);check(ring.long && ring.paint(SkinArt.skin).picture != {var x=ring;x.ticker=1;return x}().paint(SkinArt.skin).picture,"a long title moves on")
    let q0=f.paint(SkinArt.skin).picture,q1={var x=f;x.volume=10;return x}().paint(SkinArt.skin).picture;check(q0.px[(57*275)..<(70*275)] != q1.px[(57*275)..<(70*275)] && q0.px[..<(57*275)]==q1.px[..<(57*275)],"the volume moves its own slider only")
    var pic=SkinPicture();pic.step([Float](repeating:1,count:19));let full1=pic.bars(Skin.plainVis,small:false);for _ in 0..<5 {pic.step([])};let later1=pic.bars(Skin.plainVis,small:false)
    check(full1.at(0,0)==0xff969696 && full1.at(0,1) != 0xff000000 && later1.at(0,0)==Skin.plainVis[1] | 0xff000000 && later1.at(0,15)==0xff188408,"bars jump up and fall slowly, in the skin's colours",[full1.at(0,0),later1.at(0,0),later1.at(0,15)].map{String($0 ?? 0,radix:16)})
    _=pic.bars(Skin.plainVis,small:true);_=pic.wave([.nan,.infinity,-9,9],Skin.plainVis,small:true);check(pic.wave((0..<576).map{sin(Float($0)*0.1)},Skin.plainVis,small:false).px.contains(0xffffffff),"the wave")

    // MARK: the window
    let p=player,suite="local.benjaminx.Needle.skintest\(getpid())",store=UserDefaults(suiteName:suite)!;store.removePersistentDomain(forName:suite)
    var sent=[String](),last:Skin?
    func song(_ i:Int,_ name:String?=nil)->Object {["id":"spotify:track:t\(i)","name":name ?? ["Night Crossing","Paper Lanterns","Slow Motion"][i%3],"artists":[["name":["June Hollow","Meridian","Ellis Park"][i%3],"id":"ar\(i)"]],"album":["name":"Side B","id":"al\(i)"],"duration_ms":(180+i)*1000]}
    p.mini=true;p.thisMac=false
    p.transport={let m=try! JSONSerialization.jsonObject(with:$0) as! Object,op=m["op"] as! String,v=m["value"] as! String
        if !["recent","refresh","devices"].contains(op) {sent.append(op+(v.isEmpty ? "":" "+v))}
        p.receive(["id":m["id"]!,"data":op=="queue" ? ["queue":(1...9).map{song($0)}] as Object:[] as [Object]])}
    func state(_ i:Int,_ name:String?=nil,at s:Int=60,_ playing:Bool=true){p.receive(["event":"state","data":["item":song(i,name),"is_playing":playing,"progress_ms":s*1000] as Object]);settle()}
    func did(_ want:[String],_ what:String,line:Int=#line){settle(0.06);check(sent==want,what,sent,line:line);sent=[]}
    p.receive(["event":"ready"]);state(0);settle(0.2);sent=[]
    check(delegate.mini?.isVisible==true && Skins.window==nil,"with no skin chosen there is the glass pill and nothing else")
    Skins.kept=store;let shelf=Skins.shared
    shelf.wear("built-in");settle(0.1)
    guard let win=Skins.window else{check(false,"no window");exit(1)}
    let v=win.skinned
    check(win.isVisible && delegate.mini?.isVisible==false && win.alphaValue==0 && !NSApp.isActive,"a skin takes the pill's place")
    check(win.frame.size==NSSize(width:550,height:232) && win.level == .floating && win.allowsToolTipsWhenApplicationIsInactive && win.canBecomeKey && !win.canBecomeMain,"twice the size at first, above other windows",win.frame)
    check(v.layer?.magnificationFilter == .nearest && v.layer?.contents != nil,"sharp pixels")
    func event(_ t:NSEvent.EventType,_ x:Int,_ y:Int,_ n:Int=1,_ m:NSEvent.ModifierFlags=[])->NSEvent {
        NSEvent.mouseEvent(with:t,location:NSPoint(x:(CGFloat(x)+0.5)*v.scale,y:v.bounds.height-(CGFloat(y)+0.5)*v.scale),modifierFlags:m,timestamp:0,windowNumber:win.windowNumber,context:nil,eventNumber:0,clickCount:n,pressure:1)!
    }
    func click(_ x:Int,_ y:Int,_ n:Int=1,_ m:NSEvent.ModifierFlags=[]){v.mouseDown(with:event(.leftMouseDown,x,y,n,m));v.mouseUp(with:event(.leftMouseUp,x,y,n,m));settle(0.03)}
    func middle(_ id:String)->(Int,Int) {guard let a=v.parts.first(where:{$0.id==id})?.at else{check(false,"no control \(id)");return (0,0)};return (a.x+a.w/2,a.y+a.h/2)}
    func press(_ id:String){let (x,y)=middle(id);click(x,y)}
    func drag(_ id:String,_ x:Int,_ y:Int,up:Bool=true){let (a,c)=middle(id);v.mouseDown(with:event(.leftMouseDown,a,c));v.mouseDragged(with:event(.leftMouseDragged,x,y));if up {v.mouseUp(with:event(.leftMouseUp,x,y))};settle(0.03)}
    press("next");did(["next"],"next");press("previous");did(["previous"],"previous");press("pause");did(["pause"],"pause while playing")
    press("play");did(["seek 0"],"play while playing starts the song again");check(p.elapsed==0,"at 0");press("stop");did(["pause","seek 0"],"stop")
    state(0,at:30,false);press("play");did(["resume"],"play while paused");press("pause");did(["resume"],"pause while paused goes on");check(!v.face.stopped && v.face.seconds==30,"the time is there")
    press("shuffle");did(["shuffle true"],"shuffle");press("repeat");did(["repeat context"],"repeat")
    state(0)
    v.mouseDown(with:event(.leftMouseDown,50,95));check(v.face.pressed=="play","held down looks so");v.mouseDragged(with:event(.leftMouseDragged,50,60));check(v.face.pressed==nil,"and not once the pointer has left");v.mouseUp(with:event(.leftMouseUp,50,60));did([],"let go elsewhere does nothing")
    drag("position",16+14+219/2,77,up:false);check(v.face.words.hasPrefix("Seek to: 1:29/3:00") && v.face.seek != nil,"says where a seek would go",v.face.words);did([],"but waits");v.mouseUp(with:event(.leftMouseUp,139,77));settle();check(sent.count==1 && sent[0].hasPrefix("seek 89"),"then seeks",sent);sent=[]
    p.volume=70;settle();drag("volume",107+7+27,63,up:false);check(v.face.volume==50 && p.volume==70 && v.face.words=="Volume 50%","the volume says itself",v.face.words);v.mouseUp(with:event(.leftMouseUp,141,63));did(["volume 50"],"and is sent once")
    drag("volume",900,63);did(["volume 100"],"pulled past the end");drag("volume",-50,63);did(["volume 0"],"and the other end")
    v.act("info");settle();check(p.section=="album" && p.playlist?.key=="al0","the song's album opens in the main window",p.section);sent=[]
    check(v.face.list==false,"no list at first");press("list");settle(0.1);check(v.face.list && win.frame.height==CGFloat(116+174)*2 && v.face.lines.count==10 && sent==["queue"],"the playlist opens under it with what comes next",(v.face.lines.count,sent,win.frame));sent=[]
    let top=win.frame.maxY;click(60,116+20+13*2+5);check(v.face.picked==[2],"a click picks a song",v.face.picked);click(60,116+20+13*4+5,1,.command);check(v.face.picked==[2,4],"with ⌘ one more");click(60,116+20+13*6+5,1,.shift);check(v.face.picked==[4,5,6],"with ⇧ all between",v.face.picked);did([],"without playing anything")
    click(60,116+20+13*2+5,2);did(["track t2,t3,t4,t5,t6,t7,t8,t9"],"a double click plays from there");click(60,116+25,2);did(["seek 0"],"and the first starts again")
    func type(_ code:UInt16,_ m:NSEvent.ModifierFlags=[]){v.keyDown(with:NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:m,timestamp:0,windowNumber:win.windowNumber,context:nil,characters:" ",charactersIgnoringModifiers:" ",isARepeat:false,keyCode:code)!);settle(0.03)}
    v.menu(for:"select")!.items.forEach{if $0.title=="Select None" {_=NSApp.sendAction($0.action!,to:$0.target,from:$0)}};check(v.face.picked.isEmpty,"none")
    type(125);type(125);check(v.face.picked==[1],"arrows move in the list",v.face.picked);type(36);did(["track t1,t2,t3,t4,t5,t6,t7,t8,t9"],"Return plays");type(49);did(["pause"],"Space");type(0,.command);check(v.face.picked.count==10,"⌘A")
    for _ in 0..<12 {type(125)};check(v.face.picked==[9] && v.face.scroll==v.face.most && v.face.most==2,"the list follows the arrows",(v.face.picked,v.face.scroll,v.face.most))
    v.mouseDown(with:event(.leftMouseDown,264,116+20+50));v.mouseDragged(with:event(.leftMouseDragged,264,116+20+5));v.mouseUp(with:event(.leftMouseUp,264,121));check(v.face.scroll<=2,"the handle scrolls")
    for (id,n) in [("select",3),("add",2),("more",2),("lists",1),("display",5),("eqPresets",5),("options",11)] {let m=v.menu(for:id);check(m?.items.count ?? 0>=n && m!.items.allSatisfy{$0.isSeparatorItem || !$0.title.isEmpty},"menu \(id)",m?.items.map(\.title) as Any)}
    press("size");check(win.frame.width==825 && v.face.size==3 && abs(win.frame.maxY-top)<1,"larger, its top left corner in place",win.frame)
    check(SkinWindow.scale(4,406,NSSize(width:1512,height:860))==2 && SkinWindow.scale(4,116,NSSize(width:1512,height:860))==4 && SkinWindow.scale(3,696,NSSize(width:300,height:300))==1,"never higher than the screen")
    v.act("size");v.act("size");check(v.face.size==1 && win.frame.width==275,"and round to 1x",win.frame);v.act("size")
    press("top");check(win.level == .normal && !v.face.top,"not above other windows");press("top");check(win.level == .floating,"above them again")
    click(130,6,2);settle();check(v.face.shade && win.frame.height==CGFloat(14+174)*2,"a double click rolls it up",win.frame);for id in ["next","stop","open"] where id != "open" {press(id)};did(["next","pause","seek 0"],"its small buttons");check(v.parts.contains{$0.id=="position"},"can seek when rolled up");press("shade");check(!v.face.shade,"and back")
    press("listShade");check(win.frame.height==CGFloat(116+14)*2,"the playlist rolls up");press("listShade");press("listClose");check(!v.face.list && win.frame.height==232,"and closes")
    // Hover labels
    #if SOUND
    let fake=FakeSound(),s=Sound(p,fake,store);s.pid={7};v.gear={s};v.allowed={s.on || s.style != .off ? s:nil}
    #endif
    press("list");press("eq");settle(0.1)
    check(v.parts.allSatisfy{q in let (x,y)=(q.at.x+q.at.w/2,q.at.y+q.at.h/2);return !v.tip(x,y).isEmpty},"every control has a hover label",v.parts.filter{v.tip($0.at.x+$0.at.w/2,$0.at.y+$0.at.h/2).isEmpty}.map(\.id))
    check(v.tip(50,95)=="Play from the start" && v.tip(118,95)=="Next  ⌃⌘→" && !v.tip(195,62).isEmpty && v.tip(200,40).isEmpty,"which says what it does and its shortcut",v.tip(118,95))
    // VoiceOver
    let all=v.accessibilityChildren() as? [SkinElement] ?? [];func ax(_ n:String)->SkinElement? {(v.accessibilityChildren() as? [SkinElement])?.first{$0.accessibilityLabel()==n}}
    check(all.count>40 && all.allSatisfy{$0.accessibilityLabel()?.isEmpty==false && win.frame.insetBy(dx:-1,dy:-1).contains($0.accessibilityFrame())},"VoiceOver finds every control, with a name and a place",all.count)
    sent=[];_=ax("Next")?.accessibilityPerformPress();did(["next"],"and presses it");p.volume=50;settle();_=ax("Volume")?.accessibilityPerformIncrement();did(["volume 60"],"and moves a slider");check(ax("Volume")?.accessibilityValue() as? String=="60%","and reads it",ax("Volume")?.accessibilityValue() as Any)
    #if SOUND
    // The equalizer is the app's own
    press("eqOn");check(s.on && v.face.eqOn,"the equalizer's switch is ours");let band=v.parts.first{$0.id=="band2"}!.at
    v.mouseDown(with:event(.leftMouseDown,band.x+5,band.y+5));check(s.gains[2]==12 && v.face.gains[2]==12 && v.face.words.contains("125 hertz"),"its sliders are ours",(s.gains,v.face.words));v.mouseUp(with:event(.leftMouseUp,band.x+5,band.y+5))
    drag("band2",band.x+5,band.y+31);check(s.gains[2]==0,"and rest at 0",s.gains);s.slide(4,-6);settle();check(v.face.gains[4] == -6,"a change made elsewhere shows here")
    press("eqFlat");check(s.gains==Bands.presets[0].gains,"flat");v.menu(for:"eqPresets")!.items.first{$0.title=="Bass"}.map{_=NSApp.sendAction($0.action!,to:$0.target,from:$0)};check(s.preset=="Bass" && v.face.gains==s.gains,"presets");press("eqShade");check(v.face.eqShade && v.parts.contains{$0.id=="eqVolume"},"rolled up it has the volume");press("eqShade")
    // The picture of the sound: only after the listener turned it on
    s.on=false;p.thisMac=true;p.engine = .ready;state(0,"Bell",at:1);settle(0.2)
    check(!s.skin && v.pace==0 && !fake.running,"with the sound features off nothing listens and nothing moves",(s.skin,v.pace))
    s.on=true;v.refresh();settle(0.2);check(s.skin && v.pace>0 && v.pace<0.04,"turned on, it moves",(s.skin,v.pace));wait{fake.running};for _ in 0..<12 {fake.play(0.05);s.check();settle(0.04)}
    wait(2){v.picture.high.contains{$0>0.2}};check(v.picture.high.contains{$0>0.2},"and shows the music",(v.picture.high,s.state))
    press("picture");press("picture");settle(0.1);check(v.face.picture==2 && !s.skin && v.pace==0,"switched off, it lets go",(v.face.picture,s.skin));press("picture");settle(0.1);check(s.skin,"and on again")
    state(0,"Bell",at:1,false);settle(0.2);check(v.pace==0 && !s.skin,"paused, nothing moves",v.pace)
    s.on=false;p.engine = .missing;p.thisMac=false
    #endif
    state(1,"A very long name for a song that can not fit");v.still={false};v.refresh();check(v.pace==0.2,"a long title rolls while it plays",v.pace);let t1=v.face.ticker;settle(0.7);check(v.face.ticker>t1,"step by step");v.still={true};v.refresh();check(v.pace==0,"not with Reduce Motion");v.still={false};v.refresh()
    state(1,"A very long name for a song that can not fit",false);check(v.pace==0,"and rests while paused",v.pace)
    p.say("Something happened");settle();check(v.face.words=="Something happened","the app's messages pass through the title",v.face.words)
    // What the compositor makes of it: upright, in place, sharp
    state(0);settle(0.1)
    do {
        let tw=Int(v.bounds.width),th=Int(v.bounds.height),c=CGContext(data:nil,width:tw,height:th,bitsPerComponent:8,bytesPerRow:tw*4,space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        c.interpolationQuality = .none;CATransaction.flush();(v.superview?.layer ?? v.layer!).render(in:c)
        let px=Array(UnsafeBufferPointer(start:c.data!.assumingMemoryBound(to:UInt32.self),count:tw*th)),want=v.face.paint(SkinArt.skin).picture,z=Int(v.scale);var same=0,flipped=0,seen=0
        for y in stride(from:0,to:want.h,by:3) {for x in stride(from:0,to:275,by:3) where !(y>want.h-160 && x>10 && x<256) {   // not under the texts
            seen+=1;func near(_ row:Int)->Bool {let c=px[row*tw+x*z+1];return [0,8,16].allSatisfy{abs(Int(c>>$0 & 255)-Int(want.px[y*275+x]>>$0 & 255))<6}}
            if near(y*z+1) {same+=1};if near(th-1-y*z-1) {flipped+=1}
        }}
        check(same>seen*95/100,"what is on the screen is what was drawn, upright",(same,flipped,seen))
        save(c.makeImage(),"window")
    }
    // A shape
    let hole=try! Skin.read(zip(full({$0},[("region.txt",Array("[Normal]\nNumPoints=4\nPointList=0,0 200,0 200,116 0,116".utf8))])),"hole")
    v.skin=hole;func hit(_ x:Int,_ y:Int)->NSView? {v.hitTest(v.convert(NSPoint(x:CGFloat(x)*v.scale,y:CGFloat(y)*v.scale),to:v.superview))}
    check(hit(20,20) === v && hit(250,40)==nil && hit(250,130) === v,"clicks outside the shape pass through")
    sent=[];click(222,64);did([],"and do nothing");v.skin=SkinArt.skin

    // MARK: the shelf
    win.setFrameTopLeftPoint(NSPoint(x:300,y:600));settle(0.1);let was=win.frame
    last=v.skin;weak let gone:SkinWindow?=win
    p.mini=false;settle(0.1);check(Skins.window==nil && !win.isVisible,"⇧⌘M hides it");p.mini=true;settle(0.1)
    check(Skins.window?.frame==was && Skins.window?.skinned.face.list==true && Skins.window?.skinned.face.eq==true,"and brings it back where it was, as it was",(Skins.window?.frame as Any,was))
    _=gone;_=last
    store.set("{99999, -99999}",forKey:"skinSpot");Skins.window?.place();check(NSScreen.screens.contains{$0.visibleFrame.intersects(Skins.window!.frame)},"never off the screen",Skins.window!.frame);store.set("nonsense",forKey:"skinSpot");Skins.window?.place()
    let work=fm.temporaryDirectory.appendingPathComponent("skinwork-\(getpid())");try! fm.createDirectory(at:work.appendingPathComponent("in/skins"),withIntermediateDirectories:true);Skins.folder=work.appendingPathComponent("in/skins")
    func make(_ n:String,_ d:Data)->URL {let u=work.appendingPathComponent(n);try! d.write(to:u);return u}
    let evil=make("..%2F..:evil \u{202e}\u{1F3B5}.wsz",zip(full({$0 ^ 0x00202040},[("../../../escape.bmp",bmp(flag)),("/tmp/escape.bmp",bmp(flag)),("..\\..\\main.bmp",bmp(SkinArt.skin.sheet(.main)))])))
    let drop=SkinDrag([evil]);check(delegate.draggingEntered(drop) == .copy && delegate.performDragOperation(drop),"the main window takes a skin");wait{shelf.worn.hasSuffix(".wsz")}
    let into=(try? fm.contentsOfDirectory(atPath:Skins.folder.path)) ?? [];check(into.count==1 && into[0].allSatisfy{$0 != "/" && $0 != ":"} && !into[0].hasPrefix(".") && shelf.files==into && Skins.choice==into[0],"it is kept under a plain name, and worn",into)
    let tree=fm.enumerator(atPath:work.path)?.compactMap{$0 as? String} ?? [];check(!tree.contains{$0.contains("escape")} && !fm.fileExists(atPath:"/tmp/escape.bmp") && tree.count==4,"and nothing else was written anywhere",tree)
    let w2:NSWindow=delegate.w;check((w2 as AnyObject).draggingEntered?(drop) == .copy,"the window itself hands a drop on");check((Skins.window!.delegate as? SkinDrop)?.draggingEntered(drop) == .copy && (delegate.mini?.delegate as? SkinDrop) != nil,"both mini players take one too")
    check(delegate.draggingEntered(SkinDrag([make("song.mp3",Data([1]))]))==[] && !SkinDrop.take(SkinDrag([])),"other files are none of ours")
    check((try? shelf.add(evil))==into[0] && shelf.files.count==1,"the same file is not added twice");shelf.add(all:[make("Blue.wsz",zip(full())),make("bad.wsz",Data("no".utf8))]);check(shelf.worn=="Blue.wsz" && shelf.error==SkinError.unreadable.text && shelf.files.count==2,"a bad one among them is named, the good one worn",(shelf.worn,shelf.error))
    try! fm.createSymbolicLink(at:Skins.folder.appendingPathComponent("link.wsz"),withDestinationURL:URL(fileURLWithPath:"/etc/hosts"));try! fm.createDirectory(at:Skins.folder.appendingPathComponent("dir.wsz"),withIntermediateDirectories:true);shelf.look();check(shelf.files.count==2,"links and folders are no skins",shelf.files)
    shelf.wear("../../in/skins/Blue.wsz");check(shelf.worn=="Blue.wsz" && !shelf.error.isEmpty,"only names in the folder are opened")
    check(Skins.clean("../../a/b")=="ab" && Skins.clean("...")=="skin" && Skins.clean(String(repeating:"é̂̂̂̂",count:200)).utf8.count<220,"names",Skins.clean("../../a/b"))
    // Saved again while worn
    let blue=Skins.folder.appendingPathComponent("Blue.wsz");shelf.wear("Blue.wsz");let before=Skins.window!.skinned.skin.sheet(.main).px[0];try! zip(full({$0 ^ 0x00ffffff})).write(to:blue);wait{Skins.window!.skinned.skin.sheet(.main).px[0] != before};check(Skins.window!.skinned.skin.sheet(.main).px[0] != before,"a skin saved again changes on the player")
    try! zip(full({$0})).write(to:blue,options:.atomic);wait{Skins.window!.skinned.skin.sheet(.main).px[0]==SkinArt.skin.sheet(.main).px[0]};check(Skins.window!.skinned.skin.sheet(.main)==SkinArt.skin.sheet(.main),"also when the file is replaced, twice")
    // Random
    shelf.wear("random");settle(0.1);var seen=[shelf.worn];for _ in 0..<12 {p.mini=false;wait{Skins.window==nil};p.mini=true;wait{Skins.window != nil};seen.append(shelf.worn)}
    check(Skins.choice=="random" && zip2(seen).allSatisfy{$0 != $1} && Set(seen).count==3,"random is never the same twice",seen)
    // The chooser
    let menu=NSApp.mainMenu!.item(withTitle:"View")!.submenu!.items.first{$0.action==#selector(Delegate.chooseSkin)};check(menu != nil,"the chooser is in the View menu");delegate.chooseSkin();settle(1)
    guard let cards=SettingsWindow.open?.contentView else{check(false,"no chooser");exit(1)}
    for side in ["dark","light"] {
        SettingsWindow.open!.appearance=NSAppearance(named:side=="dark" ? .darkAqua:.aqua);settle(0.3);cards.layoutSubtreeIfNeeded()
        let rep=cards.bitmapImageRepForCachingDisplay(in:cards.bounds)!;cards.cacheDisplay(in:cards.bounds,to:rep);save(rep.cgImage,"chooser-"+side)
    }
    check(SkinCard.draw("Blue.wsz",Skins.folder)?.width==275 && SkinCard.draw("nothing.wsz",Skins.folder)==nil,"cards")
    check((SettingsWindow.open!.delegate as? SkinDrop)?.draggingEntered(drop) == .copy && Settings.find("winamp").first?.rows.count==1,"Settings finds it, and takes a dropped skin");SettingsWindow.open!.close()
    // Away with it
    shelf.wear("Blue.wsz");shelf.remove("Blue.wsz");settle(0.1);check(!fm.fileExists(atPath:blue.path) && Skins.choice.isEmpty && Skins.window==nil && delegate.mini?.isVisible==true,"a removed skin gives the pill back",shelf.error)
    Skins.choice="Lost.wsz";delegate.mini?.again();settle(0.1);check(delegate.mini?.isVisible==true && Skins.choice.isEmpty && p.message.contains("Lost"),"a skin that is gone too, and says so",p.message)
    Skins.choice="built-in";delegate.mini?.again();p.stop();settle(0.1);check(Skins.window==nil && delegate.mini?.isVisible==false,"signing out hides it")
    check(NSApp.windows.allSatisfy{$0.alphaValue==0 || !$0.isVisible} && !NSApp.isActive,"nothing was shown")
    try? fm.removeItem(at:work);store.removePersistentDomain(forName:suite)
    print(bad==0 ? "PASS":"FAIL \(bad)");exit(bad==0 ? 0:1)
}
private func zip2(_ a:[String])->Zip2Sequence<[String],ArraySlice<String>> {Swift.zip(a,a.dropFirst())}
