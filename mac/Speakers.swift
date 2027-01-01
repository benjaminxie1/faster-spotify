import AppKit
import SwiftUI
/// Devices that other apps cannot control, and the ways around that.
extension Output {
    var symbol:String {["computer":"laptopcomputer","smartphone":"iphone","tablet":"ipad","tv":"tv","game_console":"gamecontroller","automobile":"car","smartwatch":"applewatch"][kind] ?? "hifispeaker"}
    /// Room for the device list before it scrolls, so the whole picker fits the smallest window.
    static let room:CGFloat=296
    static func tall(_ all:[Output])->Bool {all.reduce(0){$0+($1.locked ? $1.playing ? 84:66:54)}>room}
}
/// No app can send another program's sound to one AirPlay speaker, so this opens the Mac's own Sound settings.
enum AirPlay {
    static let settings=URL(string:"x-apple.systempreferences:com.apple.Sound-Settings.extension")!
    /// Any --option means a test or a benchmark, which must never open a window.
    static var open:(URL)->Void={if !CommandLine.arguments.dropFirst().contains(where:{$0.hasPrefix("--")}) {NSWorkspace.shared.open($0)}}
}
/// Not a button: there is nothing it could do.
struct LockedRow:View {
    let d:Output
    var body:some View {
        HStack(alignment:.top,spacing:14){
            Image(systemName:d.symbol).font(.system(size:18)).foregroundStyle(Ink.dim).frame(width:24).accessibilityHidden(true)
            VStack(alignment:.leading,spacing:3){
                Text(verbatim:d.name).font(Face.row).lineLimit(1)
                if d.playing {Text("Playing now").font(Face.small).foregroundStyle(Ink.text)}
                Text("Spotify doesn’t let other apps control this. Use the Spotify app or AirPlay.").font(Face.small).fixedSize(horizontal:false,vertical:true)
            }
            Spacer(minLength:0)
        }.foregroundStyle(Ink.second).padding(.horizontal,12).padding(.vertical,8).accessibilityElement(children:.combine)
    }
}
struct AirPlayRow:View {
    let close:()->Void
    var body:some View {
        Button{close();AirPlay.open(AirPlay.settings)}label:{
            HStack(spacing:14){
                Image(systemName:"airplayaudio").font(.system(size:18)).frame(width:24)
                VStack(alignment:.leading,spacing:3){
                    Text("Play through AirPlay…").font(Face.row).foregroundStyle(Ink.text)
                    Text("This moves all of the Mac’s sound.").font(Face.small)
                }
                Spacer(minLength:0)
            }.foregroundStyle(Ink.second).padding(.horizontal,12).frame(height:52)
        }.buttonStyle(MenuRow())
    }
}
struct GoogleHint:View {
    var body:some View {
        Text("Google speaker missing? Start Spotify on it from your phone, then refresh.").font(Face.second).foregroundStyle(Ink.second).padding(.horizontal,12).padding(.vertical,6).fixedSize(horizontal:false,vertical:true)
    }
}
