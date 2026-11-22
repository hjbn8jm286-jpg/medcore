import Foundation
import CSQLite

/// v1 contains private scalar columns only. Public package bodies are never queried.
struct BusinessSyncPayload: Codable, Sendable {
    var schemaVersion = 1
    var values: [String: String?]
    var topics: String? = nil
    func bytes() throws -> Data {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(self)
    }
}
struct BusinessSyncRow: Sendable {
    let localKey: String
    let id: String
    let payload: Data
    var unsupported = false
}
private struct SyncTable: Sendable {
    let table: String
    let key: String
    let columns: [String]
    static func forEntity(_ entity: PrivateEntity, syncProtocol: Int = 2) throws -> SyncTable {
        switch entity {
        case .attempt: return .init(table: "attempts", key: "id", columns: ["id","question_id","choice","correct","created","elapsed","response"])
        case .mistake: return .init(table: "mistakes", key: "question_id", columns: ["question_id","updated"])
        case .annotation: return .init(table: "annotations", key: "question_id", columns: syncProtocol < 2 ? ["question_id","note","favorite","mastered"] : ["question_id","note","mastered"])
        case .favorite: return .init(table: "annotations", key: "question_id", columns: ["question_id","favorite"])
        case .privateTextbook: return .init(table: "private_textbooks", key: "id", columns: ["id","title","summary"])
        case .privateQuestion: return .init(table: "private_questions", key: "id", columns: ["textbook","prompt","options","answer","explanation","stem_hash","payload"])
        default: throw SyncFailure.unsupportedEntity
        }
    }
}

extension Store {
    /// A legacy shared store is never silently adopted by a second account/server.
    /// Claim is called only by the explicit in-app confirmation button.
    public func privateSyncOwnership(scope: String, claim: Bool = false) throws -> Bool {
        try DatabaseMigrations.execute(db, """
            CREATE TABLE IF NOT EXISTS private_sync_guard(k TEXT PRIMARY KEY, v TEXT NOT NULL);
            CREATE TABLE IF NOT EXISTS private_sync_owner(singleton INTEGER PRIMARY KEY CHECK(singleton=1), scope TEXT NOT NULL);
            CREATE TABLE IF NOT EXISTS sync_question_identity(local_id INTEGER PRIMARY KEY, canonical TEXT UNIQUE NOT NULL, local_ref TEXT UNIQUE NOT NULL);
            """)
        var guardStatement:OpaquePointer?;defer{sqlite3_finalize(guardStatement)}
        guard sqlite3_prepare_v2(db,"SELECT 1 FROM private_sync_guard WHERE k='restored'",-1,&guardStatement,nil)==SQLITE_OK else{throw StoreError.invalidInput}
        if sqlite3_step(guardStatement)==SQLITE_ROW{return false}
        if claim { try syncExecute("INSERT OR IGNORE INTO private_sync_owner VALUES(1,?)", [scope]) }
        var s: OpaquePointer?; defer { sqlite3_finalize(s) }
        guard sqlite3_prepare_v2(db,"SELECT scope FROM private_sync_owner WHERE singleton=1",-1,&s,nil)==SQLITE_OK else { throw StoreError.invalidInput }
        guard sqlite3_step(s)==SQLITE_ROW else { return false }
        return String(cString: sqlite3_column_text(s,0)) == scope
    }
    /// Backup restore can replace local integer IDs and can contain another account's
    /// data. Suspend network sync rather than silently remap/upload that snapshot.
    func invalidatePrivateSyncAfterRestore() throws {
        try DatabaseMigrations.execute(db,"CREATE TABLE IF NOT EXISTS private_sync_guard(k TEXT PRIMARY KEY,v TEXT NOT NULL); INSERT OR REPLACE INTO private_sync_guard VALUES('restored','requires-isolated-profile-reconciliation')")
    }
    public func canClaimPrivateSync(scope:String)throws->Bool {
        if try privateSyncOwnership(scope:scope){return true}
        var s:OpaquePointer?;defer{sqlite3_finalize(s)}
        guard sqlite3_prepare_v2(db,"SELECT (SELECT count(*) FROM private_sync_owner)+(SELECT count(*) FROM private_sync_guard)",-1,&s,nil)==SQLITE_OK,sqlite3_step(s)==SQLITE_ROW else{throw StoreError.invalidInput}
        return sqlite3_column_int64(s,0)==0
    }
    private func requireSyncOwner(_ scope: String) throws {
        guard try privateSyncOwnership(scope: scope) else { throw SyncFailure.invalidAccount }
    }
    private func syncExecute(_ sql: String, _ values: [String?], numericIndices: Set<Int> = []) throws {
        var s: OpaquePointer?; defer { sqlite3_finalize(s) }
        guard sqlite3_prepare_v2(db,sql,-1,&s,nil)==SQLITE_OK else { throw StoreError.invalidInput }
        for (i,value) in values.enumerated() {
            if numericIndices.contains(i), let value, let number = Double(value) { sqlite3_bind_double(s,Int32(i+1),number) }
            else if let value { _ = value.withCString { sqlite3_bind_text(s,Int32(i+1),$0,-1,unsafeBitCast(-1,to:sqlite3_destructor_type.self)) } }
            else { sqlite3_bind_null(s,Int32(i+1)) }
        }
        guard sqlite3_step(s)==SQLITE_DONE else { throw StoreError.invalidInput }
    }
    func syncMappedReference(_ local: String, reverse: Bool = false) throws -> String? {
        // All identifiers in this SQL are compile-time choices, never payload strings.
        var s: OpaquePointer?; defer { sqlite3_finalize(s) }
        let sql = reverse ? "SELECT local_ref FROM sync_question_identity WHERE canonical=?" : "SELECT canonical FROM sync_question_identity WHERE local_ref=?"
        guard sqlite3_prepare_v2(db,sql,-1,&s,nil)==SQLITE_OK else { return nil } // old stores before opt-in
        _ = local.withCString { sqlite3_bind_text(s,1,$0,-1,unsafeBitCast(-1,to:sqlite3_destructor_type.self)) }
        guard sqlite3_step(s)==SQLITE_ROW else { return nil }
        return String(cString: sqlite3_column_text(s,0))
    }
    private func syncQuestionIdentity(localID: String, book: String, stemHash: String) throws -> String {
        let reference = QuestionIdentity.reference(package: book, localID: Int64(localID) ?? 0)
        if let existing = try syncMappedReference(reference) { return existing }
        // Identical imports on two devices converge, while the persisted mapping
        // keeps identity stable when an answer/content hash is subsequently edited.
        let prefix="private:" + CryptoService.sha256(Data(book.utf8)) + ":"
        try syncExecute("INSERT OR IGNORE INTO sync_question_identity VALUES(?,?,?)", [localID,prefix+stemHash,reference])
        if let assigned=try syncMappedReference(reference){return assigned}
        // The original question still owns this identity after changing its hash.
        // Reimporting its old content is a new question, not a rebind of that ID.
        let copyID=prefix+CryptoService.sha256(Data(UUID().uuidString.utf8))
        try syncExecute("INSERT INTO sync_question_identity VALUES(?,?,?)",[localID,copyID,reference])
        return copyID
    }
    public func canonicalReferenceForSync(_ reference:String,scope:String)throws->String {
        try requireSyncOwner(scope);return try portableSyncReference(reference)
    }
    private func portableSyncReference(_ reference: String) throws -> String {
        if PrivateQuestionReference(reference) != nil { return reference }
        if let mapped = try syncMappedReference(reference) { return mapped }
        if let portable = try portablePrivateReference(reference) { return portable }
        if let promoted = try promotedStarterReference(reference) { return promoted }
        try PublicQuestionSyncReference.validate(reference)
        return reference
    }
    // Old saved papers retain the prototype ID even after local consolidation.
    private func promotedStarterReference(_ reference: String) throws -> String? {
        guard reference.prefix(while: { $0 != ":" }).count == 64,
              let starter = Self.starterQuestions.first(where: { QuestionIdentity.reference(package: $0.1, localID: $0.0) == reference }) else { return nil }
        let subject = String(starter.1.dropLast(" · 演示".count))
        var marker: OpaquePointer?
        defer { sqlite3_finalize(marker) }
        guard sqlite3_prepare_v2(db, "SELECT filename FROM installed_packages WHERE title=? AND EXISTS(SELECT 1 FROM migration_log WHERE name='starter-items-promoted-v1')", -1, &marker, nil) == SQLITE_OK else { throw StoreError.invalidInput }
        _ = subject.withCString { sqlite3_bind_text(marker, 1, $0, -1, unsafeBitCast(-1,to:sqlite3_destructor_type.self)) }
        guard sqlite3_step(marker) == SQLITE_ROW, let filename = sqlite3_column_text(marker, 0),
              FileManager.default.fileExists(atPath: folder.appendingPathComponent(String(cString: filename)).path) else { return nil }
        try activate(subject)
        guard let namespace = activeNamespace, activePackageSchema >= 2 else { return nil }
        var row: OpaquePointer?
        defer { sqlite3_finalize(row) }
        let sql = "SELECT id, options FROM publicbank.questions WHERE prompt=? AND kind='单选' AND answer=? AND json_extract(payload,'$.sourceReference')='演示练习'"
        guard sqlite3_prepare_v2(db, sql, -1, &row, nil) == SQLITE_OK else { throw StoreError.invalidInput }
        _ = starter.2.withCString { sqlite3_bind_text(row, 1, $0, -1, unsafeBitCast(-1,to:sqlite3_destructor_type.self)) }
        sqlite3_bind_int(row, 2, Int32(starter.4))
        guard sqlite3_step(row) == SQLITE_ROW, let options = sqlite3_column_text(row, 1),
              try JSONDecoder().decode([String].self, from: Data(String(cString: options).utf8)) == JSONDecoder().decode([String].self, from: Data(starter.3.utf8)) else { return nil }
        let id = sqlite3_column_int64(row, 0)
        guard sqlite3_step(row) == SQLITE_DONE else { return nil }
        return namespace + ":" + String(id)
    }
    private func syncLocalKey(_ entity: PrivateEntity, _ id: String) throws -> String? {
        if entity == .privateQuestion {
            var s: OpaquePointer?; defer { sqlite3_finalize(s) }
            guard sqlite3_prepare_v2(db,"SELECT local_id FROM sync_question_identity WHERE canonical=?",-1,&s,nil)==SQLITE_OK else { throw StoreError.invalidInput }
            _ = id.withCString { sqlite3_bind_text(s,1,$0,-1,unsafeBitCast(-1,to:sqlite3_destructor_type.self)) }
            return sqlite3_step(s)==SQLITE_ROW ? String(sqlite3_column_int64(s,0)) : nil
        }
        if entity == .mistake || entity == .annotation || entity == .favorite { return try syncMappedReference(id,reverse:true) ?? id }
        return id
    }
    /// Keyset pages bound memory; a second pass catches edits made during capture.
    func businessSyncRows(entity: PrivateEntity, after: String = "", scope: String, onlyID: String? = nil, syncProtocol: Int = 2) throws -> [BusinessSyncRow] {
        try requireSyncOwner(scope)
        let spec = try SyncTable.forEntity(entity,syncProtocol:syncProtocol)
        var s: OpaquePointer?; defer { sqlite3_finalize(s) }
        let selected = ([spec.key] + spec.columns.filter { $0 != spec.key }).joined(separator:",") + (entity == .privateQuestion ? ","+Self.privateTopicNames : "")
        let key = onlyID == nil ? after : (try syncLocalKey(entity,onlyID!))
        guard let key else { return [] }
        // Separate projection ownership: a favorite-only row must not become a
        // concurrent local note when the annotation arrives on another device.
        let favoriteFilter = entity == .favorite ? " AND favorite=1" : (entity == .annotation && syncProtocol >= 2 ? " AND (note<>'' OR mastered=1)" : "")
        let sql = "SELECT \(selected) FROM main.\(spec.table) q WHERE CAST(\(spec.key) AS TEXT) \(onlyID == nil ? ">" : "=") ?\(favoriteFilter) ORDER BY CAST(\(spec.key) AS TEXT) LIMIT 50"
        guard sqlite3_prepare_v2(db,sql,-1,&s,nil)==SQLITE_OK else { throw StoreError.invalidInput }
        _ = key.withCString { sqlite3_bind_text(s,1,$0,-1,unsafeBitCast(-1,to:sqlite3_destructor_type.self)) }
        var result: [BusinessSyncRow] = []
        var status = sqlite3_step(s)
        while status == SQLITE_ROW {
            let names = [spec.key] + spec.columns.filter { $0 != spec.key }
            var values: [String: String?] = [:]
            for (index,name) in names.enumerated() {
                if ["created", "elapsed", "updated"].contains(name) {
                    values[name] = String(sqlite3_column_double(s, Int32(index)))
                    continue
                }
                values[name] = .some(sqlite3_column_type(s,Int32(index)) == SQLITE_NULL ? nil : String(cString:sqlite3_column_text(s,Int32(index))))
            }
            let localKey = values[spec.key]!!
            let id: String
            if entity == .privateQuestion {
                let book = values["textbook"]!!
                id = try syncQuestionIdentity(localID:localKey,book:book,stemHash:values["stem_hash"]!!)
                values.removeValue(forKey:"id")
                // Normalize JSON so equivalent encodings don't become local edits.
                var question: ExchangeQuestion
                if let encoded = values["payload"] ?? nil {
                    question = try JSONDecoder().decode(ExchangeQuestion.self,from:Data(encoded.utf8))
                } else {
                    guard let answer=Int(values["answer"]!!) else{throw SyncFailure.invalidRecord}
                    question = ExchangeQuestion(textbook:book,prompt:values["prompt"]!!,options:try JSONDecoder().decode([String].self,from:Data(values["options"]!!.utf8)),answer:answer,explanation:values["explanation"]!!)
                }
                question.knowledge = nil
                let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
                values["payload"] = String(decoding:try encoder.encode(question),as:UTF8.self)
            } else if entity == .privateTextbook {
                id = localKey
            } else {
                if let reference = values["question_id"] ?? nil {
                    do { values["question_id"] = try portableSyncReference(reference) }
                    catch SyncFailure.invalidRecord {
                        // Legacy name-hash identities cannot be guessed as public UUIDs.
                        // Keep the row local and visible in the warning count.
                        result.append(.init(localKey:localKey,id:localKey,payload:Data(),unsupported:true))
                        status=sqlite3_step(s);continue
                    }
                }
                id = entity == .attempt ? localKey : values["question_id"]!!
            }
            let topics: String? = entity == .privateQuestion ? String(cString:sqlite3_column_text(s,Int32(names.count))) : nil
            let payload = BusinessSyncPayload(values:values,topics:topics)
            try validateBusinessPayload(payload, entity:entity, id:id,syncProtocol:syncProtocol)
            result.append(.init(localKey:localKey,id:id,payload:try payload.bytes()))
            status = sqlite3_step(s)
        }
        guard status == SQLITE_DONE else { throw StoreError.invalidInput }
        return result
    }
    private func validateBusinessPayload(_ payload: BusinessSyncPayload, entity: PrivateEntity, id: String, syncProtocol: Int = 2) throws {
        let spec = try SyncTable.forEntity(entity,syncProtocol:syncProtocol)
        guard payload.schemaVersion == 1, Set(payload.values.keys) == Set(spec.columns), (try payload.bytes()).count <= 1_000_000 else { throw SyncFailure.invalidRecord }
        func text(_ key: String) throws -> String {
            guard let value = payload.values[key] ?? nil, !value.contains("\u{0000}") else { throw SyncFailure.invalidRecord }; return value
        }
        func number(_ key: String, nonnegative: Bool = false) throws {
            guard let value = Double(try text(key)), value.isFinite, abs(value) < 1e12, !nonnegative || value >= 0 else { throw SyncFailure.invalidRecord }
        }
        func bit(_ key: String) throws { guard ["0","1"].contains(try text(key)) else { throw SyncFailure.invalidRecord } }
        guard entity == .privateQuestion || payload.topics == nil else{throw SyncFailure.invalidRecord}
        if entity == .privateQuestion {
            guard (payload.topics?.utf8.count ?? 0)<=100000 else{throw SyncFailure.invalidRecord}
            guard PrivateQuestionReference(id) != nil, (try text("textbook")).hasPrefix("私人 · "), String(id.split(separator:":")[1])==CryptoService.sha256(Data(try text("textbook").utf8)) else { throw SyncFailure.invalidRecord }
            let q = try JSONDecoder().decode(ExchangeQuestion.self,from:Data(try text("payload").utf8)); try q.validate(allowPendingAnswer:true)
            let book = q.textbook.hasPrefix("私人 · ") ? q.textbook : "私人 · " + q.textbook
            guard book == (try text("textbook")), q.prompt == (try text("prompt")), q.explanation == (try text("explanation")), q.contentHash == (try text("stem_hash")), String(q.answer) == (try text("answer")), q.options == (try JSONDecoder().decode([String].self,from:Data(try text("options").utf8))) else { throw SyncFailure.invalidRecord }
        } else if entity == .privateTextbook {
            let title = try text("title")
            guard id == (try text("id")), id == title, title.hasPrefix("私人 · "), title.utf8.count > "私人 · ".utf8.count,
                  title.utf8.count <= 500, (try text("summary")).utf8.count <= 100000 else { throw SyncFailure.invalidRecord }
        } else {
            let reference = try text("question_id")
            if PrivateQuestionReference(reference) == nil { try PublicQuestionSyncReference.validate(reference) }
            if entity == .attempt {
                guard UUID(uuidString:try text("id")) != nil, (try text("id")) == id, let choice = Int(try text("choice")), (-1...10000).contains(choice) else { throw SyncFailure.invalidRecord }
                try bit("correct"); try number("created"); try number("elapsed",nonnegative:true)
                if let response = payload.values["response"] ?? nil {
                    let data=Data(response.utf8)
                    guard let object=try JSONSerialization.jsonObject(with:data) as? [String:Any],Set(object.keys)==Set(["selectedIndices","text","grading"]) else{throw SyncFailure.invalidRecord}
                    let decoded=try JSONDecoder().decode(RecordedResponse.self,from:data)
                    guard decoded.text.count<=100000,decoded.selectedIndices.count<=26,Set(decoded.selectedIndices).count==decoded.selectedIndices.count,decoded.selectedIndices.allSatisfy({(0...25).contains($0)}),["automatic_exact_set","self_review"].contains(decoded.grading) else{throw SyncFailure.invalidRecord}
                }
            } else {
                guard id == reference else { throw SyncFailure.invalidRecord }
                if entity == .mistake { try number("updated") }
                else if entity == .favorite { guard (try text("favorite")) == "1" else { throw SyncFailure.invalidRecord } }
                else { if syncProtocol < 2 { try bit("favorite") }; try bit("mastered"); _ = try text("note") }
            }
        }
    }
    /// Compare and apply happen in one actor turn and one SQLite write transaction.
    /// A local edit made during the HTTP request cannot be overwritten.
    func applyBusinessSync(_ record: SyncRecord, expected: SyncRecord?, scope: String, syncProtocol: Int = 2) throws {
        try requireSyncOwner(scope)
        var payload = try JSONDecoder().decode(BusinessSyncPayload.self,from:record.payload)
        // Legacy annotations may contain favorite. P2's independent favorite is
        // authoritative: applying a note must never overwrite that bit.
        if record.entity == .annotation && syncProtocol >= 2 { payload.values.removeValue(forKey:"favorite") }
        try validateBusinessPayload(payload,entity:record.entity,id:record.id,syncProtocol:syncProtocol)
        let spec = try SyncTable.forEntity(record.entity,syncProtocol:syncProtocol)
        try DatabaseMigrations.execute(db,"BEGIN IMMEDIATE")
        do {
            let current = try businessSyncRows(entity:record.entity,scope:scope,onlyID:record.id,syncProtocol:syncProtocol).first
            if current?.payload == (try payload.bytes()), !record.isDeleted { try DatabaseMigrations.execute(db,"COMMIT"); return }
            if current == nil, record.isDeleted { try DatabaseMigrations.execute(db,"COMMIT"); return }
            var expectedBytes = expected?.isDeleted == true ? nil : expected?.payload
            if record.entity == .annotation && syncProtocol >= 2, let bytes = expectedBytes {
                var legacy = try JSONDecoder().decode(BusinessSyncPayload.self,from:bytes)
                legacy.values.removeValue(forKey:"favorite"); expectedBytes = try legacy.bytes()
            }
            guard current?.payload == expectedBytes else { throw SyncFailure.concurrentChange }
            var values = payload.values
            if let reference = values["question_id"] ?? nil { values["question_id"] = try syncMappedReference(reference,reverse:true) ?? reference }
            if record.isDeleted {
                if let local = try syncLocalKey(record.entity,record.id) {
                    if record.entity == .privateQuestion {try syncExecute("DELETE FROM main.question_topic WHERE questionID=?",[local])}
                    if record.entity == .favorite {
                        try syncExecute("UPDATE annotations SET favorite=0 WHERE question_id=?",[local])
                    } else if record.entity == .annotation && syncProtocol >= 2 {
                        try syncExecute("UPDATE annotations SET note='',mastered=0 WHERE question_id=?",[local])
                    } else {
                        try syncExecute("DELETE FROM main.\(spec.table) WHERE \(spec.key)=?",[local])
                    }
                }
            } else if record.entity == .privateQuestion {
                let local = try syncLocalKey(.privateQuestion,record.id)
                let columns = spec.columns
                let localID:Int64
                if let local {
                    guard let parsed=Int64(local) else{throw SyncFailure.invalidRecord};localID=parsed
                    try syncExecute("UPDATE private_questions SET \(columns.map { $0+"=?" }.joined(separator:",")) WHERE id=?",columns.map { values[$0] ?? nil } + [local])
                } else {
                    try syncExecute("INSERT INTO private_questions(\(columns.joined(separator:","))) VALUES(\(columns.map { _ in "?" }.joined(separator:",")))",columns.map { values[$0] ?? nil })
                    localID = sqlite3_last_insert_rowid(db)
                    let reference = QuestionIdentity.reference(package:values["textbook"]!!,localID:localID)
                    try syncExecute("INSERT INTO sync_question_identity VALUES(?,?,?)",[String(localID),record.id,reference])
                    // References downloaded before the question become usable in the existing UI.
                    for table in ["attempts","mistakes","annotations"] {
                        try syncExecute("UPDATE \(table) SET question_id=? WHERE question_id=?",[reference,record.id])
                    }
                }
                let question=try JSONDecoder().decode(ExchangeQuestion.self,from:Data(values["payload"]!!.utf8))
                try syncExecute("DELETE FROM main.question_topic WHERE questionID=?",[String(localID)])
                try Self.linkTopics(db,schema:"main",book:values["textbook"]!!,chapter:question.chapter ?? "",names:payload.topics ?? "",question:localID)
            } else {
                let columns = spec.columns
                let update = columns.filter { $0 != spec.key }.map { $0+"=excluded."+$0 }.joined(separator:",")
                try syncExecute("INSERT INTO main.\(spec.table)(\(columns.joined(separator:","))) VALUES(\(columns.map { _ in "?" }.joined(separator:","))) ON CONFLICT(\(spec.key)) DO UPDATE SET \(update)",columns.map { values[$0] ?? nil }, numericIndices: Set(columns.indices.filter { ["created", "elapsed", "updated"].contains(columns[$0]) }))
            }
            try DatabaseMigrations.execute(db,"COMMIT")
            NotificationCenter.default.post(name:Notification.Name("MedCore.privateSyncChanged"),object:nil)
        } catch { try? DatabaseMigrations.execute(db,"ROLLBACK"); throw error }
    }
}

/// Real SQLite-backed adapters for private source metadata, favorites, notes/mastered, attempts, mistakes and private questions.
/// Knowledge keeps its existing typed adapter. Unsupported file entities fail closed.
public actor BusinessSyncAdapter: PrivateSyncAdapter {
    private let store: Store
    private let ledger: SyncLedger
    private let knowledge: KnowledgeSyncAdapter
    private let userID: String
    private let deviceID: String
    private let scope: String
    public private(set) var unsupportedRowCount = 0
    private let syncProtocol: Int
    private var entities: [PrivateEntity] {
        let base: [PrivateEntity] = [.privateQuestion,.attempt,.mistake,.annotation]
        return syncProtocol >= 2 ? [.privateTextbook] + base + [.favorite] : base
    }
    public init(store: Store, ledger: SyncLedger, userID: String, deviceID: String, scope: String, syncProtocol: Int = 1) {
        self.store=store; self.ledger=ledger; self.userID=userID; self.deviceID=deviceID; self.scope=scope; self.syncProtocol=syncProtocol
        knowledge=KnowledgeSyncAdapter(store:store,ledger:ledger,userID:userID,deviceID:deviceID)
    }
    public func captureLocalChanges() async throws {
        unsupportedRowCount=0
        guard try await store.privateSyncOwnership(scope:scope) else { throw SyncFailure.invalidAccount }
        for entity in entities {
            var after = ""
            while true {
                try Task.checkCancellation()
                let rows = try await store.businessSyncRows(entity:entity,after:after,scope:scope,syncProtocol:syncProtocol)
                for row in rows {
                    if row.unsupported {unsupportedRowCount+=1;continue}
                    let old = try await ledger.record(entity:entity,id:row.id)
                    if old?.payload == row.payload, old?.isDeleted == false { continue }
                    try Task.checkCancellation()
                    try await ledger.localChange(SyncRecord(userID:userID,deviceID:deviceID,entity:entity,id:row.id,syncVersion:old?.syncVersion ?? 0,payload:row.payload))
                }
                guard rows.count == 50, let last = rows.last else { break }; after=last.localKey
            }
            var afterID = ""
            while true {
                let oldRows = try await ledger.records(entity:entity,after:afterID)
                for old in oldRows where !old.isDeleted {
                    try Task.checkCancellation()
                    if try await store.businessSyncRows(entity:entity,scope:scope,onlyID:old.id,syncProtocol:syncProtocol).isEmpty {
                        var deleted=old; deleted.isDeleted=true; deleted.revision=UUID(); deleted.modifiedAt=Date(); deleted.deviceID=deviceID
                        try await ledger.localChange(deleted)
                    }
                }
                guard oldRows.count == 50, let last=oldRows.last else { break }; afterID=last.id
            }
        }
        var after=""
        while true { try Task.checkCancellation(); guard let next=try await knowledge.capturePage(after:after) else { break }; after=next }
        unsupportedRowCount += await knowledge.unsupportedRowCount
    }
    public func applyRemote(_ record: SyncRecord, expectedLocalRevision: UUID?) async throws {
        try Task.checkCancellation()
        guard record.userID == userID, try await store.privateSyncOwnership(scope:scope) else { throw SyncFailure.invalidAccount }
        if syncProtocol < 2 && (record.entity == .favorite || record.entity == .privateTextbook) { throw SyncFailure.unsupportedEntity }
        if record.entity == .privateKnowledge { try await knowledge.applyRemote(record,expectedLocalRevision:expectedLocalRevision); return }
        let old=try await ledger.record(entity:record.entity,id:record.id)
        guard old?.revision == expectedLocalRevision else { throw SyncFailure.concurrentChange }
        try Task.checkCancellation()
        try await store.applyBusinessSync(record,expected:old,scope:scope,syncProtocol:syncProtocol)
    }
    public func copyForConflict(_ record: SyncRecord) async throws -> SyncRecord {
        guard record.entity == .privateKnowledge else { throw SyncFailure.unsupportedEntity }
        return try await knowledge.copyForConflict(record)
    }
}
