import SwiftUI
import AppKit

// Each independently editable field has its own clock. A deletion only changes
// membership, so an older Mac visiting or renaming a chat cannot revive it.
struct Mark<T:Codable & Equatable>:Codable,Equatable {
    var value:T
    var time:Double
    var device:String
    func newer(_ other:Self)->Self {
        if time == other.time {return device >= other.device ? self : other}
        return time > other.time ? self : other
    }
}
struct Activity:Codable,Equatable {
    var status:String
    var computer:String
}
struct SharedItem:Codable,Equatable {
    var present:Mark<Bool>
    var title:Mark<String>
    var section:Mark<String>
    var position:Mark<Double>
    var visit:Double?
    var activity:Mark<Activity>?
    func merged(_ b:Self)->Self {
        var r=self
        r.present=present.newer(b.present)
        r.title=title.newer(b.title)
        r.section=section.newer(b.section)
        r.position=position.newer(b.position)
        r.visit=[visit,b.visit].compactMap{$0}.max()
        if let a=b.activity {r.activity=activity?.newer(a) ?? a}
        return r
    }
}
enum SyncIssue:LocalizedError {
    case invalid, replaced, missing
    var errorDescription:String? {
        switch self {
        case .invalid:return "Invalid or incompatible ChatShelf file. The file was left untouched."
        case .replaced:return "The file changed during sync. Retrying automatically."
        case .missing:return "Sync file unavailable. Check Drive. Local changes are saved."
        }
    }
}
struct SharedShelf:Codable,Equatable {
    var version=1
    var library=UUID().uuidString
    var items=[String:SharedItem]()
    var sort:Mark<String>?
    var manualStarted=false
    static func groupKey(_ id:String)->String {"group/"+id}
    static func parts(_ key:String)->(String,String)? {
        let parts=key.split(separator:"/",maxSplits:1)
        guard parts.count==2 else{return nil}
        return (String(parts[0]),String(parts[1]))
    }
    func validate()throws {
        guard version==1,UUID(uuidString:library) != nil,items["group/inbox"]?.present.value==true,
              let sort,ChatSort(rawValue:sort.value) != nil else{throw SyncIssue.invalid}
        for (key,item) in items {
            guard let (kind,id)=Self.parts(key),!item.title.value.isEmpty,
                  abs(item.position.value)<1e100,abs(item.activity?.time ?? 0)<1e11 else{throw SyncIssue.invalid}
            if kind=="group" {
                guard id=="inbox" || UUID(uuidString:id) != nil else{throw SyncIssue.invalid}
            } else {
                guard services.contains(kind),Chat.parse(id,kind)?.id==key else{throw SyncIssue.invalid}
            }
        }
    }
    mutating func merge(_ other:Self)throws {
        guard library==other.library else{throw SyncIssue.replaced}
        items.merge(other.items){$0.merged($1)}
        if let s=other.sort {sort=sort?.newer(s) ?? s}
        manualStarted = manualStarted || other.manualStarted
    }
    func ordered(_ groups:Bool)->[String] {
        items.keys.filter{$0.hasPrefix("group/")==groups && items[$0]!.present.value}.sorted{
            let a=items[$0]!.position.value,b=items[$1]!.position.value
            return a==b ? $0<$1 : a<b
        }
    }
    // Keep ranks stable for unaffected entries during a drag.
    mutating func rank(_ keys:[String],group:Bool,stamp:Double,device:String){
        let old=ordered(group)
        guard old != keys else{return}
        let changes=keys.difference(from:old)
        if changes.count==2,let change=changes.insertions.first,case let .insert(i,id,_)=change {
            let left=i>0 ? items[keys[i-1]]!.position.value:nil
            let right=i+1<keys.count ? items[keys[i+1]]!.position.value:nil
            let lo=left ?? (right ?? 0)-2,hi=right ?? (left ?? 0)+2
            let mid=(lo+hi)/2
            if mid>lo && mid<hi {
                items[id]?.position=Mark(value:mid,time:stamp,device:device)
                return
            }
        }
        for (i,key) in keys.enumerated(){items[key]?.position=Mark(value:Double(i),time:stamp,device:device)}
    }
    mutating func capture(_ groups:[ChatGroup],_ chats:[Chat],_ mode:ChatSort,device:String){
        let now=Date().timeIntervalSince1970
        func mark<T>(_ value:T)->Mark<T>{Mark(value:value,time:now,device:device)}
        let groupIDs=groups.map{Self.groupKey($0.id)}
        let chatIDs=chats.map(\.id)
        let live=Set(groupIDs+chatIDs)
        for key in Array(items.keys) where !live.contains(key) && items[key]?.present.value==true {
            items[key]?.present=mark(false)
        }
        func update(_ key:String,_ name:String,_ group:String,_ index:Int,_ visited:Date?){
            var item=items[key] ?? SharedItem(present:mark(true),title:mark(name),section:mark(group),position:mark(Double(index)))
            if !item.present.value {item.present=mark(true);item.activity=nil}
            if item.title.value != name {item.title=mark(name)}
            if item.section.value != group {item.section=mark(group)}
            if let v=visited?.timeIntervalSince1970,v>(item.visit ?? 0){item.visit=v}
            items[key]=item
        }
        for (i,g) in groups.enumerated(){update(groupIDs[i],g.name,"",i,nil)}
        for (i,c) in chats.enumerated(){update(c.id,c.title,c.sectionID ?? "inbox",i,c.visited)}
        rank(groupIDs,group:true,stamp:now,device:device)
        rank(chatIDs,group:false,stamp:now,device:device)
        if sort?.value != mode.rawValue{sort=mark(mode.rawValue)}
        if sort?.value==ChatSort.manual.rawValue {manualStarted=true}
    }
    func materialize(_ oldGroups:[ChatGroup],_ oldChats:[Chat])->([ChatGroup],[Chat]){
        let groups=ordered(true).map{key in
            let id=String(key.dropFirst(6))
            return ChatGroup(id:id,name:items[key]!.title.value,collapsed:oldGroups.first{$0.id==id}?.collapsed ?? false)
        }
        let chats=ordered(false).compactMap{key -> Chat? in
            guard let (service,id)=Self.parts(key),let item=items[key] else{return nil}
            var c=oldChats.first{$0.id==key} ?? Chat(service:service,key:id,title:item.title.value)
            c.title=item.title.value
            c.visited=item.visit.map(Date.init(timeIntervalSince1970:))
            c.sectionID=groups.contains{$0.id==item.section.value} ? item.section.value:"inbox"
            return c
        }
        return (groups,chats)
    }
}

struct LocalReplica:Codable {
    var path:String
    var device:String
    var document:SharedShelf
}
struct LocalBackup:Codable {
    var groups:[ChatGroup]
    var chats:[Chat]
    var sort:String
}
enum SyncDisk {
    static let fm=FileManager.default
    static var backups:URL {home.appendingPathComponent("Library/Application Support/ChatShelf/Backups",isDirectory:true)}
    static func backup(_ data:LocalBackup)throws {
        try fm.createDirectory(at:backups,withIntermediateDirectories:true)
        let name="Shelf-\(Int(Date().timeIntervalSince1970*1000)).json"
        try JSONEncoder().encode(data).write(to:backups.appendingPathComponent(name),options:.atomic)
        let files=try fm.contentsOfDirectory(atPath:backups.path).filter{$0.range(of:"^Shelf-[0-9]+[.]json$",options:.regularExpression) != nil}.sorted()
        for file in files.dropLast(30){try? fm.removeItem(at:backups.appendingPathComponent(file))}
    }
    static func read(_ url:URL)throws -> SharedShelf {
        guard fm.fileExists(atPath:url.path) else{throw SyncIssue.missing}
        let data=try Data(contentsOf:url)
        guard let doc=try? JSONDecoder().decode(SharedShelf.self,from:data) else{throw SyncIssue.invalid}
        try doc.validate()
        return doc
    }
    static func exchange(_ url:URL,_ local:SharedShelf,create:Bool=false,join:Bool=false)throws->SharedShelf {
        var doc=local
        try local.validate()
        let encoder=JSONEncoder()
        encoder.outputFormatting=[.sortedKeys,.prettyPrinted,.withoutEscapingSlashes]
        if create {
            try encoder.encode(doc).write(to:url,options:.withoutOverwriting)
            return doc
        }
        let remote=try read(url)
        if join || remote.library != local.library {
            doc=remote
            // On first connection the shared library owns existing IDs and deletions.
            for (key,item) in local.items where item.present.value {
                if doc.items[key]==nil {doc.items[key]=item}
                else if let v=item.visit,v>(doc.items[key]?.visit ?? 0){doc.items[key]?.visit=v}
            }
        } else {try doc.merge(remote)}
        if doc != remote {
            // Recheck after a provider download, then use an atomic replacement.
            try doc.merge(read(url))
            try encoder.encode(doc).write(to:url,options:.atomic)
        }
        return doc
    }
}

@MainActor final class SyncFileFilter:NSObject,NSOpenSavePanelDelegate,NSSearchFieldDelegate {
    weak var panel:NSOpenPanel?
    let field=NSSearchField(frame:NSRect(x:0,y:0,width:300,height:26))
    nonisolated static func matches(_ name:String,query:String)->Bool {
        let text=query.trimmingCharacters(in:.whitespacesAndNewlines)
        return name.lowercased().hasSuffix(".json") && (text.isEmpty || name.localizedCaseInsensitiveContains(text))
    }
    init(_ panel:NSOpenPanel) {
        super.init()
        self.panel=panel
        field.stringValue="ChatShelf.json"
        field.placeholderString="Filter by filename"
        field.setAccessibilityLabel("Filter by filename")
        field.delegate=self
        panel.delegate=self
        panel.accessoryView=field
        panel.isAccessoryViewDisclosed=true
        panel.message="Choose ChatShelf.json or edit the filename filter below."
    }
    func controlTextDidChange(_ notification:Notification){panel?.validateVisibleColumns()}
    func panel(_ sender:Any,shouldEnable url:URL)->Bool {
        if url.hasDirectoryPath || (try? url.resourceValues(forKeys:[.isDirectoryKey]).isDirectory)==true {return true}
        return Self.matches(url.lastPathComponent,query:field.stringValue)
    }
}

@MainActor extension Shelf {
    var syncURL:URL? {replica.map{URL(fileURLWithPath:$0.path)}}
    func remember(_ copy:LocalReplica){
        replica=copy
        defaults.set(try? JSONEncoder().encode(copy),forKey:"syncReplica1")
    }
    func captureChanges(){
        guard !applyingSync,var copy=replica else{return}
        copy.document.capture(groups,chats,sorting,device:copy.device)
        if copy.document != replica?.document {remember(copy)}
    }
    func applySync(_ copy:LocalReplica){
        applyingSync=true
        defer{applyingSync=false}
        let doc=copy.document
        let (newGroups,newChats)=doc.materialize(groups,chats)
        if groups != newGroups {groups=newGroups}
        if chats != newChats {chats=newChats;pendingTitles=true}
        if let value=doc.sort?.value,let mode=ChatSort(rawValue:value),mode != sorting {sorting=mode}
        if doc.manualStarted {defaults.set(true,forKey:"manualOrderStarted")}
        remember(copy)
    }
    func startSync(){
        if let data=defaults.data(forKey:"syncReplica1"),let copy=try? JSONDecoder().decode(LocalReplica.self,from:data),
           (try? copy.document.validate()) != nil {
            applySync(copy)
            syncNow()
        }
        // Reopen the path on each check. Drive can change the file identity
        // on every atomic save or briefly remove it while downloading.
        syncTimer=Timer.scheduledTimer(withTimeInterval:3,repeats:true){[weak self] _ in Task{@MainActor in self?.syncNow()}}
    }
    func recordActivity(_ copy:inout LocalReplica){
        for chat in chats {
            guard var item=copy.document.items[chat.id] else{continue}
            var reading=chat.reading
            if let state=observed[chat.id],let time=sampleTime {reading=Reading(status:state,time:time)}
            else if let local=signal(chat),local.status != "Unknown" {
                reading=Reading(status:local.status,time:chat.service=="Codex" ? local.chat.date:Date())
            }
            guard let r=reading,Date().timeIntervalSince(r.time)<120 else{continue}
            let t=r.time.timeIntervalSince1970
            if let old=item.activity {
                guard t>old.time else{continue}
                if old.value.status==r.status && (t-old.time<45 || !["Running","Recent activity","Needs input"].contains(r.status)){continue}
            }
            item.activity=Mark(value:Activity(status:r.status,computer:Host.current().localizedName ?? "Mac"),time:t,device:copy.device)
            copy.document.items[chat.id]=item
        }
    }
    func remoteSample(_ c:Chat)->Mark<Activity>? {
        guard c.manual==nil,let copy=replica,let a=copy.document.items[c.id]?.activity,
              a.device != copy.device,observed[c.id]==nil,signal(c)?.status == nil || signal(c)?.status=="Unknown",
              a.time>(c.reading?.time.timeIntervalSince1970 ?? 0) else{return nil}
        let age=Date().timeIntervalSince1970-a.time
        guard age>=0,age<120 else{return nil}
        return a
    }
    func syncNow(connect url:URL?=nil,create:Bool=false){
        guard !syncBusy else{return}
        let joining=url != nil
        guard let file=url ?? syncURL else{return}
        var copy=replica ?? LocalReplica(path:file.path,device:UUID().uuidString,document:SharedShelf())
        if joining {
            copy=LocalReplica(path:file.path,device:UUID().uuidString,document:SharedShelf())
            copy.document.capture(groups,chats,sorting,device:copy.device)
            copy.document.manualStarted=copy.document.manualStarted || defaults.bool(forKey:"manualOrderStarted")
        }
        recordActivity(&copy)
        let initial=copy
        let backup=LocalBackup(groups:groups,chats:chats,sort:sorting.rawValue)
        let saveBackup=joining || lastBackup.timeIntervalSinceNow < -86400
        syncBusy=true
        Task {
            defer{syncBusy=false}
            do {
                var result=try await Task.detached(priority:.utility){
                    if saveBackup {try SyncDisk.backup(backup)}
                    return try SyncDisk.exchange(file,initial.document,create:create,join:joining)
                }.value
                if saveBackup {lastBackup=Date()}
                if !joining,result.library==initial.document.library,let current=replica {
                    try result.merge(current.document)
                } else {
                    // Preserve edits that happened while Drive was opening the file.
                    var delta=replica?.document ?? initial.document
                    if joining {delta.capture(groups,chats,sorting,device:initial.device)}
                    if delta.sort != initial.document.sort {result.sort=delta.sort}
                    result.manualStarted = result.manualStarted || delta.manualStarted
                    for (key,item) in delta.items where item != initial.document.items[key] {
                        if initial.document.items[key]==nil {result.items[key]=item}
                        else if var base=result.items[key],let old=initial.document.items[key] {
                            if item.present != old.present {base.present=item.present}
                            if item.section != old.section {base.section=item.section}
                            if item.position != old.position {base.position=item.position}
                            if item.title != old.title {base.title=item.title}
                            if item.visit != old.visit {base.visit=[base.visit,item.visit].compactMap{$0}.max()}
                            result.items[key]=base
                        }
                    }
                }
                if result != replica?.document || joining {
                    applySync(LocalReplica(path:file.path,device:initial.device,document:result))
                }
                syncError=""
                lastSync=Date()
            } catch {syncError=error.localizedDescription}
        }
    }
    func disconnect(){
        guard !syncBusy else{return}
        defaults.removeObject(forKey:"syncReplica1")
        replica=nil;lastSync=nil;syncError=""
    }
    func pickSyncFile(create:Bool){
        if create {
            let panel=NSSavePanel()
            panel.nameFieldStringValue="ChatShelf.json"
            panel.allowedContentTypes=[.json]
            panel.title="Create a new ChatShelf sync file"
            if panel.runModal() == .OK,let url=panel.url {syncNow(connect:url,create:true)}
        } else {
            let panel=NSOpenPanel()
            panel.allowedContentTypes=[.json]
            panel.allowsMultipleSelection=false
            panel.title="Open an existing ChatShelf sync file"
            let filter=SyncFileFilter(panel)
            withExtendedLifetime(filter) {
                if panel.runModal() == .OK,let url=panel.url,
                   SyncFileFilter.matches(url.lastPathComponent,query:filter.field.stringValue) {
                    syncNow(connect:url)
                }
            }
        }
    }
}
struct SyncSettings:View {
    @ObservedObject var shelf:Shelf
    var body:some View {
        VStack(alignment:.leading,spacing:14){
            Label("Sync File",systemImage:"arrow.triangle.2.circlepath").font(.title2.bold())
            if let url=shelf.syncURL {
                Text(url.path).textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
                if let date=shelf.lastSync {Text("Last file check  "+date.formatted()).foregroundStyle(.secondary)}
                HStack {
                    Button("Sync Now"){shelf.syncNow()}
                    Button("Show in Finder"){NSWorkspace.shared.activateFileViewerSelecting([url])}
                    Button("Disconnect"){shelf.disconnect()}
                }
                Text("Disconnect keeps your local list and leaves the shared file in place.").font(.caption)
            } else {
                Text("Create one private JSON file on Google Drive. On other Macs, open that same file. Existing chats are merged and the file’s layout takes priority.")
                HStack {
                    Button("Create Sync File…"){shelf.pickSyncFile(create:true)}
                    Button("Open Sync File…"){shelf.pickSyncFile(create:false)}
                }
                ForEach(driveFiles,id:\.self){url in
                    Button("Use "+url.deletingLastPathComponent().deletingLastPathComponent().lastPathComponent+" • ChatShelf.json"){
                        shelf.syncNow(connect:url,create:!FileManager.default.fileExists(atPath:url.path))
                    }.help(url.path)
                }
            }
            if !shelf.syncError.isEmpty {Text(shelf.syncError).foregroundStyle(.red)}
            Divider()
            Text("Shares titles, chat IDs, groups, order, visits, and timestamped activity with the Mac name. Conversation messages stay out of this file. Drive may take time to deliver changes.").font(.callout).foregroundStyle(.secondary)
            Button("Show Local Backups"){NSWorkspace.shared.open(SyncDisk.backups)}.disabled(!FileManager.default.fileExists(atPath:SyncDisk.backups.path))
        }.disabled(shelf.syncBusy).padding(22).frame(width:455).fixedSize(horizontal:false,vertical:true)
    }
    var driveFiles:[URL] {
        let root=home.appendingPathComponent("Library/CloudStorage")
        return ((try? FileManager.default.contentsOfDirectory(at:root,includingPropertiesForKeys:nil)) ?? [])
            .filter{$0.lastPathComponent.hasPrefix("GoogleDrive-")}
            .map{$0.appendingPathComponent("My Drive/ChatShelf.json")}
    }
}
