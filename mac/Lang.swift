import AppKit

// The app in the Mac's language. The texts are in lang/*.strings; lang.py checks them and ui.sh puts them in the app.
// SwiftUI looks up words written straight into Text, Button, Toggle, help and the like. A String that reaches the screen goes through `tr`.
// Never names of songs, artists, albums, playlists or devices: a song called "Home" stays "Home".

/// The words for this English text. Text without a translation, such as an error from Spotify, comes back as it is.
func tr(_ s:String)->String {Bundle.main.localizedString(forKey:s,value:s,table:nil)}
/// The same with names (%@) and numbers (%lld) put in. A counted text has one form per plural in lang/*.strings.
func tr(_ s:String,_ parts:CVarArg...)->String {String(format:tr(s),arguments:parts)}
/// "1,234 songs", with the separators of this Mac.
func songCount(_ n:Int)->String {String(format:tr("%lld songs"),locale:.current,n)}
/// "Lyrics  ⌘L": the words, then two spaces and the shortcut.
func hinted(_ s:String)->String {
    guard let r=s.range(of:"  ") else{return tr(s)}
    return tr(String(s[..<r.lowerBound]))+s[r.lowerBound...]
}
/// Other languages need more room on the client ID screen. English looks as it always did.
let inEnglish=Bundle.main.preferredLocalizations.first=="en"
/// Every title in a menu and the menus in it. For menus that are complete and hold no names.
func translate(_ m:NSMenu){
    m.title=tr(m.title)
    for i in m.items {i.title=tr(i.title);if let sub=i.submenu {translate(sub)}}
}
/// Tests look for English words, whatever this Mac speaks. Must run before anything is looked up.
func speakEnglish(){
    var domain=UserDefaults.standard.volatileDomain(forName:UserDefaults.argumentDomain)
    domain["AppleLanguages"]=["en"];domain["AppleLocale"]="en_US"   // dates too
    UserDefaults.standard.setVolatileDomain(domain,forName:UserDefaults.argumentDomain)
}
/// What Spotify calls the kinds of device, as shown in the device list.
let deviceKinds=["Computer","Smartphone","Tablet","Tv","Game Console","Automobile","Smartwatch","Speaker"]
/// Until a device is chosen its name is "Choose device" (or "This Mac"), which other languages cannot put after "on".
private let unchosen=["Playing on Choose device","On Choose device","Playing on This Mac","On This Mac"]
extension Player {
    private func on(_ word:String)->String {let s=word+" "+outputName;return unchosen.contains(s) ? tr(s):tr(word+" %@",outputName)}
    /// "Playing on Kitchen" and "On Kitchen", for the top bar and the sidebar.
    var playingOn:String {on("Playing on")}
    var onDevice:String {on("On")}
    /// The output's own name, unless it is one of our two.
    var outputLabel:String {["Choose device","This Mac"].contains(outputName) ? tr(outputName):outputName}
}
private let onKeys=["Playing on %@","On %@"]   // so that lang.py sees them
