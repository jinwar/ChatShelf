import Foundation
import Compression

// Read only cached responses for matching conversation IDs and Claude's sidebar.
// Only titles and task readings are saved. No network or authentication is involved.
enum NativeTitles {
    struct GPT:Decodable {
        let title:String
        let conversation_id:String
    }
    struct Turn:Decodable {
        struct Message:Decodable {
            struct Author:Decodable {let role:String}
            let id:String
            let author:Author?
            let status:String?
            let end_turn:Bool?
            let create_time:Double?
            let update_time:Double?
        }
        let current_node:String?
        let messages:[Message]?
        let async_status:String?
        func reading(at stamp:Date)->Reading? {
            switch async_status?.lowercased() {
            case "streaming","in_progress","running","realtime_busy":return Reading(status:"Running",time:stamp)
            case "failed","error":return Reading(status:"Failed",time:stamp)
            case "requires_action","needs_input":return Reading(status:"Needs input",time:stamp)
            case nil,"","completed","complete","finished_successfully":break
            default:return nil
            }
            guard let node=current_node,let last=messages?.last(where:{$0.id==node}) else{return nil}
            let event=min(stamp,Date(timeIntervalSince1970:last.update_time ?? last.create_time ?? stamp.timeIntervalSince1970))
            switch last.status?.lowercased() {
            case "in_progress","streaming":return Reading(status:"Running",time:stamp)
            case "cancelled","canceled","interrupted":return Reading(status:"Stopped",time:event)
            case "failed","finished_with_error","error":return Reading(status:"Failed",time:event)
            case "finished_successfully" where last.author?.role=="assistant" && last.end_turn==true:
                return Reading(status:"Done",time:event)
            default:return nil
            }
        }
    }
    struct Result {
        var titles=[String:String]()
        var readings=[String:Reading]()
        var paths=[URL]()
        var listed=Set<String>()
    }
    struct Claude:Decodable {
        struct Item:Decodable {let uuid:String;let name:String?}
        let data:[Item]
        let starred:[Item]?
    }
    struct ThreadName:Decodable {let id:String;let thread_name:String}
    static func codexIndex()->[String:String] {
        var result=[String:String]()
        let path=FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex/session_index.jsonl")
        if let bytes=try? Data(contentsOf:path) {
            let decoder=JSONDecoder()
            for line in bytes.split(separator:10) {
                if let thread=try? decoder.decode(ThreadName.self,from:line),!thread.thread_name.isEmpty {
                    result[thread.id]=thread.thread_name
                }
            }
        }
        return result
    }
    static func decodeBody(_ data:Data,offset:Int)->Data? {
        let marker=Data([0xd8,0x41,0x0d,0x97,0x45,0x6f,0xfa,0xf4])
        guard offset<data.count,let end=data.range(of:marker,in:offset..<data.count)?.lowerBound,end>offset else{return nil}
        let body=data.subdata(in:offset..<end)
        if body.first==123 {return body}
        let size=16*1024*1024
        let memory=UnsafeMutablePointer<UInt8>.allocate(capacity:size)
        defer {memory.deallocate()}
        let count=body.withUnsafeBytes{ buffer -> Int in
            guard let input=buffer.bindMemory(to:UInt8.self).baseAddress else{return 0}
            if body.starts(with:[0x28,0xb5,0x2f,0xfd]) {
                return ZSTD_decompress(memory,size,input,body.count)
            }
            let method=body.starts(with:[0x78,0x9c]) ? COMPRESSION_ZLIB:COMPRESSION_BROTLI
            return compression_decode_buffer(memory,size,input,body.count,nil,method)
        }
        guard count>0,count<size else{return nil}
        return Data(bytes:memory,count:count)
    }
    static func route(_ f:URL)->(String,Int)? {
        guard let handle=try? FileHandle(forReadingFrom:f) else{return nil}
        defer{try? handle.close()}
        guard let h=try? handle.read(upToCount:1024),h.count>=24 else{return nil}
        let end=24+Int(h.withUnsafeBytes { UInt32(littleEndian:$0.loadUnaligned(fromByteOffset:12,as:UInt32.self)) })
        guard end<=h.count,let key=String(data:h[24..<end],encoding:.utf8),
              let link=key.range(of:"https://",options:.backwards),let url=URL(string:String(key[link.lowerBound...])) else{return nil}
        let p=url.pathComponents
        if url.host=="chatgpt.com",p.count==4,p[1]=="backend-api",p[2]=="conversations",UUID(uuidString:p[3]) != nil {
            return ("ChatGPT/"+p[3].lowercased(),end)
        }
        if url.host=="chatgpt.com",p.count==5,p[1]=="backend-api",p[2]=="conversation",p[4]=="stream_status",UUID(uuidString:p[3]) != nil {
            return ("ChatGPT/"+p[3].lowercased(),end)
        }
        if url.host=="claude.ai",p.count==5,p[1]=="api",p[2]=="organizations",p[4]=="chat_conversations_v2" {return ("Claude",end)}
        return nil
    }
    static func cached(_ wanted:Set<String>,known:[URL]?=nil,previous:Set<String>=[])->Result {
        let fm=FileManager.default
        var result=Result()
        for (service,relative) in [("ChatGPT","Library/Caches/Codex/Default/Cache/Cache_Data"),("Claude","Library/Application Support/Claude/Cache/Cache_Data")] {
            let ids=Set(wanted.filter{$0.hasPrefix(service+"/")}.map{$0.lowercased()})
            guard !ids.isEmpty else{continue}
            let dir=fm.homeDirectoryForCurrentUser.appendingPathComponent(relative)
            if known != nil && service != "ChatGPT" {continue}
            let all=Set((try? fm.contentsOfDirectory(atPath:dir.path)) ?? [])
            if service=="ChatGPT" {result.listed=all}
            let names=known.map{files in all.subtracting(previous).union(files.map{$0.lastPathComponent})} ?? all
            var hits=[(URL,Date,String,Int)]()
            for name in names where name.hasSuffix("_0") {
                let file=dir.appendingPathComponent(name)
                guard let (key,start)=route(file),key==service || ids.contains(key.lowercased()),
                      let meta=try? file.resourceValues(forKeys:[.contentModificationDateKey,.fileSizeKey,.isRegularFileKey,.isSymbolicLinkKey]),
                      meta.isRegularFile==true,meta.isSymbolicLink != true,(meta.fileSize ?? 0)<16*1024*1024 else{continue}
                hits.append((file,meta.contentModificationDate ?? .distantPast,key,start))
            }
            for (file,stamp,key,start) in hits.sorted(by:{$0.1>$1.1}) {
                if service=="ChatGPT" {result.paths.append(file)}
                guard let data=try? Data(contentsOf:file),let bytes=decodeBody(data,offset:start) else{continue}
                let decoder=JSONDecoder()
                if service=="ChatGPT" {
                    var reading:Reading?
                    if let g=try? decoder.decode(GPT.self,from:bytes),key=="ChatGPT/"+g.conversation_id.lowercased() {
                        if result.titles[key.lowercased()]==nil && !g.title.isEmpty {result.titles[key.lowercased()]=g.title}
                        reading=(try? decoder.decode(Turn.self,from:bytes))?.reading(at:stamp)
                    } else if let stream=try? decoder.decode([String:String].self,from:bytes),stream["status"]=="IS_STREAMING" {
                        reading=Reading(status:"Running",time:stamp)
                    }
                    if let reading,reading.time > (result.readings[key]?.time ?? .distantPast) {result.readings[key]=reading}
                } else if service=="Claude",let page=try? decoder.decode(Claude.self,from:bytes) {
                    for item in page.data+(page.starred ?? []) {
                        let k="claude/"+item.uuid.lowercased()
                        if ids.contains(k),result.titles[k]==nil,let name=item.name,!name.isEmpty {result.titles[k]=name}
                    }
                }
            }
        }
        return result
    }
}
