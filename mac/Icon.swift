import AppKit
let dir="Needle.iconset"
try FileManager.default.createDirectory(atPath:dir,withIntermediateDirectories:true)
for size in [16,32,128,256,512] {
 for scale in [1,2] {
  let pixels=size*scale
  let image=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:pixels,pixelsHigh:pixels,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
  NSGraphicsContext.saveGraphicsState()
  NSGraphicsContext.current=NSGraphicsContext(bitmapImageRep:image)
  NSGraphicsContext.current!.cgContext.scaleBy(x:CGFloat(pixels)/1024,y:CGFloat(pixels)/1024)
  let rect=NSRect(x:95,y:95,width:834,height:834)
  let tile=NSBezierPath(roundedRect:rect,xRadius:189,yRadius:189)
  let shadow=NSShadow()
  shadow.shadowOffset=NSSize(width:0,height:-12);shadow.shadowBlurRadius=23;shadow.shadowColor=NSColor.black.withAlphaComponent(0.28)
  NSGraphicsContext.saveGraphicsState();shadow.set();NSColor.black.setFill();tile.fill();NSGraphicsContext.restoreGraphicsState()
  NSGradient(starting:NSColor(srgbRed:0.19,green:0.94,blue:0.47,alpha:1),ending:NSColor(srgbRed:0.04,green:0.69,blue:0.27,alpha:1))!.draw(in:tile,angle:-74)
  func disk(_ r:CGFloat)->NSBezierPath{NSBezierPath(ovalIn:NSRect(x:512-r,y:512-r,width:r*2,height:r*2))}
  let dark=NSColor(white:0.066,alpha:1)
  NSGradient(colors:[dark,NSColor(white:0.23,alpha:1),dark,NSColor(white:0.19,alpha:1),dark])!.draw(in:disk(329),angle:45)
  NSColor.white.withAlphaComponent(0.10).setStroke()
  for i in 0..<13 {let ring=disk(CGFloat(144+i*14));ring.lineWidth=3;ring.stroke()}
  NSColor(srgbRed:0.13,green:0.87,blue:0.39,alpha:1).setFill();disk(118).fill();dark.setFill();disk(24).fill()
  NSGraphicsContext.restoreGraphicsState()
  let file=dir+"/icon_\(size)x\(size)"+(scale==2 ? "@2x":"")+".png"
  try image.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:file))
 }
}
