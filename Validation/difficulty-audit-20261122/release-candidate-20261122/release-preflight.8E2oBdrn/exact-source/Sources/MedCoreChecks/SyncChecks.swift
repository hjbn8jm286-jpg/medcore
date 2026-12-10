import Foundation
import MedCoreCore

private actor TestCloud:PrivateSyncTransport{
    var rows:[String:SyncRecord]=[:];var version:Int64=0
    func push(userID:String,deviceID:String,records:[SyncRecord])async throws->SyncPushReply{
        var acks:[SyncAcknowledgment]=[];var competing:[SyncRecord]=[]
        for var record in records{
            let key=userID+":"+record.entity.rawValue+":"+record.id
            if let old=rows[key],old.revision==record.revision{acks.append(.init(entity:record.entity,id:record.id,revision:record.revision,serverVersion:old.syncVersion));continue}
            if let old=rows[key],old.syncVersion>record.syncVersion{competing.append(old);continue}
            version+=1;record.syncVersion=version;rows[key]=record
            acks.append(.init(entity:record.entity,id:record.id,revision:record.revision,serverVersion:version))
        };return .init(acknowledgments:acks,competingRecords:competing)
    }
    func pull(userID:String,deviceID:String,cursor:String,limit:Int)async throws->SyncPage{
        let records=rows.values.filter{$0.userID==userID && $0.syncVersion>(Int64(cursor) ?? 0)}.sorted{$0.syncVersion<$1.syncVersion}
        let page=Array(records.prefix(limit));return .init(records:page,cursor:String(page.last?.syncVersion ?? Int64(cursor) ?? 0),hasMore:records.count>limit)
    }
}
private actor TestApply:PrivateSyncAdapter{
    var rows:[String:SyncRecord]=[:]
    func set(_ record:SyncRecord){rows[record.id]=record}
    func applyRemote(_ record:SyncRecord,expectedLocalRevision:UUID?)async throws{guard rows[record.id]?.revision==expectedLocalRevision else{throw SyncFailure.concurrentChange};rows[record.id]=record}
    func copyForConflict(_ record:SyncRecord)async throws->SyncRecord{var copy=record;copy.id=UUID().uuidString;copy.revision=UUID();copy.syncVersion=0;rows[copy.id]=copy;return copy}
    func payload(_ id:String)->Data?{rows[id]?.payload}
}
private struct OfflineTransport:PrivateSyncTransport{
    func push(userID:String,deviceID:String,records:[SyncRecord])async throws->SyncPushReply{throw URLError(.notConnectedToInternet)}
    func pull(userID:String,deviceID:String,cursor:String,limit:Int)async throws->SyncPage{throw URLError(.notConnectedToInternet)}
}
func syncChecks()async throws{
    let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let a=try SyncLedger(directory:root.appendingPathComponent("a"),userID:"user")
    let b=try SyncLedger(directory:root.appendingPathComponent("b"),userID:"user")
    let server=TestCloud();let applyA=TestApply();let applyB=TestApply()
    let engineA=SyncEngine(userID:"user",deviceID:"A",ledger:a,transport:server,adapter:applyA)
    let engineB=SyncEngine(userID:"user",deviceID:"B",ledger:b,transport:server,adapter:applyB)
    let initial=SyncRecord(userID:"user",deviceID:"A",entity:.privateKnowledge,id:"note",modifiedAt:Date(timeIntervalSince1970:100),payload:Data("first".utf8),clockTrusted:true)
    try await a.localChange(initial);await applyA.set(initial);try await engineA.synchronize();try await engineB.synchronize()
    try verify(await applyB.payload("note")==initial.payload)
    var newer=initial;newer.payload=Data("local edit".utf8);newer.revision=UUID();newer.syncVersion=1
    try await a.localChange(newer);await applyA.set(newer)
    try await a.acknowledge(.init(entity:.privateKnowledge,id:"note",revision:initial.revision,serverVersion:1))
    try verify(try await a.pending().count==1)
    let offline=SyncEngine(userID:"user",deviceID:"A",ledger:a,transport:OfflineTransport(),adapter:applyA)
    do{try await offline.synchronize()}catch{}
    let failed=try await a.status();try verify(failed.pending==1 && failed.failures==1 && failed.lastError != nil)
    var changed=try await b.record(entity:.privateKnowledge,id:"note")!;changed.payload=Data("concurrent".utf8);changed.revision=UUID();changed.modifiedAt=newer.modifiedAt
    try await b.localChange(changed);await applyB.set(changed)
    try await engineA.synchronize();try await engineB.synchronize()
    let conflicts=try await b.conflicts();try verify(conflicts.count==1)
    try await engineB.resolve(conflicts[0],choice:.cloud)
    try verify(await applyB.payload("note")==newer.payload)
    let isolated=try SyncLedger(directory:root.appendingPathComponent("b"),userID:"different-user")
    try verify(try await isolated.pending().isEmpty)
    var rejected=false;do{try await isolated.localChange(initial)}catch{rejected=true};try verify(rejected)
    let reopened=try SyncLedger(directory:root.appendingPathComponent("a"),userID:"user")
    try verify(try await reopened.status().pending==0)
    let identity=try await a.canonicalID(entity:.privateQuestion,localID:"42")
    try verify(try await reopened.canonicalID(entity:.privateQuestion,localID:"42")==identity)
    try verify(try await a.localID(entity:.privateQuestion,canonicalID:identity)=="42")
    try verify(try await isolated.canonicalID(entity:.privateQuestion,localID:"42") != identity)
    try verify(try await a.canonicalID(entity:.privateKnowledge,localID:"42") != identity)
    try await b.bindIdentity(entity:.privateQuestion,localID:"99",canonicalID:identity)
    try await b.bindIdentity(entity:.privateQuestion,localID:"99",canonicalID:identity)
    try verify(try await b.localID(entity:.privateQuestion,canonicalID:identity)=="99")
    rejected=false;do{try await b.bindIdentity(entity:.privateQuestion,localID:"100",canonicalID:identity)}catch{rejected=true};try verify(rejected)
    rejected=false;do{try await b.bindIdentity(entity:.privateQuestion,localID:"99",canonicalID:"replacement")}catch{rejected=true};try verify(rejected)
    try verify(try await b.canonicalID(entity:.privateQuestion,localID:"99")==identity)
    rejected=false;do{_ = try await a.canonicalID(entity:.attempt,localID:"")}catch{rejected=true};try verify(rejected)
    print("PASS: stable identity reopen, reverse lookup, cross-device binding, account/entity isolation, remap rejection")
    // The engine bounds each turn to 10 uploads of at most 5 records.
    // Drain this 225-record backlog across at most 5 turns, keeping that safety bound.
    for index in 0..<225 {
        let record = SyncRecord(userID:"user", deviceID:"A", entity:.privateKnowledge, id:"bulk-\(index)", payload:Data())
        try await a.localChange(record)
        await applyA.set(record)
    }
    for _ in 0..<5 {
        let before=try await a.status().pending
        if before==0 { break }
        try await engineA.synchronize()
        try verify(try await a.status().pending < before)
    }
    try verify(try await a.status().pending == 0)
    try await engineB.synchronize()
    try verify(await applyB.payload("bulk-224") == Data())
    print("PASS: 225 queued offline edits uploaded over bounded turns and pulled across multiple pages")
    let registry=SyncAdapterRegistry();rejected=false
    do{try await registry.applyRemote(initial,expectedLocalRevision:nil)}catch SyncFailure.unsupportedEntity{rejected=true};try verify(rejected)
    print("PASS: two-device adapter simulation, incremental cursor, stale-ack safety, offline retention, equal-time conflict resolution, account isolation, persistent ledger, unregistered entity rejection")
}

func knowledgeSyncAdapterChecks()async throws {
    let largeRecords = (0..<5).map { index in
        SyncRecord(userID:"batch",deviceID:"mac",entity:.privateKnowledge,id:String(index),payload:Data(repeating:42,count:900_000))
    }
    let batch = try SyncUploadBatch.prefix(userID:"batch",deviceID:"mac",records:largeRecords)
    try verify(batch.count==3 && batch.map(\.id)==["0","1","2"])
    let remainder = try SyncUploadBatch.prefix(userID:"batch",deviceID:"mac",records:Array(largeRecords.dropFirst(batch.count)))
    try verify(remainder.count==2)
    var oversizedRejected=false
    do {_ = try SyncUploadBatch.prefix(userID:"batch",deviceID:"mac",records:largeRecords,maximumBytes:100)}
    catch {oversizedRejected=true}
    try verify(oversizedRejected)
    print("PASS: encoded-byte upload batching and oversized single-record rejection")

    let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let a=try Store(directory:root.appendingPathComponent("store-a"))
    let b=try Store(directory:root.appendingPathComponent("store-b"))
    let la=try SyncLedger(directory:root.appendingPathComponent("ledger-a"),userID:"user")
    let lb=try SyncLedger(directory:root.appendingPathComponent("ledger-b"),userID:"user")
    let aa=KnowledgeSyncAdapter(store:a,ledger:la,userID:"user",deviceID:"a")
    let ab=KnowledgeSyncAdapter(store:b,ledger:lb,userID:"user",deviceID:"b")
    let cloud=TestCloud()
    let ea=SyncEngine(userID:"user",deviceID:"a",ledger:la,transport:cloud,adapter:aa)
    let eb=SyncEngine(userID:"user",deviceID:"b",ledger:lb,transport:cloud,adapter:ab)
    var point=KnowledgePoint(title:"私人考点",body:"第一版")
    try await a.saveKnowledge(point);_ = try await aa.capturePage()
    try await ea.synchronize();try await eb.synchronize()
    try verify(try await b.privateKnowledge().first?.body=="第一版")
    _ = try await ab.capturePage();try verify(try await lb.pending().isEmpty)
    point.body="第二版";try await a.saveKnowledge(point);_ = try await aa.capturePage()
    try await ea.synchronize();try await eb.synchronize()
    try verify(try await b.privateKnowledge().first?.body=="第二版")
    try await a.deleteKnowledge(point);_ = try await aa.capturePage()
    try await ea.synchronize();try await eb.synchronize()
    try verify(try await b.privateKnowledge().isEmpty)
    _ = try await ab.capturePage();try verify(try await lb.pending().isEmpty)
    var shared=KnowledgePoint(title:"冲突测试",body:"共同基线")
    try await a.saveKnowledge(shared);_ = try await aa.capturePage()
    try await ea.synchronize();try await eb.synchronize()
    shared.body="Mac A 版本";try await a.saveKnowledge(shared);_ = try await aa.capturePage()
    shared.body="Mac B 版本";try await b.saveKnowledge(shared);_ = try await ab.capturePage()
    try await ea.synchronize();try await eb.synchronize()
    let conflict=try await lb.conflicts().first!
    let copy1=try await ab.copyForConflict(conflict.local)
    // Simulate process loss after writing the business copy but before queuing it.
    let reopenedAdapter=KnowledgeSyncAdapter(store:b,ledger:lb,userID:"user",deviceID:"b")
    let copy2=try await reopenedAdapter.copyForConflict(conflict.local)
    try verify(copy1.id==copy2.id && copy1.revision==copy2.revision)
    try await eb.resolve(conflict,choice:.both)
    let both=try await b.privateKnowledge()
    try verify(both.count==2 && both.contains{$0.body=="Mac A 版本"} && both.contains{$0.body=="Mac B 版本"})
    try await eb.synchronize()
    let acknowledged=try await lb.record(entity:.privateKnowledge,id:copy1.id)!
    _ = try await reopenedAdapter.copyForConflict(conflict.local)
    try await lb.queueCopyIfAbsent(copy1)
    try verify(try await lb.record(entity:.privateKnowledge,id:copy1.id)==acknowledged)
    try verify(try await lb.pending().isEmpty)
    print("PASS: knowledge keep-both resolution, crash replay stable copy, acknowledged copy preserved")
    let packageID=UUID().uuidString
    let publicReference=packageID+":7"
    let linked=KnowledgePoint(title:"关联公共题",body:"只同步个人理解",questionReferences:[publicReference])
    try await a.saveKnowledge(linked);_ = try await aa.capturePage()
    try await ea.synchronize();try await eb.synchronize()
    let restoredLink=try await b.privateKnowledge(question:publicReference)
    try verify(restoredLink.count==1 && restoredLink[0].questionReferences==[publicReference])
    // A missing public package must not prevent the private note from being restored.
    try verify(try await b.resolveQuestion(publicReference)==nil)
    let encodedLink=try JSONEncoder().encode(KnowledgeSyncPayload(point:linked))
    let object=try JSONSerialization.jsonObject(with:encodedLink) as! [String:Any]
    try verify(object["schemaVersion"] as? Int==2)
    for bad in [String(repeating:"a",count:64)+":1",packageID+":0",packageID+":-1",packageID+":01",packageID+":1:2"] {
        var denied=false;do{try PublicQuestionSyncReference.validate(bad)}catch{denied=true};try verify(denied)
    }
    print("PASS: public-package knowledge links survive sync without installed resources, versioned payload, nonportable references rejected")
    let target = ExchangeQuestion(textbook:"映射测试",prompt:"目标题",options:["一","二"],answer:0,explanation:"解析")
    let other = ExchangeQuestion(textbook:"映射测试",prompt:"占位题",options:["一","二"],answer:0,explanation:"解析")
    _ = try await a.importQuestions([target])
    _ = try await b.importQuestions([other])
    let sourceQuestion = try await a.page(textbook:"私人 · 映射测试")[0]
    let privateNote = KnowledgePoint(title:"私人题关联",body:"记录",questionReferences:[sourceQuestion.id,publicReference])
    try await a.saveKnowledge(privateNote)
    _ = try await aa.capturePage()
    try await ea.synchronize();try await eb.synchronize()
    let received = try await b.privateKnowledge(search:"私人题关联")[0]
    let portable = received.questionReferences[0]
    try verify(portable.hasPrefix("private:") && received.questionReferences[1]==publicReference)
    try verify(try await b.resolveQuestion(portable)==nil)
    _ = try await b.importQuestions([target])
    let resolved = try await b.resolveQuestion(portable)
    try verify(resolved?.prompt==target.prompt && resolved?.id != sourceQuestion.id)
    try verify(try await b.privateKnowledge(question:resolved!.id).first?.id==privateNote.id)
    _ = try await ab.capturePage()
    try verify(try await lb.pending().isEmpty)
    print("PASS: private links survive missing target, different device row IDs and reverse lookup")
    point.id=UUID().uuidString;point.questionReferences=["unmapped-private-reference"]
    try await a.saveKnowledge(point)
    _ = try await aa.capturePage()
    try verify(await aa.unsupportedRowCount > 0)
    try verify(try await la.pending().allSatisfy { $0.id != point.id })
    print("PASS: real private knowledge adapter create/update/tombstone, no echo, unmapped links retained locally and excluded from uploads")
}
