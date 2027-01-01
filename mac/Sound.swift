import SwiftUI
import AppKit
import Accelerate
import Combine
import CoreAudio
import Synchronization

// The stream choice and the retries are adapted from Spotifast, MIT, see THIRD_PARTY.md.
//
// Equalizer and visualizer for the sound our own Soloist process makes, on its way to the speakers.
// Off until the listener turns it on. Nothing is recorded, saved or sent: the only copy is a ring of 0.2 s in memory.
// To leave it out of a build, delete this file, SoundTest.swift, Visual.swift, VisualTest.swift and their `extras` line in ui.sh.
//
// Tone      the arithmetic. Runs in the audio callback, so: no locks, no allocation (the compiler checks, see @_noLocks).
// SoundPort the only part that touches Core Audio. Tests use a fake one.
// Sound     decides when to listen, when to take over the output, and when to give it back.
//
// Soloist keeps the listener's own volume all the time: nothing here ever sets it. What the tap delivers is played as it is, only filtered
// and never boosted overall. So if this app crashes or the route breaks, the music goes on at the volume the listener chose.

// MARK: filters

enum Bands {
    static let count=10, size=count*5+1   // five numbers a band, the overall gain
    static let hertz=[31.25,62.5,125,250,500,1000,2000,4000,8000,16000]
    static let names=["31","62","125","250","500","1k","2k","4k","8k","16k"]
    static let presets:[(name:String,gains:[Double])]=[
        ("Flat",[Double](repeating:0,count:10)),
        ("Bass",[6,5,4,2,0,0,0,0,0,0]),
        ("Vocal",[-3,-2,-1,0,2,4,4,2,0,-1]),
        ("Treble",[0,0,0,0,0,0,1,3,5,6])]
    /// b0 b1 b2 a1 a2 of one peaking filter (Audio EQ Cookbook), an octave wide.
    static func peak(_ f:Double,_ db:Double,_ rate:Double)->[Double] {
        guard db != 0 else{return [1,0,0,0,0]}
        let w=2 * .pi*f/rate, a=pow(10,db/40), alpha=sin(w)/(2*1.41), n=1+alpha/a
        return [(1+alpha*a)/n,-2*cos(w)/n,(1-alpha*a)/n,-2*cos(w)/n,(1-alpha/a)/n]
    }
    /// What the filters do at one frequency, in dB. Leaves out the overall gain.
    static func response(_ c:ArraySlice<Double>,_ f:Double,_ rate:Double)->Double {
        let w=2 * .pi*f/rate, c1=cos(w), s1=sin(w), c2=cos(2*w), s2=sin(2*w)
        var db=0.0
        for i in stride(from:c.startIndex,to:c.startIndex+c.count/5*5,by:5) {
            let nr=c[i]+c[i+1]*c1+c[i+2]*c2, ni=c[i+1]*s1+c[i+2]*s2, dr=1+c[i+3]*c1+c[i+4]*c2, di=c[i+3]*s1+c[i+4]*s2
            db+=10*log10((nr*nr+ni*ni)/(dr*dr+di*di))
        }
        return db
    }
    /// Neighbouring bands overlap, so the filters' own gains are solved for: what is heard at each band is what its slider says.
    static func design(_ gains:[Double],_ rate:Double)->[Double] {
        let use=(0..<count).filter{hertz[$0]<rate*0.45}   // a headset in call mode can run at 16 kHz
        var own=gains.enumerated().map{use.contains($0.offset) ? $0.element:0}
        func all()->[Double] {(0..<count).flatMap{peak(hertz[$0],own[$0],rate)}}
        if own.contains(where:{$0 != 0}) {
            let unit=use.map{k in peak(hertz[k],6,rate)}
            for _ in 0..<12 {
                let c=all()
                var m=use.map{i in unit.map{response($0[...],hertz[i],rate)/6}+[gains[i]-response(c[...],hertz[i],rate)]}
                let n=use.count
                for i in 0..<n {
                    for r in (i+1)..<max(n,i+1) {let k=m[r][i]/m[i][i];for x in i...n {m[r][x]-=k*m[i][x]}}
                }
                for i in (0..<n).reversed() {
                    m[i][n]/=m[i][i]
                    for r in 0..<i {m[r][n]-=m[r][i]*m[i][n]}
                }
                for (i,k) in use.enumerated() {own[k]=max(-30,min(30,own[k]+m[i][n]))}
            }
        }
        // Headroom: turn everything down by the highest boost, so a full-scale tone stays full scale.
        let c=all(),top=own.contains{$0 != 0} ? (0..<240).map{response(c[...],20*pow(rate*0.49/20,Double($0)/239),rate)}.max()!:0
        return c+[pow(10,-max(0,top)/20)]
    }
}

/// Which channels carry the music. Counted from 0: in the tap's buffer, and over all channels of the output device. No right: one speaker.
struct Wiring:Equatable {
    var rate=48000.0,stream:UInt?,inL=0,inR=1,outL=0,outR:Int?=1
    /// The tap reads the one stream that holds the device's stereo pair. A mixdown of all channels would be some 22 dB too quiet
    /// on a big audio interface, so it is only for a single speaker or a pair split over two streams (`stream` is nil).
    static func plan(_ rate:Double,pair:(Int,Int),streams:[(first:Int,count:Int)])->Wiring {
        let all=streams.map{$0.first+$0.count}.max() ?? 0
        guard all>1 else{return Wiring(rate:rate,stream:nil,outR:nil)}
        let (l,r)=max(pair.0,pair.1)<all && min(pair.0,pair.1)>=0 && pair.0 != pair.1 ? pair:(0,1)
        if let k=streams.firstIndex(where:{s in [l,r].allSatisfy{$0>=s.first && $0<s.first+s.count}}) {
            return Wiring(rate:rate,stream:UInt(k),inL:l-streams[k].first,inR:r-streams[k].first,outL:l,outR:r)
        }
        return Wiring(rate:rate,stream:nil,outL:l,outR:r)
    }
}
/// Everything the audio callback uses, in memory that is allocated once and never freed.
/// Fields marked "callback" are its own while it runs; the main thread touches them only in `reset`, before a start.
struct Tone:~Copyable {
    static let ramp=2048, ahead=64, ringSize=8192
    static func make()->UnsafeMutablePointer<Tone> {let p=UnsafeMutablePointer<Tone>.allocate(capacity:1);p.initialize(to:Tone());return p}
    // Three copies of the filter numbers, so neither side ever waits: one being written, one being read, one in between.
    private let slots=Self.zeros(Bands.size*3), fresh=Atomic<Int>(1)   // slot in between, +4 when it is new
    private var back=0                                                 // main thread
    private var front=2                                                // callback, as is all of this:
    private let now=Self.zeros(Bands.size), from=Self.zeros(Bands.size), way=Self.zeros(Bands.size)
    private let state=UnsafeMutablePointer<SIMD2<Double>>.allocate(capacity:Bands.count*2)
    private let late=UnsafeMutablePointer<SIMD2<Double>>.allocate(capacity:Self.ahead)
    private var left=0, at=0, gain=1.0, floor=1.0, slope=0.0, hold=0, fade=0.0, rise=0.0, shape=false, total=0, inL=0, inR=1, outL=0, outR = -1
    // Written by the callback, read by the main thread.
    let ring=UnsafeMutablePointer<Float>.allocate(capacity:Self.ringSize)
    let frames=Atomic<Int>(0), loud=Atomic<Int>(0), clipped=Atomic<Int>(0)   // counted; where sound was last heard; samples the limiter missed
    private static func zeros(_ n:Int)->UnsafeMutablePointer<Double> {let p=UnsafeMutablePointer<Double>.allocate(capacity:n);p.initialize(repeating:0,count:n);return p}
    init(){ring.initialize(repeating:0,count:Self.ringSize);reset([Double](repeating:0,count:Bands.size),Wiring(),shape:false)}

    /// Only while the callback is not running.
    mutating func reset(_ c:[Double],_ r:Wiring,shape:Bool){
        inL=r.inL;inR=r.inR;outL=r.outL;outR=r.outR ?? -1
        for i in 0..<Bands.size {now[i]=c[i]}
        state.initialize(repeating:.zero,count:Bands.count*2);late.initialize(repeating:.zero,count:Self.ahead)
        ring.update(repeating:0,count:Self.ringSize)
        left=0;at=0;gain=1;floor=1;slope=0;hold=0;fade=0;rise=1/(r.rate*0.05);total=0;self.shape=shape   // fades in over 50 ms
        frames.store(0,ordering:.relaxed);loud.store(0,ordering:.relaxed)
        fresh.store(fresh.load(ordering:.relaxed) & 3,ordering:.relaxed)
    }
    /// New filter numbers, from the main thread at any time.
    mutating func send(_ c:[Double]){
        for i in 0..<Bands.size {slots[back*Bands.size+i]=c[i]}
        back=fresh.exchange(back+4,ordering:.acquiringAndReleasing) & 3
    }

    /// One callback: the last input buffer is the tap's; `output` is silence unless the equalizer has taken over.
    @_noLocks mutating func render(_ input:UnsafePointer<AudioBufferList>,_ output:UnsafeMutablePointer<AudioBufferList>){
        let offset=8 /* of mBuffers */, size=MemoryLayout<AudioBuffer>.stride
        let outs=(UnsafeMutableRawPointer(output)+offset).assumingMemoryBound(to:AudioBuffer.self)
        var l:UnsafeMutablePointer<Float>?, r:UnsafeMutablePointer<Float>?, ls=1, rs=1, room=0, channel=0
        for i in 0..<Int(output.pointee.mNumberBuffers) {
            let n=Int(outs[i].mNumberChannels)
            if let data=outs[i].mData,n>0 {
                let p=data.assumingMemoryBound(to:Float.self), long=Int(outs[i].mDataByteSize)/4
                for k in 0..<long {p[k]=0}
                if outL>=channel && outL<channel+n {l=p+(outL-channel);ls=n;room=room==0 ? long/n:min(room,long/n)}
                if outR>=channel && outR<channel+n {r=p+(outR-channel);rs=n;room=room==0 ? long/n:min(room,long/n)}
            }
            channel+=n
        }
        let count=Int(input.pointee.mNumberBuffers)
        guard count>0 else{return}
        let tap=(UnsafeRawPointer(input)+offset+(count-1)*size).assumingMemoryBound(to:AudioBuffer.self)
        let n=Int(tap.pointee.mNumberChannels)
        guard n>0,let raw=tap.pointee.mData else{return}
        let x=UnsafePointer(raw.assumingMemoryBound(to:Float.self)), many=Int(tap.pointee.mDataByteSize)/4/n, a=min(inL,n-1), b=min(inR,n-1)
        var any=false
        for i in 0..<many*n {any=any || x[i] != 0}
        for i in 0..<many {
            var v=SIMD2(Double(x[i*n+a]),Double(x[i*n+b]))
            if shape {
                v=filter(v)
                if let l,i<room {if let r {l[i*ls]=Float(v.x);r[i*rs]=Float(v.y)} else {l[i*ls]=Float((v.x+v.y)/2)}}
            }
            ring[(total+i) & (Self.ringSize-1)]=Float((v.x+v.y)/2)
        }
        total+=many
        if any {loud.store(total,ordering:.relaxed)}
        frames.store(total,ordering:.releasing)
    }
    @_noLocks private mutating func takeNew(){
        guard fresh.load(ordering:.relaxed)>3 else{return}
        front=fresh.exchange(front,ordering:.acquiringAndReleasing) & 3
        let goal=slots+front*Bands.size
        for i in 0..<Bands.size {from[i]=now[i];way[i]=goal[i]-now[i]}
        left=Self.ramp
    }
    @_noLocks @inline(__always) private mutating func filter(_ x:SIMD2<Double>)->SIMD2<Double> {
        // Every number glides to its new value over 2048 samples (43 ms). All the points between two stable filters are stable too.
        if left==0 {takeNew()}   // one glide ends before the next begins, and the newest numbers win
        if left>0 {
            left-=1
            if left==0 {let goal=slots+front*Bands.size;for i in 0..<Bands.size {now[i]=goal[i]}}
            else {let x=1-Double(left)/Double(Self.ramp),e=x*x*(3-2*x);for i in 0..<Bands.size {now[i]=from[i]+way[i]*e}}   // starts and ends gently
        }
        var v=x*now[Bands.size-1]
        for k in 0..<Bands.count {
            let c=now+k*5, s=state+k*2, y=v*c[0]+s[0]
            s[0]=v*c[1]-y*c[3]+s[1]
            s[1]=v*c[2]-y*c[4]
            v=y
        }
        // Headroom covers steady tones. Limiter for the rare peak above that: it sees 64 samples ahead, so it has turned down before the peak plays.
        let peak=max(abs(v.x),abs(v.y)), need=peak>0.998 ? 0.998/peak:1
        if need<gain+0.02 && need<1 {
            hold=Self.ahead
            if need<floor {floor=need}
            slope=max(slope,(gain-floor)/Double(Self.ahead))
        }
        if gain>floor {gain=max(floor,gain-slope)}
        else if hold==0 {gain+=(1-gain)/4800;floor=gain;slope=0}
        if hold>0 {hold-=1}
        var y=late[at];late[at]=v;at=(at+1) & (Self.ahead-1)
        if fade<1 {fade=min(1,fade+rise)}
        y*=gain*fade
        let top=0.999   // nothing leaves above this, whatever happens
        if max(abs(y.x),abs(y.y))>top {clipped.add(1,ordering:.relaxed);y=SIMD2(max(-top,min(top,y.x)),max(-top,min(top,y.y)))}
        return y
    }
}

// MARK: levels for the visualizer

/// Turns the newest 2048 samples into 24 levels from 0 to 1, low notes first.
final class Levels:ObservableObject {
    static let count=24, size=2048
    @Published private(set) var bars=[Float](repeating:0,count:count)
    private(set) var drawn=0
    private var timer:Timer?
    private lazy var fft=vDSP.FFT(log2n:11,radix:.radix2,ofType:DSPSplitComplex.self)!
    private lazy var window=vDSP.window(ofType:Float.self,usingSequence:.hanningDenormalized,count:Self.size,isHalfWindow:false)
    var running:Bool {timer != nil}
    /// 30 times a second at most, and only between run(true) and run(false).
    func run(_ on:Bool,_ step:@escaping ()->Void){
        guard on != running else{return}
        timer?.invalidate();timer=nil
        guard on else{bars=[Float](repeating:0,count:Self.count);return}
        let t=Timer(timeInterval:1/30,repeats:true){_ in step()}
        t.tolerance=0.005;RunLoop.main.add(t,forMode:.common);timer=t
    }
    /// `lift`: undoes the player's own volume for the picture, since the sound is taken after it.
    func step(_ tone:UnsafeMutablePointer<Tone>,_ rate:Double,lift:Float=1){
        let new=measure(newest(tone,lift:lift),rate)
        drawn+=1
        bars=zip(bars,new).map{old,v in v>old ? old+(v-old)*0.65:max(v,old-0.045)}   // jumps up, falls slowly
    }
    /// The last 2048 samples.
    func newest(_ tone:UnsafeMutablePointer<Tone>,lift:Float)->[Float] {
        let end=tone.pointee.frames.load(ordering:.acquiring),ring=tone.pointee.ring
        return (0..<Self.size).map{ring[(end-Self.size+$0+Tone.ringSize) & (Tone.ringSize-1)]*lift}
    }
    func measure(_ x:[Float],_ rate:Double,_ count:Int=Levels.count)->[Float] {
        let half=Self.size/2,y=vDSP.multiply(x,window)
        var re=[Float](repeating:0,count:half),im=re,power=re
        re.withUnsafeMutableBufferPointer{r in im.withUnsafeMutableBufferPointer{i in
            var z=DSPSplitComplex(realp:r.baseAddress!,imagp:i.baseAddress!)
            y.withUnsafeBytes{vDSP_ctoz($0.bindMemory(to:DSPComplex.self).baseAddress!,2,&z,1,vDSP_Length(half))}
            fft.forward(input:z,output:&z)
            z.imagp[0]=0
            vDSP.squareMagnitudes(z,result:&power)
        }}
        let low=40.0,high=min(16000,rate*0.45)
        func bin(_ k:Int)->Int {max(1,min(half-1,Int((low*pow(high/low,Double(k)/Double(count))*Double(Self.size)/rate).rounded())))}
        return (0..<count).map{k in
            let a=bin(k),b=max(a+1,bin(k+1)),peak=power[a..<min(b,half)].max() ?? 0
            let db=10*log10(peak/Float(half*half)+1e-12)+Float(k*Self.count)/Float(count)*0.7   // music has less treble; lift it so every bar moves
            return max(0,min(1,(db+58)/56))
        }
    }
}

// MARK: Core Audio

enum SoundError:Error {case notYet, moved, failed(String,OSStatus)}   // notYet: the player has not opened its output. moved: other speakers than the ones sound was heard on
protocol SoundPort:AnyObject {
    var supported:Bool {get}
    /// The output device, its sample rate or its speakers are no longer what `open` found. Called on the main thread.
    var changed:(()->Void)? {get set}
    /// Prepares to listen to a process and answers with its channels and sample rate, on the main thread. `muted`: the process goes quiet once started.
    func open(_ pid:pid_t,muted:Bool,_ tone:UnsafeMutablePointer<Tone>,_ done:@escaping (Result<Wiring,SoundError>)->Void)
    func start(_ done:@escaping (SoundError?)->Void)
    func close()
}
/// The real one. UNTESTED: tests must never open an audio device or bring up the permission question, so it refuses to work in them.
/// Its calls can block, so they run in order on a queue of their own.
final class CorePort:SoundPort {
    var changed:(()->Void)?
    var supported:Bool {if #available(macOS 14.2,*) {return Self.allowed};return false}
    /// Any --option means a test or a benchmark, --visible included.
    private static let allowed = !CommandLine.arguments.dropFirst().contains{$0.hasPrefix("--")}
    private let q=DispatchQueue(label:"sound",qos:.userInitiated)
    private var tap=AudioObjectID(0),box=AudioObjectID(0),device=AudioObjectID(0),last=AudioObjectID(0),route=Wiring(),proc:AudioDeviceIOProcID?,following=false
    private lazy var heard:AudioObjectPropertyListenerBlock={[weak self] _,_ in self?.look()}
    private static let system=AudioObjectID(kAudioObjectSystemObject)
    private func address(_ s:AudioObjectPropertySelector,_ scope:AudioObjectPropertyScope=kAudioObjectPropertyScopeGlobal)->AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector:s,mScope:scope,mElement:kAudioObjectPropertyElementMain)
    }
    private func read<T>(_ id:AudioObjectID,_ s:AudioObjectPropertySelector,_ value:T,_ scope:AudioObjectPropertyScope=kAudioObjectPropertyScopeGlobal)->T? {
        var a=address(s,scope),v=value,n=UInt32(MemoryLayout<T>.size)
        return withUnsafeMutablePointer(to:&v){AudioObjectGetPropertyData(id,&a,0,nil,&n,$0)}==noErr ? v:nil
    }
    private func object(_ pid:pid_t)->AudioObjectID? {
        var a=address(kAudioHardwarePropertyTranslatePIDToProcessObject),p=pid,v=AudioObjectID(0),n=UInt32(4)
        return AudioObjectGetPropertyData(Self.system,&a,4,&p,&n,&v)==noErr && v != 0 ? v:nil
    }
    private var output:AudioObjectID? {read(Self.system,kAudioHardwarePropertyDefaultOutputDevice,AudioObjectID(0)).flatMap{$0==0 ? nil:$0}}
    private static let output=kAudioObjectPropertyScopeOutput
    /// What about the output device decides the route. A change to any of these is a new route.
    private static let watched:[(AudioObjectPropertySelector,AudioObjectPropertyScope)]=[(kAudioDevicePropertyNominalSampleRate,kAudioObjectPropertyScopeGlobal),
        (kAudioDevicePropertyPreferredChannelsForStereo,output),(kAudioDevicePropertyStreamConfiguration,output)]
    private func plan(_ d:AudioObjectID)->Wiring? {
        var a=address(kAudioDevicePropertyStreamConfiguration,Self.output),n=UInt32(0),first=0
        guard let rate=read(d,kAudioDevicePropertyNominalSampleRate,0.0),AudioObjectGetPropertyDataSize(d,&a,0,nil,&n)==noErr,n>=8 else{return nil}
        let raw=UnsafeMutableRawPointer.allocate(byteCount:max(Int(n),MemoryLayout<AudioBufferList>.size),alignment:16);defer{raw.deallocate()}
        guard AudioObjectGetPropertyData(d,&a,0,nil,&n,raw)==noErr else{return nil}
        let streams=UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to:AudioBufferList.self)).map{b->(first:Int,count:Int) in
            defer{first+=Int(b.mNumberChannels)};return (first,Int(b.mNumberChannels))
        }
        let pair=read(d,kAudioDevicePropertyPreferredChannelsForStereo,(UInt32(1),UInt32(2)),Self.output) ?? (1,2)
        return Wiring.plan(rate,pair:(Int(pair.0)-1,Int(pair.1)-1),streams:streams)
    }
    private func look(){
        if box==0 {   // nothing is open, but the next route must not count on the old speakers
            guard last != 0,output != last else{return}
            last=0
        }else if output==device && plan(device)==route {return}
        DispatchQueue.main.async{self.changed?()}
    }
    func open(_ pid:pid_t,muted:Bool,_ tone:UnsafeMutablePointer<Tone>,_ done:@escaping (Result<Wiring,SoundError>)->Void){
        guard Self.allowed else{done(.failure(.failed("test",0)));return}   // second lock on the door
        q.async{
            let r:Result<Wiring,SoundError>
            do throws(SoundError) {r = .success(try self.build(pid,muted,tone))} catch {self.drop();r = .failure(error)}
            DispatchQueue.main.async{done(r)}
        }
    }
    private func build(_ pid:pid_t,_ muted:Bool,_ tone:UnsafeMutablePointer<Tone>) throws(SoundError)->Wiring {
        guard #available(macOS 14.2,*) else{throw .failed("macOS",0)}
        func ok(_ e:OSStatus,_ step:String) throws(SoundError) {if e != noErr {throw .failed(step,e)}}
        drop()
        guard let process=object(pid) else{throw .notYet}
        guard let out=output,let name=read(out,kAudioDevicePropertyDeviceUID,nil as Unmanaged<CFString>?),let uid=name?.takeRetainedValue() else{throw .failed("output",0)}
        guard let way=plan(out) else{throw .failed("output",1)}
        if muted && out != last {last=0;throw .moved}   // they changed a moment ago, before `look` could tell: never start silenced on them
        device=out;last=out;route=way
        let d=way.stream.map{CATapDescription(processes:[process],deviceUID:uid as String,stream:$0)} ?? CATapDescription(stereoMixdownOfProcesses:[process])
        d.name="Faster Spotify";d.isPrivate=true;d.muteBehavior=muted ? .mutedWhenTapped:.unmuted
        try ok(AudioHardwareCreateProcessTap(d,&tap),"tap")
        guard let f=read(tap,kAudioTapPropertyFormat,AudioStreamBasicDescription()),f.mFormatID==kAudioFormatLinearPCM,
              f.mFormatFlags & kAudioFormatFlagIsFloat != 0,f.mFormatFlags & (kAudioFormatFlagIsNonInterleaved | kAudioFormatFlagIsBigEndian)==0,
              f.mBitsPerChannel==32,Int(f.mChannelsPerFrame)>(way.stream==nil ? 1:max(way.inL,way.inR)) else{throw .failed("format",0)}
        // The tap of one stream shares the device's clock, so the music is never resampled. A mixdown may need it.
        // Private: no other app sees this device, and macOS removes it and the tap if we quit or crash.
        let parts:[String:Any]=[
            kAudioAggregateDeviceNameKey:"Faster Spotify",kAudioAggregateDeviceUIDKey:UUID().uuidString,
            kAudioAggregateDeviceIsPrivateKey:true,kAudioAggregateDeviceIsStackedKey:false,kAudioAggregateDeviceMainSubDeviceKey:uid as String,
            kAudioAggregateDeviceSubDeviceListKey:[[kAudioSubDeviceUIDKey:uid as String]],
            kAudioAggregateDeviceTapListKey:[[kAudioSubTapUIDKey:d.uuid.uuidString,kAudioSubTapDriftCompensationKey:way.stream==nil] as [String:Any]]]
        try ok(AudioHardwareCreateAggregateDevice(parts as CFDictionary,&box),"device")
        try ok(AudioDeviceCreateIOProcID(box,{_,_,input,_,output,_,me in
            me!.assumingMemoryBound(to:Tone.self).pointee.render(input,output);return noErr
        },tone,&proc),"callback")
        try onlyTap()
        guard let real=read(box,kAudioDevicePropertyNominalSampleRate,0.0),real>=8000 else{throw .failed("rate",0)}
        for (s,scope) in Self.watched {var a=address(s,scope);AudioObjectAddPropertyListenerBlock(device,&a,q,heard)}
        if !following {following=true;var a=address(kAudioHardwarePropertyDefaultOutputDevice);AudioObjectAddPropertyListenerBlock(Self.system,&a,q,heard)}
        var r=way;r.rate=real;return r
    }
    /// A headset can have a microphone in the same device. Its streams come before the tap's: switch them off, so it is never opened.
    private func onlyTap() throws(SoundError) {
        var a=address(kAudioDevicePropertyIOProcStreamUsage,kAudioObjectPropertyScopeInput),n=UInt32(0)
        guard AudioObjectGetPropertyDataSize(box,&a,0,nil,&n)==noErr,n>=16 else{throw .failed("streams",0)}
        let raw=UnsafeMutableRawPointer.allocate(byteCount:Int(n),alignment:8);defer{raw.deallocate()}
        memset(raw,0,Int(n))
        let use=raw.assumingMemoryBound(to:AudioHardwareIOProcStreamUsage.self)
        use.pointee.mIOProc=unsafeBitCast(proc,to:UnsafeMutableRawPointer.self)
        guard AudioObjectGetPropertyData(box,&a,0,nil,&n,raw)==noErr else{throw .failed("streams",1)}
        let streams=Int(use.pointee.mNumberStreams)
        guard streams>1 else{return}
        let on=(raw+MemoryLayout<AudioHardwareIOProcStreamUsage>.offset(of:\.mStreamIsOn)!).assumingMemoryBound(to:UInt32.self)
        for i in 0..<streams {on[i]=i==streams-1 ? 1:0}
        let e=AudioObjectSetPropertyData(box,&a,0,nil,n,raw)
        if e != noErr {throw .failed("streams",e)}
    }
    func start(_ done:@escaping (SoundError?)->Void){
        q.async{
            let e=self.proc==nil ? OSStatus(-1):AudioDeviceStart(self.box,self.proc)
            if e != noErr {self.drop()}
            DispatchQueue.main.async{done(e==noErr ? nil:.failed("start",e))}
        }
    }
    func close(){q.async{self.drop()}}
    private func drop(){
        if device != 0 {for (s,scope) in Self.watched {var a=address(s,scope);AudioObjectRemovePropertyListenerBlock(device,&a,q,heard)}}
        if let proc {AudioDeviceStop(box,proc);AudioDeviceDestroyIOProcID(box,proc)}
        if box != 0 {AudioHardwareDestroyAggregateDevice(box)}
        if tap != 0,#available(macOS 14.2,*) {AudioHardwareDestroyProcessTap(tap)}
        proc=nil;box=0;tap=0;device=0
    }
}

// MARK: when to listen

final class Sound:ObservableObject {
    enum Style:String,CaseIterable {case off="Off",bars="Bars",wave="Wave",ring="Ring"}
    enum State:Equatable {case off,waiting,checking,on,failed(String)}
    @Published var on:Bool {didSet{save(on,"soundOn");fault=nil;tries=0;retune()}}
    @Published private(set) var preset:String
    @Published private(set) var gains:[Double]
    @Published var style:Style {didSet{save(style.rawValue,"soundStyle");fault=nil;tries=0;update()}}
    @Published private(set) var state=State.off
    @Published private(set) var late=false   // listening, but only silence arrives
    @Published private(set) var here=true    // playing on this Mac
    var visible=false {didSet{if visible != oldValue {update()}}}
    var big=false {didSet{if big != oldValue {update()}}}   // the visualizer that fills the window listens too, and draws for itself
    var skin=false {didSet{if skin != oldValue {update()}}}   // the mini player's skin: the same, and only when the listener had already turned this on
    var still=false {didSet{if still != oldValue {update()}}}   // Reduce Motion
    var strip=false {didSet{if strip != oldValue {update()}}}   // the player bar's small one, see Strip.swift. Never the first to ask macOS
    private(set) lazy var allowed=defaults.bool(forKey:"soundAllowed")   // sound has arrived before, so macOS has nothing to ask
    let levels=Levels(),tone=Tone.make(),port:SoundPort
    var pid:()->pid_t?
    var rest=1.0,linger=10.0,waits=[2.0,5.0],steady=60.0   // seconds: after waking; kept open after a pause; before tries 2 and 3; a route that lasted has all its tries again
    private let p:Player,defaults:UserDefaults
    private var watch=Set<AnyCancellable>()
    private var open:(pid:pid_t,muted:Bool)?,openedAt=Date(),token=0
    private var trusted:pid_t?                 // sound came from this player on this device before a pause, so it may start silenced
    private var proven=false                   // sound has arrived on this route, so it is safe to silence the player and play it ourselves
    private var routed=false                   // the player is silenced and its sound comes from us
    private var fault:String?,asleep=false,resting=0,playing=false,lingering=0
    private var pulse:Timer?,base=0,last = -1,stuck=0,tries=0
    private(set) var route=Wiring()
    init(_ p:Player,_ port:SoundPort,_ defaults:UserDefaults = .standard){
        self.p=p;self.port=port;self.defaults=defaults
        pid={[unowned p] in p.soloist.pid}
        on=defaults.bool(forKey:"soundOn");style=Style(rawValue:defaults.string(forKey:"soundStyle") ?? "") ?? .off
        let name=defaults.string(forKey:"soundPreset") ?? "Flat"
        preset=name;gains=Bands.presets.first{$0.name==name}?.gains ?? Bands.presets[0].gains
        if name=="Custom" {gains=custom}
        port.changed={[weak self] in self?.moved()}
        Publishers.CombineLatest3(p.$playing.removeDuplicates(),p.$thisMac.combineLatest(p.$local).map{$0 && !$1}.removeDuplicates(),p.$engine.removeDuplicates())
            .receive(on:DispatchQueue.main).sink{[weak self] playing,here,_ in self?.follow(playing,here)}.store(in:&watch)
        let c=NSWorkspace.shared.notificationCenter
        c.publisher(for:NSWorkspace.willSleepNotification).sink{[weak self] _ in self?.sleep(true)}.store(in:&watch)
        c.publisher(for:NSWorkspace.didWakeNotification).sink{[weak self] _ in self?.sleep(false)}.store(in:&watch)
    }
    private func save(_ v:Any,_ key:String){defaults.set(v,forKey:key)}
    private var custom:[Double] {
        let g=defaults.array(forKey:"soundCustom") as? [Double] ?? []
        return g.count==Bands.count ? g.map{max(-12,min(12,$0))}:Bands.presets[0].gains
    }
    func pick(_ name:String){
        preset=name;save(name,"soundPreset")
        gains=name=="Custom" ? custom:Bands.presets.first{$0.name==name}!.gains
        retune()
    }
    func slide(_ band:Int,_ db:Double){
        let db=max(-12,min(12,(db*2).rounded()/2))
        guard gains[band] != db else{return}
        gains[band]=db;preset="Custom";save("Custom","soundPreset");save(gains,"soundCustom");retune()
    }
    var ticking:Bool {pulse != nil}
    var shaping:Bool {on && gains.contains{$0 != 0}}
    private var small:Bool {style != .off && visible && !still}
    private var looking:Bool {small || big || skin || strip && allowed}
    private var wanted:Bool {port.supported && fault==nil && !asleep && here && p.engine == .ready && (shaping || looking) && (playing || (open != nil && lingering>0))}
    /// Soloist's own curve: 50 is an eighth. (Measured by Spotifast on Linux, not yet on a Mac.) Only for the visualizer's picture.
    static func loudness(_ volume:Int)->Double {pow(Double(max(0,min(100,volume)))/100,3)}
    /// Undoes the player's volume, for pictures.
    var lift:Float {Float(1/max(0.0001,Self.loudness(p.volume)))}
    var hearing:Bool {tone.pointee.loud.load(ordering:.relaxed)>0}
    /// The tone changed. Glides there; when that means flat, glides first and lets go after.
    private func retune(){
        if routed {
            tone.pointee.send(Bands.design(shaping ? gains:Bands.presets[0].gains,route.rate))
            if !shaping {later(0.1){$0.update()};return}
        }
        update()
    }

    private func later(_ s:Double,_ f:@escaping (Sound)->Void){DispatchQueue.main.asyncAfter(deadline:.now()+s){[weak self] in self.map(f)}}
    private func follow(_ playing:Bool,_ here:Bool){
        if playing && !self.playing {fault=nil;tries=0;base=heardTo}   // silence while paused does not count
        if self.playing && !playing && open != nil {lingering+=1;later(linger){$0.lingering-=1;$0.update()}}
        self.playing=playing;if self.here != here {self.here=here;trusted=nil}
        update()
    }
    func sleep(_ down:Bool){asleep=down;trusted=nil;if down {update()}else{again(rest)}}
    func retry(){trusted=nil;fault=nil;tries=0;update()}
    /// Another device, sample rate or speakers: a new route at once, starting with the normal sound.
    private func moved(){trusted=nil;guard open != nil else{return};tries=0;again(0)}
    /// Lets go now, so normal sound returns, and starts over a little later.
    private func again(_ s:Double){
        trusted=nil;letGo();resting+=1;update()
        if s==0 {resting-=1;update()} else {later(s){$0.resting-=1;$0.update()}}
    }
    /// The player is heard directly again, at the volume it had all along.
    private func letGo(){
        guard open != nil else{return}
        token+=1;open=nil;routed=false;proven=false;port.close()
    }
    private var heardTo:Int {tone.pointee.frames.load(ordering:.acquiring)}
    private func say(_ s:State){if state != s {state=s}}
    private func silent(_ on:Bool){if late != on {late=on}}
    func update(){
        defer{
            let live=open != nil && small && playing
            levels.run(live){[weak self] in if let self {self.levels.step(self.tone,self.route.rate,lift:self.lift)}}
        }
        guard wanted,let id=pid() else{
            letGo()
            pulse?.invalidate();pulse=nil;silent(false)
            say(fault.map{.failed($0)} ?? .off)
            return
        }
        if pulse==nil {
            let t=Timer(timeInterval:0.5,repeats:true){[weak self] _ in self?.check()}
            t.tolerance=0.1;RunLoop.main.add(t,forMode:.common);pulse=t
        }
        guard resting==0 else{say(.waiting);return}
        let muted=shaping && (proven || trusted==id)
        if let open,open==(id,muted) {return}
        letGo()
        open=(id,muted);proven=muted;openedAt=Date();token+=1;base=0;last = -1;stuck=0;say(.waiting)
        let mine=token
        port.open(id,muted:muted,tone){[weak self] r in
            guard let self,mine==self.token else{return}
            switch r {
            case .failure(.notYet):self.token+=1;self.open=nil   // `check` asks again
            case .failure(.moved):self.moved()
            case .failure(.failed(let step,let code)):self.failed(step,code)
            case .success(let route):
                self.route=route
                self.tone.pointee.reset(Bands.design(self.gains,route.rate),route,shape:muted)
                self.port.start{[weak self] err in
                    guard let self,mine==self.token else{return}
                    if case .failed(let step,let code)=err {self.failed(step,code);return}
                    self.say(muted ? .on:.checking)
                    if muted {self.routed=true;self.silent(false);self.retune()}   // the sliders may have moved since
                }
            }
        }
    }
    private func failed(_ step:String,_ code:OSStatus){
        tries+=1;trusted=nil
        if tries<=waits.count {again(waits[tries-1]);return}
        fault=tr("Couldn’t reach the player’s sound (%@). You hear the normal sound.","\(step) \(code)");tries=0;update()
    }
    /// Twice a second while in use.
    func check(){
        guard open != nil,open?.pid==pid(),state == .on || state == .checking else{update();return}
        let n=heardTo,loud=tone.pointee.loud.load(ordering:.relaxed)
        guard playing else{base=n;return}
        // A device that stopped calling us would leave the listener with nothing.
        stuck=n==last ? stuck+1:0;last=n
        if stuck>=4 {failed("no callbacks",0);return}
        if stuck==0 && loud>0 && Date().timeIntervalSince(openedAt)>steady {tries=0}
        if p.volume==0 {base=n}   // silence is what was asked for
        let quiet=Double(n-max(loud,base))/route.rate
        if open?.muted==true {
            if quiet>5 {proven=false;trusted=nil;update();silent(true)}   // back to normal sound, and wait for some to arrive
        }else if loud>0 {
            if !allowed {allowed=true;save(true,"soundAllowed")}
            proven=true;trusted=open?.pid;say(.on);if quiet<1 {silent(false)};update()
        }else{
            if quiet>4 {silent(true)}
            if quiet>30 {
                fault="No sound arrives here, so you hear the normal sound. Allow Faster Spotify in System Settings › Privacy & Security › Screen & System Audio Recording."
                update()
            }
        }
    }
    /// One line for the listener, or nothing.
    var note:String {
        if !port.supported {return "Needs macOS 14.2 or newer."}
        if case .failed(let why)=state {return why}
        guard on || style != .off || big else{return "Both work on the player’s sound, which Spotify’s rules may not allow. Nothing is recorded. macOS asks for permission once."}
        if p.local {return "Works on Spotify’s music, not on your own files."}
        if !here {return "Works only when music plays on this Mac."}
        if late {return "Only silence arrives, so you hear the normal sound. If macOS asks, choose Allow."}
        return ""
    }
}
var sound:Sound?
extension Sound {
    static var made:Sound {
        if let sound {return sound}
        let s=Sound(player,CorePort());sound=s;return s
    }
    /// At launch: does nothing unless the equalizer was left on.
    static func resume(){if UserDefaults.standard.bool(forKey:"soundOn") {_=made}}
    static func toggle(){
        if let w=SoundWindow.shared,w.isVisible {w.close();return}
        if SoundWindow.shared==nil {SoundWindow.shared=SoundWindow(made)}
        SoundWindow.shared!.makeKeyAndOrderFront(nil)
    }
}

// MARK: panel

final class SoundWindow:NSPanel {
    static var shared:SoundWindow?
    private let s:Sound
    init(_ s:Sound){
        self.s=s
        super.init(contentRect:.zero,styleMask:[.titled,.closable,.fullSizeContentView],backing:.buffered,defer:true)
        title=tr("Sound");titleVisibility = .hidden;titlebarAppearsTransparent=true;isReleasedWhenClosed=false;hidesOnDeactivate=false
        animationBehavior = .none;backgroundColor=Ink.base.ns;conceal(self)
        contentViewController=NSHostingController(rootView:SoundView(s:s,levels:s.levels))   // the window follows the content's size
        initialFirstResponder=contentView;center()
        if !hidden {setFrameAutosaveName("Sound")}
        NotificationCenter.default.addObserver(self,selector:#selector(seen),name:NSWindow.didChangeOcclusionStateNotification,object:self)
    }
    override var canBecomeKey:Bool {true}
    override func sendEvent(_ e:NSEvent){if e.type == .keyDown && e.keyCode==53 {close()} else {super.sendEvent(e)}}
    override func close(){super.close();s.visible=false}
    override func makeKeyAndOrderFront(_ sender:Any?){super.makeKeyAndOrderFront(sender);s.visible=true}
    @objc private func seen(){s.visible=isVisible && (hidden || occlusionState.contains(.visible))}   // fully covered counts as not visible
}
struct SoundView:View {
    @ObservedObject var look=Look.shared   // see Tinted
    @ObservedObject var s:Sound
    let levels:Levels
    @Environment(\.accessibilityReduceMotion) var still
    @ViewBuilder private var heading:some View {
        Text("Visualizer").font(Face.section).fixedSize()
        Button{delegate.show();visual.show()}label:{Image(systemName:"arrow.up.left.and.arrow.down.right")}.controlSize(.small).accessibilityLabel("Full window").help(hinted("Fills the main window  V")).disabled(!player.ready)
    }
    private var styles:some View {
        Picker("Visualizer",selection:$s.style){ForEach(Sound.Style.allCases,id:\.self){Text(tr($0.rawValue))}}
            .pickerStyle(.segmented).labelsHidden().fixedSize().disabled(still)
    }
    var body:some View {
        VStack(alignment:.leading,spacing:14){
            ViewThatFits(in:.horizontal){   // two rows where the words are long
                HStack{heading;Spacer();styles}
                VStack(alignment:.leading,spacing:10){HStack{heading};styles}
            }
            if still {Text("Off while Reduce Motion is on.").font(Face.second).foregroundStyle(Ink.second)}
            else if s.style != .off {Picture(levels:levels,style:s.style).frame(height:120).background(Ink.surface,in:RoundedRectangle(cornerRadius:8))}
            Ink.outline.frame(height:1)
            HStack{
                Text("Equalizer").font(Face.section)
                Spacer()
                Toggle("Equalizer",isOn:$s.on).toggleStyle(.switch).labelsHidden().controlSize(.small)
            }
            Picker("Preset",selection:Binding(get:{s.preset},set:{s.pick($0)})){ForEach(Bands.presets.map{$0.name}+["Custom"],id:\.self){Text(tr($0))}}
                .pickerStyle(.segmented).labelsHidden().disabled(!s.on)
            HStack(spacing:0){
                ForEach(0..<Bands.count,id:\.self){i in
                    Fader(name:Bands.names[i],spoken:i<5 ? tr("%@ hertz",Bands.names[i]):tr("%@ kilohertz",String(Bands.names[i].dropLast())),db:s.gains[i]){s.slide(i,$0)}
                }
            }.disabled(!s.on).opacity(s.on ? 1:0.45)
            HStack(alignment:.firstTextBaseline){
                Text(tr(s.note)).font(Face.second).foregroundStyle(Ink.second).fixedSize(horizontal:false,vertical:true).frame(maxWidth:.infinity,minHeight:34,alignment:.topLeading)
                if case .failed=s.state {Button("Try again"){s.retry()}}
            }
        }.disabled(!s.port.supported).padding(.horizontal,20).padding(.top,6).padding(.bottom,14).frame(width:420).foregroundStyle(Ink.text)
        .background(Ink.window.ignoresSafeArea()).tinted()
        .onChange(of:still,initial:true){s.still=still}
        .onChange(of:s.note){if !s.note.isEmpty {AccessibilityNotification.Announcement(tr(s.note)).post()}}
    }
}
/// One upright slider, -12 to +12 dB. Arrow keys move it, a double-click returns it to 0.
struct Fader:View {
    let name:String,spoken:String,db:Double,set:(Double)->Void
    @FocusState private var focus:Bool
    private var said:String {db==0 ? "0":String(format:db==db.rounded() ? "%+.0f":"%+.1f",db)}
    var body:some View {
        VStack(spacing:6){
            Text(said).font(.system(size:10)).monospacedDigit().foregroundStyle(db==0 ? Ink.second:Ink.accent)
            GeometryReader{g in
                let h=g.size.height-14,y=7+h*(12-db)/24
                ZStack(alignment:.top){
                    Capsule().fill(Ink.active).frame(width:3)
                    Rectangle().fill(Ink.dim).frame(width:9,height:1).offset(y:7+h/2)
                    Capsule().fill(Ink.accent).frame(width:3,height:abs(y-7-h/2)).offset(y:min(y,7+h/2))
                    Circle().fill(Ink.text).frame(width:14,height:14)
                        .overlay{if focus {Circle().stroke(Ink.accent,lineWidth:2).frame(width:19,height:19)}}.offset(y:y-7)
                }.frame(maxWidth:.infinity).contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance:0).onChanged{v in
                    focus=true
                    if v.translation != .zero || abs(v.location.y-y)>9 {let d=12-(v.location.y-7)/h*24;set(abs(d)<0.6 ? 0:d)}
                })
                .simultaneousGesture(TapGesture(count:2).onEnded{set(0)})
            }.frame(height:130)
            Text(name).font(.system(size:10)).foregroundStyle(Ink.second)
        }.frame(maxWidth:.infinity)
        .focusable().focused($focus).focusEffectDisabled()
        .onKeyPress(keys:[.upArrow,.downArrow]){k in set(db+(k.key == .upArrow ? 1.0 : -1.0));return .handled}
        .accessibilityRepresentation{Slider(value:Binding(get:{db},set:set),in:-12...12,step:1){Text(spoken)}.accessibilityValue(tr("%@ decibels",said))}
    }
}
/// Redrawn by Levels alone, so nothing else in the panel is.
struct Picture:View {
    @ObservedObject var levels:Levels
    let style:Sound.Style
    var body:some View {
        Canvas{c,size in
            let v=levels.bars.map{CGFloat($0)},n=v.count
            let paint=GraphicsContext.Shading.linearGradient(Gradient(colors:[Ink.accent,Ink.accentHover]),startPoint:CGPoint(x:0,y:size.height),endPoint:.zero)
            switch style {
            case .off:break
            case .bars:
                let w=(size.width-24)/CGFloat(n)
                for i in 0..<n {
                    let h=max(3,v[i]*(size.height-20))
                    c.fill(Path(roundedRect:CGRect(x:12+CGFloat(i)*w+1.5,y:size.height-10-h,width:w-3,height:h),cornerRadius:min(3,h/2)),with:paint)
                }
            case .wave:
                let mid=size.height/2,w=size.width/CGFloat(n-1)
                func edge(_ sign:CGFloat)->[CGPoint] {(0..<n).map{CGPoint(x:CGFloat($0)*w,y:mid+sign*(1+v[$0]*(mid-10)))}}
                func curve(_ p:inout Path,_ a:[CGPoint]){for i in 1..<a.count {let m=(a[i-1].x+a[i].x)/2;p.addCurve(to:a[i],control1:CGPoint(x:m,y:a[i-1].y),control2:CGPoint(x:m,y:a[i].y))}}
                let up=edge(-1),down=Array(edge(1).reversed())
                var p=Path();p.move(to:up[0]);curve(&p,up);p.addLine(to:down[0]);curve(&p,down);p.closeSubpath()
                c.fill(p,with:paint)
            case .ring:
                let mid=CGPoint(x:size.width/2,y:size.height/2),r=size.height*0.2
                for i in 0..<(n*2) {   // mirrored, so low notes meet at the bottom and high ones at the top
                    let k=i<n ? i:2*n-1-i,a=(Double(i)+0.5)/Double(n*2)*2 * .pi + .pi/2,far=r+2+v[k]*(size.height/2-r-8)
                    var p=Path();p.move(to:CGPoint(x:mid.x+cos(a)*r,y:mid.y+sin(a)*r));p.addLine(to:CGPoint(x:mid.x+cos(a)*far,y:mid.y+sin(a)*far))
                    c.stroke(p,with:.color(Ink.accent),style:StrokeStyle(lineWidth:3,lineCap:.round))
                }
            }
        }.accessibilityHidden(true)
    }
}
