import AppKit

/// The skin that comes with the app: dark graphite and the green of the logo. All of it is drawn here, in numbers; nothing is taken from another skin.
/// It also stands in for every picture that somebody's skin leaves out.
enum SkinArt {
    static let skin=Skin("Graphite",pictures(),["pledit.txt":["[text]","normal=#a9b1bc","current=#5fe07c","normalbg=#0c0e12","selectedbg=#24402c"].joined(separator:"\n"),"viscolor.txt":vis()])
    private static let green:UInt32=0x5fe07c,mid:UInt32=0x347a45,deep:UInt32=0x1f3a28,body:UInt32=0x1b1f25,face:UInt32=0x282d35,light:UInt32=0x3d4450,dark:UInt32=0x0a0c0f,glass:UInt32=0x0c0e12,grey:UInt32=0xa9b1bc,dim:UInt32=0x6e7784
    /// Five rows of four pixels for each sign, in the order of text.bmp: letters, then the second row, then the third.
    private static let letters=Array("69f99e9e9e78887e999ef8e8ff8e8878b9799f99e444e111969aca98888f9ff999dbb969996e9e88699b7e9ea97861ee444499996999a499ff99969999716f168faa0006bb86".utf8)
    private static let signs=Array("6bd9626227e168fe161e99f11f8e1e68e96f124469696697160000a0000404040244424222400f0044000444040000f04e40842211224864446622264a0004a5a591249000240f0f07c73e9f9f9".utf8)
    private static let rest=Array("469f990696906f9e16040a4a0".utf8)

    private static func sign(_ b:inout Bitmap,_ from:[UInt8],_ n:Int,_ x:Int,_ y:Int,_ c:UInt32){
        for r in 0..<5 where n*5+r<from.count {
            let v=Int(from[n*5+r]),bits=v>=97 ? v-87:v-48
            for i in 0..<4 where bits & (8>>i) != 0 {b.fill(x+i,y+r,1,1,c)}
        }
    }
    /// A word in the small font; 5 pixels a letter.
    private static func word(_ b:inout Bitmap,_ t:String,_ x:Int,_ y:Int,_ c:UInt32){
        for (i,k) in t.enumerated() {
            guard let (col,row)=Skin.cell(k),col<30 else{continue}
            sign(&b,row==0 ? letters:row==1 ? signs:rest,col,x+i*5,y,c)
        }
    }
    /// From one shade to another, top to bottom.
    private static func fade(_ b:inout Bitmap,_ a:Area,_ from:UInt32,_ to:UInt32){
        for y in 0..<a.h {
            var c:UInt32=0
            for s in [16,8,0] as [UInt32] {let p=Int(from>>s & 255),q=Int(to>>s & 255);c |= UInt32(p+(q-p)*y/max(1,a.h-1))<<s}
            b.fill(a.x,a.y+y,a.w,1,c)
        }
    }
    private static func edge(_ b:inout Bitmap,_ a:Area,_ top:UInt32,_ low:UInt32){
        b.fill(a.x,a.y,a.w,1,top);b.fill(a.x,a.y,1,a.h,top);b.fill(a.x,a.y+a.h-1,a.w,1,low);b.fill(a.x+a.w-1,a.y,1,a.h,low)
    }
    /// A button, up or held down.
    private static func key(_ b:inout Bitmap,_ a:Area,_ held:Bool=false){
        if held {fade(&b,a,0x14171b,0x1c2026);edge(&b,a,dark,light)} else {fade(&b,a,0x343a44,0x22272e);edge(&b,a,light,dark)}
    }
    private static func screen(_ b:inout Bitmap,_ a:Area){b.fill(a.x,a.y,a.w,a.h,glass);edge(&b,a,dark,0x2a3038)}
    private static func plate(_ b:inout Bitmap,_ a:Area){fade(&b,a,0x23272e,0x12151a);edge(&b,a,0x343a44,dark)}
    /// The logo: a play button made of five bars.
    private static func logo(_ b:inout Bitmap,_ x:Int,_ y:Int,_ h:Int,_ c:UInt32){
        for i in 0..<5 {let t=max(1,h*(5-i)/5-(i==0 ? 0:1));b.fill(x+i*2,y+(h-t)/2,1,t,c)}
    }
    private static func icon(_ b:inout Bitmap,_ name:String,_ x:Int,_ y:Int,_ s:Int,_ c:UInt32){   // in a square of s, which is odd
        func right(_ at:Int,_ w:Int){for i in 0..<w {let h=max(1,s-2*(i*s/(2*w)));b.fill(at+i,y+(s-h)/2,1,h,c)}}
        func left(_ at:Int,_ w:Int){for i in 0..<w {let h=max(1,s-2*(i*s/(2*w)));b.fill(at+w-1-i,y+(s-h)/2,1,h,c)}}
        switch name {
        case "play":right(x+1,s-2)
        case "pause":let w=max(1,s/3);b.fill(x,y,w,s,c);b.fill(x+s-w,y,w,s,c)
        case "stop":b.fill(x,y,s,s,c)
        case "next":right(x,s-2);b.fill(x+s-1,y,1,s,c)
        case "previous":b.fill(x,y,1,s,c);left(x+2,s-2)
        default:for i in 0...(s/2) {b.fill(x+s/2-i,y+i,2*i+1,1,c)};b.fill(x,y+s-2,s,2,c)   // open: eject
        }
    }
    /// The four small buttons of a title bar: the logo, a line, a roof and a cross.
    private static func corner(_ b:inout Bitmap,_ name:String,_ x:Int,_ y:Int,_ held:Bool){
        key(&b,Area(x,y,9,9),held);let c=held ? green:grey
        switch name {
        case "menu":for i in 0..<3 {b.fill(x+2+i*2,y+2+i,1,5-2*i,green)}
        case "line":b.fill(x+2,y+6,5,1,c)
        case "roof":b.fill(x+2,y+2,5,2,c)
        case "open":b.fill(x+2,y+2,5,1,c);b.fill(x+2,y+6,5,1,c);b.fill(x+2,y+2,1,5,c);b.fill(x+6,y+2,1,5,c)
        default:for i in 0..<5 {b.fill(x+2+i,y+2+i,1,1,c);b.fill(x+6-i,y+2+i,1,1,c)}
        }
    }
    /// A title bar 14 high with fine lines on both sides of its name.
    private static func title(_ b:inout Bitmap,_ x:Int,_ y:Int,_ words:[String],_ on:Bool){
        plate(&b,Area(x,y,275,14))
        let long=words.reduce(-1){$0+$1.count+1}*5,from=x+(275-long)/2,c=on ? mid:0x343a44
        for r in [5,8] {b.fill(x+20,y+r,from-x-26,1,c);b.fill(from+long+5,y+r,x+238-from-long-5,1,c)}
        var at=from
        for w in words {word(&b,w,at,y+4,on ? green:dim);at+=w.count*5+5}
    }

    private static func pictures()->[Sheet:Bitmap] {
        var all=[Sheet:Bitmap]()
        func make(_ s:Sheet,_ w:Int,_ h:Int,_ f:(inout Bitmap)->Void){var b=Bitmap(w,h,0xff000000 | body);f(&b);all[s]=b}
        make(.main,275,116){b in
            fade(&b,Area(0,0,275,116),0x23272e,0x0f1216);edge(&b,Area(0,0,275,116),0x343a44,dark)
            screen(&b,Area(21,21,82,42));screen(&b,Area(107,23,161,14))
            for y in [30,34] {b.fill(72,y,2,2,green)}   // between minutes and seconds
            b.fill(14,84,247,1,0x0a0c0f);b.fill(14,85,247,1,0x2a3038)
            logo(&b,255,92,13,green)
        }
        make(.cbuttons,136,36){b in
            for held in [false,true] {
                let y=held ? 18:0,c=held ? green:grey
                for (i,n) in ["previous","play","pause","stop","next"].enumerated() {key(&b,Area(i*23,y,i==4 ? 22:23,18),held);icon(&b,n,i*23+8,y+6,7,n=="play" ? green:c)}
                key(&b,Area(114,held ? 16:0,22,16),held);icon(&b,"open",121,(held ? 16:0)+4,7,c)
            }
        }
        make(.titlebar,344,87){b in
            title(&b,27,0,["faster","spotify"],true);title(&b,27,15,["faster","spotify"],false)
            for (y,on) in [(29,true),(42,false)] {
                plate(&b,Area(27,y,275,14));word(&b,"faster",27+19,y+4,on ? green:dim)   // rolled up
                screen(&b,Area(27+77,y+3,42,9));screen(&b,Area(27+125,y+2,35,10))
                for k in SkinFace.keys {icon(&b,k.id,27+k.x+(k.w-5)/2,y+5,5,on ? grey:dim)}
            }
            for (n,x,y,px,py) in [("menu",0,0,0,9),("line",9,0,9,9),("close",18,0,18,9),("roof",0,18,9,18),("open",0,27,9,27)] {corner(&b,n,x,y,false);corner(&b,n,px,py,true)}
            screen(&b,Area(0,36,17,7))
            for x in [17,20,23] {b.fill(x,36,3,7,green)}
            for (x,lit) in [(304,false),(312,true)] {
                b.fill(x,0,8,43,body);edge(&b,Area(x,0,8,43),dark,0x2a3038)
                for (t,y) in [("o",4),("a",12),("i",19),("d",27),("v",34)] {word(&b,t,x+2,y,lit ? 0x3d4450:dim)}
            }
            for (t,x,y,h) in [("o",304,47,8),("a",312,55,7),("i",320,62,7),("d",328,69,8),("v",336,77,7)] {b.fill(x,y,8,h,deep);word(&b,t,x+2,y+1,green)}
        }
        make(.shufrep,92,85){b in
            for (n,y) in [0,15,30,45].enumerated() {
                let on=n>1,held=n & 1==1
                key(&b,Area(28,y,47,15),held);word(&b,"shuffle",28+9,y+5,on ? green:grey);b.fill(28+4,y+6,2,3,on ? green:dark)
                key(&b,Area(0,y,28,15),held);b.fill(4,y+6,2,3,on ? green:dark)
                let c=on ? green:grey   // a loop with an arrow
                edge(&b,Area(10,y+4,12,7),c,c);b.fill(14,y+4,3,1,0x2c323a);b.fill(17,y+3,1,3,c);b.fill(18,y+4,1,1,c)
            }
            for (i,t) in ["eq","pl"].enumerated() {for (x,held) in [(0,false),(46,true)] {for (y,on) in [(61,false),(73,true)] {
                key(&b,Area(x+i*23,y,23,12),held);word(&b,t,x+i*23+9,y+4,on ? green:grey);b.fill(x+i*23+4,y+5,2,3,on ? green:dark)
            }}}
        }
        make(.posbar,307,10){b in
            b.fill(0,0,248,10,0x171a1f);screen(&b,Area(0,3,248,4))
            b.fill(248,0,59,10,0x171a1f)
            for (x,held) in [(248,false),(278,true)] {key(&b,Area(x,0,29,10));for i in 0..<5 {b.fill(x+10+i*2,2+i/2,1,6-i/2*2,held ? 0xffffff:green)}}
        }
        for (s,w,x0,long) in [(Sheet.volume,68,0,68),(.balance,47,9,38)] {
            make(s,w,433){b in
                for f in 0..<28 {
                    let y=f*15;b.fill(0,y,w,15,0x1a1e24);screen(&b,Area(x0,y+5,long,4))
                    if s == .volume {let n=(long-2)*f/27;if n>0 {b.fill(x0+1,y+6,n,2,f<9 ? mid:green)}}
                    else {b.fill(x0+long/2-1,y+3,2,8,light)}
                }
                for (x,held) in [(15,false),(0,true)] {key(&b,Area(x,422,14,11),held);b.fill(x+6,425,2,5,green)}
            }
        }
        make(.monoster,58,24){b in
            b.fill(0,0,58,24,0x1a1e24)
            for (y,c) in [(0,green),(12,0x3d4450)] as [(Int,UInt32)] {word(&b,"stereo",0,y+4,c);word(&b,"mono",29+4,y+4,c)}
        }
        make(.playpaus,42,9){b in
            b.fill(0,0,42,9,glass);icon(&b,"play",1,1,7,green);icon(&b,"pause",10,1,7,green);icon(&b,"stop",20,2,5,dim)
            b.fill(39,1,2,7,green)
        }
        func digits(_ b:inout Bitmap){
            b.fill(0,0,b.w,13,glass)
            let on=[0x77,0x24,0x5d,0x6d,0x2e,0x6b,0x7b,0x25,0x7f,0x6f]   // top, upper left, upper right, middle, lower left, lower right, bottom
            for (i,v) in on.enumerated() {
                let x=i*9
                for (k,a) in [Area(2,0,5,2),Area(1,1,2,5),Area(6,1,2,5),Area(2,5,5,2),Area(1,7,2,5),Area(6,7,2,5),Area(2,11,5,2)].enumerated() where v & (1<<k) != 0 {b.fill(x+a.x,a.y,a.w,a.h,green)}
            }
        }
        make(.numbers,99,13){digits(&$0)}
        make(.nums_ex,108,13){digits(&$0);$0.fill(101,5,5,2,green)}
        make(.text,155,18){b in
            b.fill(0,0,155,18,glass)
            for i in 0..<28 {sign(&b,letters,i,i*5,0,green)}
            for i in 0..<31 {sign(&b,signs,i,i*5,6,green)}
            for i in 0..<5 {sign(&b,rest,i,i*5,12,green)}
        }
        make(.pledit,280,110){b in
            for (y,on) in [(0,true),(21,false)] {
                let c=on ? mid:0x343a44
                for (x,w) in [(0,25),(26,100),(127,25),(153,25)] {
                    fade(&b,Area(x,y,w,20),0x23272e,0x181b20);b.fill(x,y,w,1,0x343a44)
                    if w==25 {for r in [6,9] {b.fill(x,y+r,x==153 ? 3:w,1,c)}}   // not behind the buttons
                }
                b.fill(0,y,1,20,0x343a44);b.fill(177,y,1,20,dark)
                b.fill(1,y+3,19,10,0x1f2329);logo(&b,8,y+4,9,on ? green:dim)
                word(&b,"playlist",26+30,y+5,on ? green:dim)
                b.fill(26,y+6,24,1,c);b.fill(26,y+9,24,1,c);b.fill(102,y+6,24,1,c);b.fill(102,y+9,24,1,c)
                corner(&b,"roof",157,y+3,false);corner(&b,"close",167,y+3,false)
            }
            b.fill(0,42,12,29,body);b.fill(0,42,1,29,0x343a44);b.fill(11,42,1,29,dark)
            b.fill(31,42,20,29,body);b.fill(31,42,1,29,0x2a3038);b.fill(50,42,1,29,dark);b.fill(35,42,10,29,glass)
            for (x,held) in [(52,false),(61,true)] {key(&b,Area(x,53,8,18));for i in 0..<3 {b.fill(x+2,59+i*3,4,1,held ? 0xffffff:green)}}
            corner(&b,"close",52,42,true);corner(&b,"roof",62,42,true);corner(&b,"open",150,42,true)
            // rolled up
            plate(&b,Area(72,42,25,14));b.fill(96,43,1,12,0x1b1f25)
            fade(&b,Area(72,57,25,14),0x23272e,0x12151a);b.fill(72,57,25,1,0x343a44);b.fill(72,70,25,1,dark)
            b.fill(74,45,23,8,glass);b.fill(72,60,25,8,glass)
            for (y,on) in [(42,true),(57,false)] {
                fade(&b,Area(99,y,50,14),0x23272e,0x12151a);b.fill(99,y,50,1,0x343a44);b.fill(99,y+13,50,1,dark);b.fill(148,y,1,14,dark)
                b.fill(99,y+3,23,8,glass);b.fill(122,y+5,3,4,on ? green:dim)
                corner(&b,"open",128,y+3,false);corner(&b,"close",138,y+3,false)
            }
            // the foot
            fade(&b,Area(0,72,276,38),0x1b1f25,0x12151a);b.fill(0,109,276,1,dark);b.fill(0,72,1,38,0x343a44);b.fill(275,72,1,38,dark);b.fill(0,72,276,1,0x2a3038)
            for (t,x) in [("add",14),("sel",72),("misc",101),("list",232)] {key(&b,Area(x,80,t.count>3 ? 24:22,18));word(&b,t,x+(t.count>3 ? 2:4),86,grey)}
            b.fill(125,72,1,38,0xff0000)   // between the two halves: never drawn
            screen(&b,Area(130,79,96,12));screen(&b,Area(190,92,34,10))
            for (i,k) in SkinFace.keys.enumerated() {icon(&b,k.id,126+3+10*i+2,72+22+3,5,grey)}
            for i in 0..<4 {for k in 0...i {b.fill(271-k*3,106-(3-i)*3,2,2,0x3d4450)}}
            fade(&b,Area(179,0,25,38),0x1b1f25,0x12151a);fade(&b,Area(205,0,75,38),0x1b1f25,0x12151a)
        }
        make(.eqmain,275,315){b in
            fade(&b,Area(0,0,275,116),0x23272e,0x0f1216);edge(&b,Area(0,0,275,116),0x343a44,dark)
            title(&b,0,134,["equalizer"],true);title(&b,0,149,["equalizer"],false)
            for y in [134,149] {corner(&b,"roof",254,y+3,false)}
            word(&b,"+12",45,39,dim);word(&b,"0",55,67,dim);word(&b,"-12",45,95,dim)
            for y in [44,69,95] {b.fill(66,y-2,8,1,0x343a44)}
            word(&b,"pre",21,104,grey)
            for (i,t) in ["31","62","125","250","500","1k","2k","4k","8k","16k"].enumerated() {word(&b,t,78+18*i+(14-t.count*5)/2,104,grey)}
            corner(&b,"close",0,116,false);corner(&b,"close",0,125,true)
            for (x,t,w,on,held) in [(10,"on",26,false,false),(128,"on",26,false,true),(69,"on",26,true,false),(187,"on",26,true,true),(36,"flat",32,false,false),(154,"flat",32,false,true),(95,"flat",32,true,false),(213,"flat",32,true,true)] {
                key(&b,Area(x,119,w,12),held);word(&b,t,x+(w==26 ? 11:8),123,on ? green:grey);if w==26 {b.fill(x+5,124,2,3,on ? green:dark)}
            }
            for (y,held) in [(164,false),(176,true)] {
                key(&b,Area(224,y,44,12),held);word(&b,"presets",229,y+4,held ? green:grey)
                key(&b,Area(0,y,11,11));b.fill(3,y+5,5,1,held ? 0xffffff:green)
            }
            for f in 0..<28 {
                let x=13+f%14*15,y=164+f/14*65;b.fill(x,y,14,63,0x191d22);screen(&b,Area(x+5,y,4,63))
                let at=y+5+Int(Double(27-f)/27*52),mid0=y+31
                b.fill(x+6,min(at,mid0),2,abs(at-mid0)+1,green);b.fill(x+2,mid0,10,1,0x3d4450);b.fill(x+6,min(at,mid0),2,abs(at-mid0)+1,f==13 || f==14 ? mid:green)
            }
            screen(&b,Area(0,294,113,19));for x in stride(from:2,to:112,by:12) {b.fill(x,295,1,17,0x1b1f25)}
            fade(&b,Area(115,294,1,19),0xb9f5c6,0x347a45)
            b.fill(0,314,113,1,0x2a3038)
        }
        make(.eq_ex,275,56){b in
            for (y,on) in [(0,true),(15,false)] {
                plate(&b,Area(0,y,275,14));word(&b,"equalizer",12,y+4,on ? green:dim)
                screen(&b,Area(60,y+5,99,4));screen(&b,Area(163,y+5,45,4));b.fill(185,y+4,1,6,light);corner(&b,"open",254,y+3,false)
            }
            for x in [1,4,7,11,14,17] {b.fill(x,30,3,7,x==14 ? 0x3d4450:green)}
            corner(&b,"roof",1,38,true);corner(&b,"open",1,47,true);corner(&b,"close",11,38,false);corner(&b,"close",11,47,true)
        }
        return all
    }
    /// From pale green at the top to dark at the foot.
    private static func vis()->String {
        var b=Bitmap(1,16);fade(&b,Area(0,0,1,16),0xb9f5c6,0x2f7a42)
        let all:[UInt32]=[glass,0x171b20]+b.px.map{$0 & 0xffffff}+[0xffffff,0xb9f5c6,green,green,mid,0xe6ffec]
        return all.map{"\($0>>16 & 255),\($0>>8 & 255),\($0 & 255)"}.joined(separator:"\n")
    }
}
