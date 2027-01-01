import SwiftUI
import AppKit
import Combine
import Metal
import QuartzCore

// The visualizer that fills the window, drawn by the GPU. V opens it. Goes with Sound.swift: the same `extras` line in ui.sh leaves both out.
//
// Styles    the built-in ones and the listener's own text files, in one small language: a function that gives each point its colour.
// Brush     checks, compiles and draws a style. Nothing of it exists until the visualizer is first opened, or after it is closed.
// Meter     turns the newest sound into the numbers a style sees.
// Visual    which style, when to draw, what to tell the listener. Draws only while it can be seen and music plays.

// MARK: styles

struct Style:Equatable {
    let id:String,name:String,text:String,file:Bool
    static let calm="Calm"
    static let builtIn:[Style]=[
        ("Bars","""
        float3 style(float2 p, Song s) {
            float wide = s.size.x / s.size.y, x = (p.x / wide * 0.5 + 0.5) * 56, k = floor(x), y = p.y + 0.42;
            float high = s.level((k + 0.5) / 56) * 1.25 + 0.012, soft = 3 / s.size.y;
            float bar = smoothstep(0.42, 0.36, abs(x - k - 0.5));
            float up = bar * smoothstep(high + soft, high, y) * step(0, y);
            float under = bar * smoothstep(high + soft, high, -y) * step(y, 0) * exp(y * 7) * 0.35;
            float3 c = s.tint(k / 56 * 0.7 + y * 0.3);
            float air = exp(-abs(y - high) * 5) * s.level(p.x / wide * 0.5 + 0.5) * 0.22;
            return c * (up * (0.55 + 0.6 * y / high) + under + air) + s.a * 0.05 * (1 - abs(p.y));
        }
        """),
        ("Ribbons","""
        float3 style(float2 p, Song s) {
            float3 sum = s.c * 0.03;
            float wide = s.size.x / s.size.y, edge = 1 - pow(abs(p.x) / wide, 3);
            for (int i = 0; i < 7; i++) {
                float k = i / 6.0;
                float y = sin(p.x * (1.1 + k) + s.flow * (0.7 + k * 0.5) + k * 5) * (0.16 + 0.3 * s.mid);
                y += s.wave(fract(p.x / wide * 0.25 + 0.5 + k * 0.1)) * (0.25 + 0.3 * k) + (k - 0.5) * 0.35;
                float far = abs(p.y - y * edge), thick = 0.004 + 0.012 * s.level(k * 0.8);
                sum += s.tint(k) * (thick / (far + thick) + exp(-far * 9) * 0.16);
            }
            return (sum * sum * 0.9 + sum * 0.15) * (0.25 + 0.75 * edge);
        }
        """),
        ("Halo","""
        float3 style(float2 p, Song s) {
            float r = length(p), a = abs(atan2(p.x, -p.y)) / 3.14159;
            float v = s.level(a), ring = 0.42 + 0.05 * s.bass, far = ring + 0.015 + v * 0.42;
            float ray = smoothstep(0.75, 0.35, abs(fract(a * 72) - 0.5) * 2) * smoothstep(far + 0.01, far, r) * step(ring, r);
            float line = 0.006 / (abs(r - ring) + 0.006);
            float3 c = s.tint(a * 0.6 + (r - ring));
            float inside = smoothstep(ring, 0, r) * (0.1 + 0.35 * s.bass) * (0.6 + 0.4 * noise(p * 4 + s.flow));
            return c * (ray + line) + s.b * inside + c * exp(-max(0.0, r - ring) * 4) * (0.08 + 0.25 * s.loud);
        }
        """),
        ("Tunnel","""
        float3 style(float2 p, Song s) {
            p += 0.16 * float2(sin(s.flow * 0.31), cos(s.flow * 0.23));
            float r = length(p) + 0.001, a = atan2(p.y, p.x) / 6.28318 + 0.5 + 0.03 * sin(s.flow * 0.4 + 1 / r);
            float deep = 0.55 / r + s.flow * 1.6, side = a * 24, ring = floor(deep * 2);
            float lit = s.level(fract(floor(side) / 24 * 2)) * (0.35 + 0.9 * hash(float2(floor(side), ring)));
            float2 cell = abs(float2(fract(side), fract(deep * 2)) - 0.5);
            float tile = smoothstep(0.5, 0.36, max(cell.x, cell.y));
            float fog = smoothstep(0.02, 0.7, r);
            return s.tint(fract(ring * 0.13) ) * tile * (0.06 + lit * 1.3) * fog + s.a * exp(-r * 7) * (0.25 + s.bass);
        }
        """),
        ("Ink","""
        float3 style(float2 p, Song s) {
            float2 q = p * 1.3 + float2(0, s.flow * 0.12);
            float2 w = float2(clouds(q + s.flow * 0.07), clouds(q + float2(5.2, 1.3) - s.flow * 0.05));
            float n = clouds(q + w * (2.2 + s.bass * 0.8));
            float3 c = mix(s.a, s.b, smoothstep(0.2, 0.75, w.x));
            c = mix(c, s.c, smoothstep(0.45, 0.85, w.y));
            float vein = smoothstep(0.09, 0.0, abs(n - 0.5)) * (0.25 + s.high);
            return c * smoothstep(0.22, 0.85, n) * (0.65 + 0.7 * s.loud) + c * vein * 0.6;
        }
        """),
        ("Stars","""
        float3 style(float2 p, Song s) {
            float3 sum = mix(s.a, s.b, p.y * 0.5 + 0.5) * clouds(p * 1.5 + s.time * 0.02) * (0.08 + 0.2 * s.bass);
            p = turn(p, s.flow * 0.05);
            for (int i = 0; i < 6; i++) {
                float deep = fract(i / 6.0 + s.flow * 0.09), size = mix(14.0, 0.8, deep);
                float2 q = p * size + i * 17.3, cell = floor(q), at = fract(q) - 0.5;
                float n = hash(cell + i), big = 0.03 + 0.09 * s.level(n);
                at += (float2(hash(cell + 3.1), hash(cell + 7.7)) - 0.5) * 0.6;
                float glow = big / (length(at) + 0.02);
                sum += s.tint(n) * glow * glow * step(0.45, n) * smoothstep(0, 0.3, deep) * smoothstep(1, 0.8, deep);
            }
            return sum;
        }
        """),
        ("Hills","""
        float3 style(float2 p, Song s) {
            // From the front hill to the back one: most of the picture is covered after a few.
            float3 c = 0; float open = 1;
            for (int i = 8; i >= 0 && open > 0.002; i--) {
                float k = i / 8.0, foot = mix(0.18, -0.85, k);
                if (p.y > foot + 0.56) { continue; }   // higher than this hill can get
                float x = p.x * mix(2.4, 0.8, k) + i * 3.7 + s.flow * mix(0.05, 0.3, k);
                float at = noise(float2(x * 0.5, i)) * 0.85;
                float v = (s.level(at) + s.level(at + 0.05) + s.level(at + 0.1) + s.level(at + 0.15)) * 0.3;
                float y = foot + (noise(float2(x * 1.6, i * 5)) - 0.3) * (0.18 + 0.5 * v);
                float3 land = mix(s.tint(k) * 0.55, float3(0.01), k * 0.85);
                float rim = smoothstep(0.02, 0, abs(p.y - y)) * (0.3 + v);
                float here = smoothstep(0.004, -0.004, p.y - y);
                c += open * here * (land + s.tint(k) * rim * 0.7); open *= 1 - here;
            }
            float sun = length(p - float2(0, 0.32));
            float3 sky = mix(s.a * 0.5, s.c * 0.12, smoothstep(-0.3, 1, p.y));
            return c + open * (sky + s.b * (smoothstep(0.3 + 0.03 * s.bass, 0.29, sun) * (0.6 + 0.3 * p.y) + exp(-sun * 3) * 0.3));
        }
        """),
        ("Cells","""
        float3 style(float2 p, Song s) {
            float2 q = p * 3.2 + float2(s.flow * 0.15, 0), cell = floor(q), at = fract(q);
            float near = 9, next = 9, id = 0;
            for (int i = 0; i < 9; i++) {
                float2 o = float2(i % 3 - 1, i / 3 - 1), k = cell + o;
                float2 seed = float2(hash(k), hash(k + 9.2));
                float far = length(o + 0.5 + 0.42 * sin(s.flow * 0.6 + 6.28 * seed) - at);
                if (far < near) { next = near; near = far; id = seed.x; } else if (far < next) { next = far; }
            }
            float v = s.level(id * 0.9), wall = smoothstep(0.02, 0.09, next - near);
            return s.tint(id) * (wall * (0.08 + v * 1.1) * (1.1 - near) + (1 - wall) * (0.05 + 0.5 * s.high));
        }
        """),
        ("Mirrors","""
        float3 style(float2 p, Song s) {
            float r = length(p), a = atan2(p.y, p.x) + s.flow * 0.08, slice = 6.28318 / 10;
            a = abs(fract(a / slice) - 0.5) * slice;
            float2 q = float2(cos(a), sin(a)) * r;
            float n = clouds(q * 2.6 - float2(s.flow * 0.28, 0));
            float lines = abs(sin((q.x * 7 + n * 5 - s.flow) * 1.6));
            float v = s.level(saturate(r * 0.7)), web = pow(1 - lines, 3);
            return s.tint(n + r * 0.35) * (web * (0.25 + 1.5 * v) + n * n * 0.35 * (0.4 + s.bass)) * smoothstep(2.1, 0.2, r);
        }
        """),
        ("Lights","""
        float3 style(float2 p, Song s) {
            float2 q = p * 11, cell = floor(q), at = fract(q) - 0.5;
            float wide = 11 * s.size.x / s.size.y, x = abs(cell.x + 0.5) / wide;
            float lit = smoothstep(-0.12, 0.05, s.level(x) * 1.1 - abs(cell.y + 0.5) / 11);
            float blink = 0.75 + 0.25 * sin(s.time * 1.5 + hash(cell) * 40);
            float dot = smoothstep(0.36, 0.3, length(at)), halo = exp(-length(at) * 5);
            return s.tint(x + abs(p.y) * 0.4) * (dot * (0.05 + lit * blink) + halo * lit * 0.35);
        }
        """),
        (calm,"""
        // Slow colour, no beat, no flashes. It does not listen to the music.
        float3 style(float2 p, Song s) {
            float t = s.time * 0.035;
            float n = noise(p * 0.55 + float2(t, -t * 0.7)), m = noise(p * 0.4 + float2(-t * 0.6, t) + 7);
            return mix(mix(s.a, s.b, smoothstep(0.2, 0.8, n)), s.c, m * 0.45) * (0.2 + 0.24 * m);
        }
        """)].map{Style(id:$0.0,name:$0.0,text:$0.1,file:false)}
    /// Written into the folder when the listener first opens it.
    static let example="""
    // A style for the Faster Spotify visualizer. Copy this file, change it, save: the visualizer picks it up at once.
    // `style` gives the colour of one point. p is 0,0 in the middle, y goes from -1 (bottom) to 1 (top).
    // 1,1,1 is white. The language is Metal, with a few limits: at most 3 `for` loops of 64 turns, no `while`, no # lines.
    //
    // s.time, s.flow    seconds; flow runs faster when the music is louder
    // s.bass, s.mid, s.high, s.loud    0 to 1
    // s.beat            jumps to 1 on a beat, then fades. Large bright areas that follow it will flash.
    // s.level(x)        how loud it is at x: 0 low notes, 1 high notes
    // s.wave(x)         the sound itself, -1 to 1, for x from 0 to 1
    // s.a, s.b, s.c     colours from the cover; s.tint(x) goes from a to c
    // s.size            the picture in pixels
    // hash(p), noise(p), clouds(p)    random numbers from 0 to 1: rough, smooth, cloudy
    // turn(p, angle)    turns a point around the middle

    float3 style(float2 p, Song s) {
        float r = length(turn(p, s.flow * 0.2));
        float ring = abs(sin(r * 9 - s.flow * 2)) * s.level(r * 0.6);
        return s.tint(r) * (0.05 + ring);
    }

    """
}
struct StyleError:Error,Equatable {let why:String}

// MARK: drawing

final class Brush {
    static let most=16_384, turns=64
    static let head="""
    #include <metal_stdlib>
    using namespace metal;
    struct Data { float4 a, b, c; float2 size; float time, flow, bass, mid, high, loud, beat; float level[64]; float wave[128]; };
    struct Song {
        constant Data &d;
        float3 a, b, c; float2 size; float time, flow, bass, mid, high, loud, beat;
        float level(float x) const { x = clamp(x, 0.0, 1.0) * 63; int i = min(int(x), 62); return mix(d.level[i], d.level[i + 1], x - i); }
        float wave(float x) const { x = clamp(x, 0.0, 1.0) * 127; int i = min(int(x), 126); return mix(d.wave[i], d.wave[i + 1], x - i); }
        float3 tint(float x) const { x = clamp(x, 0.0, 1.0) * 2; return x < 1 ? mix(a, b, x) : mix(b, c, x - 1); }
    };
    static float hash(float2 p) { float3 q = fract(float3(p.xyx) * 0.1031); q += dot(q, q.yzx + 33.33); return fract((q.x + q.y) * q.z); }
    static float noise(float2 p) {
        float2 i = floor(p), f = fract(p); f = f * f * (3 - 2 * f);
        return mix(mix(hash(i), hash(i + float2(1, 0)), f.x), mix(hash(i + float2(0, 1)), hash(i + float2(1, 1)), f.x), f.y);
    }
    static float clouds(float2 p) {
        float sum = 0, part = 0.53;
        for (int i = 0; i < 4; i++) { sum += part * noise(p); p = float2(p.x * 1.6 - p.y * 1.2, p.x * 1.2 + p.y * 1.6) + 11.7; part *= 0.5; }
        return sum;
    }
    static float2 turn(float2 p, float angle) { float c = cos(angle), s = sin(angle); return float2(p.x * c - p.y * s, p.x * s + p.y * c); }

    """
    // One triangle that covers the picture. A little noise in the last step hides banding in dark colours.
    static let tail="""

    #line 1 "app"
    struct Corner_ { float4 at [[position]]; };
    vertex Corner_ corner_(uint i [[vertex_id]]) { return { float4(i == 1 ? 3 : -1, i == 2 ? 3 : -1, 0, 1) }; }
    fragment float4 paint_(Corner_ o [[stage_in]], constant Data &d [[buffer(0)]]) {
        float2 p = (o.at.xy * 2 - d.size) / d.size.y;
        Song s = { d, d.a.rgb, d.b.rgb, d.c.rgb, d.size, d.time, d.flow, d.bass, d.mid, d.high, d.loud, d.beat };
        float3 c = clamp(style(float2(p.x, -p.y), s), 0.0, 1.0);
        return float4(c + (hash(o.at.xy + fract(d.time) * 61) - 0.5) / 255, 1);
    }
    """
    /// Everything a style may not do is caught here, before the compiler or the GPU sees it: it can only turn numbers into a colour, and it must end.
    /// Gives back the text to compile, with a counter added to every loop.
    static func check(_ text:String) throws(StyleError)->String {
        func bad(_ why:String,_ line:Int?=nil) throws(StyleError)->Never {throw StyleError(why:(line.map{"line \($0): "} ?? "")+why)}
        guard text.utf8.count<=most else{try bad("the file is over 16 KB")}
        guard text.unicodeScalars.allSatisfy({$0.isASCII || !$0.properties.isPatternSyntax}) else{try bad("only plain characters outside comments")}
        // Comments become spaces; line numbers stay.
        var c=Array(text.replacingOccurrences(of:"\r\n",with:"\n").replacingOccurrences(of:"\r",with:"\n")),i=0
        while i+1<c.count {
            if c[i]=="/" && c[i+1]=="/" {while i<c.count && c[i] != "\n" {c[i]=" ";i+=1}}
            else if c[i]=="/" && c[i+1]=="*" {
                c[i]=" ";c[i+1]=" ";i+=2
                while i+1<c.count && !(c[i]=="*" && c[i+1]=="/") {if c[i] != "\n" {c[i]=" "};i+=1}
                guard i+1<c.count else{try bad("a comment has no end")}
                c[i]=" ";c[i+1]=" ";i+=2
            }else{i+=1}
        }
        func line(_ at:Int)->Int {1+c[..<min(at,c.count)].filter{$0=="\n"}.count}
        let banned:Set<String>=["while","do","goto","asm","template","typename","using","namespace","operator","kernel","vertex","fragment","device","constant","thread","threadgroup","threadgroup_imageblock","ray_data","object_data",
            "reinterpret_cast","sampler","discard_fragment","visible","intersection","stitchable","os_log","metal","simd","struct","class","union","new","delete","decltype","auto"]
        var loops=[Int](),words=[(word:String,at:Int)](),made=[(word:String,at:Int,end:Int)](),braces=0,parens=0,before:Character=" ",now:(word:String,at:Int)?;i=0
        while i<c.count {
            if c[i].isLetter || c[i]=="_" {
                let from=i;while i<c.count && (c[i].isLetter || c[i].isNumber || c[i]=="_") {i+=1}
                let word=String(c[from..<i])
                if word.hasPrefix("_") || word.hasSuffix("_") || banned.contains(word) || ["texture","atomic","depth2d","depthcube"].contains(where:word.hasPrefix) {try bad("“\(word)” can’t be used in a style",line(from))}
                if word=="for" {loops.append(from)}
                words.append((word,from));before="a"
            }else{
                let two=i+1<c.count ? String(c[i...(i+1)]):""
                if ["#","\\","\"","'","@","$","`"].contains(c[i]) || !c[i].isASCII || ["[[","<:","%:","??","->","::"].contains(two) {try bad("“\(two.isEmpty || !["[[","<:","%:","??","->","::"].contains(two) ? String(c[i]):two)” can’t be used in a style",line(i))}
                // Which functions there are, and where each ends.
                switch c[i] {
                case "(":if braces==0 && parens==0 {now=before=="a" ? words.last:nil};parens+=1
                case ")":parens-=1
                case "{":
                    if braces==0 {guard let f=now,before==")",parens==0 else{try bad("a { that belongs to no function",line(i))};made.append((f.word,f.at,c.count))}
                    braces+=1
                case "[":   // reading or writing outside an array has no guard on the GPU
                    var end=i+1;while end<c.count && c[end] != "]" {end+=1}
                    let inside=String(c[(i+1)..<min(end,c.count)]).trimmingCharacters(in:.whitespaces)
                    if inside.isEmpty || !inside.allSatisfy({$0.isASCII && $0.isNumber}) {try bad("[ ] needs a plain number",line(i))}
                case "}":braces-=1;if braces==0,!made.isEmpty {made[made.count-1].end=i;now=nil}
                case ";":if braces==0 {now=nil}
                default:break
                }
                if !c[i].isWhitespace {before=c[i]}
                i+=1
            }
        }
        // The GPU has no way out of a function that calls itself, so each may only use those above it.
        for w in words {
            if let f=made.first(where:{f in f.word==w.word && w.at<=f.end && !made.contains{$0.at==w.at}}) {try bad("“\(f.word)” calls itself, or is used above where it is written",line(w.at))}
        }
        guard made.contains(where:{$0.word=="style"}) else{try bad("there is no function called style")}
        guard loops.count<=3 else{try bad("more than 3 loops",line(loops[3]))}
        for (k,at) in loops.enumerated().reversed() {   // from the end, so earlier positions stay right
            var open=at+3;while open<c.count && c[open].isWhitespace {open+=1}
            guard open<c.count,c[open]=="(" else{try bad("“for” needs a ( )",line(at))}
            var deep=0,end=open,cuts=[Int]()
            while end<c.count {
                if c[end]=="(" {deep+=1} else if c[end]==")" {deep-=1;if deep==0 {break}} else if c[end]==";" && deep==1 {cuts.append(end)}
                end+=1
            }
            guard end<c.count,cuts.count==2 else{try bad("“for” needs three parts in its ( )",line(at))}
            let test=String(c[(cuts[0]+1)..<cuts[1]]),turn="turn\(k)_"
            c.replaceSubrange((cuts[0]+1)..<cuts[1],with:Array("(\(turn)++<\(turns))&&(\(test.allSatisfy(\.isWhitespace) ? "true":test))"))
            c.replaceSubrange(at..<at,with:Array("for(int \(turn)=0;\(turn)<1;\(turn)=\(turns*2)) "))
        }
        return String(c)
    }
    let device:MTLDevice,queue:MTLCommandQueue
    private var paint:MTLRenderPipelineState?
    private(set) var spent=0.0   // GPU seconds of the last picture
    init?(){
        guard let d=MTLCreateSystemDefaultDevice(),let q=d.makeCommandQueue() else{return nil}
        device=d;queue=q
    }
    var ready:Bool {paint != nil}
    /// Compiles off the main thread. For the listener's own styles it also draws a few small pictures first, to see that the GPU can do it and how fast.
    func load(_ s:Style,_ done:@escaping (StyleError?)->Void){
        let say={(e:StyleError?) in DispatchQueue.main.async{done(e)}}
        let text:String
        do throws(StyleError) {text=try s.file ? Self.check(s.text):s.text} catch {say(error);return}
        device.makeLibrary(source:Self.head+"#line 1 \"style\"\n"+text+Self.tail,options:nil){[weak self] lib,err in
            guard let self else{return}
            guard let lib else{say(Self.explain(err));return}
            let d=MTLRenderPipelineDescriptor()
            d.vertexFunction=lib.makeFunction(name:"corner_");d.fragmentFunction=lib.makeFunction(name:"paint_");d.colorAttachments[0].pixelFormat = .bgra8Unorm
            self.device.makeRenderPipelineState(descriptor:d){[weak self] made,err in
                guard let self,let made else{say(Self.explain(err));return}
                let use={DispatchQueue.main.async{self.paint=made;self.spent=0;done(nil)}}
                guard s.file else{use();return}
                self.tried=0
                self.tryOut(made,[(1,1),(4,4),(16,9),(64,36),(256,144)]){ok,time in
                    // 40 ms for a million pixels is what a small, coarse picture can still bear
                    guard ok else{say(StyleError(why:"the graphics processor could not draw it"));return}
                    guard time*1e6/(256*144)<0.04 else{say(StyleError(why:"it is too slow to draw"));return}
                    use()
                }
            }
        }
    }
    private(set) var tried=0   // pixels of the largest trial picture
    /// From one pixel up. What would take long at the next size is never sent there: a long picture can lock up the graphics of the whole Mac.
    private func tryOut(_ p:MTLRenderPipelineState,_ sizes:[(Int,Int)],_ done:@escaping (Bool,Double)->Void){
        guard let (w,h)=sizes.first,let t=target(w,h),let c=queue.makeCommandBuffer() else{done(false,0);return}
        var numbers=Meter().numbers;numbers[12]=Float(w);numbers[13]=Float(h)
        encode(c,p,t,numbers)
        tried=max(tried,w*h)
        c.addCompletedHandler{[weak self] c in
            guard c.status == .completed,let self else{
                let e=c.error as NSError?   // macOS stopped it for taking too long, or for having done so before
                let slow=e?.domain==MTLCommandBufferErrorDomain && [MTLCommandBufferError.Code.timeout.rawValue,MTLCommandBufferError.Code.accessRevoked.rawValue].contains(UInt(e!.code))
                done(slow,slow ? .infinity:0);return
            }
            let time=c.gpuEndTime-c.gpuStartTime
            guard sizes.count>1 else{done(true,time);return}
            let next=sizes[1],guess=time*Double(next.0*next.1)/Double(w*h)
            if guess>0.05 {done(true,.infinity)} else {self.tryOut(p,Array(sizes.dropFirst()),done)}
        }
        c.commit()
    }
    /// The compiler's first complaint, in one line.
    private static func explain(_ e:Error?)->StyleError {
        let all=(e?.localizedDescription ?? "").split(separator:"\n").map(String.init)
        guard let one=all.first(where:{$0.contains("error:")}) else{return StyleError(why:"it could not be compiled")}
        let said=one.components(separatedBy:"error:").last!.trimmingCharacters(in:.whitespaces),line=one.firstMatch(of:#/style:(\d+)/#).map{"line \($0.1): "} ?? ""
        return StyleError(why:line+said.replacing(#/turn\d_/#,with:"for"))
    }
    func target(_ w:Int,_ h:Int,read:Bool=false)->MTLTexture? {
        let d=MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.bgra8Unorm,width:w,height:h,mipmapped:false)
        d.usage = .renderTarget;d.storageMode=read ? .shared:.private;return device.makeTexture(descriptor:d)
    }
    private func encode(_ c:MTLCommandBuffer,_ p:MTLRenderPipelineState,_ t:MTLTexture,_ numbers:[Float]){
        let d=MTLRenderPassDescriptor();d.colorAttachments[0].texture=t;d.colorAttachments[0].loadAction = .dontCare;d.colorAttachments[0].storeAction = .store
        guard let e=c.makeRenderCommandEncoder(descriptor:d) else{return}
        e.setRenderPipelineState(p);e.setFragmentBytes(numbers,length:numbers.count*4,index:0)
        e.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:3);e.endEncoding()
    }
    /// One picture. `done` is told on the main thread whether the GPU managed.
    func draw(_ numbers:[Float],_ t:MTLTexture,show:MTLDrawable?=nil,_ done:@escaping (Bool)->Void){
        guard let paint,let c=queue.makeCommandBuffer() else{return}
        var n=numbers;n[12]=Float(t.width);n[13]=Float(t.height)
        encode(c,paint,t,n)
        if let show {c.present(show)}
        c.addCompletedHandler{[weak self] c in
            let ok=c.status == .completed,time=c.gpuEndTime-c.gpuStartTime
            DispatchQueue.main.async{self?.spent=time;done(ok)}
        }
        c.commit()
    }
}

// MARK: the numbers a style sees

/// Same order as `Data` in the shader: three colours, size, time, flow, bass, mid, high, loud, beat, 64 levels, 128 points of the wave.
struct Meter {
    private(set) var numbers=[Float](repeating:0,count:216)
    private var goal=[Float](repeating:0,count:12),usual:Float=0,since=9.0
    static let quiet:[SIMD3<Float>]=[SIMD3(0.12,0.84,0.38),SIMD3(0.10,0.55,0.85),SIMD3(0.65,0.95,0.75)]
    init(){paint(Self.quiet,now:true)}
    mutating func paint(_ colors:[SIMD3<Float>],now:Bool=false){
        for (i,c) in colors.prefix(3).enumerated() {goal[i*4]=c.x;goal[i*4+1]=c.y;goal[i*4+2]=c.z}
        if now {for i in 0..<12 {numbers[i]=goal[i]}}
    }
    /// `x`: the newest 2048 samples at full level, or nil when nothing is heard.
    mutating func step(_ dt:Double,_ x:[Float]?,_ rate:Double,_ levels:Levels){
        let t=Float(dt),bands=x.map{levels.measure($0,rate,64)} ?? [Float](repeating:0,count:64)
        for i in 0..<12 {numbers[i]+=(goal[i]-numbers[i])*min(1,t*2.5)}
        for i in 0..<64 {let old=numbers[21+i],v=bands[i];numbers[21+i]=v>old ? old+(v-old)*(1-exp(-t*32)):max(v,old-t*1.3)}
        func mean(_ r:Range<Int>)->Float {r.reduce(Float(0)){$0+numbers[21+$1]}/Float(r.count)}
        let hit=bands[0..<12].reduce(0,+)/12
        since+=dt
        // At most two beats a second, well under the three flashes a second that can be dangerous.
        if hit>usual+0.1 && hit>0.35 && since>0.5 {numbers[20]=1;since=0} else {numbers[20]*=exp(-t*5)}
        usual+=(hit-usual)*min(1,t*3)
        numbers[16]=mean(0..<12);numbers[17]=mean(20..<42);numbers[18]=mean(44..<64);numbers[19]=mean(0..<64)
        numbers[14]+=t;numbers[15]+=t*(0.25+1.1*numbers[19])
        guard let x else{for i in 85..<213 {numbers[i]*=1-min(1,t*8)};return}
        // Start where the wave crosses zero upwards, so it stands still instead of jittering.
        let from=(1..<1024).first{x[$0-1]<=0 && x[$0]>0} ?? 0
        for i in 0..<128 {let k=from+i*8;numbers[85+i]=(x[k]+x[k+2]+x[k+4]+x[k+6])/4}
    }
}
/// Up to three colours that stand out in a cover, brightened so they glow on black.
func coverColors(_ image:NSImage)->[SIMD3<Float>] {
    var px=[UInt8](repeating:0,count:24*24*4)
    guard let cg=image.cgImage(forProposedRect:nil,context:nil,hints:nil),
          let c=CGContext(data:&px,width:24,height:24,bitsPerComponent:8,bytesPerRow:96,space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else{return Meter.quiet}
    c.interpolationQuality = .medium;c.draw(cg,in:CGRect(x:0,y:0,width:24,height:24))
    var bins=[(weight:CGFloat,sat:CGFloat)](repeating:(0,0),count:24),light:CGFloat=0
    for i in 0..<576 {
        let k=NSColor(srgbRed:CGFloat(px[i*4])/255,green:CGFloat(px[i*4+1])/255,blue:CGFloat(px[i*4+2])/255,alpha:1),s=k.saturationComponent,v=k.brightnessComponent
        light+=v/576
        if s>0.18 && v>0.12 {let b=Int(k.hueComponent*24)%24,w=s*v;bins[b].weight+=w;bins[b].sat+=s*w}
    }
    func color(_ hue:CGFloat,_ s:CGFloat,_ v:CGFloat)->SIMD3<Float> {let k=NSColor(colorSpace:.sRGB,hue:hue,saturation:s,brightness:v,alpha:1);return SIMD3(Float(k.redComponent),Float(k.greenComponent),Float(k.blueComponent))}
    var picks=[(hue:CGFloat,sat:CGFloat)]()
    while picks.count<3,let best=bins.indices.max(by:{bins[$0].weight<bins[$1].weight}),bins[best].weight>4 {
        picks.append(((CGFloat(best)+0.5)/24,min(0.9,max(0.45,bins[best].sat/bins[best].weight))))
        for o in -2...2 {bins[(best+o+24)%24].weight=0}
    }
    guard let first=picks.first else{let v=0.55+0.4*light;return [color(0.6,0.06,v),color(0.6,0.16,v*0.7),color(0.1,0.05,1)]}   // black and white
    while picks.count<3 {picks.append(((first.hue+(picks.count==1 ? 0.07:0.93)).truncatingRemainder(dividingBy:1),first.sat*0.7))}
    return zip(picks,[0.9,0.85,1.0]).map{color($0.hue,$0.sat,$1)}
}

// MARK: which style, and when

final class Visual:NSObject,ObservableObject {
    /// Another engine: a style without text, and the view that draws it. It draws only while `going`, and may read the sound from `ear`.
    struct Other {
        let style:Style,view:(Visual)->AnyView
        var bar:(Visual)->AnyView={_ in AnyView(EmptyView())}   // its own controls, above the ones every style has
        var open:(Visual)->Void={_ in},going:(Bool)->Void={_ in},close:()->Void={}   // open may come more than once
        var key:(NSEvent,Bool)->Bool={_,_ in false}             // asked first, and whether a text field of its own has the focus. True: dealt with
        var needs:()->Bool={false},watch:AnyPublisher<Void,Never>=Empty().eraseToAnyPublisher()   // it has something to ask or to say first, and when that may have changed
        var busy:()->Bool={false}                               // something is being read or chosen, so the controls stay
    }
    #if MILK
    static var others=Milk.others   // looked up when the visualizer first opens
    #else
    static var others=[Other]()
    #endif
    var other:Other? {Self.others.first{$0.style.id==style.id}}
    @Published private(set) var open=false
    @Published private(set) var styles=Style.builtIn
    @Published private(set) var style:Style {didSet{if oldValue.id != style.id {Self.others.first{$0.style.id==oldValue.id}?.close()}}}
    @Published private(set) var error=""
    @Published private(set) var bar=true        // title and controls are shown
    @Published private(set) var asking=false    // the question before the first real style
    @Published private(set) var still=false     // Reduce Motion
    @Published var words=false                  // full-screen lyrics lie over it and have the controls, see FullLyrics.swift
    var asks:Bool {asking || other?.needs()==true}
    let p:Player
    var defaults:UserDefaults   // the tests put their own here
    var folder=hidden ? FileManager.default.temporaryDirectory.appendingPathComponent("styles-\(getpid())"):player.folder.appendingPathComponent("styles")
    var window:()->NSWindow?={delegate.w}
    lazy var seen:()->Bool={[weak self] in hidden || self?.window().map{$0.isVisible && !$0.isMiniaturized && $0.occlusionState.contains(.visible)} ?? false}
    var calmly={NSWorkspace.shared.accessibilityDisplayShouldReduceMotion}
    var spoken={NSWorkspace.shared.isVoiceOverEnabled}
    var rest=3.0                                // seconds without the mouse before the controls fade
    var listen:()->Sound={Sound.made}
    private(set) var brush:Brush?,meter=Meter(),drawn=0,shown=""   // `shown`: the style the brush holds
    private lazy var levels=Levels()
    private(set) weak var stage:Stage?
    private(set) var times=0
    private(set) var ear:Sound?
    @Published private(set) var going=false     // something is to be drawn now
    private var watch=Set<AnyCancellable>(),fading:DispatchWorkItem?,ask=0,filled=false,typed=false,folderWatch:DispatchSourceFileSystemObject?
    init(_ p:Player,_ defaults:UserDefaults = .standard){
        self.p=p;self.defaults=defaults
        style=Style.builtIn[0]
        super.init()
    }
    var agreed:Bool {defaults.bool(forKey:"visualOK")}
    private var calm:Style {styles.first{$0.id==Style.calm}!}
    var hears:Bool {style.id != Style.calm}

    // MARK: opening and closing
    func toggle(){open ? close():show()}
    func show(){
        guard !open,p.ready else{return}
        error="";still=calmly();brush=Brush();meter=Meter();drawn=0;shown=""
        reload()
        let last=styles.first{$0.id==defaults.string(forKey:"visualStyle")} ?? styles[0]
        asking = !agreed && !still && last.id != Style.calm
        style=still || asking ? calm:last
        times+=1;open=true;p.turned={[weak self] in self?.close()}
        if let w=window() {typed=w.firstResponder is NSTextView;w.makeFirstResponder(nil)}
        for x in [p.$playing.map{_ in}.eraseToAnyPublisher(),p.$now.map{_ in}.eraseToAnyPublisher()] {x.receive(on:DispatchQueue.main).sink{[weak self] in self?.update()}.store(in:&watch)}
        p.$ready.sink{[weak self] in if !$0 {self?.close()}}.store(in:&watch)
        let n=NotificationCenter.default
        for name in [NSWindow.didChangeOcclusionStateNotification,NSWindow.didMiniaturizeNotification,NSWindow.didDeminiaturizeNotification] {n.publisher(for:name).sink{[weak self] _ in self?.update()}.store(in:&watch)}
        n.publisher(for:NSApplication.didBecomeActiveNotification).sink{[weak self] _ in self?.reload()}.store(in:&watch)
        NSWorkspace.shared.notificationCenter.publisher(for:NSWorkspace.accessibilityDisplayOptionsDidChangeNotification).sink{[weak self] _ in self?.motion()}.store(in:&watch)
        if brush==nil {error="This Mac’s graphics can’t draw the visualizer."}
        load();wake()
        AccessibilityNotification.Announcement(tr("Visualizer")+", "+style.shown).post()
    }
    func close(){
        guard open else{return}
        open=false;p.turned=nil;asking=false;fading?.cancel();fading=nil;ask+=1
        folderWatch?.cancel();folderWatch=nil
        update();other?.close();ear=nil
        stage?.empty();watch=[];brush=nil;meter=Meter();shown="";stage=nil;buttons(true)
        if filled,let w=window(),w.styleMask.contains(.fullScreen) {w.toggleFullScreen(nil)}   // only if we made it so
        filled=false
        if typed {NotificationCenter.default.post(name:Notification.Name("FocusNeedle"),object:nil)}
    }
    /// Whoever closes last leaves full screen.
    func handOver()->Bool {defer{filled=false};return filled}
    func fill(){
        guard let w=window(),!hidden else{return}
        filled = !w.styleMask.contains(.fullScreen);w.toggleFullScreen(nil)
    }
    /// Reduce Motion was switched while open.
    func motion(){
        still=calmly()
        if still {asking=false;if style.id != Style.calm {style=calm;error="";load()}}
        update()
    }

    // MARK: choosing
    func agree(_ yes:Bool){
        asking=false
        if yes {defaults.set(true,forKey:"visualOK");pick(styles.first{$0.id==defaults.string(forKey:"visualStyle") && $0.id != Style.calm} ?? styles[0])}
        else {pick(calm)}
        wake()
    }
    func pick(_ s:Style){
        if s.id != Style.calm {
            if still {error="Reduce Motion is on, so only Calm is shown.";wake();return}
            if !agreed {asking=true;wake();return}
        }
        error="";style=s;defaults.set(s.id,forKey:"visualStyle");load();wake()
        AccessibilityNotification.Announcement(s.shown).post()
    }
    func step(_ by:Int){
        guard !asking else{return}
        let i=styles.firstIndex{$0.id==style.id} ?? 0
        pick(styles[(i+by+styles.count)%styles.count])
    }
    private func load(){
        ask+=1;let mine=ask,s=style
        if let other {other.open(self);shown=s.id;update();return}
        brush?.load(s){[weak self] err in
            guard let self,mine==self.ask,self.open else{return}
            if let err {self.fail(s,err.why);return}
            self.shown=s.id;self.stage?.fresh();self.update()
        }
        update()
    }
    /// A style that does not work leaves the calm one on the screen, and says why.
    private func fail(_ s:Style,_ why:String){
        style=calm;load();error=(s.file ? s.id:s.shown)+": "+why;wake()
        AccessibilityNotification.Announcement(error).post()
    }

    // MARK: the listener's own styles
    static func read(_ folder:URL)->[Style] {
        let keys:Set<URLResourceKey>=[.isRegularFileKey,.fileSizeKey]
        let files=(try? FileManager.default.contentsOfDirectory(at:folder,includingPropertiesForKeys:Array(keys),options:.skipsHiddenFiles)) ?? []
        return files.filter{["txt","metal"].contains($0.pathExtension.lowercased())}.sorted{$0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending}.prefix(100).compactMap{f in
            guard let v=try? f.resourceValues(forKeys:keys),v.isRegularFile==true else{return nil}
            // Too large or not text: still listed, so choosing it can say what is wrong.
            let text=(v.fileSize ?? .max)<=Brush.most ? (try? String(contentsOf:f,encoding:.utf8)) ?? "":String(repeating:" ",count:Brush.most+1)
            return Style(id:f.lastPathComponent,name:f.deletingPathExtension().lastPathComponent,text:text,file:true)
        }
    }
    func reload(){
        let new=Style.builtIn+Self.others.map(\.style)+Self.read(folder)
        if new != styles {styles=new}
        if folderWatch==nil {
            let fd=Darwin.open(folder.path,O_EVTONLY)
            if fd>=0 {
                let s=DispatchSource.makeFileSystemObjectSource(fileDescriptor:fd,eventMask:[.write,.rename,.delete],queue:.main)
                s.setEventHandler{[weak self] in self?.reload()};s.setCancelHandler{Darwin.close(fd)};s.resume();folderWatch=s
            }
        }
        guard open else{return}
        // The file that failed may be mended now; the one on the screen may have changed.
        if let was=styles.first(where:{$0.file && error.hasPrefix($0.id+": ")}) {if was != failed {failed=was;pick(was)}}
        else if let now=styles.first(where:{$0.id==style.id}) {if now != style {style=now;load()}}
        else {style=calm;load()}
    }
    private var failed:Style?
    func openFolder(){
        try? FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        let one=folder.appendingPathComponent("Example.txt")
        if !FileManager.default.fileExists(atPath:one.path) {try? Style.example.write(to:one,atomically:true,encoding:.utf8)}
        reload();if !hidden {NSWorkspace.shared.open(folder)}
    }

    // MARK: controls that fade
    /// The mouse moved or a key was pressed.
    func wake(){
        if !bar {bar=true;buttons(true)}
        fading?.cancel()
        let w=DispatchWorkItem{[weak self] in self?.doze()}
        fading=w;DispatchQueue.main.asyncAfter(deadline:.now()+rest,execute:w)
    }
    private func doze(){
        guard open,p.playing,!asking,!spoken(),other?.busy() != true else{return}   // `update` starts the wait again when music plays
        bar=false;buttons(false)
        if !hidden && window()?.isKeyWindow==true {NSCursor.setHiddenUntilMouseMoves(true)}
    }
    private func buttons(_ on:Bool){   // close, minimize and zoom fade too
        guard let b=window()?.standardWindowButton(.closeButton)?.superview else{return}
        NSAnimationContext.runAnimationGroup{$0.duration=still ? 0:0.35;b.animator().alphaValue=on ? 1:0}
    }
    /// Keys while it is open. True: dealt with.
    func key(_ e:NSEvent)->Bool {
        guard open else{return false}
        if let text=window()?.firstResponder as? NSTextView,let other,!e.modifierFlags.contains(.command) {   // its search field: nothing typed there is a shortcut
            wake()
            if text.hasMarkedText() || !other.key(e,true) {text.keyDown(with:e)}
            return true
        }
        if !asking,other?.key(e,false)==true {wake();return true}
        let f=e.modifierFlags.intersection([.command,.option,.control,.shift]),c=e.charactersIgnoringModifiers?.lowercased() ?? ""
        if f.contains(.command) {
            if f == .command,["k","l","1","2","3","4","5","[","]"].contains(c) || f==[.command,.option] && c=="u" {close()}   // these show something behind it
            return false
        }
        if e.keyCode==53 {if !e.isARepeat {close()};return true}
        guard f.subtracting(.shift).isEmpty else{return false}
        let control=NSApp.isFullKeyboardAccessEnabled && window().map{$0.firstResponder !== $0} ?? false
        wake()
        switch e.keyCode {
        case 123,124:if f.isEmpty {if !e.isARepeat {step(e.keyCode==123 ? -1:1)};return true};return false
        case 125,126:return true
        case 36,76:
            if control {return false}
            if asking && !e.isARepeat {agree(true)}
            return true   // or Return would play the song selected behind it
        case 49:
            if control {return false}
            if !e.isARepeat {p.toggle()}
            return true
        default:
            if c=="v" {if !e.isARepeat {close()};return true}
            if ["q","l","/"].contains(c) {close()}
            return false
        }
    }

    // MARK: drawing
    var running:Bool {open && brush != nil && seen() && p.playing}
    func attach(_ s:Stage){stage=s;s.fresh();update()}
    /// Starts or stops everything that costs something. Safe to call at any time.
    func update(){
        let on=running
        if on != going {
            going=on
            if on {wake()} else if open && !bar {bar=true;buttons(true)}
        }
        stage?.run(on,most:hears ? 60:30);other?.going(on)
        let hear=on && hears && !shown.isEmpty   // also while the next style loads, or the sound would drop out at each change
        if hear && ear==nil {let s=listen();ear=s;s.objectWillChange.receive(on:DispatchQueue.main).sink{[weak self] in self?.objectWillChange.send()}.store(in:&watch)}
        ear?.big=hear
    }
    /// One picture's worth of time has passed.
    func advance(_ dt:Double)->[Float] {
        var x:[Float]?
        if let s=ear,s.big,s.state == .on,s.hearing {x=levels.newest(s.tone,lift:s.lift)}
        meter.step(min(dt,0.1),x,ear?.route.rate ?? 48000,levels)
        drawn+=1;return meter.numbers
    }
    func broke(){guard open,shown==style.id,style.id != Style.calm else{return};fail(style,"the graphics processor could not draw it")}
    func tint(_ image:NSImage){meter.paint(coverColors(image));stage?.fresh()}
    var note:String {
        if !error.isEmpty {return error}
        if still {return "Reduce Motion is on, so only Calm is shown."}
        guard hears else{return ""}
        return ear?.note ?? ""
    }
}
extension Style {var shown:String {file ? name:tr(name)}}   // your own styles keep their names. What is wrong in a style stays English, like the language it is written in
let visual=Visual(player)   // made when the window is; holds nothing until it is opened
extension Delegate {@objc func toggleVisual(){if !repeating {visual.toggle()}}}

/// The picture itself: a layer the GPU draws into, in step with the screen it is on.
final class Stage:NSView {
    private let v:Visual,metal=CAMetalLayer()
    private var link:CADisplayLink?,last=0.0,stale=false,on=false,busy=0
    private(set) var share=1.0   // of the pixels; less when the GPU can't keep up
    static let most=3_700_000.0  // more pixels than this add nothing to soft shapes
    init(_ v:Visual){
        self.v=v;super.init(frame:.zero)
        wantsLayer=true;layerContentsRedrawPolicy = .never
        metal.pixelFormat = .bgra8Unorm;metal.framebufferOnly=true;metal.maximumDrawableCount=2;metal.isOpaque=true
        metal.colorspace=CGColorSpace(name:CGColorSpace.sRGB);metal.device=v.brush?.device
        metal.actions=["contents":NSNull(),"bounds":NSNull(),"position":NSNull()]
        setAccessibilityElement(false)
    }
    required init?(coder:NSCoder){fatalError()}
    override func makeBackingLayer()->CALayer {metal}
    override func viewDidMoveToWindow(){
        super.viewDidMoveToWindow();link?.invalidate();link=nil
        guard window != nil else{return}
        let l=displayLink(target:self,selector:#selector(tick));l.isPaused=true;l.add(to:.main,forMode:.common);link=l
        size();v.attach(self)
    }
    override func setFrameSize(_ s:NSSize){super.setFrameSize(s);size()}
    override func viewDidChangeBackingProperties(){super.viewDidChangeBackingProperties();size()}
    private func size(){
        let k=window?.backingScaleFactor ?? 2,w=bounds.width*k,h=bounds.height*k
        guard w>=1,h>=1 else{return}
        let scale=sqrt(min(1,Self.most/(w*h))*share),new=CGSize(width:max(1,(w*scale).rounded()),height:max(1,(h*scale).rounded()))
        if metal.drawableSize != new {metal.drawableSize=new;fresh()}
    }
    /// Closing: gives the pictures back now, instead of when macOS gets to it.
    func empty(){
        link?.invalidate();link=nil;metal.drawableSize=CGSize(width:1,height:1);metal.contents=nil;metal.device=nil
        if let c=v.brush?.queue.makeCommandBuffer() {c.commit()}
        CATransaction.flush()
    }
    func run(_ on:Bool,most:Float){
        self.on=on;if !on {last=0}
        link?.preferredFrameRateRange=CAFrameRateRange(minimum:min(30,most),maximum:most,preferred:most)   // a slower screen sets its own pace
        link?.isPaused = !(on || stale && v.seen())
    }
    /// Something changed: draw at least one picture, also while paused.
    func fresh(){stale=true;if v.seen() {link?.isPaused=false}}
    var ticking:Bool {link.map{!$0.isPaused} ?? false}
    @objc private func tick(_ l:CADisplayLink){
        guard v.seen(),busy<2 else{return}
        guard let b=v.brush,b.ready,let d=metal.nextDrawable() else{return}
        let dt=last==0 ? 1/60:l.timestamp-last;last=l.timestamp
        busy+=1
        b.draw(v.advance(on ? dt:0),d.texture,show:d){[weak self] ok in
            guard let self else{return}
            self.busy-=1
            if !ok {self.v.broke();return}
            // Leaves room for the rest of the screen: over 8 ms, draw fewer pixels.
            if self.on && b.spent>0.008 && self.share>0.1 {self.slow+=1;if self.slow>20 {self.slow=0;self.share*=0.7;self.size()}} else {self.slow=0}
        }
        if stale {stale=false;if !on {l.isPaused=true}}
    }
    private var slow=0
    override func updateTrackingAreas(){
        super.updateTrackingAreas();trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect:.zero,options:[.mouseMoved,.activeInKeyWindow,.inVisibleRect],owner:self))
    }
    override func mouseMoved(with e:NSEvent){v.wake()}
    override func mouseDown(with e:NSEvent){v.wake();if e.clickCount==2 {v.fill()}}
    deinit{link?.invalidate()}
}
private struct StageView:NSViewRepresentable {
    let v:Visual
    func makeNSView(context:Context)->Stage {Stage(v)}
    func updateNSView(_ s:Stage,context:Context){}
}

// MARK: over the window

/// Lies over the whole window while open. What is behind it is neither drawn nor read out.
struct VisualCover:ViewModifier {
    @ObservedObject var v:Visual
    func body(content:Content)->some View {
        content.opacity(v.open ? 0:1).allowsHitTesting(!v.open)   // fully clear also hides it from VoiceOver; accessibilityHidden(false) would add a nameless element
            .overlay{if v.open {VisualView(v:v,p:v.p).ignoresSafeArea().id(v.times)}}   // a new one each time, also when closed and opened at once
    }
}
struct VisualView:View {
    @ObservedObject var v:Visual
    @ObservedObject var p:Player
    private func round(_ name:String,_ label:String,_ size:CGFloat=15,_ act:@escaping ()->Void)->some View {stageButton(name,label,size,act)}
    private var chooser:some View {
        HStack(spacing:0){
            round("chevron.left","Previous style  ←"){v.step(-1)}
            Menu{
                Picker("Style",selection:Binding(get:{v.style.id},set:{id in v.styles.first{$0.id==id}.map(v.pick)})){
                    ForEach(v.styles.filter{!$0.file},id:\.id){Text($0.shown).tag($0.id)}
                    if v.styles.contains(where:\.file) {Divider();ForEach(v.styles.filter(\.file),id:\.id){Text($0.name).tag($0.id)}}
                }.pickerStyle(.inline).labelsHidden()
                Divider()
                Button("Open Styles Folder"){v.openFolder()}
            }label:{Text(v.style.shown).font(.system(size:14,weight:.semibold)).lineLimit(1).frame(width:96)}
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).accessibilityLabel("Style").accessibilityValue(v.style.shown)
            round("chevron.right","Next style  →"){v.step(1)}
        }
    }
    private var controls:some View {
        VStack(alignment:.leading,spacing:12){
            if !v.note.isEmpty {Text(tr(v.note)).font(Face.second).padding(.horizontal,12).padding(.vertical,8).background(.black.opacity(0.6),in:RoundedRectangle(cornerRadius:8)).frame(maxWidth:560,alignment:.leading).fixedSize(horizontal:false,vertical:true)}
            v.other?.bar(v)
            ZStack{
                HStack(spacing:12){
                    if let song=p.now {
                        Cover(song:song,size:56,radius:6){v.tint($0)}
                        VStack(alignment:.leading,spacing:3){
                            Text(song.title).font(Face.section)
                            Text(song.artist).font(Face.second).opacity(0.75)
                        }.lineLimit(1).frame(maxWidth:230,alignment:.leading).accessibilityElement(children:.combine)
                    }
                    Spacer()
                    VStack(alignment:.trailing,spacing:0){
                        chooser
                        Text(v.still || !v.hears ? "No flashes":"Styles can flash").font(Face.small).opacity(0.75).padding(.trailing,8)
                    }
                    round("arrow.up.left.and.arrow.down.right","Full screen"){v.fill()}
                    round("xmark","Close visualizer  Esc"){v.close()}
                }
                HStack(spacing:14){
                    round("backward.end.fill","Previous"){p.send("previous")}
                    round(p.playing ? "pause.fill":"play.fill",p.playing ? "Pause":"Play",22){p.toggle()}
                    round("forward.end.fill","Next"){p.send("next")}
                }
            }
        }.padding(.horizontal,24).padding(.bottom,20).padding(.top,70)
        .background{LinearGradient(colors:[.clear,.black.opacity(0.72)],startPoint:.top,endPoint:.bottom)}
    }
    private var question:some View {
        VStack(alignment:.leading,spacing:14){
            Text("Before you start").font(.system(size:20,weight:.bold))
            Text("Styles can flash. If flashing light is a problem for you, stay with Calm.")
            Text("They move with the player’s sound on this Mac, which Spotify’s rules may not allow. Nothing is recorded or sent. macOS asks for permission once.").opacity(0.75)
            HStack(spacing:12){
                Button{v.agree(true)}label:{Text("Show all styles").fontWeight(.semibold).foregroundStyle(Ink.onAccent).padding(.horizontal,16).padding(.vertical,8).background(Ink.accent,in:Capsule())}
                Button{v.agree(false)}label:{Text("Stay with Calm").fontWeight(.semibold).padding(.horizontal,16).padding(.vertical,8).background(.white.opacity(0.14),in:Capsule())}
            }.buttonStyle(.plain).padding(.top,4)
        }.font(.system(size:14)).fixedSize(horizontal:false,vertical:true).padding(24).frame(width:420).background(Ink.panel,in:RoundedRectangle(cornerRadius:12))
        .accessibilityAddTraits(.isModal)
    }
    var body:some View {
        ZStack(alignment:.bottom){
            Color.black
            if let other=v.other {other.view(v).id(v.style.id)} else {StageView(v:v)}
            controls.opacity(v.bar && (!v.words || v.asks) ? 1:0).allowsHitTesting(v.bar && !v.asking && (!v.words || v.asks)).animation(v.still ? nil:.easeOut(duration:0.35),value:v.bar)
            if v.asking {question.frame(maxWidth:.infinity,maxHeight:.infinity).background(.black.opacity(0.35))}
        }.foregroundStyle(.white).environment(\.colorScheme,.dark)   // a dark stage in light mode too
    }
}
