import SwiftUI
import AppKit

// Signing in, and setting up playback on this Mac.

/// Three tilted covers and the title, at the top of both sign-in screens.
struct Masthead:View {
    var size:CGFloat=96
    func cover(_ symbol:String,_ a:Int,_ b:Int)->some View {
        LinearGradient(colors:[Ink.hex(a),Ink.hex(b)],startPoint:.topLeading,endPoint:.bottomTrailing)
            .overlay{Image(systemName:symbol).font(.same(size:size*0.44,weight:.semibold)).foregroundStyle(Ink.hex(0xF2F4F6))}
            .frame(width:size,height:size).clipShape(RoundedRectangle(cornerRadius:5)).shadow(color:.black.opacity(0.26),radius:10)
    }
    var body:some View {
        VStack(spacing:size*0.29){
            ZStack{
                cover("music.note.list",0xD14729,0xF5A370).rotationEffect(.degrees(-16)).offset(x:-size*0.79)
                cover("clock.arrow.circlepath",0x05544A,0x24BA78).rotationEffect(.degrees(16)).offset(x:size*0.79)
                cover("heart.fill",0x451FE3,0xB0DBCC).offset(y:-size*0.125)
            }.padding(.top,size*0.125).accessibilityHidden(true)
            Text("Listen with Faster Spotify").font(.same(size:38,weight:.heavy)).tracking(-1.2).foregroundStyle(Ink.text).lineLimit(1).fixedSize().accessibilityAddTraits(.isHeader)
        }
    }
}
let browserNote="You sign in through your browser. This app never sees your password."
struct Welcome:View {
    @ObservedObject var p:Player
    var body:some View {GeometryReader{page($0.size.height)}}   // a reader, so that no screen makes the window's smallest size larger
    func page(_ height:CGFloat)->some View {
        VStack(spacing:0){
            Spacer(minLength:0)
            if p.askID && !p.connecting {ClientID(p:p,art:ClientID.art(height))} else {
                let fresh=p.connecting || p.status=="Sign in to Spotify"
                Masthead()
                Text(tr(fresh && !p.connecting ? "Connect your Premium account to play music on this Mac.":p.status)).font(.same(size:15)).foregroundStyle(fresh ? soft:Ink.danger)
                    .multilineTextAlignment(.center).fixedSize(horizontal:false,vertical:true).frame(maxWidth:560).padding(.top,10).padding(.bottom,25)
                if p.connecting {
                    HStack(spacing:12){ProgressView().controlSize(.small);Button("Cancel"){p.stop()}.quiet().keyboardShortcut(.cancelAction)}.frame(height:48)
                }else{
                    BigButton("Sign in with Spotify"){p.start()}.keyboardShortcut(.defaultAction)
                    Text(tr(browserNote)).font(.same(size:12)).foregroundStyle(soft).padding(.top,14)
                    if !p.mock && p.web.ownID != nil {Button("Use a different client ID"){p.askID=true}.quiet().padding(.top,12)}
                }
            }
            Spacer(minLength:0)
            Text("Needs Spotify Premium. Not affiliated with Spotify.").font(.same(size:12)).foregroundStyle(soft).padding(.top,8).padding(.bottom,p.askID ? 12:24)
        }.frame(maxWidth:.infinity,maxHeight:.infinity)
    }
}
/// Spotify lets each person use their own free app entry. Asked for once, before the first sign-in.
struct ClientID:View {
    @ObservedObject var p:Player
    let art:CGFloat
    /// Small covers in a low window, with room left for an error of two lines.
    static func art(_ height:CGFloat)->CGFloat {height<(inEnglish ? 545:570) ? 48:96}
    @State private var id=""
    @State private var error=""
    @State private var copied=false
    var body:some View {
        VStack(spacing:0){
            Masthead(size:art)
            VStack(spacing:3){
                Text("Get your free key").font(.same(size:18,weight:.bold)).foregroundStyle(Ink.text).accessibilityAddTraits(.isHeader)
                Text("Spotify gives each listener their own. You do this once, in about two minutes.").font(.same(size:13)).foregroundStyle(soft)
            }.padding(.top,12).padding(.bottom,16)
            HStack(alignment:.top,spacing:36){
                VStack(spacing:12){
                    NumberedStep(n:1,text:"Create an app on Spotify’s site. Any name works."){
                        Link("Open Spotify’s site ↗",destination:URL(string:"https://developer.spotify.com/dashboard/create")!).font(.same(size:13,weight:.medium)).foregroundStyle(accent)
                    }
                    NumberedStep(n:2,text:"Paste this as the redirect URI:"){
                        HStack(spacing:8){
                            Text(p.web.redirect).font(.system(size:12,design:.monospaced)).textSelection(.enabled)
                            Chip(title:copied ? "Copied":"Copy",on:false){NSPasteboard.general.clearContents();NSPasteboard.general.setString(p.web.redirect,forType:.string);copied=true}
                        }
                    }
                }.frame(width:350)
                VStack(spacing:12){
                    NumberedStep(3,"Tick **Web API** and save.")
                    NumberedStep(n:4,text:"Paste the app’s client ID here."){
                        HStack(spacing:8){
                            TextField("Client ID",text:$id,prompt:Text("Client ID").foregroundStyle(soft)).field().onSubmit(save)
                            PasteButton(payloadType:String.self){if let text=$0.first {DispatchQueue.main.async{id=text;save()}}}.labelStyle(.iconOnly).buttonBorderShape(.capsule)
                        }
                        if !error.isEmpty {Text(tr(error)).font(.same(size:12)).foregroundStyle(Ink.danger).fixedSize(horizontal:false,vertical:true)}
                    }
                }.frame(width:350)
            }.fixedSize(horizontal:false,vertical:true).padding(.bottom,16)
            BigButton("Sign in with Spotify",act:save).disabled(id.isEmpty).keyboardShortcut(.defaultAction)
            HStack(spacing:14){
                Text(tr(browserNote)).font(.same(size:12)).foregroundStyle(soft)
                if !p.mock && (p.ready || p.web.ownID != nil || p.web.signedIn) {Button(p.ready ? "Not now":"Keep the one I have"){p.keepID()}.quiet().keyboardShortcut(.cancelAction)}
            }.padding(.top,9)
        }.padding(.top,24).onAppear{if id.isEmpty {id=p.typedID}}
    }
    func save(){
        guard let new=Web.clientID(id) else{error="A client ID is 32 letters and numbers. Check that you copied all of it.";return}
        p.useID(new)
    }
}
/// Asks for Soloist, its key and the phone. All three steps show; only the current one is open.
struct Setup:View {
    @ObservedObject var look=Look.shared   // see Tinted
    @ObservedObject var p:Player
    @State private var key=""
    @State private var error=""
    @State private var saving=false
    var step:Int {
        switch p.engine {case .missing,.installing:return 1;case .needsKey:return 2;case .starting,.needsPairing:return 3;case .ready:return 4;case .failed:return 0}
    }
    func line(_ n:Int,_ title:String)->some View {
        HStack(spacing:10){
            Image(systemName:step>n ? "checkmark.circle.fill":"\(n).circle"+(step==n ? ".fill":"")).font(.same(size:17)).foregroundStyle(step>=n ? accent:soft).frame(width:20)
            Text(tr(title)).font(.same(size:15,weight:step==n ? .bold:.regular)).foregroundStyle(step==n ? Ink.text:soft)
        }.accessibilityElement(children:.ignore).accessibilityLabel(tr("Step %lld, %@",n,tr(title))).accessibilityValue(step>n ? "Done":step==n ? "Current step":"").accessibilityAddTraits(.isHeader)
    }
    func busy(_ text:String)->some View {HStack(spacing:10){ProgressView().controlSize(.small);Text(tr(text)).font(.same(size:14,weight:.medium))}}
    func note(_ text:String)->some View {Text(tr(text)).font(.same(size:12)).foregroundStyle(soft).fixedSize(horizontal:false,vertical:true)}
    func open<V:View>(@ViewBuilder _ inside:()->V)->some View {VStack(alignment:.leading,spacing:12){inside()}.padding(.leading,30).padding(.bottom,6)}
    var body:some View {
        VStack(alignment:.leading,spacing:14){
            HStack{
                Text("Play music on this Mac").font(.same(size:22,weight:.heavy)).lineLimit(1).minimumScaleFactor(0.75).accessibilityAddTraits(.isHeader)
                Spacer()
                if step != 4 {Chip(title:"Not now",on:false){p.showSetup=false}.keyboardShortcut(.cancelAction)}
            }
            Text("Faster Spotify plays through Soloist, Spotify’s official lightweight player. You set this up once.").font(.same(size:13.5)).foregroundStyle(soft).fixedSize(horizontal:false,vertical:true).padding(.bottom,4)
            line(1,"Install Soloist")
            if step==1 {
                open{
                    if p.engine == .installing {busy("Downloading from Spotify…")}
                    else {BigButton("Download from Spotify",wide:true){p.installEngine()}.keyboardShortcut(.defaultAction)}
                    note("About 11 MB. It updates itself, because Spotify’s builds expire after 90 days.")
                }
            }
            line(2,"Add your Soloist key")
            if step==2 {
                open{
                    NumberedStep(n:1,text:"Create a key on Spotify’s site."){Link("Open Spotify’s site ↗",destination:URL(string:"https://developer.spotify.com/dashboard/soloist")!).font(.same(size:13,weight:.medium)).foregroundStyle(accent)}
                    NumberedStep(n:2,text:"Paste it here."){SecureField("Soloist key",text:$key,prompt:Text("Soloist key").foregroundStyle(soft)).field().onSubmit(save)}
                    BigButton("Save",wide:true,act:save).disabled(key.isEmpty || saving).keyboardShortcut(.defaultAction)
                    note("Soloist stores the key on this Mac. Don’t share it.")
                }
            }
            line(3,"Pair it with your phone, once")
            if step==3 {
                open{
                    if p.engine == .starting {busy("Starting…")}
                    else {
                        NumberedStep(1,"Open Spotify on your phone, on the same Wi-Fi, and play any song.")
                        NumberedStep(2,"Tap the devices icon and pick **\(Engine.deviceName)**.")
                        busy("Waiting for your phone…").padding(.vertical,2)
                        note("If macOS asks to find devices on your local network, choose Allow. Not showing up? Turn off any VPN.")
                        Button("Use a different key"){p.soloist.forgetKey()}.quiet()
                    }
                }
            }
            if step==4 {
                Text("Ready. Music now plays on this Mac.").font(.same(size:15,weight:.bold)).foregroundStyle(accent).padding(.top,2)
                BigButton("Start listening",wide:true){p.showSetup=false}.keyboardShortcut(.defaultAction)
            }
            if case .failed(let why)=p.engine {
                Text(tr(why)).font(.same(size:13)).foregroundStyle(Ink.danger).fixedSize(horizontal:false,vertical:true)
                BigButton("Try again",wide:true){p.startEngine()}.keyboardShortcut(.defaultAction)
                HStack(spacing:18){Button("Reinstall"){p.installEngine()}.quiet();Button("Use a different key"){p.soloist.forgetKey()}.quiet()}
            }
            if !error.isEmpty {Text(tr(error)).font(.same(size:13)).foregroundStyle(Ink.danger).fixedSize(horizontal:false,vertical:true)}
        }.padding(24).frame(width:440).foregroundStyle(Ink.text).background(panel).tinted()
        .onExitCommand{p.showSetup=false}
    }
    func save(){
        guard !saving && !key.isEmpty else{return}
        saving=true;error=""
        p.saveEngineKey(key){err in saving=false;error=err ?? "";if err==nil {key=""}}
    }
}
