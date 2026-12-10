import Foundation
import CryptoKit
import CSQLite

extension Store {
    /// Explicit developer fixture creation, never used by the user contribution/publication pipeline.
    public func installAnatomyDevelopmentChapter(_ questions: [ExchangeQuestion], knowledge: [KnowledgePoint]? = nil, chapterTitle: String = "第一节 运动系统", packageID: UUID = UUID(uuidString: "E1CB0001-0000-4000-8000-000000000001")!, chapterID: UUID = UUID(uuidString: "E1CB0001-0000-4000-8000-000000000003")!, medicallyReviewed: Bool = false) throws -> PackageManifest {
        guard questions.count <= 10_000 else { throw StoreError.invalidInput }
        for q in questions { try q.validate() }
        var points = knowledge ?? []
        if knowledge == nil, try textbooks().contains("人体解剖学 · " + chapterTitle) {
            var cursor = ""
            while true { let page = try publicKnowledge(textbook: "人体解剖学 · " + chapterTitle, after: cursor); if page.isEmpty { break }; points += page; cursor = page.last!.id }
        }
        guard !questions.isEmpty || !points.isEmpty else { throw StoreError.invalidInput }
        for point in points { try point.validate() }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("MedCoreDevPackage-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("questions.sqlite")
        var connection: OpaquePointer?
        guard sqlite3_open(file.path, &connection) == SQLITE_OK else { throw StoreError.invalidInput }
        do {
            try DatabaseMigrations.execute(connection, """
            PRAGMA user_version=2;
            CREATE TABLE questions(id INTEGER PRIMARY KEY,textbook TEXT NOT NULL,prompt TEXT NOT NULL,options TEXT NOT NULL,answer INTEGER NOT NULL,explanation TEXT NOT NULL,chapter TEXT NOT NULL,knowledge TEXT NOT NULL,kind TEXT NOT NULL,difficulty INTEGER NOT NULL,stem_hash TEXT NOT NULL UNIQUE,payload TEXT NOT NULL CHECK(json_valid(payload)));
            CREATE INDEX scope_page ON questions(chapter,kind,difficulty,id);
            CREATE TABLE knowledge_points(id TEXT PRIMARY KEY,title TEXT NOT NULL,body TEXT NOT NULL,chapter TEXT NOT NULL,question_ids TEXT NOT NULL CHECK(json_valid(question_ids)));
            BEGIN;
            """)
            for (index,q) in questions.enumerated() {
                var s: OpaquePointer?
                guard sqlite3_prepare_v2(connection, "INSERT INTO questions VALUES(?,?,?,?,?,?,?,?,?,?,?,?)", -1, &s, nil) == SQLITE_OK else { throw StoreError.invalidInput }
                defer { sqlite3_finalize(s) }
                sqlite3_bind_int64(s, 1, Int64(index + 1))
                let values = [q.textbook,q.prompt,String(decoding: try JSONEncoder().encode(q.options), as: UTF8.self),String(q.answer),q.explanation,q.chapter?.isEmpty == false ? q.chapter! : "第一节 运动系统",q.knowledge?.isEmpty == false ? q.knowledge! : "开发试验题",q.kind ?? "单选",String(q.difficulty ?? 3),q.contentHash,String(decoding: try JSONEncoder().encode(q), as: UTF8.self)]
                for (offset,value) in values.enumerated() { _ = value.withCString { sqlite3_bind_text(s, Int32(offset + 2), $0, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self)) } }
                guard sqlite3_step(s) == SQLITE_DONE else { throw ExchangeError.invalid("开发试验卷存在重复题干或无效数据，未安装部分题目。") }
            }
            for point in points {
                var s: OpaquePointer?; defer { sqlite3_finalize(s) }
                guard sqlite3_prepare_v2(connection,"INSERT INTO knowledge_points VALUES(?,?,?,?,?)",-1,&s,nil)==SQLITE_OK else { throw StoreError.invalidInput }
                let ids=point.questionReferences.compactMap { Int64($0.split(separator: ":").last ?? "") }.filter { $0>0 && $0<=questions.count }
                let values=[point.id,point.title,point.body,point.chapter,String(decoding:try JSONEncoder().encode(ids),as:UTF8.self)]
                for(i,v)in values.enumerated(){_ = v.withCString{sqlite3_bind_text(s,Int32(i+1),$0,-1,unsafeBitCast(-1,to:sqlite3_destructor_type.self))}}
                guard sqlite3_step(s)==SQLITE_DONE else{throw StoreError.invalidInput}
            }
            try DatabaseMigrations.execute(connection, "COMMIT")
            sqlite3_close(connection); connection = nil
        } catch { sqlite3_close_v2(connection); throw error }
        let key = Curve25519.Signing.PrivateKey()
        var manifest = PackageManifest(packageID: packageID, textbookID: UUID(uuidString: "E1CB0001-0000-4000-8000-000000000002")!, title: "人体解剖学", contentVersion: 1, chapterID: chapterID, chapterTitle: chapterTitle, schemaVersion: 2, questionCount: Int64(questions.count), sha256: CryptoService.sha256(try Data(contentsOf: file)))
        // A fixed fixture identity lets private study references survive explicit fixture rebuilds.
        var statement: OpaquePointer?; defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(db, "SELECT version FROM installed_packages WHERE package_id=?", -1, &statement, nil) == SQLITE_OK else { throw StoreError.invalidInput }
        _ = packageID.uuidString.withCString { sqlite3_bind_text(statement, 1, $0, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self)) }
        if sqlite3_step(statement) == SQLITE_ROW {
            manifest = PackageManifest(packageID: packageID, textbookID: manifest.textbookID, title: manifest.title, contentVersion: Int(sqlite3_column_int(statement, 0)) + 1, chapterID: manifest.chapterID, chapterTitle: manifest.chapterTitle, schemaVersion: 2, questionCount: manifest.questionCount, sha256: manifest.sha256)
        }
        manifest.developmentOnly = true
        manifest.medicallyReviewed = medicallyReviewed
        manifest.knowledgeCount = Int64(points.count)
        let bytes = try JSONEncoder().encode(manifest)
        return try installPackage(database: file, manifest: bytes, signature: key.signature(for: bytes), trustedPublisherKey: key.publicKey.rawRepresentation)
    }
}
