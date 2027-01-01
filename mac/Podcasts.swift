// The show page and its rows are adapted from Spotifast (src/ui/show.rs), MIT, see THIRD_PARTY.md.
import SwiftUI
import AppKit
import MediaPlayer

// Podcasts. Reading them needs only permissions the app already asks for. Where an episode was left off needs one more, so it is not shown.
// Soloist's documentation lets it play an episode but queue only songs, so an episode is queued through the Web API.
extension Song {
    /// What the "add" command takes: a bare key is a song.
    var entry:String {kind=="episode" ? "episode:"+key:key}
    static func uri(_ entry:String)->String {"spotify:"+(entry.contains(":") ? entry:"track:"+entry)}
    /// "Dec 24, 2026 • 45 min". Spotify knows only the year or month of some old episodes.
    var facts:String {
        let day=Self.day.date(from:date).map{$0.formatted(date:.abbreviated,time:.omitted)} ?? date
        return [day,Self.length(seconds)].filter{!$0.isEmpty}.joined(separator:" • ")
    }
    private static let day:DateFormatter={let f=DateFormatter();f.locale=Locale(identifier:"en_US_POSIX");f.dateFormat="yyyy-MM-dd";f.isLenient=false;return f}()
    static func length(_ s:Int)->String {
        if s<=0 {return ""}
        let m=max(1,Int((Double(s)/60).rounded()))
        return m<60 ? tr("%lld min",m):m%60==0 ? tr("%lld hr",m/60):tr("%lld hr %lld min",m/60,m%60)
    }
}
extension Player {
    /// How far one press jumps.
    var leap:Int {now?.kind=="episode" ? 15:10}
    /// The queue of the player on this Mac, for what it can't add itself. Names the device, so playback stays where it is.
    func queueHere(_ entry:String,_ done:@escaping (String?)->Void){
        helper("devices",""){r in
            let all=((r["data"] as? Object)?["devices"] as? [Object] ?? []).compactMap(Output.init)
            guard let here=all.first(where:{$0.name==Engine.deviceName}) else{done(r["error"] as? String ?? "Spotify doesn’t see the player on this Mac yet. Play something first, then try again.");return}
            self.helper("addOn",here.id+" "+entry){done($0["error"] as? String)}
        }
    }
    /// The Mac's own media controls get the same two buttons, only while an episode plays.
    func mediaSkips(){
        let c=MPRemoteCommandCenter.shared(),on=now?.kind=="episode"
        for (command,by) in [(c.skipBackwardCommand,-15),(c.skipForwardCommand,15)] {
            if command.isEnabled==on && !command.preferredIntervals.isEmpty {continue}
            command.preferredIntervals=[15];command.removeTarget(nil);command.isEnabled=on
            if on {command.addTarget{_ in DispatchQueue.main.async{self.nudgeSeek(by)};return .success}}
        }
    }
}
/// One episode: cover, name, two lines about it, date and length. Compared like SongRow.
struct EpisodeRow:View,Equatable {
    static let height:CGFloat=104
    let p:Player
    let i:Int,s:Song,current:Bool,playing:Bool,selected:Bool,hovered:Bool,show:Bool,still:Bool   // show: say which podcast it is from
    @Binding var hover:Int?
    let unfocus:()->Void
    nonisolated static func ==(a:Self,b:Self)->Bool {
        a.i==b.i && a.s==b.s && a.current==b.current && a.playing==b.playing && a.selected==b.selected && a.hovered==b.hovered && a.show==b.show && a.still==b.still
    }
    var body:some View {
        HStack(spacing:14){
            Cover(song:s,size:80,radius:6).overlay{if hovered || selected {
                PlayDot(size:36,playing:playing){if current {p.toggle()} else {p.play(s,i)}}
            }}
            VStack(alignment:.leading,spacing:4){
                Text(s.title).font(Face.row).foregroundStyle(current ? Ink.accent:Ink.text).lineLimit(1)
                if show && !s.artist.isEmpty {Group{if hovered {AlbumLink(p:p,s:s,text:s.artist)} else {Text(s.artist)}}.font(Face.second).foregroundStyle(Ink.second).lineLimit(1)}
                if !s.detail.isEmpty {Text(s.detail).font(Face.second).foregroundStyle(Ink.second).lineLimit(show ? 1:2)}
                Text(s.facts).font(Face.small).foregroundStyle(Ink.second).lineLimit(1)
            }.frame(maxWidth:.infinity,alignment:.leading)
            icon("text.badge.plus","Add to queue"){p.send("add",s.entry)}.opacity(hovered || selected ? 1:0)
        }.padding(.horizontal,10).frame(height:Self.height).contentShape(Rectangle())
        .background(selected ? Ink.surface:Ink.hover.opacity(hovered ? 0.6:0),in:RoundedRectangle(cornerRadius:6)).animation(still ? nil:quick,value:hovered)
        .onHover{on in if on {hover=i} else if hover==i {hover=nil}}
        .onTapGesture(count:2){p.play(s,i)}
        .simultaneousGesture(TapGesture().onEnded{unfocus();p.picks.click(i)})
        .contextMenu{Button("Play"){p.play(s,i)};Button("Add to queue"){p.send("add",s.entry)};if show {GoTo(p:p,s:s)}}
        .accessibilityElement(children:.ignore).accessibilityLabel([s.title,show ? s.artist:"",s.facts.replacingOccurrences(of:" •",with:",")].filter{!$0.isEmpty}.joined(separator:", "))
        .accessibilityHint(s.detail).accessibilityValue(current ? "Now playing":"").accessibilityAddTraits(selected ? [.isButton,.isSelected]:.isButton)
        .accessibilityAction(.default){p.play(s,i)}
        .accessibilityActions{Button("Add to queue"){p.send("add",s.entry)};if show {GoTo(p:p,s:s)}}
    }
}
/// What a podcast says about itself: a few lines, or all of it.
struct About:View {
    let text:AttributedString
    init(text:String){self.text=AttributedString(text)}
    init(_ text:AttributedString){self.text=text}
    @State private var all=false
    @State private var full:CGFloat=0
    @State private var seen:CGFloat=0
    static var cut=false   // for the tests
    var body:some View {
        let more=all || full>seen+1,_=Self.cut=more   // offered only when some of it is hidden
        VStack(alignment:.leading,spacing:4){
            Text(text).font(.system(size:13.5)).foregroundStyle(Ink.second).lineLimit(all ? nil:3).fixedSize(horizontal:false,vertical:true).textSelection(.enabled)
                .onGeometryChange(for:CGFloat.self){$0.size.height}action:{seen=$0}
                .background(alignment:.top){Text(text).font(.system(size:13.5)).fixedSize(horizontal:false,vertical:true).hidden().accessibilityHidden(true).onGeometryChange(for:CGFloat.self){$0.size.height}action:{full=$0}}
            if more {Button(all ? "Show less":"Show more"){all.toggle()}.buttonStyle(.plain).font(.system(size:13,weight:.medium)).foregroundStyle(Ink.text)}
        }.frame(maxWidth:640,alignment:.leading).frame(maxWidth:.infinity,alignment:.leading).padding(.horizontal,Size.page).padding(.bottom,14)
    }
}
