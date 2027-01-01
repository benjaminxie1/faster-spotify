import SwiftUI
import AppKit

// The first frame. Only the window and what it shows come before it; menus, the hot key, the mini player and the rest wait.

/// The sign-in screen as Panel draws it, without what only the library needs. Panel takes its place right after the first frame.
struct FirstLook:View {
    let p:Player
    var body:some View {
        Welcome(p:p).frame(minWidth:845,maxWidth:.infinity,minHeight:478,maxHeight:.infinity)
            .tinted().background(ground).ignoresSafeArea()
    }
}
extension Delegate {
    /// Puts the window on screen, drawn, before AppKit goes on launching. `field` takes the keyboard only then: the first text field loads all of text input.
    func firstFrame(_ field:NSTextField?=nil){
        if testing || startsHidden {return}   // an app that launches with its window up becomes active, and tests must not take the focus: they wait for show()
        field?.refusesFirstResponder=true
        w.makeKeyAndOrderFront(nil)
        w.displayIfNeeded();CATransaction.flush()
        if bench {print(loginBench ? "login":"search",Int((ProcessInfo.processInfo.systemUptime-startTime)*1000));print("work",Int(used().work));fflush(stdout)}   // million instructions
        if let field {field.refusesFirstResponder=false;w.initialFirstResponder=field;w.makeFirstResponder(field)}
    }
    func fullPanel(){
        guard early==nil,host==nil else{return}
        let first=loginBench ? picture():nil
        let view=NSHostingView(rootView:Panel(p:player));host=view;w.contentView=view
        if let first {checkLook(first)}
    }
    // MARK: --bench-login
    private func picture()->NSBitmapImageRep {
        let v=w.contentView!,rep=v.bitmapImageRepForCachingDisplay(in:v.bounds)!
        v.layoutSubtreeIfNeeded();v.cacheDisplay(in:v.bounds,to:rep);return rep
    }
    /// The first frame must be the finished screen: not blank, and no jump when Panel comes.
    private func checkLook(_ first:NSBitmapImageRep){
        func bytes(_ r:NSBitmapImageRep)->[UInt8] {Array(UnsafeBufferPointer(start:r.bitmapData!,count:r.bytesPerRow*r.pixelsHigh))}
        let a=bytes(first),b=bytes(picture()),far=a.count==b.count ? zip(a,b).lazy.filter{abs(Int($0)-Int($1))>8}.count:a.count,drawn=a.indices.lazy.filter{a[$0]>0 && abs(Int(a[$0])-Int(a[$0%4]))>60}.count
        if let at=ProcessInfo.processInfo.environment["LOOK"] {for (n,r) in [("first",first),("panel",picture())] {try? r.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:at+"/\(n).png"))}}
        guard far<a.count/2000 && drawn>a.count/200 else{broke("the first frame differs from the sign-in screen: \(far) of \(a.count), drawn \(drawn)")}
    }
    func finishLoginBench(){
        guard host != nil && w.contentView===host && w.isVisible && NSApp.mainMenu != nil else{broke("the sign-in screen is not in place")}
        guard !NSApp.isActive else{broke("the benchmark took the focus")}
        print("ready",Int((ProcessInfo.processInfo.systemUptime-startTime)*1000));fflush(stdout);NSApp.terminate(nil)
    }
}
