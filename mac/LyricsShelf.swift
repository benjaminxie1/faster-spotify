import AppKit
import CryptoKit

/// Lyrics already looked up, kept in the Mac's caches folder so that no song is asked for twice. One small file a song, named by a hash of its ID.
/// Over the limit, those not seen for longest go first. Goes with Lyrics.swift.
final class LyricsShelf {
    let folder:URL
    var most=5_000_000                       // bytes, about 1,500 songs
    private let line=DispatchQueue(label:"lyrics-shelf",qos:.utility)
    init(_ folder:URL){self.folder=folder}
    static let place=(hidden ? FileManager.default.temporaryDirectory.appendingPathComponent("lyrics-\(getpid())"):
        FileManager.default.urls(for:.cachesDirectory,in:.userDomainMask)[0].appendingPathComponent("local.benjaminx.Needle").appendingPathComponent("lyrics"))
    private func file(_ key:String)->URL {folder.appendingPathComponent(SHA256.hash(data:Data(key.utf8)).prefix(16).map{String(format:"%02x",$0)}.joined()+".json")}
    func read(_ key:String)->Object? {
        let f=file(key)
        guard let d=try? Data(contentsOf:f),let o=try? JSONSerialization.jsonObject(with:d) as? Object else{return nil}
        line.async{try? FileManager.default.setAttributes([.modificationDate:Date()],ofItemAtPath:f.path)}
        return o
    }
    /// Only the words, the times and whether there are any words at all.
    func keep(_ key:String,_ o:Object){
        let f=file(key),part=o.filter{["syncedLyrics","plainLyrics","instrumental"].contains($0.key) && !($0.value is NSNull)}
        guard JSONSerialization.isValidJSONObject(part),let d=try? JSONSerialization.data(withJSONObject:part),d.count<200_000 else{return}
        line.async{[self] in
            try? FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
            guard (try? d.write(to:f,options:.atomic)) != nil else{return}
            var all=files(),sum=all.reduce(0){$0+$1.size}
            guard sum>most else{return}
            all.sort{$0.at<$1.at}
            for x in all where sum>most*9/10 {try? FileManager.default.removeItem(at:x.url);sum-=x.size}
        }
    }
    private func files()->[(url:URL,size:Int,at:Date)] {
        let keys:Set<URLResourceKey>=[.fileSizeKey,.contentModificationDateKey]
        return ((try? FileManager.default.contentsOfDirectory(at:folder,includingPropertiesForKeys:Array(keys))) ?? []).filter{$0.pathExtension=="json"}.map{u in
            let v=try? u.resourceValues(forKeys:keys);return (u,v?.fileSize ?? 0,v?.contentModificationDate ?? .distantPast)
        }
    }
    func measure(_ done:@escaping (_ songs:Int,_ bytes:Int)->Void){line.async{let all=self.files(),sum=all.reduce(0){$0+$1.size};DispatchQueue.main.async{done(all.count,sum)}}}
    func clear(_ done:@escaping ()->Void={}){line.async{for f in self.files() {try? FileManager.default.removeItem(at:f.url)};DispatchQueue.main.async(execute:done)}}
}
