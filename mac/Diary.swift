import SwiftUI
import AppKit

/// What was played on this Mac, for longer than the 50 songs Spotify remembers. Off until the listener turns it on, one line a song in a file only they can read.
/// Nothing is read before its page opens, and nothing runs while it is off.
final class Diary:ObservableObject {
    unowned let p:Player
    var file:URL?
    private let defaults:UserDefaults?
    @Published private(set) var on:Bool
    static let most=20_000,least=30.0   // songs kept; seconds a song must have played, as Spotify counts it
    var limit=8_000_000   // bytes, before the oldest songs go
    private var wait:DispatchWorkItem?,song:Song?
    init(_ p:Player,file:URL?,defaults:UserDefaults?){self.p=p;self.file=file;self.defaults=defaults;on=defaults?.bool(forKey:"diary") ?? false}
    func turn(_ yes:Bool){
        on=yes;if yes {defaults?.set(true,forKey:"diary")} else {defaults?.removeObject(forKey:"diary")}
        wait?.cancel();wait=nil;song=nil;if yes {heard()}
        again()
    }
    func clear(){
        if let file {do {if FileManager.default.fileExists(atPath:file.path) {try FileManager.default.removeItem(at:file)}} catch {p.say("Couldn’t clear the history.")}}
        again()
    }
    private func again(){p.forget("history:");if p.section=="history" {p.offset=0;p.load(force:true)}}
    /// Another song, or none.
    func heard(){
        guard on else{return}
        wait?.cancel();wait=nil;song=p.now.map(p.filled)
        if let s=song,["track","episode"].contains(s.kind) {look(in:min(Self.least,max(1,Double(s.seconds)/2)))}
    }
    private func look(in s:Double){
        let w=DispatchWorkItem{[weak self] in self?.check()}
        wait=w;DispatchQueue.main.asyncAfter(deadline:.now()+s,execute:w)
    }
    /// It counts once it has come far enough. While it is paused this looks again now and then, until another song comes.
    func check(){
        guard on,let s=song,p.now?.key==s.key else{return}
        let need=min(Self.least,max(1,Double(s.seconds)/2)),left=need-Double(p.clock.seconds)
        if left>0.9 {look(in:p.playing ? left:30);return}
        song=nil;wait=nil;add(s)
    }
    func add(_ s:Song,at:Date=Date()){
        guard let file else{return}
        var album:Object=["name":s.album,"id":s.albumID];album["artwork"]=s.cover
        let o:Object=["id":s.key,"name":s.title,"kind":s.kind,"duration_ms":s.seconds*1000,"album":album,"at":Int(at.timeIntervalSince1970),
            "artists":s.credits.isEmpty ? [["name":s.artist,"id":s.artistID]]:s.credits.map{["name":$0.name,"id":$0.id]}]
        guard var line=try? JSONSerialization.data(withJSONObject:o,options:.withoutEscapingSlashes) else{return}
        line.append(10)
        if !FileManager.default.fileExists(atPath:file.path) {
            try? FileManager.default.createDirectory(at:file.deletingLastPathComponent(),withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
            FileManager.default.createFile(atPath:file.path,contents:nil,attributes:[.posixPermissions:0o600])
        }
        guard let h=try? FileHandle(forWritingTo:file) else{return}
        defer{try? h.close()}
        let end=(try? h.seekToEnd()) ?? 0;try? h.write(contentsOf:line)
        if end>UInt64(limit) {trim()}
        p.forget("history:")
    }
    private func lines()->[Data.SubSequence] {
        guard let file,let d=try? Data(contentsOf:file,options:.mappedIfSafe) else{return []}
        var all=[Data.SubSequence]()   // Data.split takes ten times as long
        d.withUnsafeBytes{b in
            guard let start=b.baseAddress else{return}
            var i=0
            while i<b.count {
                let n=memchr(start+i,10,b.count-i).map{start.distance(to:UnsafeRawPointer($0))} ?? b.count
                if n>i {all.append(d[i..<n])};i=n+1
            }
        }
        return all
    }
    private func trim(){
        let keep=lines().suffix(Self.most*3/4);guard let file else{return}
        var d=Data();for l in keep {d.append(contentsOf:l);d.append(10)}
        try? d.write(to:file,options:.atomic);try? FileManager.default.setAttributes([.posixPermissions:0o600],ofItemAtPath:file.path)
    }
    /// The page's songs, newest first. Only these are decoded.
    func takes(_ op:String,_ value:String,_ done:@escaping (Object)->Void)->Bool {
        guard op=="history" else{return false}
        let all=lines(),from=Int(value) ?? 0
        let some=all.reversed().dropFirst(from).prefix(50).enumerated().compactMap{i,l->Song? in
            guard let o=(try? JSONSerialization.jsonObject(with:Data(l))) as? Object,var s=Song(o) else{return nil}
            s.added=o["at"] as? Int ?? 0;s.place=from+i;return s
        }
        done(["data":["more":all.count>from+50,"items":some] as Object]);return true
    }
    /// A title for each day.
    static func days(_ rows:[Song])->[Part] {
        var parts=[Part]()
        for (i,s) in rows.enumerated() {
            let day=addedText(s.added)
            if let l=parts.last,l.title==day {parts[parts.count-1]=Part(title:day,start:l.start,count:l.count+1,look:.rows)}
            else if !parts.contains(where:{$0.title==day}) {parts.append(Part(title:day,start:i,count:1,look:.rows))}
            else {return []}   // the clock was turned back: one plain list
        }
        return parts
    }
}
/// Over both pages of what was played: which one, and for this Mac's own what it keeps.
struct DiaryHead:View {
    let p:Player
    @ObservedObject var d:Diary
    let section:String
    @State private var asks=false
    var body:some View {
        VStack(alignment:.leading,spacing:12){
            HStack(spacing:8){
                Chip(title:"Last 50",on:section=="recent"){if section != "recent" {p.navigate("recent")}}
                Chip(title:"On this Mac",on:section=="history"){if section != "history" {p.navigate("history")}}
                Spacer(minLength:0)
                if section=="history" {
                    if !p.rows.isEmpty {Chip(title:"Clear…",on:false){asks=true}}
                    if d.on {Chip(title:"Turn off",on:false){d.turn(false)}}
                }
            }
            if section=="history" {
                if !d.on {
                    Text("Faster Spotify can remember every song you play here, beyond the last 50 that Spotify keeps. The list stays on this Mac, is sent nowhere, and also stays when you sign out. You can clear it at any time.")
                        .font(Face.second).foregroundStyle(Ink.second).fixedSize(horizontal:false,vertical:true).frame(maxWidth:560,alignment:.leading)
                    Chip(title:"Keep a history",on:true){d.turn(true)}
                }else{Text("Songs count after 30 seconds. Kept only on this Mac.").font(Face.second).foregroundStyle(Ink.second)}
            }
        }.frame(maxWidth:.infinity,alignment:.leading).padding(.horizontal,Size.page).padding(.bottom,14)
        .confirmationDialog("Clear the history on this Mac?",isPresented:$asks){Button("Clear History",role:.destructive){d.clear()}}message:{Text("This can’t be undone. What Spotify keeps stays.")}
    }
}
