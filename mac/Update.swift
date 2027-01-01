import SwiftUI
import AppKit

// Asks GitHub once a day which version is the newest. It sends nothing about the listener, downloads nothing and installs nothing.

final class Updates:ObservableObject {
    static let pages="https://github.com/benjaminxie1/faster-spotify/releases"
    private let kept:UserDefaults?
    var address=URL(string:pretend ? "http://127.0.0.1:9":"https://api.github.com/repos/benjaminxie1/faster-spotify/releases/latest")!   // a test can never reach the real one
    var current=Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "0"
    var now={Date()},open:(URL)->Void={NSWorkspace.shared.open($0)}
    @Published private(set) var on:Bool
    @Published private(set) var found:String?   // the newest release's tag, while it is newer than this app
    @Published private(set) var seen:String?    // the one whose page was opened: the top bar stops naming it
    @Published private(set) var asking=false
    @Published private(set) var failed=false
    private(set) var asked:Date?
    private var task:URLSessionDataTask?,turn=0
    init(_ kept:UserDefaults?){
        self.kept=kept;on=kept?.object(forKey:"updates") as? Bool ?? true
        asked=kept?.object(forKey:"updateAsked") as? Date;seen=kept?.string(forKey:"updateSeen")
        if on {found=kept?.string(forKey:"updateFound").flatMap(newer)}
    }
    var version:String? {found.map{$0.hasPrefix("v") ? String($0.dropFirst()):$0}}
    var fresh:Bool {found != nil && found != seen}
    /// 0.10 is newer than 0.9, and 0.9.0 is 0.9. Anything that is not a plain version is not taken.
    static func parts(_ s:String)->[Int]? {
        guard s.count<24,s.wholeMatch(of:#/v?[0-9]{1,6}(\.[0-9]{1,6}){0,3}/#) != nil else{return nil}
        var n=s.drop{$0=="v"}.split(separator:".").compactMap{Int($0)}
        while n.last==0 {n.removeLast()};return n
    }
    private func newer(_ tag:String)->String? {
        guard let a=Self.parts(tag),let b=Self.parts(current),b.lexicographicallyPrecedes(a) else{return nil}
        return tag
    }
    func turnOn(_ yes:Bool){
        on=yes;kept?.set(yes,forKey:"updates")
        if yes {daily()} else {turn+=1;task?.cancel();task=nil;asking=false;failed=false;keep(nil)}
    }
    /// At most once a day, however often it is called. A failed try counts.
    func daily(){
        guard on,asked.map({$0>now() || now().timeIntervalSince($0)>=86400}) ?? true else{return}
        ask()
    }
    private func keep(_ tag:String?){found=tag;kept?.set(tag,forKey:"updateFound")}
    func ask(){
        guard !asking else{return}
        asking=true;failed=false;asked=now();kept?.set(asked,forKey:"updateAsked");turn+=1
        let mine=turn,c=URLSessionConfiguration.ephemeral
        c.urlCache=nil;c.httpCookieStorage=nil;c.httpShouldSetCookies=false;c.timeoutIntervalForRequest=12;c.timeoutIntervalForResource=20
        var r=URLRequest(url:address)
        // The same words from every copy: no version, no language.
        for (k,v) in ["User-Agent":"Faster Spotify","Accept-Language":"en","Accept":"application/vnd.github+json"] {r.setValue(v,forHTTPHeaderField:k)}
        let s=URLSession(configuration:c)
        task=s.dataTask(with:r){[weak self] data,reply,_ in
            let code=(reply as? HTTPURLResponse)?.statusCode ?? 0
            let tag=data.flatMap{$0.count<4_000_000 ? try? JSONSerialization.jsonObject(with:$0) as? Object:nil}?["tag_name"] as? String
            DispatchQueue.main.async{
                guard let self,mine==self.turn else{return}
                self.asking=false;self.task=nil
                if code==200,let tag {self.keep(self.newer(tag))} else if code != 404 {self.failed=true}   // 404: nothing was released yet
            }
        }
        task?.resume();s.finishTasksAndInvalidate()
    }
    /// The page is always ours, whatever the answer said.
    func show(){
        seen=found;kept?.set(seen,forKey:"updateSeen")
        open(URL(string:Self.pages+(found.map{"/tag/"+$0} ?? "")) ?? URL(string:Self.pages)!)
    }
    private var back:NSObjectProtocol?
    /// A look a little after launch, and then whenever the listener comes back to the app. No timer.
    func begin(){
        DispatchQueue.main.asyncAfter(deadline:.now()+8){[weak self] in
            guard let self else{return}
            self.daily()
            self.back=NotificationCenter.default.addObserver(forName:NSApplication.didBecomeActiveNotification,object:nil,queue:.main){[weak self] _ in self?.daily()}
        }
    }
}
let updates=Updates(pretend ? nil:.standard)
/// In the top bar, only while there is a version the listener has not looked at.
struct UpdateBadge:View {
    @ObservedObject var u:Updates
    let wide:Bool
    var body:some View {
        if u.fresh,let v=u.version {
            let text=tr("Version %@ is out",v)
            Button{u.show()}label:{
                HStack(spacing:5){Image(systemName:"arrow.down.circle").font(.system(size:12));if wide {Text(text).font(.system(size:12,weight:.medium)).lineLimit(1)}}
                    .foregroundStyle(Ink.accent).padding(.horizontal,9).frame(height:27).background(Ink.tint,in:Capsule()).background(Ink.badge,in:Capsule()).contentShape(Capsule())
            }.buttonStyle(.plain).fixedSize().help(text+". "+tr("Opens its page in the browser.")).accessibilityLabel(text)
        }
    }
}
