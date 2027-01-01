// Adapted from Spotifast, MIT, see THIRD_PARTY.md: the table of where things are in a skin's pictures, its text files and its font.
import AppKit
import Compression

// Classic Winamp 2 skins (.wsz) for the mini player. To leave them out, delete Skin*.swift and their `extras` line in ui.sh.
//
// Pack, Bitmap, Skin   reads a skin. Every byte of it is a stranger's: nothing in it is trusted, run, or written anywhere by its own name.
// SkinFace.swift       draws the three windows from a skin and a plain description of what plays.
// SkinArt.swift        the skin that comes with the app, drawn by code.
// SkinWindow.swift     the window itself. SkinShelf.swift: installed skins and the chooser.

enum SkinError:Error {
    case big,unreadable,modern,media,empty
    var text:String {
        switch self {
        case .big:return tr("This file is too large to be a skin.")
        case .unreadable:return tr("This is not a skin file. Skins for the mini player end in .wsz.")
        case .modern:return tr("This is a skin for Winamp 3 or 5. Only classic Winamp 2 skins work here.")
        case .media:return tr("This is a Windows Media Player skin. Only classic Winamp 2 skins work here.")
        case .empty:return tr("There are no skin pictures in this file.")
        }
    }
}

// MARK: zip

/// The little of zip that skins use: stored and deflated files. A damaged one is left out, the rest is still read.
struct Pack {
    struct Entry {let name:String;fileprivate let secret:Bool,method:Int,packed:Int,size:Int,at:Int}
    static let most=4_000_000   // bytes of one file, whatever it claims
    private let d:[UInt8]
    let entries:[Entry]
    private static func n(_ d:[UInt8],_ at:Int,_ bytes:Int)->Int? {
        guard at>=0,at<=d.count-bytes else{return nil}
        return (0..<bytes).reduce(0){$0 | Int(d[at+$1])<<(8*$1)}
    }
    init?(_ data:Data){
        d=[UInt8](data)
        guard d.count>=22 else{return nil}
        let lowest=max(0,d.count-65557)
        var end:Int?
        for i in stride(from:d.count-22,through:lowest,by:-1) where d[i]==0x50 && Self.n(d,i,4)==0x06054b50 {end=i;break}
        guard let end,let many=Self.n(d,end+10,2),var at=Self.n(d,end+16,4) else{return nil}
        var list=[Entry]()
        for _ in 0..<many {
            guard Self.n(d,at,4)==0x02014b50,let flags=Self.n(d,at+8,2),let method=Self.n(d,at+10,2),let packed=Self.n(d,at+20,4),let size=Self.n(d,at+24,4),
                  let long=Self.n(d,at+28,2),let extra=Self.n(d,at+30,2),let note=Self.n(d,at+32,2),let start=Self.n(d,at+42,4),at+46+long<=d.count else{break}
            list.append(Entry(name:String(decoding:d[(at+46)..<(at+46+long)],as:UTF8.self),secret:flags & 1 != 0,method:method,packed:packed,size:size,at:start))
            at+=46+long+extra+note
        }
        if list.isEmpty {return nil}
        entries=list
    }
    /// The last part of the name, in small letters: Winamp ran where case means nothing, and many skins sit in a folder. It is only ever compared, never opened.
    static func leaf(_ name:String)->String {(name.split(whereSeparator:{$0=="/" || $0=="\\"}).last.map(String.init) ?? "").lowercased()}
    func read(_ e:Entry)->[UInt8]? {
        guard !e.secret,e.size>0,e.size<=Self.most,Self.n(d,e.at,4)==0x04034b50,let long=Self.n(d,e.at+26,2),let extra=Self.n(d,e.at+28,2) else{return nil}
        let from=e.at+30+long+extra
        guard from<=d.count,e.packed<=d.count-from else{return nil}
        if e.method==0 {return e.packed==e.size ? Array(d[from..<(from+e.packed)]):nil}
        guard e.method==8,e.packed>0 else{return nil}
        var out=[UInt8](repeating:0,count:e.size)
        let got=out.withUnsafeMutableBufferPointer{o in d.withUnsafeBufferPointer{i in
            compression_decode_buffer(o.baseAddress!,e.size,i.baseAddress!+from,e.packed,nil,COMPRESSION_ZLIB)   // never writes more than e.size
        }}
        guard got>0 else{return nil}
        return got==e.size ? out:Array(out[..<got])
    }
}

// MARK: pictures

struct Area:Hashable {
    var x:Int,y:Int,w:Int,h:Int
    init(_ x:Int,_ y:Int,_ w:Int,_ h:Int){self.x=x;self.y=y;self.w=w;self.h=h}
    func has(_ px:Int,_ py:Int)->Bool {px>=x && py>=y && px<x+w && py<y+h}
    func down(_ dy:Int)->Area {Area(x,y+dy,w,h)}
}
/// Opaque pixels, 0xAARRGGBB, top row first. Alpha is 0 only outside a window's shape.
struct Bitmap:Equatable {
    let w:Int,h:Int
    var px:[UInt32]
    init(_ w:Int,_ h:Int,_ c:UInt32=0xff000000){self.w=w;self.h=h;px=[UInt32](repeating:c,count:w*h)}
    func at(_ x:Int,_ y:Int)->UInt32? {x>=0 && y>=0 && x<w && y<h ? px[y*w+x]:nil}
    mutating func fill(_ x:Int,_ y:Int,_ fw:Int,_ fh:Int,_ c:UInt32){
        let l=max(0,x),r=min(w,x+fw)
        guard l<r else{return}
        for j in max(0,y)..<max(max(0,y),min(h,y+fh)) {for i in (j*w+l)..<(j*w+r) {px[i]=c | 0xff000000}}
    }
    /// Copies what there is of a part of `s`; nothing where there is nothing, as Winamp did.
    mutating func put(_ s:Bitmap,_ from:Area,_ x:Int,_ y:Int,in clip:Area?=nil){
        let c=clip ?? Area(0,0,w,h)
        let l=max(0,x,c.x),r=min(w,x+from.w,c.x+c.w,x+s.w-from.x),t=max(0,y,c.y),b=min(h,y+from.h,c.y+c.h,y+s.h-from.y)
        guard l<r,t<b else{return}
        for j in t..<b {
            let to=j*w+l,source=(j-y+from.y)*s.w+l-x+from.x
            for i in 0..<(r-l) {px[to+i]=s.px[source+i]}
        }
    }
    var image:CGImage? {
        let bytes=px.withUnsafeBytes{Data($0)} as CFData
        return CGDataProvider(data:bytes).flatMap{CGImage(width:w,height:h,bitsPerComponent:8,bitsPerPixel:32,bytesPerRow:w*4,space:CGColorSpace(name:CGColorSpace.sRGB)!,
            bitmapInfo:CGBitmapInfo(rawValue:CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),provider:$0,decode:nil,shouldInterpolate:false,intent:.defaultIntent)}
    }

    /// The largest part of any picture that is used, so a huge one costs no more than a normal one.
    static let used=(w:344,h:434), side=8192
    /// A Windows bitmap of 1 to 32 bits a pixel, packed or not. What is missing at the end is black.
    init?(bmp d:[UInt8]){
        func n(_ at:Int,_ bytes:Int)->Int? {
            guard at>=0,at<=d.count-bytes else{return nil}
            return (0..<bytes).reduce(0){$0 | Int(d[at+$1])<<(8*$1)}
        }
        func signed(_ at:Int)->Int? {n(at,4).map{Int(Int32(truncatingIfNeeded:$0))}}
        guard n(0,2)==0x4d42,let offset=n(10,4),let head=n(14,4),head==12 || (head>=40 && head<=256) else{return nil}
        let old=head==12
        guard let wide=old ? n(18,2):signed(18),let tall=old ? n(20,2):signed(22),let bits=n(old ? 24:28,2),let kind=old ? 0:n(30,4),
              wide>0,wide<=Self.side,tall != 0,abs(tall)<=Self.side,[1,4,8,16,24,32].contains(bits) else{return nil}
        let high=abs(tall),above=tall<0
        var table=14+head,masks=[0x7c00,0x3e0,0x1f]
        if bits==32 {masks=[0xff0000,0xff00,0xff]}
        switch (kind,bits) {
        case (0,_),(1,8),(2,4):break
        case (3,16),(3,32),(6,16),(6,32):
            guard let r=n(54,4),let g=n(58,4),let b=n(62,4) else{return nil}
            masks=[r,g,b];if head==40 {table+=kind==6 ? 16:12}
        default:return nil
        }
        var colours=[UInt32]()
        if bits<=8 {
            let step=old ? 3:4,claimed=old ? 0:n(46,4) ?? 0,count=claimed==0 ? 1<<bits:min(claimed,1<<bits)
            colours=(0..<(1<<bits)).map{i in i<count ? 0xff000000 | UInt32((n(table+i*step,3) ?? 0)):0xff000000}
            if offset<table {table+=count*step}
        }
        let start=offset>=14+head ? offset:table
        guard start<d.count else{return nil}
        self.init(min(wide,Self.used.w),min(high,Self.used.h))
        if kind==1 || kind==2 {unpack(d,start,wide,high,above,nibbles:kind==2,colours);return}
        let row=(wide*bits+31)/32*4,plain=bits==24 || (bits==32 && masks==[0xff0000,0xff00,0xff])
        /// One colour of 16 or 32 bits, wherever its bits are.
        let places=masks.map{m in (mask:m,shift:m==0 ? 0:m.trailingZeroBitCount)}
        func part(_ v:Int,_ p:(mask:Int,shift:Int))->UInt32 {
            let top=p.mask>>p.shift
            return top==0 ? 0:UInt32(min(255,((v & p.mask)>>p.shift)*255/top))
        }
        for y in 0..<h {
            let line=start+(above ? y:high-1-y)*row
            for x in 0..<w {
                var c:UInt32?
                switch bits {
                case 8:c=n(line+x,1).map{colours[$0]}
                case 4:c=n(line+x/2,1).map{colours[($0>>(x & 1==0 ? 4:0)) & 15]}
                case 1:c=n(line+x/8,1).map{colours[($0>>(7-x & 7)) & 1]}
                case 16:c=n(line+x*2,2).map{v in part(v,places[0])<<16 | part(v,places[1])<<8 | part(v,places[2])}
                default:c=n(line+x*bits/8,plain ? 3:4).map{v in plain ? UInt32(v):part(v,places[0])<<16 | part(v,places[1])<<8 | part(v,places[2])}
                }
                if let c {px[y*w+x]=c | 0xff000000}
            }
        }
    }
    /// Run lengths: a count and a colour, or 0 and an order.
    private mutating func unpack(_ d:[UInt8],_ start:Int,_ wide:Int,_ high:Int,_ above:Bool,nibbles:Bool,_ colours:[UInt32]){
        for i in px.indices {px[i]=colours[0]}
        var i=start,x=0,y=0
        func dot(_ c:Int,_ p:inout [UInt32]){
            let to=above ? y:high-1-y
            if x<w,to>=0,to<h {p[to*w+x]=colours[c]}
            if x<wide {x+=1}   // never past the edge, so no number here can grow
        }
        while i+1<d.count,y<high {
            let count=Int(d[i]),v=Int(d[i+1]);i+=2
            if count>0 {
                for k in 0..<count {dot(nibbles ? (k & 1==0 ? v>>4:v & 15):v,&px)}
            }else if v==0 {x=0;y+=1}
            else if v==1 {return}
            else if v==2 {
                guard i+1<d.count else{return}
                x=min(wide,x+Int(d[i]));y+=Int(d[i+1]);i+=2
            }else{
                let bytes=nibbles ? (v+1)/2:v
                guard bytes<=d.count-i else{return}
                for k in 0..<v {dot(nibbles ? (k & 1==0 ? Int(d[i+k/2])>>4:Int(d[i+k/2]) & 15):Int(d[i+k]),&px)}
                i+=bytes+bytes & 1
            }
        }
    }
}

// MARK: a skin

enum Sheet:String,CaseIterable {case main,cbuttons,titlebar,shufrep,posbar,volume,balance,monoster,playpaus,numbers,nums_ex,text,pledit,eqmain,eq_ex}
final class Skin {
    static let most=32_000_000   // bytes of a skin file
    /// Which pixels belong to a window, row by row.
    struct Shape:Equatable {
        let w:Int,h:Int,inside:[Bool]
        func has(_ x:Int,_ y:Int)->Bool {x>=0 && y>=0 && x<w && y<h && inside[y*w+x]}
    }
    let name:String
    private let sheets:[Sheet:Bitmap]
    private(set) var normal:UInt32=0x00ff00,current:UInt32=0xffffff,back:UInt32=0,chosen:UInt32=0x0000ff   // the playlist's colours
    private(set) var vis=Skin.plainVis
    private(set) var shapes=[String:Shape]()   // normal, windowshade, equalizer, equalizerws

    init(_ name:String,_ sheets:[Sheet:Bitmap],_ texts:[String:String]=[:]){
        self.name=name;self.sheets=sheets
        if let t=texts["pledit.txt"] {style(t)}
        if let t=texts["viscolor.txt"] {vis=Self.colours(t)}
        if let t=texts["region.txt"] {shapes=Self.regions(t)}
    }
    static func read(_ url:URL) throws(SkinError)->Skin {
        guard let v=try? url.resourceValues(forKeys:[.isRegularFileKey,.fileSizeKey]),v.isRegularFile==true else{throw .unreadable}
        guard v.fileSize ?? 0<=most else{throw .big}
        guard let d=try? Data(contentsOf:url) else{throw .unreadable}
        return try read(d,url.deletingPathExtension().lastPathComponent)
    }
    static func read(_ d:Data,_ name:String) throws(SkinError)->Skin {
        guard d.count<=most else{throw .big}
        guard let pack=Pack(d) else{throw .unreadable}
        // Names first: of several files with one name the last counts, and only that one is unpacked. So nothing a skin holds can keep us busy.
        let wanted=Set(Sheet.allCases.map{$0.rawValue+".bmp"}+["pledit.txt","viscolor.txt","region.txt"])
        var found=[String:Pack.Entry](),all=Set<String>()
        for e in pack.entries {
            let leaf=Pack.leaf(e.name)
            if wanted.contains(leaf) {found[leaf]=e} else if leaf.hasSuffix(".wms") {all.insert("wms")} else if leaf=="skin.xml" {all.insert("xml")}
        }
        var sheets=[Sheet:Bitmap](),texts=[String:String]()
        for s in Sheet.allCases {if let e=found[s.rawValue+".bmp"],let b=pack.read(e) {sheets[s]=Bitmap(bmp:b)}}
        for n in ["pledit.txt","viscolor.txt","region.txt"] {
            if let e=found[n],let b=pack.read(e) {
                let t=String(decoding:b.prefix(262144),as:UTF8.self);texts[n]=t.hasPrefix("\u{feff}") ? String(t.dropFirst()):t
            }
        }
        guard !sheets.isEmpty else{throw all.contains("wms") ? .media:all.contains("xml") ? .modern:.empty}
        return Skin(name,sheets,texts)
    }
    func has(_ s:Sheet)->Bool {sheets[s] != nil}
    /// The skin's own picture, or what stands in for it: Winamp took the balance from the volume, and digits are in one of two files. Else ours.
    func sheet(_ s:Sheet)->Bitmap {
        if let b=sheets[s] {return b}
        let other:[Sheet:Sheet]=[.balance:.volume,.numbers:.nums_ex,.nums_ex:.numbers]
        return other[s].flatMap{sheets[$0]} ?? SkinArt.skin.sheets[s]!
    }

    // MARK: its text files
    private static func lines(_ t:String)->[Substring] {t.split(whereSeparator:\.isNewline)}
    private static func pair(_ line:Substring)->(String,String)? {
        guard let i=line.firstIndex(of:"=") else{return nil}
        return (line[..<i].trimmingCharacters(in:.whitespaces).lowercased(),line[line.index(after:i)...].trimmingCharacters(in:.whitespaces))
    }
    private static func section(_ line:String)->String? {line.hasPrefix("[") ? line.trimmingCharacters(in:CharacterSet(charactersIn:"[] \t")).lowercased():nil}
    /// "#RRGGBB", also without the sign or with more after it.
    static func hex(_ s:String)->UInt32? {
        let t=s.drop{$0=="#"}.utf8.prefix(6)
        return t.count==6 && t.allSatisfy{isxdigit(Int32($0)) != 0} ? UInt32(String(decoding:t,as:UTF8.self),radix:16):nil
    }
    private func style(_ t:String){
        var here=false
        for l in Self.lines(t) {
            if let s=Self.section(l.trimmingCharacters(in:.whitespaces)) {here=s=="text";continue}
            guard here,let (k,v)=Self.pair(l),let c=Self.hex(v) else{continue}
            switch k {case "normal":normal=c;case "current":current=c;case "normalbg":back=c;case "selectedbg":chosen=c;default:break}
        }
    }
    /// Ground, dots, 16 bars from the top down, five for the wave, one for the peaks.
    static let plainVis:[UInt32]=[0x000000,0x182129,0xef3110,0xce2910,0xd65a00,0xd66600,0xd67300,0xc67b08,0xdea518,0xd6b521,0xbdde29,0x94de21,0x29ce10,0x32be10,0x39b510,0x319c08,0x299400,0x188408,0xffffff,0xd6d6de,0xb5bdbd,0xa0aaaf,0x949ca5,0x969696]
    static func colours(_ t:String)->[UInt32] {
        var all=plainVis,i=0
        for l in lines(t) where i<all.count {
            let p=l.split(separator:",",maxSplits:3).prefix(3).map{f in f.drop{$0.isWhitespace}.prefix{("0"..."9").contains($0)}.prefix(9)}.compactMap{UInt32($0)}
            guard p.count==3 else{continue}
            all[i]=min(255,p[0])<<16 | min(255,p[1])<<8 | min(255,p[2]);i+=1
        }
        return all
    }
    static func regions(_ t:String)->[String:Shape] {
        var all=[String:Shape](),name="",counts=[Int](),points=[Int]()
        func end(){
            defer{counts=[];points=[]}
            guard let h=["normal":116,"windowshade":14,"equalizer":116,"equalizerws":14][name],!counts.isEmpty else{return}
            var at=0,inside=[Bool](repeating:false,count:275*h)
            for c in counts {
                guard c>=3,at+c*2<=points.count else{at=min(points.count,at+c*2);continue}
                let p=(0..<c).map{(x:Double(points[at+$0*2]),y:Double(points[at+$0*2+1]))};at+=c*2
                for y in 0..<h {
                    let mid=Double(y)+0.5
                    var cross=[Double]()
                    for i in 0..<c {
                        let a=p[i],b=p[(i+1)%c]
                        if a.y != b.y,mid>=min(a.y,b.y),mid<max(a.y,b.y) {cross.append(a.x+(mid-a.y)*(b.x-a.x)/(b.y-a.y))}
                    }
                    cross.sort()
                    for i in stride(from:0,to:cross.count-1,by:2) {
                        let l=Int(max(0,min(275,(cross[i]-0.5).rounded(.up)))),r=Int(max(0,min(275,(cross[i+1]-0.5).rounded(.up))))
                        if l<r {for x in l..<r {inside[y*275+x]=true}}
                    }
                }
            }
            let seen=inside.lazy.filter{$0}.count
            // A window nobody can see or grab is no window; one that is all there needs no shape.
            if seen<inside.count,seen>=inside.count/10 {all[name]=Shape(w:275,h:h,inside:inside)}
        }
        func numbers(_ s:String)->[Int] {s.split{$0=="," || $0.isWhitespace}.prefix(8192).compactMap{Int($0)}}
        for l in lines(t) {
            if l.first==";" {continue}
            if let s=section(l.trimmingCharacters(in:.whitespaces)) {end();name=s;continue}
            guard let (k,v)=pair(l) else{continue}
            if k=="numpoints",counts.count<2048 {counts+=numbers(v).prefix(2048).map{max(0,min(8192,$0))}}
            if k=="pointlist",points.count<16384 {points+=numbers(v).map{max(-10000,min(10000,$0))}}
        }
        end();return all
    }

    // MARK: its font
    /// Column and row in text.bmp, or nil for what its 69 signs cannot show.
    static func cell(_ c:Character)->(Int,Int)? {
        switch c {
        case " ","\u{a0}","\t":return (30,0)
        case "\"","“","”":return (26,0)
        case "@":return (27,0)
        case "Å","å":return (0,2)
        case "Ö","ö":return (1,2)
        case "Ä","ä":return (2,2)
        case "?":return (3,2)
        case "*":return (4,2)
        case "’","‘","`":return (16,1)
        case "–","—","−","~":return (15,1)
        case "{","<":return (22,1)
        case "}",">":return (23,1)
        case "|":return (21,1)
        case ";":return (27,1)
        case "ß":return (18,0)
        case "ı":return (8,0)
        case "Æ","æ":return (0,0)
        case "Ø","ø":return (14,0)
        case "ð","Ð","đ","Đ":return (3,0)
        case "ł","Ł":return (11,0)
        default:break
        }
        let plain=String(c).folding(options:[.diacriticInsensitive,.widthInsensitive,.caseInsensitive],locale:nil)   // é and Ｅ are E
        guard plain.count==1,let u=plain.unicodeScalars.first else{return nil}
        if u.value>=97,u.value<=122 {return (Int(u.value)-97,0)}
        return signs.firstIndex(of:Character(u)).map{($0,1)}
    }
    private static let signs=Array("0123456789….:()-'!_+\\/[]^&%,=$#")
    static func covers(_ t:String)->Bool {t.allSatisfy{cell($0) != nil}}
}
