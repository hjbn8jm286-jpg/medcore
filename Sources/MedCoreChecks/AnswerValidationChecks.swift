import Foundation
import CSQLite
import MedCoreCore

private struct BatchAAssertion: Error, CustomStringConvertible {
    let description: String
}
private func batchAExpect(_ ok: Bool, _ message: String) throws {
    if !ok { throw BatchAAssertion(description: message) }
}
private func batchAReject(_ body: () throws -> Void) throws {
    var rejected = false
    do { try body() } catch { rejected = true }
    try batchAExpect(rejected, "malformed input unexpectedly accepted")
}
private func batchARejectAsync(_ body: () async throws -> Void) async throws {
    var rejected = false
    do { try await body() } catch { rejected = true }
    try batchAExpect(rejected, "malformed stored question unexpectedly recorded")
}
private func batchAFixture() -> ExchangeQuestion {
    ExchangeQuestion(textbook: "Batch A synthetic fixture", prompt: "Choose A", options: ["A", "B"], answer: 0, explanation: "Synthetic, not medical content")
}
// Explicit synthetic Store directory only. Never opens applicationSupport or user files.
private func batchASQL(_ root: URL, _ sql: String) throws -> [[String]] {
    var db: OpaquePointer?
    guard sqlite3_open_v2(root.appendingPathComponent("private-v2.sqlite").path, &db, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK else { throw BatchAAssertion(description:"fixture database open failed") }
    defer { sqlite3_close(db) }
    sqlite3_busy_timeout(db, 1000)
    var statement: OpaquePointer?
    defer { sqlite3_finalize(statement) }
    guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { throw BatchAAssertion(description:"fixture query prepare failed") }
    var rows = [[String]]()
    var status = sqlite3_step(statement)
    while status == SQLITE_ROW {
        rows.append((0..<sqlite3_column_count(statement)).map { index in
            sqlite3_column_text(statement,index).map { String(cString:$0) } ?? "<null>"
        })
        status = sqlite3_step(statement)
    }
    guard status == SQLITE_DONE else { throw BatchAAssertion(description:"fixture query failed") }
    return rows
}
private func batchAState(_ root: URL) throws -> [[[String]]] {
    try ["SELECT * FROM private_questions ORDER BY id", "SELECT * FROM attempts ORDER BY id", "SELECT * FROM outbox ORDER BY id", "SELECT * FROM mistakes ORDER BY question_id"].map { try batchASQL(root,$0) }
}
private func batchARoot() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("MedCore-batchA-" + UUID().uuidString)
}
private func batchALoad(_ store: Store, _ row: ExchangeQuestion) async throws -> Question {
    _ = try await store.importQuestionsWithReceipt([row])
    guard let result = try await store.page(textbook: "私人 · " + row.textbook).first else { throw BatchAAssertion(description:"fixture question missing") }
    return result
}

@discardableResult func answerValidationChecks() async throws -> Int {
    var passed = 0, failures = [String]()
    func test(_ label: String, _ body: () async throws -> Void) async {
        do { try await body(); passed += 1; print("PASS core: " + label) }
        catch { failures.append(label); print("FAIL core: " + label + " — " + String(describing:error)) }
    }
    await test("JSON rejects contradictory scalar/set answer") {
        var q = batchAFixture(); q.answerIndices = [1]
        try batchAReject { _ = try QuestionExchange.decode(JSONEncoder().encode([q]), format:.json) }
    }
    await test("mixed import is atomic before any write") {
        let root=batchARoot(); defer { try? FileManager.default.removeItem(at:root) }
        let store=try Store(directory:root); var bad=batchAFixture(); bad.prompt="Conflict"; bad.answerIndices=[1]
        let before=try batchAState(root)
        try await batchARejectAsync { _ = try await store.importQuestionsWithReceipt([batchAFixture(),bad]) }
        try batchAExpect(try batchAState(root)==before,"rejected batch changed business rows")
    }
    await test("JSON answer boundaries reject malformed keys") {
        for (scalar,indices) in [(0,[2]),(0,[]),(0,[0,0]),(-1,[1]),(99,[0])] {
            var q=batchAFixture(); q.answer=scalar; q.answerIndices=indices
            try batchAReject { _ = try QuestionExchange.decode(JSONEncoder().encode([q]),format:.json) }
        }
    }
    await test("legacy nil answerIndices remains usable and roundtrips") {
        let root=batchARoot();defer{try? FileManager.default.removeItem(at:root)};let store=try Store(directory:root)
        let row=batchAFixture(),bytes=try QuestionExchange.encode([batchAFixture()],format:.json,teacher:true)
        for format: QuestionExchange.Format in [.csv,.tsv] {
            let result=try QuestionExchange.decode(QuestionExchange.encode([row],format:format,teacher:true),format:format)[0]
            try batchAExpect(result.answer==row.answer && result.contentHash==row.contentHash,"plain single-choice exchange changed")
        }
        let decoded=try QuestionExchange.decode(bytes,format:.json)[0]
        try batchAExpect(decoded.answerIndices==nil && decoded.contentHash==row.contentHash,"legacy identity/shape changed")
        let q=try await batchALoad(store,decoded);try await store.recordAnswer(q,choice:0,elapsed:0)
        try batchAExpect(try batchASQL(root,"SELECT correct FROM attempts")==[["1"]],"legacy answer not correct")
    }
    await test("aligned explicit single answer records right and wrong") {
        let root=batchARoot();defer{try? FileManager.default.removeItem(at:root)};let store=try Store(directory:root)
        var row=batchAFixture();row.answerIndices=[0];let q=try await batchALoad(store,row)
        try await store.recordAnswer(q,choice:0,elapsed:1);try await store.recordAnswer(q,choice:1,elapsed:1)
        try batchAExpect(try batchASQL(root,"SELECT correct FROM attempts ORDER BY created,id")==[["1"],["0"]],"single grading changed")
    }
    await test("pending key imports but cannot generate an attempt") {
        let root=batchARoot();defer{try? FileManager.default.removeItem(at:root)};let store=try Store(directory:root)
        var row=batchAFixture();row.answer = -1;row.answerIndices=[]
        try row.validate(allowPendingAnswer:true);try batchAReject{try row.validate()}
        let decoded=try QuestionExchange.decode(JSONEncoder().encode([row]),format:.json)[0],q=try await batchALoad(store,decoded),before=try batchAState(root)
        try await batchARejectAsync{try await store.recordAnswer(q,choice:0,elapsed:0)}
        try batchAExpect(try batchAState(root)==before,"pending key wrote an event")
    }
    await test("multiple exact-set semantics ignore legacy scalar and option order") {
        let root=batchARoot();defer{try? FileManager.default.removeItem(at:root)};let store=try Store(directory:root)
        var row=batchAFixture();row.kind="多选";row.answerIndices=[0,1];let q=try await batchALoad(store,row)
        let right=try await store.recordStructuredAnswer(q,selected:[1,0],text:"",selfReviewed:nil,elapsed:0)
        let partial=try await store.recordStructuredAnswer(q,selected:[0],text:"",selfReviewed:nil,elapsed:0)
        try batchAExpect(right && !partial,"multiple exact-set rule changed")
    }
    await test("legacy true-false scalar fallback remains usable") {
        let root=batchARoot();defer{try? FileManager.default.removeItem(at:root)};let store=try Store(directory:root)
        var row=batchAFixture();row.kind="判断";row.answer=1;let q=try await batchALoad(store,row)
        try batchAExpect(try await store.recordStructuredAnswer(q,selected:[1],text:"",selfReviewed:nil,elapsed:0),"true-false fallback changed")
        row.textbook="Batch A explicit true-false";row.answer=0;row.answerIndices=[1]
        let explicit=try await batchALoad(store,row)
        try batchAExpect(try await store.recordStructuredAnswer(explicit,selected:[1],text:"",selfReviewed:nil,elapsed:0),"explicit true-false set must remain authoritative")
    }
    await test("all supported subjective kinds retain explicit self-review") {
        for kind in ["配伍","填空","名词解释","简答","论述"] {
            let root=batchARoot();defer{try? FileManager.default.removeItem(at:root)};let store=try Store(directory:root)
            var row=batchAFixture();row.kind=kind;row.options=[];row.answerText="Synthetic reference";let q=try await batchALoad(store,row)
            let correct=try await store.recordStructuredAnswer(q,selected:[],text:"Synthetic answer",selfReviewed:true,elapsed:0)
            try batchAExpect(correct,"subjective self-review changed")
        }
    }
    await test("legacy stored conflict blocks writes and preserves history") {
        let root=batchARoot();defer{try? FileManager.default.removeItem(at:root)};let store=try Store(directory:root)
        let q=try await batchALoad(store,batchAFixture());try await store.recordAnswer(q,choice:0,elapsed:2)
        _ = try batchASQL(root,"UPDATE private_questions SET payload=json_set(payload,'$.answerIndices',json('[1]'))")
        let bad=try await store.page(textbook:q.textbook)[0],before=try batchAState(root)
        try await batchARejectAsync{try await store.recordAnswer(bad,choice:0,elapsed:0)}
        try batchAExpect(try batchAState(root)==before,"invalid retry changed history/outbox/mistakes/question")
    }
    await test("legacy malformed multi-set blocks structured writes") {
        let root=batchARoot();defer{try? FileManager.default.removeItem(at:root)};let store=try Store(directory:root)
        var row=batchAFixture();row.kind="多选";row.answerIndices=[0,1];let q=try await batchALoad(store,row)
        _ = try batchASQL(root,"UPDATE private_questions SET payload=json_set(payload,'$.answerIndices',json('[0,0]'))")
        let bad=try await store.page(textbook:q.textbook)[0],before=try batchAState(root)
        try await batchARejectAsync{_ = try await store.recordStructuredAnswer(bad,selected:[0],text:"",selfReviewed:nil,elapsed:0)}
        try batchAExpect(try batchAState(root)==before,"invalid structured item changed rows")
    }
    await test("legacy empty option set blocks unanswered event") {
        let root=batchARoot();defer{try? FileManager.default.removeItem(at:root)};let store=try Store(directory:root)
        let q=try await batchALoad(store,batchAFixture());_ = try batchASQL(root,"UPDATE private_questions SET options='[]'")
        let bad=try await store.page(textbook:q.textbook)[0],before=try batchAState(root)
        try await batchARejectAsync{try await store.recordAnswer(bad,choice: -1,elapsed:0)}
        try batchAExpect(try batchAState(root)==before,"malformed skipped answer changed rows")
    }
    await test("subjective grade requires confirmation and does not create objective mistake") {
        let root=batchARoot();defer{try? FileManager.default.removeItem(at:root)};let store=try Store(directory:root)
        var row=batchAFixture();row.kind="简答";row.options=[];row.answerText="Synthetic reference";let q=try await batchALoad(store,row),before=try batchAState(root)
        try await batchARejectAsync{_ = try await store.recordStructuredAnswer(q,selected:[],text:"partial",selfReviewed:nil,elapsed:0)}
        try batchAExpect(try batchAState(root)==before,"unconfirmed subjective grade wrote rows")
        let full=try await store.recordStructuredAnswer(q,selected:[],text:"partial",selfReviewed:false,elapsed:0)
        try batchAExpect(!full && (try batchASQL(root,"SELECT count(*) FROM mistakes"))==[["0"]],"subjective partial-grade semantics changed")
    }
    await test("teacher JSON preserves valid complete answer metadata") {
        var row=batchAFixture();row.answerIndices=[0];row.catalogEditionID="synthetic-edition";row.sourceReference="synthetic source";row.chapter="synthetic chapter";row.difficulty=3
        let decoded=try QuestionExchange.decode(QuestionExchange.encode([row],format:.json,teacher:true),format:.json)[0]
        try batchAExpect(try JSONEncoder().encode(decoded).count>0 && decoded.answerIndices==[0] && decoded.catalogEditionID==row.catalogEditionID && decoded.sourceReference==row.sourceReference && decoded.contentHash==row.contentHash,"complete JSON roundtrip changed")
    }
    print("CORE SUMMARY passed=\(passed) failed=\(failures.count)")
    if !failures.isEmpty { throw BatchAAssertion(description:"failed core cases: " + failures.joined(separator:", ")) }
    return passed
}
