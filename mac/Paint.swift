// Theme files have the form of Spotifast's, so either app can read the other's.
import SwiftUI
import AppKit
import Observation
import UniformTypeIdentifiers

// From a theme's four colours to all the colours of the app, each moved as far as it must be to stay readable.
//
// Scheme    a listener's theme: a name, dark or light, four colours. Read from and written to a small JSON file.
// Shades    every colour of one side, worked out from a scheme, or the app's own
// Paint     both sides together, ready for drawing
// Glow      the accent and what goes with it. It can come from the playing cover, and then changes without rebuilding a window

typealias RGB=Tints.RGB
func rgb(_ n:Int)->RGB {RGB(Double(n>>16&255),Double(n>>8&255),Double(n&255))/255}
func hex(_ c:RGB)->Int {(0..<3).reduce(0){$0<<8 | Int((min(1,max(0,c[$1]))*255).rounded())}}
func nsColor(_ c:RGB,_ alpha:Double=1)->NSColor {NSColor(srgbRed:c.x,green:c.y,blue:c.z,alpha:alpha)}
func mix(_ a:RGB,_ b:RGB,_ part:Double)->RGB {a+(b-a)*part}
/// How far apart two colours are, as WCAG counts it. 4.5 is enough for small text.
func contrast(_ a:RGB,_ b:RGB)->Double {let x=Tints.light(a),y=Tints.light(b);return (max(x,y)+0.05)/(min(x,y)+0.05)}

struct Scheme:Equatable,Identifiable {
    var id=UUID().uuidString,name:String,dark:Bool,background:Int,surface:Int,text:Int,accent:Int
    static func plain(_ dark:Bool,_ name:String="")->Scheme {
        dark ? Scheme(name:name,dark:true,background:0x0F1114,surface:0x1D2127,text:0xF2F4F6,accent:0x1ED760):Scheme(name:name,dark:false,background:0xF8F9FB,surface:0xEEF0F3,text:0x14171A,accent:0x0B7435)
    }
    enum Trouble:Error {case size,form,color(String)
        var why:String {switch self {case .size:return tr("The file is too large to be a theme.");case .form:return tr("This file isn’t a theme.");case .color(let c):return tr("“%@” is not a color. Write it as #1ED760.",c)}}
    }
    /// The form of a Spotifast theme. Colours that are not there stay as in the app's own; those we have no use for are passed over.
    init(_ data:Data,name:String) throws {
        guard data.count<=65536 else{throw Trouble.size}
        guard let o=try? JSONSerialization.jsonObject(with:data) as? Object,let c=o["colors"] as? Object,["dark","light",nil].contains(o["base"] as? String),o["base"]==nil || o["base"] is String else{throw Trouble.form}
        self=Self.plain(o["base"] as? String != "light")
        self.name=Self.tidy(o["name"] as? String ?? name)
        func read(_ key:String,_ old:Int) throws->Int {
            guard let v=c[key] else{return old}
            guard let s=v as? String,let m=s.wholeMatch(of:#/#([0-9a-fA-F]{6})([0-9a-fA-F]{2})?/#) else{throw Trouble.color(String("\(v)".prefix(40)))}
            return Int(m.1,radix:16)!
        }
        background=try read("window",background);surface=try read("surface",surface);text=try read("text",text);accent=try read("accent",accent)
    }
    init(id:String=UUID().uuidString,name:String,dark:Bool,background:Int,surface:Int,text:Int,accent:Int){self.id=id;self.name=name;self.dark=dark;self.background=background;self.surface=surface;self.text=text;self.accent=accent}
    static func tidy(_ s:String)->String {let t=String(s.filter{!$0.isNewline}.prefix(40)).trimmingCharacters(in:.whitespaces);return t.isEmpty ? tr("My Theme"):t}
    var file:Data {
        let c={(n:Int) in String(format:"#%06x",n)}
        return try! JSONSerialization.data(withJSONObject:["name":name,"base":dark ? "dark":"light","colors":["window":c(background),"surface":c(surface),"text":c(text),"accent":c(accent)]] as Object,options:[.prettyPrinted,.sortedKeys])
    }
}

struct Shades:Equatable {
    var window,panel,surface,hover,active,outline,overlay,text,textHover,second,faint,dim,danger,warning:RGB
    var badge:Double   // how much of a page's colour it covers, see Ink.badge
    let dark:Bool
    static let night=Shades(window:rgb(0x0F1114),panel:rgb(0x15181C),surface:rgb(0x1D2127),hover:rgb(0x262B33),active:rgb(0x2F353F),outline:rgb(0x2A3038),overlay:rgb(0x22272E),text:rgb(0xF2F4F6),textHover:rgb(0xFFFFFF),
        second:rgb(0xA9B1BC),faint:rgb(0x7D8590),dim:rgb(0x6E7784),danger:rgb(0xF5717F),warning:rgb(0xF2B85C),badge:0.75,dark:true)
    static let day=Shades(window:rgb(0xF8F9FB),panel:rgb(0xFFFFFF),surface:rgb(0xEEF0F3),hover:rgb(0xE3E6EB),active:rgb(0xD7DBE1),outline:rgb(0xDDE1E6),overlay:rgb(0xFFFFFF),text:rgb(0x14171A),textHover:rgb(0x000000),
        second:rgb(0x535B66),faint:rgb(0x68707B),dim:rgb(0x8B939E),danger:rgb(0xB92638),warning:rgb(0x8A5A00),badge:0.92,dark:false)
    /// Everything small text can lie on.
    var grounds:[RGB] {[window,panel,surface,hover,overlay,active]}
    /// Black and white are as far as it goes. `ok` holds there, because the grounds are kept dark or light enough.
    static func move(_ c:RGB,_ dark:Bool,_ ok:(RGB)->Bool)->RGB {
        let end=RGB(repeating:dark ? 1:0);var c=c
        for _ in 0..<90 where !ok(c) {c=mix(c,end,0.05)}
        return ok(c) ? c:end
    }
    static func readable(_ c:RGB,_ dark:Bool,_ on:[RGB],_ least:Double=4.6)->RGB {move(c,dark){x in on.allSatisfy{contrast(x,$0)>=least}}}
    /// A ground as dark, or as light, as text on it needs.
    private static func ground(_ c:RGB,_ dark:Bool,_ limit:Double)->RGB {
        var c=c
        if dark {while light(c)>limit {c*=0.97}} else {while light(c)<limit {c=mix(c,RGB(repeating:1),0.06)}}
        return c
    }
    private static func light(_ c:RGB)->Double {Tints.light(c)}
    init(_ s:Scheme){
        let d=s.dark,own=d ? Self.night:Self.day
        window=Self.ground(rgb(s.background),d,d ? 0.07:0.7);surface=Self.ground(rgb(s.surface),d,d ? 0.1:0.62)
        let t=rgb(s.text)
        panel=d ? mix(window,surface,0.45):mix(window,RGB(repeating:1),0.7)
        hover=mix(surface,t,0.045);active=mix(surface,t,d ? 0.085:0.105);outline=mix(surface,t,d ? 0.06:0.08);overlay=d ? mix(surface,t,0.023):panel
        // A text colour on the wrong side of its ground would pull these along.
        hover=Self.ground(hover,d,d ? 0.12:0.55);active=Self.ground(active,d,d ? 0.14:0.48);outline=Self.ground(outline,d,d ? 0.14:0.48);overlay=Self.ground(overlay,d,d ? 0.11:0.6)
        let all=[window,panel,surface,hover,overlay,active]
        text=Self.readable(t,d,all,5.4);textHover=mix(text,RGB(repeating:d ? 1:0),0.6)
        second=Self.readable(mix(text,window,d ? 0.32:0.28),d,all);faint=Self.readable(mix(text,window,d ? 0.5:0.37),d,[window,panel]);dim=mix(text,window,d ? 0.58:0.52)
        danger=Self.readable(own.danger,d,all);warning=Self.readable(own.warning,d,all);badge=0.92;dark=d
    }
    private init(window:RGB,panel:RGB,surface:RGB,hover:RGB,active:RGB,outline:RGB,overlay:RGB,text:RGB,textHover:RGB,second:RGB,faint:RGB,dim:RGB,danger:RGB,warning:RGB,badge:Double,dark:Bool){
        self.window=window;self.panel=panel;self.surface=surface;self.hover=hover;self.active=active;self.outline=outline;self.overlay=overlay;self.text=text;self.textHover=textHover
        self.second=second;self.faint=faint;self.dim=dim;self.danger=danger;self.warning=warning;self.badge=badge;self.dark=dark
    }
    static func onAccent(_ dark:Bool)->RGB {dark ? rgb(0x0A140E):RGB(repeating:1)}
    static func tint(_ dark:Bool)->Double {dark ? 0.16:0.08}
    /// An accent made readable on this side, also as the word on a button and on the small labels over a page's colour.
    func accent(_ c:RGB)->RGB {
        let top=RGB(repeating:dark ? 0.425:0.81),chip=mix(top,window,badge)   // the strongest colour a page's top can have, see Tints.wash
        return Self.move(c,dark){x in (self.grounds.dropLast()+[Self.onAccent(self.dark),mix(chip,x,Self.tint(self.dark))]).allSatisfy{contrast(x,$0)>=4.6}}
    }
    func over(_ c:RGB)->RGB {mix(c,RGB(repeating:dark ? 1:0),0.18)}
}
struct Paint {
    let dark:Shades,light:Shades
    let window,panel,surface,hover,active,outline,overlay,text,textHover,second,faint,dim,danger,warning,badge:Two
    init(_ d:Shades = .night,_ l:Shades = .day){
        dark=d;light=l
        func two(_ k:KeyPath<Shades,RGB>)->Two {Two(nsColor(d[keyPath:k]),nsColor(l[keyPath:k]))}
        window=two(\.window);panel=two(\.panel);surface=two(\.surface);hover=two(\.hover);active=two(\.active);outline=two(\.outline);overlay=two(\.overlay);text=two(\.text);textHover=two(\.textHover)
        second=two(\.second);faint=two(\.faint);dim=two(\.dim);danger=two(\.danger);warning=two(\.warning);badge=Two(nsColor(d.window,d.badge),nsColor(l.window,l.badge))
    }
}
struct Glow {
    let fill:Two,over:Two,tint:Two,bright:Color
    init(_ a:Accent){fill=a.fill;over=a.over;tint=a.tint;bright=a.bright}
    /// `dark` and `light` are made readable on their side first.
    init(_ p:Paint,_ dark:RGB,_ light:RGB){
        let d=p.dark.accent(dark),l=p.light.accent(light)
        fill=Two(nsColor(d),nsColor(l));over=Two(nsColor(p.dark.over(d)),nsColor(p.light.over(l)));bright=Color(nsColor:nsColor(d))
        tint=Two(nsColor(d,Shades.tint(true)),nsColor(l,Shades.tint(false)))
    }
    /// A cover's colour (see Tints.accent) as an accent: bright on dark, deep on light.
    init(_ p:Paint,cover c:RGB){self.init(p,c*(0.95/max(0.05,c.max())),c)}
}
/// Read in a view's body, so only what shows the accent is drawn again when a song brings another colour.
@Observable final class LiveGlow {
    static let shared=LiveGlow()
    var tone:Glow?
}

// MARK: files
extension Look {
    private func say(_ why:String){
        if hidden {return}
        let a=NSAlert();a.messageText=tr("Theme not opened");a.informativeText=why;a.runModal()
    }
    /// The imported theme is used at once, on the side it is made for.
    func importTheme(){
        let o=NSOpenPanel();o.allowedContentTypes=[.json];o.message=tr("Choose a theme file")
        guard !hidden,o.runModal() == .OK,let url=o.url else{return}
        do{try read(url)}catch{say((error as? Scheme.Trouble)?.why ?? error.localizedDescription)}
    }
    func read(_ url:URL) throws {
        let size=try url.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0
        guard size<=65536 else{throw Scheme.Trouble.size}
        add(try Scheme(Data(contentsOf:url),name:url.deletingPathExtension().lastPathComponent))
    }
    func export(_ s:Scheme){
        let o=NSSavePanel();o.allowedContentTypes=[.json];o.nameFieldStringValue=s.name.replacingOccurrences(of:"/",with:"-").replacingOccurrences(of:":",with:"-")+".json"
        guard !hidden,o.runModal() == .OK,let url=o.url else{return}
        do{try s.file.write(to:url)}catch{let a=NSAlert(error:error);a.runModal()}
    }
}
