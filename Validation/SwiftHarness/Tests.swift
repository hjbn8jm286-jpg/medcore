func expect(_ condition:Bool,_ message:String)throws {if !condition{throw NSError(domain:"SyncHarness",code:1,userInfo:[NSLocalizedDescriptionKey:message])}}
actor HarnessTransport:PrivateSyncTransport {
    var current:[String:SyncRecord]=[:];var changes:[SyncRecord]=[];var receipts:[UUID:Int64]=[:];var pause=false
    func pauseNextPush(){pause=true}
    func push(userID:String,deviceID:String,records:[SyncRecord])async throws->SyncPushReply {
        if pause {pause=false;try await Task.sleep(for:.milliseconds(150))}
        var acknowledgments:[SyncAcknowledgment]=[],competing:[SyncRecord]=[]
        for r in records {
            if let version=receipts[r.revision] {acknowledgments.append(.init(entity:r.entity,id:r.id,revision:r.revision,serverVersion:version));continue}
            if let old=current[r.key],old.syncVersion != r.syncVersion {competing.append(old);continue}
            var accepted=r;accepted.syncVersion=Int64(changes.count+1);current[r.key]=accepted;changes.append(accepted);receipts[r.revision]=accepted.syncVersion
            acknowledgments.append(.init(entity:r.entity,id:r.id,revision:r.revision,serverVersion:accepted.syncVersion))
        }
        return .init(acknowledgments:acknowledgments,competingRecords:competing)
    }
    func pull(userID:String,deviceID:String,cursor:String,limit:Int)async throws->SyncPage {
        let after=Int(cursor) ?? 0
        return .init(records:Array(changes.dropFirst(after).prefix(limit)),cursor:String(min(changes.count,after+limit)),hasMore:after+limit < changes.count)
    }
}
func runHarness()async throws {
    let root=FileManager.default.temporaryDirectory.appendingPathComponent("MedCoreSyncHarness-"+UUID().uuidString)
    try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
    defer {try? FileManager.default.removeItem(at:root)}
    let a=try Store(directory:root.appendingPathComponent("a")),b=try Store(directory:root.appendingPathComponent("b"))
    try expect(try await a.privateSyncOwnership(scope:"scope",claim:true),"claim A")
    try expect(try await b.privateSyncOwnership(scope:"scope",claim:true),"claim B")
    try expect(!(try await a.privateSyncOwnership(scope:"foreign-account",claim:true)),"must not adopt previous account data")
    do {_ = try await a.businessSyncRows(entity:.annotation,scope:"foreign-account");throw NSError(domain:"ownership should reject",code:1)}catch SyncFailure.invalidAccount{}
    let la=try SyncLedger(directory:root.appendingPathComponent("ledger-a"),userID:"alice",endpoint:"https://one.invalid")
    let lb=try SyncLedger(directory:root.appendingPathComponent("ledger-b"),userID:"alice",endpoint:"https://one.invalid")
    let isolated=try SyncLedger(directory:root.appendingPathComponent("ledger-a"),userID:"alice",endpoint:"https://two.invalid")
    let aa=BusinessSyncAdapter(store:a,ledger:la,userID:"alice",deviceID:"device-a",scope:"scope")
    let ab=BusinessSyncAdapter(store:b,ledger:lb,userID:"alice",deviceID:"device-b",scope:"scope")
    let transport=HarnessTransport()
    let ea=SyncEngine(userID:"alice",deviceID:"device-a",ledger:la,transport:transport,adapter:aa)
    let eb=SyncEngine(userID:"alice",deviceID:"device-b",ledger:lb,transport:transport,adapter:ab)
    let reference=UUID().uuidString+":1",attemptID=UUID().uuidString
    try await a.executeForTest("INSERT INTO annotations VALUES('\(reference)','first',1,0); INSERT INTO mistakes VALUES('\(reference)',100); INSERT INTO attempts VALUES('\(attemptID)','\(reference)',0,0,100,2.5,NULL)")
    try await aa.captureLocalChanges()
    try expect(try await la.pending().count == 3,"capture 3 entities")
    try expect(try await isolated.pending().isEmpty,"endpoint ledger partition")
    try await ea.synchronize();try await eb.synchronize()
    try expect(try await b.businessSyncRows(entity:.attempt,scope:"scope").count==1,"apply attempt")
    var notes=try await b.businessSyncRows(entity:.annotation,scope:"scope")
    try expect(try JSONDecoder().decode(BusinessSyncPayload.self,from:notes[0].payload).values["note"]!! == "first","apply note/favorite")
    // Structured responses contain private answers only, never an arbitrary embedded Question object.
    let response=String(decoding:try JSONEncoder().encode(RecordedResponse(selectedIndices:[0,1],text:"my private answer",grading:"automatic_exact_set")),as:UTF8.self)
    try await a.executeForTest("UPDATE attempts SET response='\(response)' WHERE id='\(attemptID)'")
    try await ea.synchronize();try await eb.synchronize()
    let structured=try await b.businessSyncRows(entity:.attempt,scope:"scope")[0]
    let structuredPayload=try JSONDecoder().decode(BusinessSyncPayload.self,from:structured.payload)
    try expect(try JSONDecoder().decode(RecordedResponse.self,from:Data(structuredPayload.values["response"]!!.utf8)).text=="my private answer","structured answer round trip")
    var hostilePayload=structuredPayload;hostilePayload.values["response"]="{\"selectedIndices\":[],\"text\":\"x\",\"grading\":\"self_review\",\"publicQuestionBody\":\"must reject\"}"
    var hostile=try await lb.record(entity:.attempt,id:attemptID)!;hostile.payload=try hostilePayload.bytes();hostile.syncVersion+=100;hostile.revision=UUID()
    let expectedAttempt=try await lb.record(entity:.attempt,id:attemptID)!
    do{try await ab.applyRemote(hostile,expectedLocalRevision:expectedAttempt.revision);throw NSError(domain:"arbitrary response object must reject",code:1)}catch SyncFailure.invalidRecord{}
    // Edits after initial attach are discovered by the engine itself, not a bootstrap-only scan.
    try await a.executeForTest("UPDATE annotations SET note='second'; DELETE FROM mistakes")
    try await ea.synchronize();try await eb.synchronize()
    notes=try await b.businessSyncRows(entity:.annotation,scope:"scope")
    try expect(try JSONDecoder().decode(BusinessSyncPayload.self,from:notes[0].payload).values["note"]!! == "second","live edit captured")
    try expect(try await b.businessSyncRows(entity:.mistake,scope:"scope").isEmpty,"hard delete becomes remote tombstone")
    // A business write during HTTP cannot be lost when the old revision is ACKed.
    try await a.executeForTest("UPDATE annotations SET note='sent-before-race'")
    await transport.pauseNextPush()
    let task=Task {try await ea.synchronize()}
    try await Task.sleep(for:.milliseconds(40));try await a.executeForTest("UPDATE annotations SET note='edited-during-http'")
    try await task.value
    try await ea.synchronize();try await eb.synchronize()
    notes=try await b.businessSyncRows(entity:.annotation,scope:"scope")
    try expect(try JSONDecoder().decode(BusinessSyncPayload.self,from:notes[0].payload).values["note"]!! == "edited-during-http","in-flight edits preserved")
    // Private question identity must survive local row remapping and answer/content hash edits.
    func insertQuestion(_ store:Store,_ prompt:String)async throws {
        var q=ExchangeQuestion(textbook:"私人 · Book",prompt:prompt,options:["A","B"],answer:0,explanation:"private")
        q.chapter="ChapterOne"
        let encoder=JSONEncoder();encoder.outputFormatting=[.sortedKeys]
        let payload=String(decoding:try encoder.encode(q),as:UTF8.self).replacingOccurrences(of:"'",with:"''")
        try await store.executeForTest("INSERT INTO private_questions(textbook,prompt,options,answer,explanation,stem_hash,payload) VALUES('私人 · Book','\(prompt)','[\"A\",\"B\"]',0,'private','\(q.contentHash)','\(payload)')")
    }
    try await insertQuestion(b,"unrelated")
    try await insertQuestion(a,"portable")
    try await a.executeForTest("INSERT INTO study_topic VALUES('test-topic','私人 · Book','ChapterOne','my-private-topic','',0); INSERT INTO question_topic VALUES(1,'test-topic')")
    let aQuestions=try await a.businessSyncRows(entity:.privateQuestion,scope:"scope")
    let canonical=aQuestions[0].id
    let localA=QuestionIdentity.reference(package:"私人 · Book",localID:1)
    let privateAttempt=UUID().uuidString
    try await a.executeForTest("INSERT INTO attempts VALUES('\(privateAttempt)','\(localA)',1,1,200,1,NULL)")
    try await ea.synchronize();try await eb.synchronize()
    let bQuestions=try await b.businessSyncRows(entity:.privateQuestion,scope:"scope")
    try expect(bQuestions.count==2,"private question imported beside different local row")
    try expect(bQuestions.first(where:{$0.id==canonical})?.localKey == "2","private stable ID maps to different local integer")
    try expect(try JSONDecoder().decode(BusinessSyncPayload.self,from:bQuestions.first(where:{$0.id==canonical})!.payload).topics=="my-private-topic","private question topic links round trip")
    let questionAttempt=try await b.businessSyncRows(entity:.attempt,scope:"scope",onlyID:privateAttempt)
    try expect(try JSONDecoder().decode(BusinessSyncPayload.self,from:questionAttempt[0].payload).values["question_id"]!! == canonical,"private references normalized across devices")
    var revised=ExchangeQuestion(textbook:"私人 · Book",prompt:"portable",options:["A","B"],answer:1,explanation:"private")
    revised.kind="多选";revised.answerIndices=[1];revised.chapter="ChapterOne"
    let encoded=String(decoding:try JSONEncoder().encode(revised),as:UTF8.self)
    try await a.executeForTest("UPDATE private_questions SET answer=1,stem_hash='\(revised.contentHash)',payload='\(encoded)' WHERE id=1")
    let updated=try await a.businessSyncRows(entity:.privateQuestion,scope:"scope")
    try expect(updated[0].id == canonical,"answer edit must not change stable question identity")
    try await ea.synchronize();try await eb.synchronize()
    try expect(try await b.businessSyncRows(entity:.privateQuestion,scope:"scope").count==2,"answer edit must not duplicate question")
    // A local business edit after capture blocks cloud resolution; no blind overwrite.
    try await a.executeForTest("UPDATE annotations SET note='cloud-change'")
    try await ea.synchronize()
    try await b.executeForTest("UPDATE annotations SET note='local-conflict'")
    try await eb.synchronize()
    let conflicts=try await lb.conflicts();try expect(conflicts.count==1,"surface concurrent edits")
    try await b.executeForTest("UPDATE annotations SET note='newer-than-dialog'")
    do {try await eb.resolve(conflicts[0],choice:.cloud);throw NSError(domain:"must reject stale dialog",code:1)}catch SyncFailure.concurrentChange{}
    notes=try await b.businessSyncRows(entity:.annotation,scope:"scope")
    try expect(try JSONDecoder().decode(BusinessSyncPayload.self,from:notes[0].payload).values["note"]!! == "newer-than-dialog","stale resolution preserves newest business edit")
    // Capturing a newer edit refreshes the conflict's local side instead of leaving a stale dialog forever.
    try await ab.captureLocalChanges()
    let freshConflict=try await lb.conflicts()[0]
    try expect(freshConflict.local.revision != conflicts[0].local.revision,"conflict tracks later edits")
    try await eb.resolve(freshConflict,choice:.cloud)
    // Same imports made independently must converge, not violate the business unique constraint.
    let c=try Store(directory:root.appendingPathComponent("c")),d=try Store(directory:root.appendingPathComponent("d"))
    _ = try await c.privateSyncOwnership(scope:"scope",claim:true); _ = try await d.privateSyncOwnership(scope:"scope",claim:true)
    try await insertQuestion(c,"same-import");try await insertQuestion(d,"same-import")
    let ci=try await c.businessSyncRows(entity:.privateQuestion,scope:"scope")[0].id
    let di=try await d.businessSyncRows(entity:.privateQuestion,scope:"scope")[0].id
    try expect(ci==di,"independent identical imports converge")
    // Unknown legacy public identities stay on disk and do not block valid rows.
    try await a.executeForTest("INSERT INTO annotations VALUES('legacy-unresolved:1','retain-local',0,0)")
    try await aa.captureLocalChanges()
    try expect(await aa.unsupportedRowCount==1,"explicit legacy warning count")
    // Acknowledging an old in-flight revision must not erase a freshly captured edit.
    let r1=SyncRecord(userID:"alice",deviceID:"device-a",entity:.annotation,id:"test-ack",payload:Data("old".utf8))
    try await isolated.localChange(r1)
    var r2=r1;r2.payload=Data("new".utf8);r2.revision=UUID();try await isolated.localChange(r2)
    try await isolated.acknowledge(.init(entity:r1.entity,id:r1.id,revision:r1.revision,serverVersion:1))
    let preserved=try await isolated.record(entity:r1.entity,id:r1.id)!
    try expect(preserved.revision==r2.revision && preserved.syncVersion==1,"old ACK rebases rather than acknowledges new edit")
    try expect(try await isolated.pending().count==1,"new edit remains pending")
    // Cancel a running HTTP turn and drain it. It must not report success/ACK cancellation.
    try await a.executeForTest("UPDATE annotations SET note='cancel-me' WHERE question_id='\(reference)'")
    await transport.pauseNextPush()
    let cancelled=Task {try await ea.synchronize()};try await Task.sleep(for:.milliseconds(30));cancelled.cancel()
    do{try await cancelled.value;throw NSError(domain:"cancel should throw",code:1)}catch is CancellationError{}
    try expect(try await la.pending().count>0,"cancellation leaves upload pending")
    let runner=SyncRunner(engine:ea);await runner.start();await runner.stop()
    // Restore is a privacy boundary: do not upload another profile's restored rows.
    try await a.invalidatePrivateSyncAfterRestore()
    try expect(!(try await a.privateSyncOwnership(scope:"scope",claim:true)),"restore requires profile reconciliation")
    do {try await aa.captureLocalChanges();throw NSError(domain:"restore should block sync",code:1)}catch SyncFailure.invalidAccount{}
    print("PASS: endpoint/account isolation; 4 business entities; live edits; tombstones; edits during HTTP; private ID/reference remapping; content-hash change stability; concurrent-conflict protection")
}
try await runHarness()
