import AppKit
// --bench-ui: what everyday actions cost, counted in instructions executed. Hidden, mock data, no network, no account.
func used()->(work:Double,mb:Double) {
    var r=rusage_info_v4()
    withUnsafeMutablePointer(to:&r){p in p.withMemoryRebound(to:rusage_info_t?.self,capacity:1){_=proc_pid_rusage(getpid(),RUSAGE_INFO_V4,$0)}}
    return (Double(r.ri_instructions)/1e6,Double(r.ri_phys_footprint)/1048576)
}
func benchUI(){
    func song(_ i:Int)->Object {["id":"spotify:track:t\(i)","name":"Song number \(i)","artists":[["name":"Artist \(i%17)"]],"album":["name":"Album \(i%9)"],"duration_ms":180000+i*1000]}
    let page=(0..<50).map(song),p=player
    p.transport={bytes in
        let m=try! JSONSerialization.jsonObject(with:bytes) as! Object
        let paged=["liked","playlist"].contains(m["op"] as! String)
        let reply:Object=["id":m["id"]!,"data":paged ? ["items":page,"more":true] as Object : page]
        DispatchQueue.main.async{p.receive(reply)}
    }
    func state(_ i:Int){p.receive(["event":"state","data":["item":song(i),"is_playing":true,"progress_ms":5000] as Object])}
    let steps:[(String,Int,(Int)->Void)]=[
        ("first page",1,{_ in p.load()}),
        ("start song",1,{_ in state(3)}),
        ("same state",20,{_ in state(3)}),
        ("clock tick",20,{i in p.elapsed=10+i}),
        ("move selection",20,{i in p.selected=i%8}),
        ("next song",10,{i in state(4+i)}),
        ("type a letter",10,{i in p.query+="a"}),
        ("change tab",6,{i in p.query="";p.navigate(["liked","recent"][i%2])}),
        ("open Home",1,{_ in p.navigate("home")}),
        ("open queue",4,{_ in p.openQueue()}),
        ("idle",10,{_ in}),
        ("library of 500",1,{_ in p.library.learn(Page((0..<500).map{["id":"p\($0)","name":"Playlist \($0)","owner":["Someone"]] as Object},"lists"),"lists:0")}),
        ("next song after",10,{i in state(20+i)})
    ]
    func run(_ s:Int){
        guard s<steps.count else{print(String(format:"memory %.1f",used().mb));fflush(stdout);NSApp.terminate(nil);return}
        let (name,times,act)=steps[s],before=used().work
        func one(_ i:Int){
            guard i<times else{
                if name=="idle" {print(String(format:"memory before the library %.1f",used().mb))}
                // Let animations finish, and charge them to the action that started them.
                DispatchQueue.main.asyncAfter(deadline:.now()+0.4){
                    print(String(format:"%@\t%.2f",name,(used().work-before)/Double(times)));run(s+1)
                }
                return
            }
            act(i);DispatchQueue.main.asyncAfter(deadline:.now()+0.05){one(i+1)}
        }
        one(0)
    }
    p.mini=true;p.receive(["event":"ready"])
    DispatchQueue.main.asyncAfter(deadline:.now()+0.6){run(0)}
}
