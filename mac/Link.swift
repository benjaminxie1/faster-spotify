// Adapted from Spotifast (src/link.rs), MIT, see THIRD_PARTY.md.
import SwiftUI
import AppKit

/// A song, album, artist or playlist address: open.spotify.com with or without a language, spotify:kind:id, or spotify://.
struct SongLink:Equatable {
    let kind:String,id:String
    var address:String {"https://open.spotify.com/\(kind)/\(id)"}
    init?(_ text:String,kinds:[String]=["track","album","artist","playlist"]){
        let text=text.trimmingCharacters(in:.whitespacesAndNewlines),low=text.lowercased()
        var part:[Substring]
        if low.hasPrefix("spotify:") && !low.hasPrefix("spotify://") {part=text.dropFirst(8).split(separator:":")}
        else {
            guard let scheme=["https://","http://","spotify://","open.spotify.com/"].first(where:{low.hasPrefix($0)}) else{return nil}
            let rest=text.dropFirst(scheme.hasSuffix("com/") ? 0:scheme.count)
            part=rest.prefix{$0 != "?" && $0 != "#"}.split(separator:"/")
            if let host=part.first?.lowercased(),["open.spotify.com","play.spotify.com"].contains(host) {part.removeFirst()}
            else if scheme != "spotify://" {return nil}
        }
        if part.count>=4 && part[0]=="user" && part[2]=="playlist" {part.removeFirst(2)}   // old playlist links name the owner
        if part.first?.hasPrefix("intl-")==true {part.removeFirst()}
        guard part.count>=2,kinds.contains(part[0].lowercased()) else{return nil}
        // An ID always has 22 letters and digits, so half a typed address opens nothing.
        let id=part[1].prefix{$0 != "?" && $0 != "#"}
        guard id.count==22,id.allSatisfy({$0.isASCII && ($0.isLetter || $0.isNumber)}) else{return nil}
        kind=part[0].lowercased();self.id=String(id)
    }
    init?(_ s:Song){
        guard ["track","episode","album","artist","playlist"].contains(s.kind),!s.key.isEmpty,s.key.allSatisfy({$0.isASCII && ($0.isLetter || $0.isNumber)}) else{return nil}
        kind=s.kind;id=s.key
    }
}
/// Hidden runs must not touch what the user copied.
let clipboard=hidden ? NSPasteboard.withUniqueName():NSPasteboard.general
extension Player {
    func copyLink(_ s:Song){
        guard let l=SongLink(s) else{return}
        clipboard.clearContents();clipboard.setString(l.address,forType:.string);say("Link copied",for:2.5)
    }
    /// An address in the search field opens its page. A song's address stays there and finds that song.
    func follow(_ text:String)->Bool {
        guard ready,let l=SongLink(text),l.kind != "track" else{return false}
        DispatchQueue.main.async{   // the field is still taking the text in
            guard self.ready else{return}
            let known=((self.library.rows["lists"] ?? [])+(self.library.rows["albums"] ?? [])+(self.edit?.lists ?? [])).first{$0.key==l.id && $0.kind==l.kind}
            self.open(known ?? Song(["id":l.id,"name":place(l.kind).title,"kind":l.kind])!)
            // The query never changed, so nothing else would empty the field.
            if let f=delegate.w.firstResponder as? NSTextView,f.string==text {f.selectAll(nil);f.insertText("",replacementRange:f.selectedRange())}
            guard known==nil,l.kind=="playlist" else{return}   // albums and artists bring their name along
            self.helper("about",l.id){r in
                if let row=(r["data"] as? Object).flatMap(Song.init),self.playlist?.key==l.id,self.playlist?.kind=="playlist" {self.playlist=row}
            }
        }
        return true
    }
}
struct CopyLink:View {
    let p:Player,s:Song
    private var label:String {switch s.kind{case "album":tr("Copy album link");case "artist":tr("Copy artist link");case "playlist":tr("Copy playlist link");case "episode":tr("Copy episode link");default:tr("Copy song link")}}
    var body:some View {if SongLink(s) != nil {Button(label){p.copyLink(s)}}}
}
