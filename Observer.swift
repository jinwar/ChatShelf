import AppKit
import ApplicationServices

// Read-only observer. No scripting, AX actions, keystrokes, network, or text capture.
struct Entry:Decodable {
    let service:String,key:String,title:String
    let nativeTitle:String?
    var id:String {service+"/"+key}
}
let mainID="local.gjin.ChatShelf"
let prefs=UserDefaults.standard
let appPrefs=UserDefaults(suiteName:mainID)!
func attr(_ node:AXUIElement,_ name:String)->CFTypeRef? {
    var value:CFTypeRef?
    return AXUIElementCopyAttributeValue(node,name as CFString,&value) == .success ? value:nil
}
func str(_ node:AXUIElement,_ name:String)->String {
    let v=attr(node,name)
    return (v as? URL)?.absoluteString ?? (v as? String ?? "")
}
func normalize(_ text:String)->String {
    text.trimmingCharacters(in:.whitespacesAndNewlines).lowercased()
}
func match(_ text:String,_ entries:[Entry],title:Bool=false)->String? {
    let s=normalize(text)
    guard !s.isEmpty else{return nil}
    let hits=entries.filter{entry in
        if title {
            let t=normalize(entry.nativeTitle ?? entry.title)
            guard t.count>=3 else{return false}
            return s==t || ["chatgpt","codex","claude","claude code"].contains{a in
                [" - "," — "," | "," – "].contains{d in s==a+d+t || s==t+d+a}
            }
        }
        return s.components(separatedBy:CharacterSet.alphanumerics.union(CharacterSet(charactersIn:"_-")).inverted).contains(entry.key.lowercased())
    }
    return hits.count==1 ? hits[0].id:nil
}
struct Controls {
    var running=false,needs=false,ready=false,failed=false,stop=false
    mutating func record(_ labels:[String]){
        for s in labels {
            switch normalize(s) {
            case "stop": stop=true
            case "stop generating","stop response","stop streaming","stop generation","stop responding","stop task","stop turn","stop generating image","stop updating chart":running=true
            case "approve once","allow once","allow for this session","approve command","allow this time","submit answers":needs=true
            case "send message","send prompt","send reply","send":ready=true
            case "retry response","retry failed message":failed=true
            default:break
            }
        }
    }
    func status(for id:String)->String? {
        if needs {return "Needs input"}
        if running || (stop && id.hasPrefix("ChatGPT/")) {return "Running"}
        if failed {return "Failed"}
        if ready {return id.hasPrefix("ChatGPT/") ? "Send visible":"Idle"}
        return nil
    }
}
func scan(_ app:NSRunningApplication,_ entries:[Entry])->(String?,String?) {
    let root=AXUIElementCreateApplication(app.processIdentifier)
    AXUIElementSetMessagingTimeout(root,0.12)
    guard let obj=attr(root,"AXFocusedWindow") ?? attr(root,"AXMainWindow"),CFGetTypeID(obj)==AXUIElementGetTypeID() else{return (nil,nil)}
    let win=obj as! AXUIElement
    if attr(win,"AXMinimized") as? Bool == true {return (nil,nil)}
    var direct=Set<String>(),titles=Set<String>()
    if let id=match(str(win,"AXDocument"),entries){direct.insert(id)}
    if let id=match(str(win,"AXTitle"),entries,title:true){titles.insert(id)}
    var queue=[win],index=0
    let limit=ProcessInfo.processInfo.systemUptime+1.2
    var controls=Controls()
    let fields=["AXRole","AXTitle","AXDescription","AXSelected","AXIdentifier","AXChildren"] as CFArray
    while index<queue.count && index<1300 && ProcessInfo.processInfo.systemUptime<limit {
        let node=queue[index];index+=1
        var values:CFArray?
        guard AXUIElementCopyMultipleAttributeValues(node,fields,[],&values) == .success,
              let v=values as? [Any],v.count==6,let role=v[0] as? String else{continue}
        if ["AXStaticText","AXTextArea","AXTextField","AXImage","AXMenuBar"].contains(role){continue}
        let labels=[v[1],v[2]].compactMap{$0 as? String}.map(normalize)
        if role=="AXWebArea" {
            if let id=match(str(node,"AXURL"),entries){direct.insert(id)}
        }
        let selected=(v[3] as? Bool)==true || (role=="AXLink" && ["true","page"].contains(str(node,"AXARIACurrent")))
        if selected || role=="AXWebArea" || role=="AXHeading" {
            if selected {
                for s in [str(node,"AXURL"),v[4] as? String ?? ""] {
                    if let id=match(s,entries){direct.insert(id)}
                }
            }
            for s in labels {if let id=match(s,entries,title:true){titles.insert(id)}}
        }
        if role=="AXButton" {
            controls.record(labels)
        }
        if let children=v[5] as? [AXUIElement],queue.count<1800 {queue.append(contentsOf:children.prefix(1800-queue.count))}
    }
    let ids=direct.isEmpty ? titles:direct
    guard ids.count==1,let id=ids.first else{return (nil,nil)}
    let result=controls.status(for:id)
    // A partial traversal can miss the Stop button. Never mark a turn
    // ended based on Send alone when the scan was cut short.
    if result=="Send visible" && (index < queue.count || queue.count>=1800) {return (id,nil)}
    return (id,result)
}
// A change from Stop to Send while still on the same chat indicates
// generation ended. Completion vs cancellation requires a cached result.
struct TurnMonitor {
    var previous:String?
    var sends=0
    mutating func resolve(_ id:String?,_ status:String?)->String? {
        guard let id,id.hasPrefix("ChatGPT/") else {previous=nil;sends=0;return status}
        if status=="Running" {previous=id;sends=0;return status}
        if previous==id && status=="Send visible" {
            sends+=1
            if sends>=2 {previous=nil;sends=0;return "Ended"}
            return nil
        }
        previous=nil;sends=0;return status
    }
}
var turns=TurnMonitor()
var last:String?
var visits=[String:Double]()
func sample(){
    guard !NSRunningApplication.runningApplications(withBundleIdentifier:mainID).isEmpty,
          appPrefs.bool(forKey:"observeVisits") else {NSApp.terminate(nil);return}
    let trusted=AXIsProcessTrusted()
    var states=[String:String](),active:String?
    if trusted,let data=appPrefs.data(forKey:"chats"),let entries=try? JSONDecoder().decode([Entry].self,from:data) {
        visits=visits.filter{pair in entries.contains{$0.id==pair.key}}
        for (bundle,claude) in [("com.openai.codex",false),("com.anthropic.claudefordesktop",true)] {
            let candidates=entries.filter{$0.service.hasPrefix("Claude")==claude}
            guard !candidates.isEmpty,let app=NSRunningApplication.runningApplications(withBundleIdentifier:bundle).first else{continue}
            let (id,state)=scan(app,candidates)
            let resolved=claude ? state:turns.resolve(id,state)
            if let id {
                if let resolved {states[id]=resolved}
                if app.isActive {active=id}
            }
        }
    }
    if let id=active,id != last {visits[id]=Date().timeIntervalSince1970}
    last=active
    let snapshot:[String:Any]=["version":2,"trusted":trusted,"states":states,"visits":visits,"heartbeat":Date().timeIntervalSince1970]
    prefs.set(snapshot,forKey:"snapshot")
}
let app=NSApplication.shared
app.setActivationPolicy(.accessory)
if !AXIsProcessTrusted() && !prefs.bool(forKey:"promptedV2") && appPrefs.bool(forKey:"observeVisits") {
    prefs.set(true,forKey:"promptedV2")
    _=AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String:true] as CFDictionary)
}
Timer.scheduledTimer(withTimeInterval:1.5,repeats:true){_ in sample()}
app.run()
