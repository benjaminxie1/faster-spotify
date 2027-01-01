// swift art.swift GATES ASSETS: the pictures of the public page, from the hidden tests' screenshots (invented music only)
import AppKit
let a=CommandLine.arguments,src=a[1]+"/",out=a[2]+"/"
func c(_ h:Int)->NSColor {NSColor(srgbRed:CGFloat(h>>16&255)/255,green:CGFloat(h>>8&255)/255,blue:CGFloat(h&255)/255,alpha:1)}
func draw(_ name:String,_ w:Int,_ h:Int,_ body:()->Void){
    let r=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:w,pixelsHigh:h,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
    NSGraphicsContext.current=NSGraphicsContext(bitmapImageRep:r);NSGraphicsContext.current!.imageInterpolation = .high;body()
    try! r.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:out+name))
}
func ground(_ w:CGFloat,_ h:CGFloat){NSGradient(starting:c(0x86f0a0),ending:c(0x35c463))!.draw(in:NSRect(x:0,y:0,width:w,height:h),angle:-60)}
func shot(_ n:String)->NSImage {let i=NSImage(contentsOfFile:src+n)!;let p=i.representations[0];i.size=NSSize(width:p.pixelsWide,height:p.pixelsHigh);return i}
func window(_ i:NSImage,_ x:CGFloat,_ top:CGFloat,_ w:CGFloat,_ H:CGFloat,_ radius:CGFloat=18,shadow:Bool=true){
    let h=w*i.size.height/i.size.width,r=NSRect(x:x,y:H-top-h,width:w,height:h),p=NSBezierPath(roundedRect:r,xRadius:radius,yRadius:radius)
    NSGraphicsContext.saveGraphicsState()
    if shadow {let s=NSShadow();s.shadowOffset=NSSize(width:0,height:-18);s.shadowBlurRadius=50;s.shadowColor=NSColor.black.withAlphaComponent(0.38);s.set()}
    c(0x101216).setFill();p.fill();NSGraphicsContext.restoreGraphicsState()
    NSGraphicsContext.saveGraphicsState();p.addClip();i.draw(in:r);NSGraphicsContext.restoreGraphicsState()
}
func text(_ s:String,_ x:CGFloat,_ top:CGFloat,_ size:CGFloat,_ weight:NSFont.Weight,_ H:CGFloat,kern:CGFloat=0,_ color:NSColor=c(0x101216)){
    let t=NSAttributedString(string:s,attributes:[.font:NSFont.systemFont(ofSize:size,weight:weight),.foregroundColor:color,.kern:kern]);t.draw(at:NSPoint(x:x,y:H-top-t.size().height))
}
let home=shot("home.png"),light=shot("light-playlist.png")
draw("hero.png",1800,1180){ground(1800,1180);window(home,140,90,1520,1180,26)}
draw("social.png",1280,640){
    ground(1280,640);window(home,640,84,960,640,18)
    NSImage(contentsOfFile:out+"logo.svg")!.draw(in:NSRect(x:58,y:640-62-236,width:236,height:236))
    text("Faster",80,318,92,.heavy,640,kern:-3);text("Spotify",80,404,92,.heavy,640,kern:-3);text("A small, native Mac client",84,522,29,.semibold,640);text("for Spotify Premium",84,558,29,.semibold,640)
}
for (n,i) in [("playlist-light.png",light)] {let w=1600,h=Int(1600*i.size.height/i.size.width);draw(n,w,h){window(i,0,0,1600,CGFloat(h),22,shadow:false)}}
