import SwiftUI
import AppKit
import SQLite3

let home = FileManager.default.homeDirectoryForCurrentUser
let services = ["ChatGPT","Claude","Codex","Claude Code"]
let states = ["Unmarked","Running","Needs input","Done","Idle"]
struct Chat: Identifiable, Codable, Equatable {
    var service:String, key:String, title:String
    var date = Date()
    var manual:String?
    var visited:Date?
    var nativeTitle:String?
    var reading:Reading?
    var sectionID:String?
    var regular:Bool {service=="ChatGPT" || service=="Claude"}
    var id:String {service+"/"+key}
    var link:String {
        switch service {
        case "ChatGPT": return "https://chatgpt.com/c/"+key
        case "Claude": return "claude://claude.ai/chat/"+key
        case "Codex": return "codex://threads/"+key
        default: return key.hasPrefix("local_") ? "claude://code/continue?session="+key : "claude://claude.ai/code/"+key
        }
    }
    static func parse(_ input:String,_ choice:String) -> Chat? {
        let raw = input.trimmingCharacters(in:.whitespacesAndNewlines)
        var key=raw, service=choice
        if raw.contains("://") {
            guard let url=URLComponents(string:raw),let host=url.host?.lowercased(),
                  let scheme=url.scheme?.lowercased(),url.user==nil,url.password==nil,url.port==nil else{return nil}
            let parts=url.path.split(separator:"/").map(String.init)
            switch (scheme,host) {
            case ("https","chatgpt.com"):
                guard (parts.count==2 || (parts.count==4 && parts.first=="g")),parts.dropLast().last=="c" else{return nil}
                service="ChatGPT";key=parts.last!
            case ("codex","threads"):
                guard parts.count==1 else{return nil}
                service="Codex";key=parts[0]
            case ("https","claude.ai"),("claude","claude.ai"):
                guard parts.count==2,["chat","code"].contains(parts[0]) else{return nil}
                service=parts[0]=="chat" ? "Claude":"Claude Code";key=parts[1]
            case ("claude","code"):
                guard parts.count==1 else{return nil}
                service="Claude Code"
                if parts[0]=="continue" {
                    let sessions=url.queryItems?.filter{$0.name=="session"} ?? []
                    guard sessions.count==1,let session=sessions.first?.value else{return nil}
                    key=session
                } else { key=parts[0] }
            default:return nil
            }
        }
        guard key.range(of:"^[a-zA-Z0-9_-]{8,160}$",options:.regularExpression) != nil else{return nil}
        if service=="Claude Code" {
            guard ["local_","session_","cse_"].contains(where:key.hasPrefix) else{return nil}
        } else if UUID(uuidString:key)==nil {return nil} else {key=key.lowercased()}
        return Chat(service:service,key:key,title:service+" · "+key.prefix(8))
    }
}
struct Signal {
    var chat:Chat, status:String, path:String=""
}
func json(_ url:URL)->[String:Any] {
    guard let data=try? Data(contentsOf:url),let obj=try? JSONSerialization.jsonObject(with:data) else{return [:]}
    return obj as? [String:Any] ?? [:]
}
func codexStatus(_ path:String)->String {
    guard let f=FileHandle(forReadingAtPath:path) else{return "Unknown"}
    defer{try? f.close()}
    guard let end=try? f.seekToEnd() else{return "Unknown"}
    try? f.seek(toOffset:end>262144 ? end-262144:0)
    let data=f.readData(ofLength:262144)
    for line in data.split(separator:10).reversed() {
        guard line.prefix(180).range(of:Data("event_msg".utf8)) != nil,
              let row=try? JSONSerialization.jsonObject(with:line) as? [String:Any],
              let payload=row["payload"] as? [String:Any],let kind=payload["type"] as? String else{continue}
        if kind=="task_complete" {return "Done"}
        if kind=="turn_aborted" {return "Stopped"}
        if ["task_started","agent_message","item_completed","token_count","exec_command_end"].contains(kind){return "Recent activity"}
    }
    return "Unknown"
}
func discover(_ tracked:Set<String>)->[Signal] {
    var result=[Signal]()
    let nativeNames=NativeTitles.codexIndex()
    var db:OpaquePointer?, stmt:OpaquePointer?
    defer{sqlite3_finalize(stmt);sqlite3_close(db)}
    let file=home.appendingPathComponent(".codex/state_5.sqlite").path
    if sqlite3_open_v2(file,&db,SQLITE_OPEN_READONLY,nil)==SQLITE_OK,
       sqlite3_prepare_v2(db,"SELECT id,substr(title,1,100),updated_at,rollout_path FROM threads WHERE archived=0 AND source IN ('vscode','cli') ORDER BY updated_at DESC",-1,&stmt,nil)==SQLITE_OK {
        while sqlite3_step(stmt)==SQLITE_ROW {
            func field(_ n:Int32)->String {sqlite3_column_text(stmt,n).map{String(cString:$0)} ?? ""}
            var c=Chat(service:"Codex",key:field(0),title:nativeNames[field(0)] ?? field(1),date:Date(timeIntervalSince1970:sqlite3_column_double(stmt,2)))
            if c.title.isEmpty {c.title="Codex · "+c.key.prefix(8)}
            var status="Unknown"
            if tracked.contains(c.id),field(3).hasPrefix(home.path+"/.codex/sessions/") {
                status=codexStatus(field(3))
                if status=="Recent activity" && -c.date.timeIntervalSinceNow>120 {status="Unknown"}
            }
            result.append(Signal(chat:c,status:status))
        }
    }
    let fm=FileManager.default
    var live=[String:String]()
    for u in (try? fm.contentsOfDirectory(at:home.appendingPathComponent(".claude/sessions"),includingPropertiesForKeys:nil)) ?? [] where u.pathExtension=="json" {
        let a=json(u)
        if let pid=a["pid"] as? Int32,kill(pid,0)==0,let key=a["hostSessionId"] as? String,let s=a["status"] as? String {
            live[key]=["idle":"Idle","busy":"Running","running":"Running","waiting":"Needs input","waiting_for_input":"Needs input","needs_input":"Needs input"][s] ?? s
        }
    }
    let dir=home.appendingPathComponent("Library/Application Support/Claude/claude-code-sessions")
    if let files=fm.enumerator(at:dir,includingPropertiesForKeys:nil) {
        for case let u as URL in files where u.lastPathComponent.hasPrefix("local_") && u.pathExtension=="json" {
            let a=json(u)
            guard let key=a["sessionId"] as? String,a["isArchived"] as? Bool != true,let t=a["lastActivityAt"] as? Double else{continue}
            let c=Chat(service:"Claude Code",key:key,title:a["title"] as? String ?? u.deletingPathExtension().lastPathComponent,date:Date(timeIntervalSince1970:t/1000))
            result.append(Signal(chat:c,status:live[key] ?? "Unknown"))
        }
    }
    return result.sorted{$0.chat.date>$1.chat.date}
}
struct Reading:Codable,Equatable {
    let status:String
    let time:Date
    func label(now:Date=Date())->String {
        let seconds=max(0,Int(now.timeIntervalSince(time)))
        let age=seconds<60 ? "<1m" : seconds<3600 ? "\(seconds/60)m" : seconds<86400 ? "\(seconds/3600)h" : "\(seconds/86400)d"
        return "\(status) · \(age) ago"
    }
}
let observerID="local.gjin.ChatShelfObserver"
func light(_ status:String)->(Color,String) {
    switch status {
    case "Running","Recent activity":return (.green,"🟢")
    case "Needs input":return (.yellow,"🟡")
    case "Failed","Stopped":return (.red,"🔴")
    case "Done","Ended":return (.blue,"🔵")
    default:return (.gray,"⚪")
    }
}
extension Chat {
    var order:Date {visited ?? .distantPast}
}
struct ChatGroup:Identifiable,Codable,Equatable {
    var id=UUID().uuidString
    var name:String
    var collapsed=false
    static let inbox=ChatGroup(id:"inbox",name:"Unfiled")
}
enum ChatSort:String,CaseIterable {
    case recent="Last visited", oldest="Oldest visit first", manual="Manual"
}
@MainActor final class Shelf:ObservableObject {
    @Published var replica:LocalReplica?
    @Published var syncBusy=false
    @Published var syncError=""
    @Published var lastSync:Date?
    var lastBackup=Date.distantPast
    var applyingSync=false
    var syncTimer:Timer?
    @Published var groups:[ChatGroup]=[.inbox] {
        didSet {defaults.set(try? JSONEncoder().encode(groups),forKey:"chatGroups");captureChanges()}
    }
    func section(_ c:Chat)->String {
        if let id=c.sectionID,groups.contains(where:{$0.id==id}) {return id}
        return ChatGroup.inbox.id
    }
    // The persisted chat array holds manual order. Visits only affect sorted views.
    @Published var sorting=ChatSort(rawValue:UserDefaults.standard.string(forKey:"chatSort") ?? "") ?? .recent {
        didSet {UserDefaults.standard.set(sorting.rawValue,forKey:"chatSort");captureChanges()}
    }
    var ordered:[Chat] {
        switch sorting {
        case .recent: return chats.sorted{$0.order>$1.order}
        case .oldest: return chats.sorted{$0.order<$1.order}
        case .manual: return groups.flatMap{g in chats.filter{section($0)==g.id}}
        }
    }
    func chooseSort(_ mode:ChatSort){
        if mode == .manual && !UserDefaults.standard.bool(forKey:"manualOrderStarted"){
            chats=ordered
            UserDefaults.standard.set(true,forKey:"manualOrderStarted")
        }
        sorting=mode
    }
    func move(_ chat:Chat,to group:ChatGroup,before next:String?=nil){
        guard let i=chats.firstIndex(where:{$0.id==chat.id}),groups.contains(where:{$0.id==group.id}) else{return}
        guard sorting == .manual else {chats[i].sectionID=group.id;return}
        guard next != chat.id else{return}
        var updated=chats
        var moving=updated.remove(at:i)
        moving.sectionID=group.id
        let index=updated.firstIndex{$0.id==next && section($0)==group.id} ?? updated.endIndex
        updated.insert(moving,at:index)
        chats=updated
    }
    func reorder(_ id:String,over target:String) {
        guard id != target,let from=groups.firstIndex(where:{$0.id==id}),
              let to=groups.firstIndex(where:{$0.id==target}) else{return}
        var updated=groups
        let moving=updated.remove(at:from)
        updated.insert(moving,at:to)
        groups=updated
    }
    func toggle(_ g:ChatGroup){
        if let i=groups.firstIndex(where:{$0.id==g.id}) {groups[i].collapsed.toggle()}
    }
    func valid(_ name:String,except id:String?)->Bool {
        let clean=name.trimmingCharacters(in:.whitespacesAndNewlines)
        return !clean.isEmpty && clean.count<=60 && !groups.contains{$0.id != id && $0.name.localizedCaseInsensitiveCompare(clean) == .orderedSame}
    }
    func storeGroup(_ name:String,id:String?){
        guard valid(name,except:id) else{return}
        let clean=name.trimmingCharacters(in:.whitespacesAndNewlines)
        if let id,let i=groups.firstIndex(where:{$0.id==id}) {groups[i].name=clean}
        else {groups.insert(ChatGroup(name:clean),at:0)}
    }
    func deleteGroup(_ g:ChatGroup){
        guard g.id != ChatGroup.inbox.id else{return}
        chats=chats.map{ c in var copy=c;if c.sectionID==g.id {copy.sectionID=nil};return copy }
        groups.removeAll{$0.id==g.id}
        if let i=groups.firstIndex(where:{$0.id==ChatGroup.inbox.id}) {groups[i].collapsed=false}
    }
    @Published var chats:[Chat]=[] {didSet{UserDefaults.standard.set(try? JSONEncoder().encode(chats),forKey:"chats");captureChanges()}}
    @Published var signals=[Signal]()
    @Published var error=""
    @Published var access="Enable visit tracking"
    @Published var observed=[String:String]()
    var sampleTime:Date?
    func applySnapshot(_ sample:[String:String], at time:Date?=nil){
        // Earlier Observers called every ChatGPT Send button "Idle", even
        // while a response was in progress. Never treat this as completion.
        var fresh=sample
        // Send is also visible during some active turns. It is not a task signal.
        for (id,value) in sample where id.hasPrefix("ChatGPT/") && ["Idle","Send visible"].contains(value) {
            fresh.removeValue(forKey:id)
        }
        var revised=chats
        var changed=false
        for i in revised.indices where revised[i].regular {
            let c=revised[i]
            // Save a new state immediately, checkpoint ongoing samples, and
            // capture the last real sample when this row leaves the screen.
            if let value=fresh[c.id],let time {
                if c.reading?.status != value || time.timeIntervalSince(c.reading?.time ?? .distantPast)>=60 {
                    revised[i].reading=Reading(status:value,time:time)
                    changed=true
                }
            } else if let previous=observed[c.id],let previousTime=sampleTime {
                revised[i].reading=Reading(status:previous,time:previousTime)
                changed=true
            }
        }
        if changed {chats=revised}
        sampleTime=time
        if fresh != observed {observed=fresh}
    }
    func historical(_ c:Chat)->Reading? {
        guard remoteSample(c)==nil,c.regular,c.manual==nil,observed[c.id]==nil else{return nil}
        if c.service=="ChatGPT",let r=c.reading,["Idle","Send visible"].contains(r.status) {return nil}
        return c.reading
    }
    func display(_ c:Chat)->String {
        if let a=remoteSample(c) {
            return Reading(status:a.value.status,time:Date(timeIntervalSince1970:a.time)).label()+" · remote"
        }
        if let old=historical(c){return old.label()}
        if c.service=="ChatGPT" && c.manual==nil && observed[c.id]=="Running" {return "Running · live"}
        let value=status(c)
        if c.service=="ChatGPT" && value=="No reading" {return "Awaiting update"}
        return value + (c.manual==nil && value != "Unknown" && value != "No reading" ? " · auto":"")
    }
    var monitor:Timer?
    let defaults=UserDefaults.standard
    let feed=UserDefaults(suiteName:observerID)!
    var enabled:Bool { defaults.bool(forKey:"observeVisits") }
    func enable(){
        defaults.set(true,forKey:"observeVisits")
        defaults.synchronize()
        access="Connecting…"
        let url=Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("ChatShelf Observer.app")
        let config=NSWorkspace.OpenConfiguration()
        config.activates=false
        NSWorkspace.shared.openApplication(at:url,configuration:config){_,err in
            if let err { Task { @MainActor in self.error=err.localizedDescription;self.access="Retry observer" } }
        }
    }
    func pause(){
        defaults.set(false,forKey:"observeVisits")
        applySnapshot([:]);access="Enable visit tracking"
    }
    func receive(){
        guard enabled else{return}
        guard let snapshot=feed.dictionary(forKey:"snapshot"),let heartbeat=snapshot["heartbeat"] as? Double,Date().timeIntervalSince1970-heartbeat<12 else{
            if NSRunningApplication.runningApplications(withBundleIdentifier:observerID).isEmpty {access="Retry observer"}
            applySnapshot([:]);return
        }
        let trusted=snapshot["trusted"] as? Bool == true
        let label=trusted ? "Tracking visits":"Allow Accessibility"
        if access != label {access=label}
        let fresh=snapshot["states"] as? [String:String] ?? [:]
        let ended=observed.contains{key,value in key.hasPrefix("ChatGPT/") && value=="Running" && fresh[key] != "Running"}
        applySnapshot(trusted ? fresh:[:],at:Date(timeIntervalSince1970:heartbeat))
        if ended || fresh.values.contains("Ended") {refresh(titles:true)}
        guard trusted,let visits=snapshot["visits"] as? [String:Double] else{return}
        for i in chats.indices {
            if let t=visits[chats[i].id],t>chats[i].order.timeIntervalSince1970,t<=Date().timeIntervalSince1970 {
                chats[i].visited=Date(timeIntervalSince1970:t)
            }
        }
    }
    func automatic(_ c:Chat)->String? {
        if let a=remoteSample(c){return a.value.status}
        let state=observed[c.id],local=signal(c)?.status
        if let state,state != "Idle" {return state}
        if let local,local != "Unknown" {return local}
        return state ?? local
    }
    func status(_ c:Chat)->String {c.manual ?? automatic(c) ?? historical(c)?.status ?? (c.regular ? "No reading":"Unknown")}
    var trackedCacheFiles=[URL]()
    var knownFiles=Set<String>()
    var lastTitleCheck=Date.distantPast
    var pendingTitles=false
    var busy=false
    var timer:Timer?
    init(){
        if let d=UserDefaults.standard.data(forKey:"chats"),let list=try? JSONDecoder().decode([Chat].self,from:d){chats=list}
        if let data=defaults.data(forKey:"chatGroups"),let saved=try? JSONDecoder().decode([ChatGroup].self,from:data),saved.contains(where:{$0.id==ChatGroup.inbox.id}) {groups=saved}
        startSync()
        if enabled {enable()}
        monitor=Timer.scheduledTimer(withTimeInterval:0.8,repeats:true){[weak self] _ in Task { @MainActor in self?.receive() }}
        refresh()
        timer=Timer.scheduledTimer(withTimeInterval:15,repeats:true){[weak self] _ in Task { @MainActor in self?.refresh() }}
    }
    func refresh(titles:Bool=false){
        if titles {pendingTitles=true}
        guard !busy else{return}
        let check=pendingTitles || -lastTitleCheck.timeIntervalSinceNow>180
        pendingTitles=false
        if check {lastTitleCheck=Date()}
        busy=true
        let ids=Set(chats.map(\.id))
        Task {
            let items=await Task.detached(priority:.utility){discover(ids)}.value
            let paths=trackedCacheFiles
            let previouslyListed=knownFiles
            let result=await Task.detached(priority:.utility){NativeTitles.cached(ids,known:check ? nil:paths,previous:previouslyListed)}.value
            trackedCacheFiles=result.paths
            knownFiles=result.listed
            let cached=result.titles
            signals=items
            var revised=chats
            for i in revised.indices {
                let c=revised[i]
                if c.service=="ChatGPT",observed[c.id]==nil,let reading=result.readings[c.id],
                   c.reading.map({["Send visible","Idle"].contains($0.status) || reading.time>$0.time ||
                      ($0.status=="Ended" && ["Done","Stopped","Failed"].contains(reading.status) && reading.time >= $0.time.addingTimeInterval(-5))}) ?? true {
                    revised[i].reading=reading
                }
                if let name=cached[c.id.lowercased()] ?? signal(c)?.chat.title, !name.isEmpty {
                    // The last local name can lag a rename received from another Mac.
                    if replica != nil && c.nativeTitle==name {continue}
                    revised[i].title=name
                    revised[i].nativeTitle=name
                }
            }
            if revised.map({$0.reading?.time}) != chats.map({$0.reading?.time}) || revised.map({$0.reading?.status}) != chats.map({$0.reading?.status}) || revised.map({$0.title}) != chats.map({$0.title}) || revised.map({$0.nativeTitle}) != chats.map({$0.nativeTitle}) {chats=revised}
            busy=false
            if pendingTitles {refresh(titles:true)}
        }
    }
    func signal(_ c:Chat)->Signal? { signals.first{$0.chat.id==c.id} }
    func save(_ c:Chat){
        if let i=chats.firstIndex(where:{$0.id==c.id}) {
            chats[i].manual=c.manual
        } else { var copy=c;copy.nativeTitle=signal(c)?.chat.title;chats.append(copy);pendingTitles=true }
        refresh()
    }
    func open(_ c:Chat){
        let app=c.service.hasPrefix("Claude") ? "Claude":"ChatGPT"
        let target=URL(fileURLWithPath:"/Applications/"+app+".app")
        guard FileManager.default.fileExists(atPath:target.path),let url=URL(string:c.link) else{error="Could not locate "+app+" in Applications.";return}
        NSWorkspace.shared.open([url],withApplicationAt:target,configuration:.init()){_,err in
            Task { @MainActor in
                if let err {self.error=err.localizedDescription}
                else if let i=self.chats.firstIndex(where:{$0.id==c.id}) {self.chats[i].visited=Date()
                    if ["ChatGPT","Claude"].contains(c.service) {
                        try? await Task.sleep(for:.seconds(5))
                        self.refresh(titles:true)
                    }
                }
            }
        }
    }
}
// Keep dragging through long sections without changing the saved expansion states.
struct GroupScrollAssist:NSViewRepresentable {
    let cursorY:CGFloat?
    let viewport:CGRect
    final class Probe:NSView {
        var timer:Timer?
        var step:CGFloat=0
        func update(_ amount:CGFloat) {
            step=amount
            if step==0 {timer?.invalidate();timer=nil;return}
            guard timer==nil else{return}
            let t=Timer(timeInterval:0.035,repeats:true){[weak self] t in
                MainActor.assumeIsolated {
                    guard let self,let scroll=self.enclosingScrollView,let doc=scroll.documentView else {t.invalidate();self?.timer=nil;return}
                    let clip=scroll.contentView
                    var point=clip.bounds.origin
                    point.y=min(max(0,doc.frame.height-clip.bounds.height),max(0,point.y+self.step))
                    if point != clip.bounds.origin {clip.scroll(to:point);scroll.reflectScrolledClipView(clip)}
                }
            }
            timer=t
            RunLoop.main.add(t,forMode:.common)
        }
    }
    func makeNSView(context:Context)->Probe {Probe()}
    func updateNSView(_ view:Probe,context:Context){
        guard let y=cursorY,viewport.height>60 else{view.update(0);return}
        view.update(y<viewport.minY+24 ? -9 : y>viewport.maxY-24 ? 9:0)
    }
    static func dismantleNSView(_ view:Probe,coordinator:()){view.update(0)}
}
struct Board:View {
    @AppStorage("fontSize") private var fontSize = 13
    private var size: CGFloat { CGFloat(fontSize) }
    private var caption: Font { .system(size: max(9, size - 2)) }
    @ObservedObject var shelf:Shelf
    @State var adding=false
    @State var rowFrames=[String:CGRect]()
    @State var query=""
    @State var raw=""
    @State var service="ChatGPT"
    @State var editingGroup=false
    @State var editID:String?
    @State var groupName=""
    @State var frames=[String:CGRect]()
    @GestureState var groupDrag:(id:String,point:CGPoint)?
    @State var viewport=CGRect.zero
    func groupTarget(_ p:CGPoint)->ChatGroup? {
        guard viewport.insetBy(dx:-12,dy:-30).contains(p) else{return nil}
        let y=max(viewport.minY+1,min(viewport.maxY-1,p.y))
        let visible=shelf.groups.filter{frames[$0.id]?.intersects(viewport)==true}
        return visible.first{(frames[$0.id]?.maxY ?? 0)+4>=y} ?? visible.last
    }
    @GestureState var drag: (id:String,point:CGPoint)?
    func target(_ point:CGPoint)->ChatGroup? {
        shelf.groups.first{ frames[$0.id]?.insetBy(dx:-6,dy:-4).contains(point)==true }
    }
    func insertion(_ point:CGPoint,in group:ChatGroup)->String? {
        guard shelf.sorting == .manual,!group.collapsed else{return nil}
        return shelf.chats.first{c in
            shelf.section(c)==group.id && (rowFrames[c.id]?.midY ?? -.infinity)>point.y
        }?.id
    }
    @State var destination=ChatGroup.inbox.id
    func edit(_ group:ChatGroup?=nil){
        editID=group?.id
        groupName=group?.name ?? ""
        editingGroup=true
    }
    func track(_ c:Chat){
        if !shelf.chats.contains(where:{$0.id==c.id}) {
            var copy=shelf.signal(c)?.chat ?? c
            copy.sectionID=destination
            shelf.save(copy)
            if let g=shelf.groups.first(where:{$0.id==destination}),g.collapsed {shelf.toggle(g)}
        }
        adding=false;query=""
    }

    var body:some View {
        VStack(spacing:12){
            HStack {
                Label(adding ? "Add a chat":"ChatShelf",systemImage:"bubble.left.and.bubble.right.fill").font(.system(size:size+4, weight:.bold))
                Spacer()
                if !adding {
                    Button{edit()} label:{Image(systemName:"folder.badge.plus")}.accessibilityLabel("New section").help("New section")
                    Menu {
                        Picker("Sort chats",selection:Binding(get:{shelf.sorting},set:{shelf.chooseSort($0)})){
                            ForEach(ChatSort.allCases,id:\.self){mode in Text(mode.rawValue).tag(mode)}
                        }.pickerStyle(.inline)
                    } label:{Image(systemName:"arrow.up.arrow.down")}
                    .menuIndicator(.hidden).fixedSize().accessibilityLabel("Sort chats").help("Sort chats")
                    Button{ shelf.refresh(titles:true) } label:{Image(systemName:"arrow.clockwise")}
                }
                Button(adding ? "Cancel":"+ Add"){adding.toggle();query="";raw="";destination=ChatGroup.inbox.id}.buttonStyle(.borderedProminent)
            }
            if adding {
                if shelf.groups.count>1 {
                    Picker("Section",selection:$destination){ForEach(shelf.groups){g in Text(g.name).tag(g.id)}}
                }
                let isLink=raw.contains("://")
                let parsed=Chat.parse(raw,service)
                TextField("Paste a private conversation link or ID",text:$raw)
                HStack {
                    if isLink,let parsed {
                        Label(parsed.service,systemImage:"checkmark.circle.fill").foregroundStyle(.teal)
                    } else if isLink {
                        Text("Unrecognized link").foregroundStyle(.orange)
                    } else {
                        Picker("Service",selection:$service){ForEach(services,id:\.self){Text($0)}}.labelsHidden().frame(width:125 + max(0,size-13)*6)
                    }
                    Spacer()
                    Button("Track"){
                        if let c=parsed {track(c)}
                    }.disabled(parsed==nil)
                }
                Text(isLink ? (parsed == nil ? "Paste the private link to an existing conversation." : "Service detected from the link.") : "Paste a link to detect the service automatically, or choose a service for a bare ID.").font(caption).foregroundStyle(.secondary)
                Divider()
                Text("Local coding sessions").font(.system(size:size, weight:.semibold)).frame(maxWidth:.infinity,alignment:.leading)
            }
            TextField("Search by title or service",text:$query).textFieldStyle(.roundedBorder)
            let list = adding ? shelf.signals.map(\.chat).filter{c in !shelf.chats.contains{$0.id==c.id}} : shelf.ordered
            let visible=list.filter{query.isEmpty || ($0.service+" "+$0.title).localizedCaseInsensitiveContains(query)}
            if !adding && query.isEmpty {
                ScrollView {
                    VStack(spacing:8) {
                        ForEach(shelf.groups){group in
                            block(group,rows:visible.filter{shelf.section($0)==group.id})
                        }
                    }.background(GroupScrollAssist(cursorY:groupDrag?.point.y ?? drag?.point.y,viewport:viewport).allowsHitTesting(false))
                }.onGeometryChange(for:CGRect.self){$0.frame(in:.global)} action:{viewport=$0}
            } else if visible.isEmpty {
                Spacer()
                Image(systemName:"bubble.left.and.text.bubble.right").font(.largeTitle).foregroundStyle(.secondary)
                Text(list.isEmpty && !adding ? "Track a conversation":"No matching sessions").font(.system(size:size, weight:.semibold))
                if !adding && list.isEmpty {Button("Add a chat or browse local sessions"){adding=true}}
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(spacing:0){
                        ForEach(visible){c in
                            chatRow(c)
                            Divider()
                        }
                    }
                }
            }
            if !shelf.error.isEmpty {Text(shelf.error).foregroundStyle(.red).onTapGesture{shelf.error=""}}
            HStack {
                if adding {Text("Select a session to track it.").font(caption)}
                else {
                    VStack(alignment:.leading,spacing:3){
                        Text(shelf.sorting.rawValue).font(caption).foregroundStyle(.secondary)
                        if shelf.access=="Tracking visits" || shelf.access=="Allow Accessibility" {
                            Menu(shelf.access) {
                                Button("Open Accessibility Settings"){NSWorkspace.shared.open(URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)}
                                Button("Pause tracking"){shelf.pause()}
                            }.menuStyle(.borderlessButton).fixedSize().font(.system(size:12))
                        } else {
                            Button(shelf.access){shelf.enable()}.buttonStyle(.link).font(.system(size:12))
                        }
                    }
                }
                Spacer()
                SettingsLink {
                    Image(systemName:shelf.syncError.isEmpty ? (shelf.replica==nil ? "gearshape":"icloud"):"exclamationmark.icloud")
                }.help("Sync File Settings").accessibilityLabel("Sync File Settings")
                ControlGroup {
                    Button("A−"){fontSize -= 1}.disabled(fontSize <= 10).help("Decrease text size (⌘−)")
                    Button("\(fontSize) pt"){fontSize = 13}.help("Reset text size (⌘0)")
                    Button("A+"){fontSize += 1}.disabled(fontSize >= 22).help("Increase text size (⌘+)")
                }.font(.system(size:12)).fixedSize()
                Button("Quit"){NSApp.terminate(nil)}.buttonStyle(.plain)
            }
        }.font(.system(size:size)).padding(16)
        .frame(minWidth:435 + max(0,size-13)*17,minHeight:480 + max(0,size-13)*12)

        .sheet(isPresented:$editingGroup){
            VStack(alignment:.leading,spacing:14){
                Text(editID==nil ? "New section":"Rename section").font(.headline)
                TextField("Section name",text:$groupName).textFieldStyle(.roundedBorder)
                let valid=shelf.valid(groupName,except:editID)
                if !valid && !groupName.isEmpty {
                    Text("Choose a unique name with 1–60 characters.").font(.caption).foregroundStyle(.secondary)
                }
                HStack {
                    Spacer()
                    Button("Cancel"){editingGroup=false}.keyboardShortcut(.cancelAction)
                    Button(editID==nil ? "Create":"Save"){
                        shelf.storeGroup(groupName,id:editID);query="";editingGroup=false
                    }.keyboardShortcut(.defaultAction).disabled(!valid)
                }
            }.padding(20).frame(width:340)
        }
    }
    func block(_ group:ChatGroup,rows:[Chat])->some View {
        let index=shelf.groups.firstIndex(where:{$0.id==group.id}) ?? 0
        let origin=shelf.groups.firstIndex(where:{$0.id==groupDrag?.id}) ?? index
        let moving=groupDrag?.id==group.id
        let landing=groupDrag.map{groupTarget($0.point)?.id==group.id && !moving} ?? false
        let active=drag.map{target($0.point)?.id==group.id} ?? false
        let manualDrop=active && shelf.sorting == .manual
        let next=drag.flatMap{insertion($0.point,in:group)}
        return VStack(spacing:0){
            HStack(spacing:6){
                HStack(spacing:8){
                        if shelf.groups.count>1 {
                            Image(systemName:"line.3.horizontal").font(.caption).foregroundStyle(.secondary)
                        }
                        Image(systemName:group.collapsed ? "chevron.right":"chevron.down").font(.caption.bold()).frame(width:12)
                        Text(group.name).font(.system(size:size,weight:.semibold)).lineLimit(1)
                        Text(String(rows.count)).font(caption).foregroundStyle(.secondary)
                        Spacer()
                }.contentShape(Rectangle())
                .onTapGesture {shelf.toggle(group)}
                .simultaneousGesture(DragGesture(minimumDistance:5,coordinateSpace:.global)
                    .updating($groupDrag){v,state,_ in
                        if shelf.groups.count>1 {state=(group.id,v.location)}
                    }
                    .onEnded{v in
                        if let g=groupTarget(v.location){shelf.reorder(group.id,over:g.id)}
                    })
                .accessibilityElement(children:.combine).accessibilityAddTraits(.isButton)
                .accessibilityAction {shelf.toggle(group)}
                .help("Click to expand or collapse. Drag to reorder sections.")
                Menu {
                    if shelf.groups.count>1 {
                        Button("Move up"){if index>0 {shelf.reorder(group.id,over:shelf.groups[index-1].id)}}.disabled(index==0)
                        Button("Move down"){if index+1<shelf.groups.count {shelf.reorder(group.id,over:shelf.groups[index+1].id)}}.disabled(index+1>=shelf.groups.count)
                        Divider()
                    }
                    Button("Rename section…"){edit(group)}
                    if group.id != ChatGroup.inbox.id {
                        let defaultName=shelf.groups.first(where:{$0.id==ChatGroup.inbox.id})?.name ?? ChatGroup.inbox.name
                        Button("Delete section and move chats to “\(defaultName)”"){shelf.deleteGroup(group)}
                    }
                } label:{Image(systemName:"ellipsis")}.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel("Section options")
            }.padding(.horizontal,9).padding(.vertical,7)
                .background(.quaternary,in:RoundedRectangle(cornerRadius:7))
                .contextMenu {Button("Rename section…"){edit(group)}}
            if !group.collapsed {
                if rows.isEmpty {
                    Text(shelf.groups.count==1 ? "Use + Add to track a chat." : "Drag chats here")
                        .font(caption).foregroundStyle(.secondary).frame(maxWidth:.infinity).padding(.vertical,10)
                }
                ForEach(rows){c in
                    chatRow(c).contentShape(Rectangle())
                        .onGeometryChange(for:CGRect.self){$0.frame(in:.global)} action:{rect in rowFrames[c.id]=rect}
                        .overlay(alignment:next == nil ? .bottom:.top){
                            if manualDrop && (next==c.id || (next==nil && rows.last?.id==c.id)){
                                Capsule().fill(Color.accentColor).frame(height:3).allowsHitTesting(false)
                            }
                        }
                        .opacity(drag?.id==c.id ? 0.45:1)
                        .simultaneousGesture(DragGesture(minimumDistance:5,coordinateSpace:.global)
                            .updating($drag){value,state,_ in state=(c.id,value.location)}
                            .onEnded{value in
                                if let g=target(value.location) {
                                    if g.id==group.id && (shelf.sorting != .manual || rowFrames[c.id]?.contains(value.location)==true){return}
                                    shelf.move(c,to:g,before:insertion(value.location,in:g))
                                }
                            })
                    Divider()
                }
            }
        }.contentShape(Rectangle())
        .opacity(moving ? 0.5:1)
        .overlay(alignment:origin<index ? .bottom:.top){
            if landing {Capsule().fill(Color.accentColor).frame(height:3).allowsHitTesting(false)}
        }
        .overlay(RoundedRectangle(cornerRadius:8).stroke(landing ? Color.accentColor.opacity(0.5):Color.clear,lineWidth:1).allowsHitTesting(false))
        .overlay(RoundedRectangle(cornerRadius:8).stroke(active ? Color.accentColor:Color.clear,lineWidth:2).allowsHitTesting(false))
        .onGeometryChange(for:CGRect.self){$0.frame(in:.global)} action:{rect in frames[group.id]=rect}
    }
    func chatRow(_ c:Chat)->some View {
        HStack {
            if !adding {
                if shelf.sorting == .manual && query.isEmpty {
                    Image(systemName:"line.3.horizontal").font(.caption).foregroundStyle(.secondary).help("Drag to reorder chats")
                }
                let status=shelf.status(c)
                let old=shelf.historical(c)
                Circle().fill(old == nil ? light(status).0 : Color.clear)
                    .overlay(Circle().strokeBorder(light(status).0,lineWidth:2))
                    .frame(width:size*0.78,height:size*0.78)
                    .accessibilityLabel(shelf.display(c))
                    .help(old.map{"Last observed \($0.status) on \($0.time.formatted())"} ?? status)
            }
            VStack(alignment:.leading,spacing:5){
                    HStack {
                        Text(c.service).font(caption.bold()).foregroundStyle(c.service.hasPrefix("Claude") ? Color.orange:Color.teal)
                        Spacer()
                        Group {
                            if let d=adding ? c.date:c.visited {Text(d,style:.relative)}
                            else {Text("No visit yet")}
                        }.font(caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Text(c.title).lineLimit(2).multilineTextAlignment(.leading)
            }.contentShape(Rectangle())
            .onTapGesture {if adding {track(c)} else {shelf.open(c)}}
            .accessibilityElement(children:.combine).accessibilityAddTraits(.isButton)
            .accessibilityAction {if adding {track(c)} else {shelf.open(c)}}
            if adding {Button("Add"){track(c)}}
            else {options(c)}
        }.padding(.vertical,10)
    }
    func options(_ c:Chat)->some View {
        let auto=shelf.automatic(c)
        let old=shelf.historical(c)
        return Menu {
            if let a=shelf.remoteSample(c) {
                Text("Observed on "+a.value.computer+" at "+Date(timeIntervalSince1970:a.time).formatted())
                Divider()
            }
            if shelf.status(c)=="Ended" {Text("Generation ended. Final result unconfirmed.")}
            if let old {
                Text("Last recorded \(old.status) · \(old.time.formatted())")
                if c.service=="ChatGPT" {Text("ChatGPT may have a newer reply in progress.")}
                Divider()
            }
            if auto != nil || c.manual != nil {Button("Automatic"){var copy=c;copy.manual=nil;shelf.save(copy)}}
            ForEach(states,id:\.self){s in
                Button(s){var copy=c;copy.manual=s;shelf.save(copy)}
            }
            Divider()
            if shelf.groups.count>1 {
                Menu("Move to section"){
                    ForEach(shelf.groups){g in
                        Button(g.name){shelf.move(c,to:g)}.disabled(shelf.section(c)==g.id)
                    }
                }
            }
            Button("Copy link"){NSPasteboard.general.clearContents();NSPasteboard.general.setString(c.link,forType:.string)}
            Button("Remove from list",role:.destructive){shelf.chats.removeAll{$0.id==c.id}}
        } label:{
            Text(shelf.display(c)).font(caption)
        }.fixedSize().help("Change status, copy link or remove")
    }
}
struct Shortcuts:View {
    @ObservedObject var shelf:Shelf
    @Environment(\.openWindow) var openWindow
    var body:some View {
        Button("Show ChatShelf"){openWindow(id:"board");NSApp.activate(ignoringOtherApps:true);shelf.refresh()}
        Divider()
        ForEach(shelf.ordered){c in
            let label = shelf.display(c)
            let dot = light(shelf.status(c)).1
            Button("\(dot) \(c.service) · \(c.title.prefix(38)) — \(label)"){shelf.open(c)}
        }
        Divider()
        Button("Quit ChatShelf"){NSApp.terminate(nil)}
    }
}
@main struct ChatShelf:App {
    @StateObject var shelf=Shelf()
    @AppStorage("fontSize") private var fontSize = 13
    var body:some Scene {
        Window("ChatShelf",id:"board"){Board(shelf:shelf)}.defaultSize(width:490,height:610)
        .commands {
            CommandGroup(after: .toolbar) {
                Divider()
                Button("Increase Text Size"){fontSize += 1}.keyboardShortcut("+").disabled(fontSize >= 22)
                Button("Decrease Text Size"){fontSize -= 1}.keyboardShortcut("-").disabled(fontSize <= 10)
                Button("Reset Text Size"){fontSize = 13}.keyboardShortcut("0")
            }
        }
        Settings {SyncSettings(shelf:shelf)}
        MenuBarExtra("ChatShelf",systemImage:"bubble.left.and.bubble.right.fill"){Shortcuts(shelf:shelf)}
    }
}
