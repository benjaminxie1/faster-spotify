import AppKit
import SwiftUI
import CoreAudio
import Darwin

/// Stands in for Core Audio. Plays made-up sound through the real callback code, only when told to, and to nobody.
final class FakeSound:SoundPort {
    var changed:(()->Void)?
    var supported=true,wiring=Wiring(),known:Set<pid_t>=[7],failOpen=0,failStart=0,stuck=false,other=false
    var signal:(Int)->Float={sin(Float($0)*0.05)*0.5}
    var log=[String](),running=false,muted=false,out=[Float](),at=0
    var rate:Double {get{wiring.rate} set{wiring.rate=newValue}}
    /// The player's own volume, and the loudest thing the listener heard, through us or directly.
    var volume=70,loudest:Float=0
    private var tone:UnsafeMutablePointer<Tone>?
    func open(_ pid:pid_t,muted:Bool,_ tone:UnsafeMutablePointer<Tone>,_ done:@escaping (Result<Wiring,SoundError>)->Void){
        self.tone=tone;self.muted=muted
        let r:Result<Wiring,SoundError>
        if !known.contains(pid) {r = .failure(.notYet)} else if muted && other {other=false;r = .failure(.moved)} else if failOpen>0 {failOpen-=1;r = .failure(.failed("tap",-1))} else {r = .success(wiring);log.append("open \(pid)"+(muted ? " muted":""))}
        DispatchQueue.main.async{done(r)}
    }
    func start(_ done:@escaping (SoundError?)->Void){
        let bad=failStart>0;if bad {failStart-=1} else {running=true}
        DispatchQueue.main.async{done(bad ? .failed("start",-2):nil)}
    }
    func close(){if running {log.append("close")};running=false}
    func play(_ seconds:Double){
        let own=Float(Sound.loudness(volume))
        if !running || !muted {for i in 0..<Int(seconds*rate) {loudest=max(loudest,abs(signal(at+i))*own)}}
        guard running,!stuck else{return}
        let n=512,b=Buffers([2],[2],n)
        for _ in 0..<Int(seconds*rate/Double(n)) {
            for i in 0..<n {let v=signal(at+i)*own;b.input[0][i*2]=v;b.input[0][i*2+1]=v}
            at+=n;b.render(tone!)
            out.append(contentsOf:(0..<n).map{b.output[0][$0*2]});if muted {loudest=max(loudest,out.suffix(n).map(abs).max()!)}
        }
        if out.count>200000 {out.removeFirst(out.count-200000)}
    }
}
/// Buffer lists of any shape, in plain memory.
final class Buffers {
    let ins:UnsafeMutableAudioBufferListPointer,outs:UnsafeMutableAudioBufferListPointer
    var input=[UnsafeMutablePointer<Float>](),output=[UnsafeMutablePointer<Float>]()
    init(_ i:[Int],_ o:[Int],_ n:Int,_ outFrames:Int?=nil){
        ins=AudioBufferList.allocate(maximumBuffers:i.count);outs=AudioBufferList.allocate(maximumBuffers:o.count)
        func fill(_ l:UnsafeMutableAudioBufferListPointer,_ c:[Int],_ n:Int,_ v:Float)->[UnsafeMutablePointer<Float>] {
            c.enumerated().map{k,ch in
                let p=UnsafeMutablePointer<Float>.allocate(capacity:n*ch);p.initialize(repeating:v,count:n*ch)
                l[k]=AudioBuffer(mNumberChannels:UInt32(ch),mDataByteSize:UInt32(n*ch*4),mData:p);return p
            }
        }
        input=fill(ins,i,n,0);output=fill(outs,o,outFrames ?? n,9)   // 9: whatever was in the buffer must be gone
    }
    func render(_ t:UnsafeMutablePointer<Tone>){t.pointee.render(ins.unsafePointer,outs.unsafeMutablePointer)}
    deinit{for p in input+output {p.deallocate()};free(ins.unsafeMutablePointer);free(outs.unsafeMutablePointer)}
}
/// Runs a signal through the callback code in blocks and returns the left channel.
private func run(_ t:UnsafeMutablePointer<Tone>,_ x:[Float],block:Int=512,_ each:(Int)->Void={_ in})->[Float] {
    var y=[Float]();y.reserveCapacity(x.count)
    let b=Buffers([2],[2],block)
    for s in stride(from:0,to:x.count-block+1,by:block) {
        each(s)
        for i in 0..<block {b.input[0][i*2]=x[s+i];b.input[0][i*2+1]=x[s+i]}
        b.render(t)
        for i in 0..<block {y.append(b.output[0][i*2])}
    }
    return y
}
private func wave(_ f:Double,_ i:Int,_ rate:Double)->Double {sin(2 * .pi*f*Double(i)/rate)}
private func sine(_ f:Double,_ n:Int,_ rate:Double,_ a:Double=1)->[Float] {(0..<n).map{Float(a*wave(f,$0,rate))}}
private func loudness(_ x:ArraySlice<Float>)->Double {10*log10(x.reduce(0.0){$0+Double($1)*Double($1)}/Double(x.count))}
/// --sound-test: all of the equalizer's arithmetic and decisions, on made-up buffers. Never touches Core Audio, plays nothing.
func runSoundTest()->Never {
    setbuf(stdout,nil)
    var bad=0
    func check(_ ok:Bool,_ what:String,_ got:@autoclosure ()->Any=""){print(ok ? "ok  ":"FAIL",what,ok ? "":got());if !ok {bad+=1}}
    var seed=UInt64(42);func random()->Double {seed=seed &* 6364136223846793005 &+ 1442695040888963407;return Double(seed>>33)/Double(UInt64(1)<<31)}
    let t=Tone.make(),wires=Wiring(),flat=Bands.presets[0].gains,bass=Bands.presets[1].gains

    // What each slider says is what comes out
    var sets=Bands.presets.map{$0.gains}+[(0..<10).map{$0%2==0 ? 12:-12},[Double](repeating:12,count:10),[Double](repeating:-12,count:10)]
    for k in 0..<10 {sets.append((0..<10).map{$0==k ? 12:0})}
    for _ in 0..<12 {sets.append((0..<10).map{_ in (random()*48).rounded()/2-12})}
    var worst=0.0,place=""
    for rate in [44100.0,48000,96000] {
        for g in rate==48000 ? sets:Array(sets.prefix(6)) {
            let c=Bands.design(g,rate),pre=20*log10(c[50])
            for k in 0..<10 {
                t.pointee.reset(c,wires,shape:true)
                let n=Int(rate*0.6),x=sine(Bands.hertz[k],n,rate,0.1),y=run(t,x),part=Int(rate*0.32)   // whole cycles of every band
                let off=abs(loudness(y[(y.count-part)...])-loudness(x[..<part])-pre-g[k])
                if off>worst {worst=off;place="\(Bands.names[k]) at \(Int(rate)), \(g)"}
            }
        }
    }
    print(String(format:"     worst band is off by %.3f dB",worst));check(worst<1,"every band measures what its slider says, within 1 dB",place)
    let low=Bands.design([Double](repeating:12,count:10),16000);check(low.allSatisfy{$0.isFinite} && low[45..<50]==[1,0,0,0,0] && abs(Bands.response(low[...],1000,16000)-12)<1,"bands a slow device cannot play are left alone")

    // Flat changes nothing
    t.pointee.reset(Bands.design(flat,48000),wires,shape:true)
    let tune=sine(440,48000,48000,0.9),same=run(t,tune)
    check((3000..<40000).allSatisfy{same[$0]==tune[$0-64]},"flat is bit for bit the same, 64 samples later")

    // Never above full scale
    var top:Float=0,byLimiter=0.0
    for g in sets {
        let c=Bands.design(g,48000)
        for kind in 0..<4 {
            t.pointee.reset(c,wires,shape:true)
            let f=30*pow(500,random())
            let x:[Float]=(0..<24000).map{i in
                switch kind {
                case 0:return Float(random()*2-1)
                case 1:return wave(f,i,48000)>0 ? 1:-1
                case 2:return i%4800<2400 ? (random()>0.5 ? 1:-1):0
                default:return Float(wave(f,i,48000))
                }
            }
            top=max(top,run(t,x).map(abs).max()!)
        }
    }
    let missed=t.pointee.clipped.load(ordering:.relaxed);check(top<=0.999 && missed==0,"noise, square waves, bursts and tones at full scale never clip","\(top), \(missed) samples cut")
    let most=[Double](repeating:12,count:10);top=0
    for block in 0..<20 {   // straight from flat to every band at the top, in the middle of the loudest sound there is
        t.pointee.reset(Bands.design(flat,48000),wires,shape:true);let f=25*pow(600,Double(block)/19)
        top=max(top,run(t,(0..<24000).map{block%2==0 ? (wave(f,$0,48000)>0 ? 1:-1):Float(random()>0.5 ? 1:-1)}){if $0==8192 {t.pointee.send(Bands.design(most,48000))}}.map(abs).max()!)
    }
    check(top<=0.999 && t.pointee.clipped.load(ordering:.relaxed)==0,"every band at maximum stays under the limiter's ceiling",top)
    var over = -99.0
    for g in sets+[most] {let c=Bands.design(g,48000),down=20*log10(c[50]);for k in 0..<400 {over=max(over,down+Bands.response(c[...],20*pow(1000,Double(k)/399),48000))}}
    check(over<0.05,"no setting makes any tone louder than with the equalizer off",over)
    for rate in [44100.0,96000] {   // fade-in
        t.pointee.reset(Bands.design(flat,rate),Wiring(rate:rate),shape:true);let y=run(t,[Float](repeating:0.5,count:Int(rate*0.2)),block:256),n=Int(rate*0.05)
        check(abs(y[n/2]-0.25)<0.01 && y[n*9/10]<0.46 && y[64+n+9]==0.5 && (65..<y.count).allSatisfy{y[$0]>=y[$0-1]},"fades in over 50 ms at \(Int(rate))",y[n/2])
    }
    let boosted=Bands.design(bass,48000)
    for k in 0..<10 {
        t.pointee.reset(boosted,wires,shape:true)
        let x=sine(Bands.hertz[k],48000,48000),y=run(t,x);byLimiter=max(byLimiter,abs(loudness(y[20000...])-loudness(x[20000..<y.count])-20*log10(boosted[50])-bass[k]))
    }
    check(byLimiter<0.1,"and full-scale tones get there by headroom, not by the limiter",byLimiter)

    // Changing presets while a low tone plays: a click would show as sharp edges, far above what the tone itself has
    func edge(_ y:ArraySlice<Float>)->Double {let a=y.map(Double.init);return (3..<a.count).map{abs(a[$0]-3*a[$0-1]+3*a[$0-2]-a[$0-3])}.max()!}
    let hum=sine(100,96256,48000,0.5),steps=[24064:1,25088:3,40448:2,40960:0,60416:1]   // two of them in the middle of a glide
    t.pointee.reset(Bands.design(flat,48000),wires,shape:true)
    let glided=run(t,hum){s in if let k=steps[s] {t.pointee.send(Bands.design(Bands.presets[k].gains,48000))}}
    t.pointee.reset(Bands.design(flat,48000),wires,shape:true);let before=run(t,hum);t.pointee.reset(boosted,wires,shape:true);let after=run(t,hum)
    let e=edge(glided[4000...]),hard=edge(before[4000..<48128]+after[48128...])
    print(String(format:"     sharpest edge %.7f; a hard switch makes %.4f",e,hard));check(e<0.0001 && hard>0.001,"no click when the preset changes","\(e) \(hard)")
    let end=loudness(glided[81856...])-loudness(hum[81856...]),want=20*log10(boosted[50])+Bands.response(boosted[...],100,48000)
    check(abs(end-want)<0.05,"and it ends on the newest preset","\(end) \(want)")

    // Shapes of buffer lists: a microphone before the tap, one channel, separate channels, six channels, none
    func shape(_ i:[Int],_ o:[Int],_ w:Wiring=Wiring(),_ on:Bool=true,_ outFrames:Int?=nil,_ f:(Buffers)->Void={_ in})->Buffers {
        t.pointee.reset(Bands.design(flat,48000),w,shape:on);let b=Buffers(i,o,2048,outFrames)
        for (k,c) in i.enumerated() {for n in 0..<2048 {for ch in 0..<c {b.input[k][n*c+ch]=k<i.count-1 ? 0.9:ch%2==0 ? 0.5:0.25}}}
        f(b);b.render(t);b.render(t);return b   // twice: the first fades in
    }
    var b=shape([1,2],[2]);check(b.output[0][4000]==0.5 && b.output[0][4001]==0.25,"the tap is the last input, not a headset's microphone")
    b=shape([2],[1],Wiring(outR:nil));check(b.output[0][2000]==0.375,"one speaker gets both channels")
    b=shape([2],[1,1]);check(b.output[0][2000]==0.5 && b.output[1][2000]==0.25,"separate channels")
    b=shape([2],[6]);check(b.output[0][12000]==0.5 && b.output[0][12001]==0.25 && b.output[0][12002]==0,"more speakers: the front two")
    b=shape([6],[6],Wiring(inL:2,inR:5,outL:2,outR:5)){for n in 0..<2048 {$0.input[0][n*6+2]=0.7;$0.input[0][n*6+5]=0.3}}
    check(b.output[0][12002]==0.7 && b.output[0][12005]==0.3 && b.output[0][12000]==0,"or whichever pair the device plays stereo on, at full level")
    b=shape([2],[2,2],Wiring(outL:1,outR:2));check(b.output[0][4001]==0.5 && b.output[1][4000]==0.25 && b.output[0][4000]==0,"also split over two streams")
    b=shape([1],[2]);check(b.output[0][4000]==0.5 && b.output[0][4001]==0.5,"a mono player on both sides")
    b=shape([2],[2],Wiring(),true,1000);check(b.output[0][1998]==0.5,"a shorter output is not overrun")
    b=shape([2],[2],Wiring(),false);check((0..<4096).allSatisfy{b.output[0][$0]==0} && t.pointee.loud.load(ordering:.relaxed)==4096,"listening only adds no sound")
    b=shape([2],[2]){$0.ins[0].mData=nil};check((0..<4096).allSatisfy{b.output[0][$0]==0},"no input is silence")

    typealias W=Wiring
    for (name,pair,streams,want) in [("built-in speakers",(0,1),[(0,2)],W(stream:0)),("24 outputs, music on 3 and 4",(2,3),[(0,24)],W(stream:0,inL:2,inR:3,outL:2,outR:3)),
        ("stereo pairs, music on the second",(2,3),[(0,2),(2,2)],W(stream:1,inL:0,inR:1,outL:2,outR:3)),("one stream a channel",(0,1),[(0,1),(1,1)],W(stream:nil)),
        ("one speaker",(0,1),[(0,1)],W(stream:nil,outR:nil)),("swapped",(1,0),[(0,2)],W(stream:0,inL:1,inR:0,outL:1,outR:0)),("nonsense pair",(7,8),[(0,2)],W(stream:0))] as [(String,(Int,Int),[(Int,Int)],Wiring)] {
        let got=Wiring.plan(48000,pair:pair,streams:streams.map{(first:$0.0,count:$0.1)});check(got==want,"tap: "+name,got)
    }

    // The callback's own cost. That it neither locks nor allocates is checked by the compiler (@_noLocks): the build fails otherwise.
    let work=Buffers([2],[2],512);for i in 0..<1024 {work.input[0][i]=Float(random()*2-1)}
    let custom=Bands.design(sets[4],48000)
    func cpu()->Double {Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID))/1e6}
    func cost(_ on:Bool)->Double {
        t.pointee.reset(custom,wires,shape:on);let t0=cpu()
        for i in 0..<5625 {if on && i%40==0 {t.pointee.send(custom)};work.render(t)}
        return (cpu()-t0)/60   // 60 s of sound; ms for each second
    }
    let busy=cost(true),idle=cost(false);print(String(format:"     equalizer %.2f ms of CPU for a second of sound, listening only %.3f ms",busy,idle));check(busy<10,"cheap")

    // Levels
    let l=Levels();var right=0
    for f in [60.0,200,1000,4000,12000] {
        let v=l.measure(sine(f,2048,48000,0.5),48000),at=v.indices.max{v[$0]<v[$1]}!,to=40*pow(400,(Double(at)+0.5)/24)
        if abs(log2(to/f))<0.45 {right+=1} else {print("     \(f) shows at \(to)")}
    }
    check(right==5,"a tone lights up its own bar");check(l.measure([Float](repeating:0,count:2048),48000).allSatisfy{$0==0},"silence lights none")
    let t1=cpu();for _ in 0..<300 {l.step(t,48000)};print(String(format:"     levels %.3f ms a picture",(cpu()-t1)/300))

    // Decisions
    let suite="local.benjaminx.Needle.soundtest.\(getpid())",d=UserDefaults(suiteName:suite)!
    let music:(Int)->Float={sin(Float($0)*0.05)*0.5},zeros:(Int)->Float={_ in 0}
    func settle(_ s:Double=0.03){RunLoop.main.run(until:Date()+s)}
    func make()->(Player,FakeSound,Sound) {
        d.removePersistentDomain(forName:suite)
        let p=Player(),f=FakeSound(),e=Engine(folder:FileManager.default.temporaryDirectory.appendingPathComponent(suite),defaults:d);p.soloist=e
        let s=Sound(p,f,d);p.mock=true;p.ready=true;s.pid={7};s.rest=0.05;s.linger=0.2;s.waits=[0.1,0.25]
        p.engine = .ready;p.playing=true;settle();return (p,f,s)
    }
    func beat(_ f:FakeSound,_ s:Sound,_ seconds:Double){for _ in 0..<Int(seconds*2) {f.play(0.5);s.check();settle(0.002)}}
    func start()->(Player,FakeSound,Sound) {let x=make();x.2.on=true;x.2.pick("Bass");settle();beat(x.1,x.2,1);settle();return x}
    var (p,f,s)=make();s.visible=true;settle()
    check(f.log.isEmpty && !s.ticking && !s.levels.running && s.state == .off,"off: nothing is opened and no timer runs")
    s.on=true;settle();check(f.log.isEmpty && !s.ticking,"on but flat: the same");s.on=false
    s.pick("Bass");settle();check(f.log.isEmpty,"a preset alone opens nothing")
    s.on=true;settle();check(f.log==["open 7"] && s.state == .checking,"first it only listens, with normal sound",f.log)
    f.signal=zeros;beat(f,s,3);check(s.state == .checking && !s.late,"waiting for an answer to macOS's question")
    beat(f,s,3);check(s.late && s.note.contains("normal sound") && !f.muted,"says that only silence arrives",s.note)
    beat(f,s,30);check(!f.running && s.note.contains("System Settings") && !s.ticking,"refused: gives up, sound stays normal, says where to allow it",s.note)
    f.signal=music;s.retry();settle();beat(f,s,1);settle();check(f.muted && f.running && s.state == .on && s.note.isEmpty,"allowed after all: takes over",f.log)
    beat(f,s,1);check(f.out.suffix(1000).contains{abs($0)>0.05},"and its sound comes out");let on=f.log.count
    s.pick("Treble");s.slide(3,5);settle();check(f.log.count==on && s.preset=="Custom","moving sliders reopens nothing")
    s.pick("Flat");settle(0.02);check(f.running,"flat: glides first");settle(0.2);check(!f.running && !s.ticking,"then lets go")
    s.pick("Custom");settle();beat(f,s,1);settle();check(s.gains[3]==5 && f.muted && f.running,"custom is remembered",s.gains)
    let again=Sound(p,FakeSound(),d);check(again.on && again.preset=="Custom" && again.gains==s.gains,"and after a restart")

    (p,f,s)=start();f.log=[]
    f.signal=zeros;beat(f,s,4);check(f.muted,"a short silence in the music changes nothing");beat(f,s,3);settle();check(f.running && !f.muted && s.late,"only zeros: back to normal sound, and says so","\(f.log) \(s.late)")
    f.signal=music;beat(f,s,2);settle();check(f.muted && !s.late,"and takes over again when sound returns",f.log)

    f.log=[];p.playing=false;settle(0.05);check(f.running,"a short pause keeps it open");p.playing=true;settle(0.3);check(f.running && f.log.isEmpty,"so playing on is seamless",f.log)
    f.signal=zeros;p.playing=false;settle(0.05);beat(f,s,8);p.playing=true;settle();s.check();check(!s.late && f.muted,"silence while paused does not count")
    p.playing=false;settle(0.4);check(!f.running && !s.ticking,"a long pause lets go")
    f.log=[];f.signal=music;p.playing=true;settle();check(f.log==["open 7 muted"],"playing again starts at the equalizer's level, not louder",f.log);beat(f,s,1);settle();check(f.running && f.muted,"and stays there")
    p.playing=false;settle(0.4);f.changed?();f.log=[];p.playing=true;settle();check(f.log==["open 7"],"other speakers during a long pause: normal sound first",f.log);beat(f,s,1);settle()
    p.playing=false;settle(0.4);f.other=true;f.log=[];p.playing=true;settle();check(f.log==["open 7"] && f.running && !f.muted,"other speakers just as it plays on: the same",f.log);beat(f,s,1);settle();check(f.muted,"then it takes over")
    f.log=[];f.rate=96000;f.changed?();settle(0.05)
    check(f.log==["close","open 7"] && !f.muted,"then opens for the new one, with normal sound first",f.log)
    beat(f,s,1);settle();check(f.muted,"and takes over once sound arrives");p.volume=100;f.volume=100;f.play(0.2)
    f.at=0;f.signal={Float(0.1*wave(62.5,$0,96000))};f.play(1)
    let gain=loudness(f.out.suffix(30720))+23.0103,plan=Bands.design(s.gains,96000);check(abs(gain-5-20*log10(plan[50]))<0.2,"with filters for the new rate",gain)
    f.log=[];f.signal=music;s.sleep(true);settle(0.05);check(!f.running,"sleep lets go");s.sleep(false);settle(0.02);check(!f.running,"waits a moment after waking");settle(0.1);beat(f,s,1);settle();check(f.running && f.muted,"then takes over again",f.log)
    f.log=[];p.engine = .failed("quit");p.playing=false;settle(0.3);check(!f.running,"the player quit: lets go")
    s.pid={8};p.engine = .ready;p.playing=true;settle();check(!f.running && s.state == .waiting,"a new player with no sound yet: waits")
    f.known=[8];s.check();settle();beat(f,s,1);settle();check(f.running && f.log.last=="open 8 muted","then follows the new process",f.log)
    s.pid={9};f.known=[9];s.check();settle(0.05);beat(f,s,1);settle();check(f.log.last=="open 9 muted","also when it changed unseen",f.log)
    p.thisMac=false;settle(0.3);check(!f.running && s.note.contains("this Mac"),"music on another device: nothing to do");p.thisMac=true;settle();check(f.running,"and back")
    f.stuck=true;beat(f,s,3);check(!f.running || !f.muted,"callbacks stop: normal sound");f.stuck=false;settle(0.4);beat(f,s,1);settle();check(f.running && f.muted,"and it recovers",f.log)
    s.on=false;settle(0.2);f.failOpen=2;s.on=true;settle(0.17);check(!f.running && f.failOpen==0,"two failures: tries again after 2 s",f.failOpen);settle(0.35);check(f.running,"and after 5 s")
    s.on=false;settle(0.2);f.failOpen=9;s.on=true;for _ in 0..<60 where s.note.isEmpty {settle(0.05)};check(!f.running && s.note.contains("tap -1") && !s.ticking && f.failOpen==6,"three: stops, says so, sound stays normal",s.note);f.failOpen=0
    s.retry();settle();check(f.running,"Try again works");s.on=false;settle(0.2);f.failStart=9;s.on=true;settle(0.6);check(!f.running && s.note.contains("start"),"a device that will not start",s.note)

    // Volume: always the player's own
    (p,f,s)=make();p.volume=30;f.volume=30;f.signal={Float(wave(1000,$0,48000))}
    s.on=true;s.pick("Bass");settle();f.loudest=0;f.play(0.2);let direct=f.loudest,cap=Float(Sound.loudness(30))*1.001;check(!f.muted && abs(direct-cap)<0.001,"listening: the player as it is")
    beat(f,s,1);settle();f.play(0.2);f.out=[];f.play(0.2);let through=20*log10(Double(f.out.map(abs).max()!/direct)),room=20*log10(Bands.design(bass,48000)[50])
    check(f.muted && abs(through-room)<0.2,"through us: the same, less the headroom",(through,room));check(f.loudest<=cap,"never louder",f.loudest)
    f.changed?();settle();f.play(0.2);beat(f,s,1);settle();f.play(0.2);f.close();f.play(0.2);check(f.loudest<=cap && f.volume==30,"nor when the route is rebuilt or dies",f.loudest)
    (p,f,s)=start();p.volume=0;f.volume=0;beat(f,s,8);check(f.muted && !s.late,"volume 0 is silent and no fault");p.volume=5;f.volume=5;s.style = .bars;s.visible=true;f.play(0.2);settle(0.15)
    check(s.levels.bars.max()!>0.3,"the picture does not shrink with the volume",s.levels.bars.max()!)

    // The same with the real Engine and Player on fake-soloist.py, which writes down every command it gets
    let temp=FileManager.default.temporaryDirectory.appendingPathComponent("sound-test-"+UUID().uuidString),home=URL(fileURLWithPath:FileManager.default.currentDirectoryPath)
    let script=[home,home.appendingPathComponent("mac"),home.appendingPathComponent("../../mac")].map{$0.appendingPathComponent("fake-soloist.py").standardizedFileURL}.first{FileManager.default.fileExists(atPath:$0.path)}
    if let script {
        d.removePersistentDomain(forName:suite);d.set(30,forKey:"volume");d.set(Date(),forKey:"soloistInstalled");d.set(true,forKey:"soloistKey")
        let app=Player(),e=Engine(folder:temp,defaults:d);e.cache=temp.appendingPathComponent("cache");e.binary=script;app.attach(e);app.soloist=e
        app.web=Web(folder:temp,defaults:d);app.transport={_ in};app.ready=true
        let f=FakeSound(),s=Sound(app,f,d);s.rest=0.05;s.linger=0.2;s.waits=[0.1,0.25];f.signal=music
        func wait(_ ok:()->Bool)->Bool {let end=Date()+8;while !ok() && Date()<end {settle(0.02)};return ok()}
        func lines()->[String] {((try? String(contentsOf:e.data.appendingPathComponent("log"),encoding:.utf8)) ?? "").split(separator:"\n").map(String.init)}
        func told()->[String] {lines().filter{$0.contains("set_volume")}.map{$0.components(separatedBy:"\"volume\": ").last!.filter(\.isNumber)}}
        func same(_ v:Int,_ sent:[String],_ what:String){
            app.volume = -1;e.command("get_state");let ok=wait{app.volume != -1};check(ok && app.volume==v && told()==sent,"player at \(v): "+what,(app.volume,told()))
        }
        func up()->Bool {if let id=e.pid {f.known=[id]};s.check();settle(0.05);beat(f,s,1);settle(0.05);return f.running && f.muted}
        app.startEngine();check(wait{app.engine == .ready},"a player starts",app.engine);app.send("track","abc");_=wait{app.playing}
        s.on=true;s.pick("Bass");check(up(),"the equalizer takes over",f.log);same(30,[],"start")
        app.changeVolume(45);_=wait{told()==["45"]};same(45,["45"],"our slider goes to the player")
        for v in [100,0,45] {e.command("set_volume",["volume":v]);settle(0.1)};let sent=["45","100","0","45"];_=wait{app.volume==45};same(45,sent,"a phone's changes too")
        f.rate=96000;f.changed?();settle(0.1);same(45,sent,"another device");check(up(),"and over again",f.log)
        f.failOpen=2;f.changed?();settle(0.6);same(45,sent,"retries");_=up();f.failOpen=9;f.changed?();settle(0.8);check(!f.running,"three failures: stops");same(45,sent,"given up")
        f.failOpen=0;f.signal=zeros;s.retry();settle(0.05);beat(f,s,36);check(!f.running && s.note.contains("System Settings"),"refused",s.note);same(45,sent,"permission refused")
        f.signal=music;s.retry();check(up(),"allowed");f.close();settle(0.1);same(45,sent,"the route killed under us")
        f.stuck=true;beat(f,s,3);f.stuck=false;settle(0.4);same(45,sent,"callbacks stopped");s.sleep(true);s.sleep(false);settle(0.2);check(up(),"awake");same(45,sent,"sleep and wake")
        s.pick("Treble");s.slide(4,12);s.pick("Flat");settle(0.3);s.on=false;settle(0.2);check(!f.running,"off: lets go");same(45,sent,"presets, flat and off")
        s.on=true;s.pick("Bass");_=up();let old=e.pid!;kill(old,SIGKILL);_=wait{app.engine != .ready};settle(0.3);check(!f.running,"the player crashed: lets go");app.startEngine();_=wait{app.engine == .ready}
        same(45,sent,"started again");check(lines().filter{$0.contains("--initial-volume")}.last!.contains("\"--initial-volume\", \"45\""),"with the listener's volume")
        app.send("track","abc");_=wait{app.playing};check(up(),"and over again",f.log)
        let last=e.pid!;app.signOut();settle(0.5);check(!f.running && !s.ticking && told()==sent && kill(last,0) != 0,"sign-out lets go and sends nothing",told())
        app.ready=true;app.startEngine();_=wait{app.engine == .ready};app.send("track","abc");_=wait{app.playing};_=up()
        let end=e.pid!;NotificationCenter.default.post(name:NSApplication.willTerminateNotification,object:nil);settle(0.1);same(45,sent,"quit");e.stop();settle(0.3);check(kill(end,0) != 0 && told()==sent,"and the player ends with us",told())
        try? FileManager.default.removeItem(at:temp)
    }else{check(false,"fake-soloist.py not found from here")}

    // Three tries after a change: at once, then two more, then normal playback
    (p,f,s)=start();f.failOpen=2;f.changed?();settle(0.05);check(f.failOpen==1 && !f.running,"after a change it tries at once");settle(0.1);check(f.failOpen==0 && !f.running,"again after 2 s");settle(0.3);check(f.running,"and after 5 s")
    beat(f,s,1);settle();f.failOpen=9;f.changed?();settle(0.6);check(f.failOpen==6 && !f.running && s.note.contains("normal sound") && f.volume==70,"then gives up and leaves normal playback at its volume",(f.failOpen,s.note,f.volume))

    (p,f,s)=make();s.style = .bars;settle();check(f.log.isEmpty,"visualizer with its panel closed: nothing")
    s.visible=true;settle();check(f.running && !f.muted && s.levels.running,"visible and playing: listens, normal sound");beat(f,s,1);check(!f.muted && s.state == .on,"and leaves the output alone")
    let n0=s.levels.drawn,since=Date();while Date().timeIntervalSince(since)<1 {f.play(0.02);settle(0.01)};let shown=s.levels.drawn-n0
    check((10...31).contains(shown) && s.levels.bars.max()!>0.3,"at most 30 pictures a second",shown)
    s.on=true;s.pick("Bass");settle();beat(f,s,1);settle();check(f.running && f.muted && s.levels.running,"with the equalizer they share one tap",f.log);s.on=false;settle(0.2);check(f.running && !f.muted,"and part again",f.log)
    p.playing=false;settle();check(!s.levels.running && s.levels.bars.allSatisfy{$0==0},"paused: no pictures");p.playing=true;settle();check(s.levels.running,"and on again")
    s.still=true;settle();check(!f.running && !s.levels.running,"none under Reduce Motion");s.still=false;settle();s.visible=false;settle();check(!f.running && !s.levels.running && !s.ticking,"none when covered or closed")
    (p,f,s)=make();f.supported=false;s.on=true;s.pick("Bass");s.style = .bars;s.visible=true;settle();check(f.log.isEmpty && s.note.contains("14.2"),"an older macOS",s.note)
    checkStyles{check($0,$1,$2)}
    check(!CorePort().supported,"the real Core Audio part is locked in tests")
    d.removePersistentDomain(forName:suite)
    print(bad==0 ? "PASS":"FAIL \(bad)");exit(bad==0 ? 0:1)
}

/// Part of --test: pictures of the panel, and its controls as VoiceOver and the keyboard see them.
func testSound(){
    let suite="local.benjaminx.Needle.soundpanel.\(getpid())",d=UserDefaults(suiteName:suite)!;defer{d.removePersistentDomain(forName:suite)}
    let p=Player(),f=FakeSound(),s=Sound(p,f,d);p.mock=true;s.pid={7};p.engine = .ready;p.playing=true
    let settle={(t:Double) in RunLoop.main.run(until:Date()+t)}
    sound=s;Sound.toggle()
    guard let w=SoundWindow.shared,w.isVisible,!hidden || w.alphaValue==0,let v=w.contentView else{broke("sound: no hidden panel")}
    func capture(_ name:String){
        v.layoutSubtreeIfNeeded();let rep=v.bitmapImageRepForCachingDisplay(in:v.bounds)!;v.cacheDisplay(in:v.bounds,to:rep)
        try! rep.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:FileManager.default.currentDirectoryPath+"/"+name+".png"))
    }
    var seed=UInt64(7),pink=0.0
    f.signal={i in   // a chord, a beat and some hiss
        seed=seed &* 6364136223846793005 &+ 1442695040888963407
        let r=Double(seed>>33)/Double(UInt64(1)<<31)*2-1,t=Double(i)/48000,beat=exp(-(t*2).truncatingRemainder(dividingBy:1)*5)
        pink=0.99*pink+0.05*r
        let chord=sin(t*1382)+sin(t*1741)+sin(t*2073)+sin(t*4146)
        return Float(0.3*beat*sin(t*364)+0.05*chord+0.15*pink+0.03*r*beat)
    }
    settle(0.3);capture("sound-off");check(f.log.isEmpty,"sound: the panel alone opened something")
    let still=NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    for style in Sound.Style.allCases where style != .off {
        s.style=style;settle(0.1);for _ in 0..<30 {f.play(0.034);settle(0.034)};capture("sound-"+style.rawValue.lowercased())
        check(still || s.levels.bars.max()!>0.2,"sound: no levels")
    }
    s.on=true;s.pick("Vocal");settle(0.2);capture("sound-eq")
    Look.shared.choose(Look.Side.light);settle(0.3);capture("light-sound");Look.shared.choose(Look.Side.dark);settle(0.2)
    func get(_ e:AXUIElement,_ k:String)->AnyObject? {var v:AnyObject?;return AXUIElementCopyAttributeValue(e,k as CFString,&v) == .success ? v:nil}
    var all=[(el:AXUIElement,role:String,name:String,value:String)]()
    func walk(_ e:AXUIElement){
        let name=["AXDescription","AXTitle"].compactMap{get(e,$0) as? String}.first{!$0.isEmpty} ?? ""
        if !(get(e,"AXSubrole") as? String ?? "").hasSuffix("Button") {all.append((e,get(e,"AXRole") as? String ?? "",name,(get(e,"AXValueDescription") ?? get(e,"AXValue")).map{"\($0)"} ?? ""))}
        for c in get(e,"AXChildren") as? [AXUIElement] ?? [] {walk(c)}
    }
    func read(){all=[];let me=AXUIElementCreateApplication(getpid());AXUIElementSetMessagingTimeout(me,3);for w in get(me,"AXWindows") as? [AXUIElement] ?? [] where get(w,"AXTitle") as? String=="Sound" {walk(w)}}
    for _ in 0..<40 where all.filter({$0.role=="AXSlider"}).count<10 {read();settle(0.2)}
    print("SOUND",all.filter{!$0.name.isEmpty}.map{$0.role+" "+$0.name+" "+$0.value})
    let sliders=all.filter{$0.role=="AXSlider"},bare=all.filter{["AXSlider","AXButton","AXRadioButton","AXCheckBox"].contains($0.role) && $0.name.isEmpty}
    check(sliders.count==10,"sound: \(sliders.count) sliders");check(bare.isEmpty,"sound: unnamed \(bare.map{$0.role})")
    guard let k=sliders.first(where:{$0.name=="1 kilohertz"}) else{broke("sound: no 1 kilohertz slider")}
    check(k.value=="+4 decibels","sound: 1 kHz says \(k.value)");AXUIElementPerformAction(k.el,"AXIncrement" as CFString);settle(0.2);check(s.gains[5]==5 && s.preset=="Custom","sound: VoiceOver moved 1 kHz to \(s.gains[5])")
    // Move to a slider as Tab does (a hidden window is never the key window, so it ignores Tab itself), then press the up arrow
    func key(_ c:Int,_ code:UInt16,_ flags:NSEvent.ModifierFlags=[]){
        let t=String(UnicodeScalar(c)!)
        w.sendEvent(NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:flags,timestamp:0,windowNumber:w.windowNumber,context:nil,characters:t,charactersIgnoringModifiers:t,isARepeat:false,keyCode:code)!);settle(0.05)
    }
    let before=s.gains;w.makeFirstResponder(w.initialFirstResponder);settle(0.05);w.selectNextKeyView(nil);settle(0.05)
    for _ in 0..<3 {w.selectNextKeyView(nil);settle(0.05)}
    key(NSUpArrowFunctionKey,126,[.function,.numericPad])
    check(s.gains != before,"sound: the arrow keys move no slider");settle(0.1);capture("sound-keys")
    f.failOpen=99;s.waits=[0.02,0.02];s.linger=0;p.engine = .failed("");settle(0.1);p.engine = .ready;settle(0.4);capture("sound-failed");check(s.note.contains("normal sound"),"sound: no word of the failure: \(s.note)")
    key(27,53);check(!w.isVisible && !f.running,"sound: Escape left it \(w.isVisible ? "open":"running")")
    s.on=false;settle(0.2);check(!s.ticking,"sound: a timer still runs");p.playing=false;sound=nil;SoundWindow.shared=nil
}
