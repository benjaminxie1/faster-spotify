import SwiftUI
import AppKit
import Combine
import QuartzCore

// The small visualizer behind the player bar's controls: off until chosen, two shapes, drawn by Core Animation.
// It moves only while this window can be seen and the song plays on this Mac, and never makes macOS ask for permission. Goes with Sound.swift and Visual.swift.

final class Strip:ObservableObject {
    enum Style:String,CaseIterable {
        case off,spectrum,wave
        var title:String {["off":"Off","spectrum":"Spectrum","wave":"Waveform"][rawValue]!}
    }
    private let kept:UserDefaults?
    @Published var style:Style {didSet{kept?.set(style.rawValue,forKey:"barVisual")}}
    @Published var fast:Bool {didSet{kept?.set(fast,forKey:"barVisualFast")}}       // 60 pictures a second instead of 30
    @Published var plain:Bool {didSet{kept?.set(plain,forKey:"barVisualPlain")}}    // the accent instead of the cover's colours
    var listen:()->Sound={Sound.made}
    var calm={NSWorkspace.shared.accessibilityDisplayShouldReduceMotion}
    var seen:(NSWindow)->Bool={hidden || $0.isVisible && $0.occlusionState.contains(.visible)}
    /// Also before anything is made: has sound ever arrived?
    var allowed:Bool {sound?.allowed ?? (kept ?? .standard).bool(forKey:"soundAllowed")}
    init(_ kept:UserDefaults?=hidden ? nil:.standard){
        self.kept=kept
        style=kept?.string(forKey:"barVisual").flatMap(Style.init) ?? .off;fast=kept?.bool(forKey:"barVisualFast") ?? false;plain=kept?.bool(forKey:"barVisualPlain") ?? false
    }
    var rate:Float {fast && !ProcessInfo.processInfo.isLowPowerModeEnabled ? 60:30}
    /// How much of a colour may show, so that small text over it still has 4.5 to 1.
    static func share(_ c:RGB,_ bar:RGB,_ s:Shades)->Double {
        var a=0.6
        while a>0.04 && (contrast(s.second,mix(bar,c,a))<4.5 || contrast(s.text,mix(bar,c,a))<4.5) {a-=0.01}
        return a
    }
}
let strip=Strip()
extension Delegate {@objc func chooseStrip(_ i:NSMenuItem){(i.representedObject as? String).flatMap(Strip.Style.init).map{strip.style=$0}}}

struct BarVisual:View {
    @ObservedObject var s:Strip
    @ObservedObject var v:Visual
    @ObservedObject var tints=Tints.shared
    let cover:String?,on:Bool
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.colorScheme) private var side
    /// Left to right, each as strong as the words over it allow.
    private var colors:[NSColor] {
        let dark=side == .dark,shades=dark ? Look.shared.paint.dark:Look.shared.paint.light,bar=Tints.barColor(cover.flatMap{tints.found[$0]},dark)
        var c:[RGB]=[]
        if !s.plain,let image=cover.flatMap({Cover.cache.object(forKey:$0 as NSString)}) {c=coverColors(image).map{RGB(Double($0.x),Double($0.y),Double($0.z))}}
        else {
            NSAppearance(named:dark ? .darkAqua:.aqua)!.performAsCurrentDrawingAppearance{
                for n in [Look.shared.tone.fill.ns,Look.shared.tone.over.ns] {if let k=n.usingColorSpace(.sRGB) {c.append(RGB(k.redComponent,k.greenComponent,k.blueComponent))}}
            }
        }
        if !dark {c=c.map{$0*0.8}}   // pale colours do not show on white
        return c.map{nsColor($0,Strip.share($0,bar,shades))}
    }
    var body:some View {
        if s.style != .off && !still && !v.open {StripPicture(s:s,style:s.style,rate:s.rate,on:on,colors:colors).accessibilityHidden(true).allowsHitTesting(false)}
    }
}
private struct StripPicture:NSViewRepresentable {
    let s:Strip,style:Strip.Style,rate:Float,on:Bool,colors:[NSColor]
    func makeNSView(context:Context)->StripStage {StripStage(s)}
    func updateNSView(_ v:StripStage,context:Context){v.set(style,rate,on,colors)}
    static func dismantleNSView(_ v:StripStage,coordinator:()){v.end()}
}
/// Colours left to right, cut out in the shape of the sound.
final class StripStage:NSView {
    private let s:Strip,paint=CAGradientLayer(),shape=CAShapeLayer()
    private var style=Strip.Style.spectrum,rate:Float=30,on=false,link:CADisplayLink?,last=0.0,ear:Sound?,meter=Meter(),watch=Set<AnyCancellable>()
    private lazy var levels=Levels()
    private(set) var drawn=0
    private(set) static weak var shown:StripStage?   // for the tests
    init(_ s:Strip){
        self.s=s;super.init(frame:.zero);wantsLayer=true
        paint.startPoint=CGPoint(x:0,y:0.5);paint.endPoint=CGPoint(x:1,y:0.5);paint.mask=shape;layer!.addSublayer(paint)
        for l in [paint,shape] {l.actions=["path":NSNull(),"bounds":NSNull(),"position":NSNull(),"colors":NSNull(),"lineWidth":NSNull(),"fillColor":NSNull(),"strokeColor":NSNull(),"hidden":NSNull()]}
        setAccessibilityElement(false);Self.shown=self
    }
    required init?(coder:NSCoder){fatalError()}
    override var isFlipped:Bool {false}
    override func hitTest(_ p:NSPoint)->NSView? {nil}
    override func viewDidMoveToWindow(){
        super.viewDidMoveToWindow();link?.invalidate();link=nil;watch=[]
        guard window != nil else{run();return}
        let l=displayLink(target:self,selector:#selector(tick));l.isPaused=true;l.add(to:.main,forMode:.common);link=l
        let n=NotificationCenter.default
        for name in [NSWindow.didChangeOcclusionStateNotification,NSWindow.didMiniaturizeNotification,NSWindow.didDeminiaturizeNotification] {n.publisher(for:name).sink{[weak self] _ in self?.run()}.store(in:&watch)}
        NSWorkspace.shared.notificationCenter.publisher(for:NSWorkspace.accessibilityDisplayOptionsDidChangeNotification).sink{[weak self] _ in self?.run()}.store(in:&watch)
        run()
    }
    override func layout(){super.layout();paint.frame=bounds;shape.frame=bounds}
    func set(_ style:Strip.Style,_ rate:Float,_ on:Bool,_ colors:[NSColor]){
        self.style=style;self.rate=rate;self.on=on
        paint.colors=(colors.count==1 ? colors+colors:colors).map(\.cgColor)
        let line=style == .wave;shape.fillColor=line ? nil:.black;shape.strokeColor=line ? .black:nil;shape.lineWidth=line ? 2:0
        run()
    }
    var running:Bool {link.map{!$0.isPaused} ?? false}
    /// Starts or stops everything that costs something.
    private func run(){
        let go=on && style != .off && !s.calm() && s.allowed && window.map(s.seen)==true
        if go && ear==nil {ear=s.listen()}
        if Self.shown === self {ear?.strip=go}   // not one that is being replaced
        link?.preferredFrameRateRange=CAFrameRateRange(minimum:min(30,rate),maximum:rate,preferred:rate)
        link?.isPaused = !go
        if !go {ear=nil;last=0;meter=Meter();shape.path=nil}   // a picture that stands still would be a pattern behind the words
    }
    func end(){on=false;run();link?.invalidate();link=nil;watch=[]}
    deinit{link?.invalidate()}
    @objc private func tick(_ l:CADisplayLink){
        guard let ear else{return}
        let dt=last==0 ? 1/Double(rate):min(0.1,l.timestamp-last);last=l.timestamp
        let x=ear.strip && ear.state == .on && ear.hearing ? levels.newest(ear.tone,lift:ear.lift):nil
        if x==nil && shape.path==nil {return}   // nothing to hear yet
        meter.step(dt,x,ear.route.rate,levels);drawn+=1
        shape.path=Self.outline(style,meter.numbers,bounds.size)
    }
    static func outline(_ style:Strip.Style,_ n:[Float],_ size:CGSize)->CGPath {
        let p=CGMutablePath(),w=size.width,h=size.height
        if style == .wave {
            for i in 0..<128 {
                let at=CGPoint(x:w*CGFloat(i)/127,y:h/2+CGFloat(max(-1,min(1,n[85+i])))*(h/2-3))
                if i==0 {p.move(to:at)} else {p.addLine(to:at)}
            }
        }else{
            let step=w/64
            for i in 0..<64 {let tall=CGFloat(n[21+i])*(h-6);if tall>0.5 {p.addRect(CGRect(x:CGFloat(i)*step+1,y:0,width:max(1,step-3),height:tall))}}
        }
        return p
    }
}
