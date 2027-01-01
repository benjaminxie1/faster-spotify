import AppKit
import SwiftUI

// --soak: hours of use squeezed into under a minute, offline. Fails if memory keeps climbing after warm-up.

/// Serves a different JPEG for every cover address, so decoding and the image cache are exercised without the network.
final class FakeArt:URLProtocol {
    static var served=0
    override class func canInit(with request:URLRequest)->Bool {true}
    override class func canonicalRequest(for request:URLRequest)->URLRequest {request}
    override func startLoading(){
        Self.served+=1
        let hue=Double(abs(request.url!.path.hashValue)%360)/360
        let rep=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:300,pixelsHigh:300,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
        NSGraphicsContext.saveGraphicsState();NSGraphicsContext.current=NSGraphicsContext(bitmapImageRep:rep)
        NSColor(hue:hue,saturation:0.6,brightness:0.7,alpha:1).setFill();NSRect(x:0,y:0,width:300,height:300).fill()
        NSGraphicsContext.restoreGraphicsState()
        client?.urlProtocol(self,didReceive:HTTPURLResponse(url:request.url!,statusCode:200,httpVersion:nil,headerFields:nil)!,cacheStoragePolicy:.notAllowed)
        client?.urlProtocol(self,didLoad:rep.representation(using:.jpeg,properties:[:])!)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading(){}
}
func footprintMB()->Double {
    var info=task_vm_info_data_t(),n=mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size/MemoryLayout<natural_t>.size)
    _=withUnsafeMutablePointer(to:&info){$0.withMemoryRebound(to:integer_t.self,capacity:Int(n)){task_info(mach_task_self_,task_flavor_t(TASK_VM_INFO),$0,&n)}}
    return Double(info.phys_footprint)/1048576
}
/// Everything malloc has handed out and not got back. Steadier than the footprint, which swings by several MB between runs.
func liveBlocks()->Int {var s=malloc_statistics_t();malloc_zone_statistics(nil,&s);return Int(s.blocks_in_use)}
func soak(){
    setbuf(stdout,nil)
    let p=player,cycles=Int(ProcessInfo.processInfo.environment["SOAK_CYCLES"] ?? "") ?? 1200,step=0.035
    p.mini=true
    p.thisMac=false
    var serial=0
    func song()->Object {
        serial+=1
        return ["id":"spotify:track:soak\(serial)","name":"Song \(serial)","artists":[["name":"Artist \(serial%40)"]],
                "album":["name":"Album","images":[["url":"https://i.scdn.co/image/\(serial)"]]] as Object,"duration":["secs":200]]
    }
    p.transport={bytes in
        let m=try! JSONSerialization.jsonObject(with:bytes) as! Object
        let songs=(0..<12).map{_ in song()}
        var data:Any=songs
        switch m["op"] as! String {
        case "devices":data=["local":"local","selected":"local","devices":[["id":"local","name":"Faster Spotify","volume_percent":67]]] as Object
        case "liked","playlist":data=["items":songs,"more":true] as Object
        case "queue":data=["queue":songs]
        default:break
        }
        p.receive(["id":m["id"]!,"data":data])
    }
    p.receive(["event":"ready"])
    var marks=[Double](),live=[Int]()
    func cycle(_ n:Int){
        if n>0 && n%(cycles/12)==0 {marks.append(footprintMB());live.append(liveBlocks());FileHandle.standardError.write(Data(String(format:"cycle %d  %.1f MB  live %d  covers %d\n",n,marks.last!,live.last!,FakeArt.served).utf8))}
        guard n<cycles else{
            // Drop the warm-up, then compare the start and end of the rest. Caches are full after about 2,000 changes (57 to 60 MB, and still there after 9,000), so a long run drops its first half.
            let long=cycles>1200,rest=marks.suffix(long ? 6:8),early=rest.prefix(3).min()!,late=rest.suffix(3).min()!
            // Live allocations: the lowest of the last five marks against the lowest of the five before, since they swing by 25,000 in between. Good builds grew by 8,700 at most, ones that leaked fonts by 12,500 or more.
            let more=live.suffix(5).min()!-live.suffix(10).prefix(5).min()!,kept=more<10500*max(1,cycles/1200)   // AppKit itself leaves about 5 behind for each change, whenever a page with a scroll view closes: 0.8 did the same
            print("allocations \(kept ? "PASS":"FAIL"): \(more) more, of \(live.last!)")
            let ok=late-early<3 && kept
            print("MB along the way:",marks.map{String(format:"%.0f",$0)}.joined(separator:" "));print("allocations along the way:",live.map{String($0/1000)}.joined(separator:" "))
            print(String(format:"soak %@: %.1f MB -> %.1f MB over %d song changes, %d covers",late-early<3 ? "PASS":"FAIL",early,late,cycles,FakeArt.served))
            exit(ok ? 0:1)
        }
        p.receive(["event":"state","data":["item":song(),"is_playing":true,"progress_ms":n*37%200000] as Object])
        p.elapsed=n%200
        if n%4==0 {p.navigate(["recent","liked","lists","home"][n/4%4])}
        if n%9==0 {p.query="search \(n)";p.load()}
        if n%9==4 {p.query=""}
        if n%7==0 {p.openQueue()}
        if n%5==0 {p.mini.toggle()}
        if n%20==10 {delegate.w.orderOut(nil)}
        if n%20==15 {delegate.w.orderFront(nil)}
        DispatchQueue.main.asyncAfter(deadline:.now()+step){cycle(n+1)}
    }
    cycle(0)
}
