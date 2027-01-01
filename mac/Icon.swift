// The app icon: a play button made of sound bars. swift Icon.swift writes Needle.iconset; swift Icon.swift FILE PIXELS writes one picture.
// The same numbers are in assets/logo.svg.
import AppKit
func c(_ hex:Int)->NSColor {NSColor(srgbRed:CGFloat(hex>>16&255)/255,green:CGFloat(hex>>8&255)/255,blue:CGFloat(hex&255)/255,alpha:1)}
func picture(_ pixels:Int)->Data {
    let image=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:pixels,pixelsHigh:pixels,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
    NSGraphicsContext.saveGraphicsState();defer{NSGraphicsContext.restoreGraphicsState()}
    let g=NSGraphicsContext(bitmapImageRep:image)!;NSGraphicsContext.current=g;let px=CGFloat(pixels)/1024
    g.cgContext.scaleBy(x:px,y:px)
    let tile=NSBezierPath(roundedRect:NSRect(x:100,y:100,width:824,height:824),xRadius:186,yRadius:186)
    NSGraphicsContext.saveGraphicsState()
    let shadow=NSShadow();shadow.shadowOffset=NSSize(width:0,height:-12*px);shadow.shadowBlurRadius=24*px;shadow.shadowColor=NSColor.black.withAlphaComponent(0.28);shadow.set()
    c(0x0c0e12).setFill();tile.fill();NSGraphicsContext.restoreGraphicsState()
    // One color a row: NSGradient's fine noise made the icon file half a megabyte larger.
    NSGraphicsContext.saveGraphicsState();tile.addClip()
    for row in 0..<pixels {
        let t=min(1,max(0,(CGFloat(row)+0.5)/px-100)/824);func mix(_ a:CGFloat,_ b:CGFloat)->CGFloat {((b+(a-b)*t).rounded())/255}
        NSColor(srgbRed:mix(0x23,0x0c),green:mix(0x27,0x0e),blue:mix(0x2e,0x12),alpha:1).setFill();NSRect(x:0,y:CGFloat(row)/px,width:1024,height:1/px).fill()
    }
    NSGraphicsContext.restoreGraphicsState()
    // A faint edge, for dark backgrounds
    let edge=NSBezierPath(roundedRect:NSRect(x:104,y:104,width:816,height:816),xRadius:182,yRadius:182);edge.lineWidth=8;NSColor.white.withAlphaComponent(0.14).setStroke();if pixels>32 {edge.stroke()}
    // Left edge, width and heights of the bars. The two smallest sizes have their own, on whole pixels.
    var x:CGFloat=317,w:CGFloat=62,step:CGFloat=96,round:CGFloat=31,bars:[CGFloat]=[480,380,280,180,80]
    if pixels==16 {x=256;w=128;step=192;round=40;bars=[640,384,128]}
    if pixels==32 {x=288;w=64;step=96;round=24;bars=[576,448,320,192,64]}
    c(0x5fe07c).setFill()
    for h in bars {NSBezierPath(roundedRect:NSRect(x:x,y:512-h/2,width:w,height:h),xRadius:round,yRadius:round).fill();x+=step}
    return image.representation(using:.png,properties:[:])!
}
let a=CommandLine.arguments
if a.count==3 {try picture(Int(a[2])!).write(to:URL(fileURLWithPath:a[1]))} else {
    try FileManager.default.createDirectory(atPath:"Needle.iconset",withIntermediateDirectories:true)
    for size in [16,32,128,256,512] {for scale in [1,2] {
        try picture(size*scale).write(to:URL(fileURLWithPath:"Needle.iconset/icon_\(size)x\(size)\(scale==2 ? "@2x":"").png"))
    }}
}
