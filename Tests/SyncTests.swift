import Foundation
@main struct Test {
 static func main() throws {
    let chat=Chat(service:"ChatGPT",key:UUID().uuidString.lowercased(),title:"Sample chat")
    assert(match("Sample chat — ChatGPT",[chat],title:true)==chat.id)
    assert(match(chat.link,[chat])==chat.id)
    var controls=Controls()
    controls.record(["Stop generating"])
    var turn=TurnMonitor()
    let started=turn.resolve(chat.id,controls.status(for:chat.id))
    let pending=turn.resolve(chat.id,"Send visible")
    let ended=turn.resolve(chat.id,"Send visible")
    assert(started=="Running" && pending==nil && ended=="Ended")
    print("PASS integrated observer matching and running-to-ended transition")
    let fm=FileManager.default
    let url=fm.temporaryDirectory.appendingPathComponent(UUID().uuidString+".json")
    defer{try? fm.removeItem(at:url)}
    var groups=[ChatGroup.inbox,ChatGroup(name:"Test")]
    var chats=(1...4).map{Chat(service:"ChatGPT",key:UUID().uuidString.lowercased(),title:"Test \($0)")}
    let ids=chats.map(\.id)
    var a=SharedShelf()
    a.capture(groups,chats,.manual,device:"a")
    _=try SyncDisk.exchange(url,a,create:true)
    var b=try SyncDisk.read(url)
    assert(b==a)
    var empty=SharedShelf()
    empty.capture([.inbox],[],.recent,device:"b")
    let joined=try SyncDisk.exchange(url,empty,join:true)
    assert(joined==a)
    groups[0].name="Renamed"
    groups.reverse()
    chats[0].sectionID=groups[0].id
    chats.removeLast()
    chats.swapAt(1,2)
    a.capture(groups,chats,.manual,device:"a")
    assert(a.ordered(false)==chats.map(\.id))
    var (otherGroups,otherChats)=b.materialize([],[])
    otherGroups[1].name="Other"
    otherChats[0].visited=Date()
    otherChats[3].visited=Date()
    otherChats[2].title="Changed"
    b.capture(otherGroups,otherChats,.manual,device:"b")
    a=try SyncDisk.exchange(url,a)
    b=try SyncDisk.exchange(url,b)
    a=try SyncDisk.exchange(url,a)
    assert(a==b)
    let (g,c)=a.materialize([],[])
    assert(g.map(\.name)==["Other","Renamed"])
    assert(c.map(\.id)==[ids[0],ids[2],ids[1]])
    assert(c[0].visited != nil && c[0].sectionID==groups[0].id && c[1].title=="Changed")
    let staleJoin=try SyncDisk.exchange(url,joined,join:true)
    assert(staleJoin.ordered(false)==a.ordered(false))
    print("PASS create, join, independent rename, move, reorder, offline visit and deletion")
    do {_=try SyncDisk.exchange(url,empty,create:true);fatalError()}catch {}
    try Data("bad".utf8).write(to:url)
    do {_=try SyncDisk.exchange(url,a);fatalError()}catch SyncIssue.invalid {}
    let unchanged=try String(contentsOf:url,encoding:.utf8)
    assert(unchanged=="bad")
    try fm.removeItem(at:url)
    do {_=try SyncDisk.exchange(url,a);fatalError()}catch SyncIssue.missing {}
    print("PASS missing, replaced, and malformed files protected")
    var replacement=b
    replacement.library=UUID().uuidString
    var (rg,rc)=replacement.materialize([],[])
    rg[0].name="Replacement"
    rc.removeLast()
    replacement.capture(rg,rc,.recent,device:"new")
    try JSONEncoder().encode(replacement).write(to:url,options:.atomic)
    var resumed=try SyncDisk.exchange(url,a)
    assert(resumed.library==replacement.library && resumed.ordered(false)==rc.map(\.id))
    assert(resumed.materialize([],[]).0.first?.name=="Replacement")
    rc[0].title="After replacement"
    replacement.capture(rg,rc,.recent,device:"new")
    try JSONEncoder().encode(replacement).write(to:url,options:.atomic)
    resumed=try SyncDisk.exchange(url,resumed)
    assert(resumed.items[rc[0].id]?.title.value=="After replacement")
    assert(SyncFileFilter.matches("ChatShelf.json",query:"ChatShelf.json"))
    assert(SyncFileFilter.matches("TEAM.json",query:"team"))
    assert(!SyncFileFilter.matches("Unrelated.json",query:"ChatShelf.json"))
    assert(!SyncFileFilter.matches("ChatShelf.txt",query:""))
    print("PASS automatic reconnection, subsequent changes, and filename filtering")
 }
}
