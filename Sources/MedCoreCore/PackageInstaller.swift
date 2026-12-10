import Foundation
import CryptoKit
import CSQLite

public enum PackageError: Error { case invalidSignature, invalidManifest, checksum, invalidDatabase, downgrade, identityConflict }

extension Store {
    /// The caller supplies a pinned publisher key, never a key included in the downloaded bundle.
    /// A crash before the catalog transaction leaves only an unreferenced immutable file.
    public func installPackage(database source: URL, manifest bytes: Data, signature: Data, trustedPublisherKey: Data) throws -> PackageManifest {
        guard bytes.count <= 65536 else { throw PackageError.invalidManifest }
        let key = try Curve25519.Signing.PublicKey(rawRepresentation: trustedPublisherKey)
        guard key.isValidSignature(signature, for: bytes) else { throw PackageError.invalidSignature }
        let manifest = try JSONDecoder().decode(PackageManifest.self, from: bytes)
        guard [1,2].contains(manifest.schemaVersion), manifest.contentVersion > 0, manifest.questionCount >= 0,
              !manifest.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !manifest.title.hasPrefix("私人 · "), manifest.sha256.count == 64 else { throw PackageError.invalidManifest }
        guard (try source.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? Int.max) <= 4_000_000_000 else { throw PackageError.invalidDatabase }
        guard (manifest.chapterID == nil) == (manifest.chapterTitle == nil),
              manifest.chapterTitle.map({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) ?? true else { throw PackageError.invalidManifest }
        let displayTitle = manifest.chapterTitle.map { manifest.title + " · " + $0 } ?? manifest.title
        let files = try LocalFiles(root: folder)
        let filename = "package-" + manifest.packageID.uuidString + "-" + UUID().uuidString + ".sqlite"
        let staged = try files.url(named: filename)
        try FileManager.default.copyItem(at: source, to: staged)
        var committed = false
        defer { if !committed { try? FileManager.default.removeItem(at: staged); try? FileManager.default.removeItem(at:staged.appendingPathExtension("dedup-v1")) } }
        let handle = try FileHandle(forReadingFrom: staged); defer { try? handle.close() }
        var hash = SHA256(); var total = 0
        while let chunk = try handle.read(upToCount: 1_048_576), !chunk.isEmpty {
            total += chunk.count
            guard total <= 4_000_000_000 else { throw PackageError.invalidDatabase }
            hash.update(data: chunk)
        }
        guard hash.finalize().map({ String(format: "%02x", $0) }).joined() == manifest.sha256.lowercased() else { throw PackageError.checksum }
        try Self.validatePackage(staged, count: manifest.questionCount, schema: manifest.schemaVersion)
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT textbook_id,version,chapter_id FROM installed_packages WHERE package_id=?", -1, &statement, nil) == SQLITE_OK else { throw PackageError.invalidDatabase }
        defer { sqlite3_finalize(statement) }
        let packageID = manifest.packageID.uuidString
        _ = packageID.withCString { sqlite3_bind_text(statement, 1, $0, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self)) }
        if sqlite3_step(statement) == SQLITE_ROW {
            guard String(cString: sqlite3_column_text(statement, 0)) == manifest.textbookID.uuidString else { throw PackageError.identityConflict }
            let oldChapter = sqlite3_column_type(statement, 2) == SQLITE_NULL ? nil : String(cString: sqlite3_column_text(statement, 2))
            guard oldChapter == manifest.chapterID?.uuidString else { throw PackageError.identityConflict }
            guard manifest.contentVersion > sqlite3_column_int(statement, 1) else { throw PackageError.downgrade }
        }
        sqlite3_finalize(statement); statement = nil
        // Reject display collisions with the retained prototype packages.
        guard !(try legacyTitles()).contains(displayTitle) else { throw PackageError.identityConflict }
        try DatabaseMigrations.execute(db, "BEGIN IMMEDIATE")
        do {
            try checkPublicDuplicates(staged:staged,replacing:packageID, editionID: manifest.catalogEditionID)
            guard sqlite3_prepare_v2(db, "INSERT INTO installed_packages(package_id,textbook_id,title,version,filename,manifest,chapter_id) VALUES(?,?,?,?,?,?,?) ON CONFLICT(package_id) DO UPDATE SET title=excluded.title,version=excluded.version,filename=excluded.filename,manifest=excluded.manifest", -1, &statement, nil) == SQLITE_OK else { throw PackageError.invalidDatabase }
            for (index, value) in [packageID,manifest.textbookID.uuidString,displayTitle,String(manifest.contentVersion),filename].enumerated() {
                _ = value.withCString { sqlite3_bind_text(statement, Int32(index + 1), $0, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self)) }
            }
            _ = bytes.withUnsafeBytes { sqlite3_bind_blob(statement, 6, $0.baseAddress, Int32(bytes.count), unsafeBitCast(-1, to: sqlite3_destructor_type.self)) }
            if let chapter = manifest.chapterID?.uuidString {
                _ = chapter.withCString { sqlite3_bind_text(statement, 7, $0, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self)) }
            } else { sqlite3_bind_null(statement, 7) }
            guard sqlite3_step(statement) == SQLITE_DONE else { throw PackageError.identityConflict }
            sqlite3_finalize(statement); statement = nil
            try DatabaseMigrations.execute(db, "COMMIT")
            committed = true
            activeBook = nil; activeNamespace = nil
            // Detach the old read snapshot before the next activation.
            try? DatabaseMigrations.execute(db, "DETACH DATABASE publicbank")
            AppLog.event(.packageInstalled)
            return manifest
        } catch { try? DatabaseMigrations.execute(db, "ROLLBACK"); throw error }
    }
    private func legacyTitles() throws -> [String] {
        var s: OpaquePointer?; defer { sqlite3_finalize(s) }
        guard sqlite3_prepare_v2(db, "SELECT name FROM packages", -1, &s, nil) == SQLITE_OK else { throw PackageError.invalidDatabase }
        var result: [String] = []
        while sqlite3_step(s) == SQLITE_ROW { result.append(String(cString: sqlite3_column_text(s, 0))) }
        return result
    }
    private static func validatePackage(_ url: URL, count: Int64, schema: Int) throws {
        var db: OpaquePointer?
        guard sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { sqlite3_close(db); throw PackageError.invalidDatabase }
        defer { sqlite3_close(db) }
        try DatabaseMigrations.execute(db, "PRAGMA trusted_schema=OFF")
        func scalar(_ sql: String) throws -> String {
            var s: OpaquePointer?; defer { sqlite3_finalize(s) }
            guard sqlite3_prepare_v2(db, sql, -1, &s, nil) == SQLITE_OK, sqlite3_step(s) == SQLITE_ROW, let text = sqlite3_column_text(s, 0) else { throw PackageError.invalidDatabase }
            return String(cString: text)
        }
        guard try scalar("PRAGMA quick_check") == "ok", try scalar("PRAGMA user_version") == String(schema),
              try scalar("SELECT type FROM sqlite_master WHERE name='questions'") == "table",
              try scalar("SELECT count(*) FROM questions") == String(count),
              try scalar("SELECT count(*) FROM (SELECT id FROM questions GROUP BY id HAVING count(*)>1)") == "0",
              try scalar("SELECT count(*) FROM (SELECT stem_hash FROM questions GROUP BY stem_hash HAVING count(*)>1)") == "0",
              try scalar("SELECT count(*) FROM questions WHERE id<=0 OR length(trim(prompt))=0 OR length(chapter)=0 OR length(knowledge)=0 OR difficulty NOT BETWEEN 1 AND 5 OR NOT json_valid(options) OR length(stem_hash)!=64") == "0",
              try scalar("SELECT count(*) FROM questions WHERE json_type(options)!='array'") == "0" else { throw PackageError.invalidDatabase }
        if schema == 1 {
            guard try scalar("SELECT count(*) FROM questions WHERE kind!='单选' OR json_array_length(options) NOT BETWEEN 2 AND 26 OR answer<0 OR answer>=json_array_length(options)") == "0" else { throw PackageError.invalidDatabase }
        }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT prompt,options,answer,explanation,stem_hash,kind," + (schema >= 2 ? "payload" : "NULL") + " FROM questions ORDER BY id", -1, &statement, nil) == SQLITE_OK else { throw PackageError.invalidDatabase }
        defer { sqlite3_finalize(statement) }
        var status = sqlite3_step(statement)
        while status == SQLITE_ROW {
            guard (0...4).allSatisfy({ sqlite3_column_type(statement, Int32($0)) != SQLITE_NULL }) else { throw PackageError.invalidDatabase }
            func text(_ column: Int32) -> String { String(cString: sqlite3_column_text(statement, column)) }
            let options = try JSONDecoder().decode([String].self, from: Data(text(1).utf8))
            var q = ExchangeQuestion(textbook: "package", prompt: text(0), options: options, answer: Int(sqlite3_column_int(statement, 2)), explanation: text(3))
            if schema >= 2 {
                guard sqlite3_column_type(statement, 6) != SQLITE_NULL else { throw PackageError.invalidDatabase }
                q = try JSONDecoder().decode(ExchangeQuestion.self, from: Data(text(6).utf8))
                guard q.prompt == text(0), q.options == options, q.answer == Int(sqlite3_column_int(statement, 2)), q.explanation == text(3), (q.kind ?? "单选") == text(5) else { throw PackageError.invalidDatabase }
            }
            try q.validate()
            guard (schema >= 2 ? q.contentHash : q.hash) == text(4) else { throw PackageError.checksum }
            status = sqlite3_step(statement)
        }
        guard status == SQLITE_DONE else { throw PackageError.invalidDatabase }
        let hasKnowledge = try scalar("SELECT count(*) FROM sqlite_master WHERE type='table' AND name='knowledge_points'") == "1"
        if count == 0 { guard hasKnowledge, try scalar("SELECT count(*) FROM knowledge_points") != "0" else { throw PackageError.invalidDatabase } }
        if hasKnowledge {
            guard try scalar("SELECT count(*) FROM knowledge_points WHERE id IS NULL OR title IS NULL OR body IS NULL OR chapter IS NULL OR question_ids IS NULL OR length(trim(id))=0 OR length(trim(title))=0 OR length(trim(body))=0 OR NOT json_valid(question_ids)") == "0",
                  try scalar("SELECT count(*) FROM knowledge_points WHERE json_type(question_ids)!='array'") == "0",
                  try scalar("SELECT count(*) FROM knowledge_points k,json_each(k.question_ids) j WHERE j.type!='integer' OR NOT EXISTS(SELECT 1 FROM questions q WHERE q.id=j.value)") == "0",
                  try scalar("SELECT count(*) FROM (SELECT id FROM knowledge_points GROUP BY id HAVING count(*)>1)") == "0" else { throw PackageError.invalidDatabase }
        }
    }
}

extension Store {
    /// Removing a public resource never deletes attempts, mistakes or annotations.
    /// Reinstallation with the same package/local ids restores those associations.
    public func removePackage(_ packageID: UUID) throws {
        let prefix = "package-" + packageID.uuidString + "-"
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, "DELETE FROM installed_packages WHERE package_id=?", -1, &statement, nil) == SQLITE_OK else { throw PackageError.invalidDatabase }
        defer { sqlite3_finalize(statement) }
        _ = packageID.uuidString.withCString { sqlite3_bind_text(statement, 1, $0, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self)) }
        guard sqlite3_step(statement) == SQLITE_DONE else { throw PackageError.invalidDatabase }
        try? DatabaseMigrations.execute(db, "DETACH DATABASE publicbank")
        activeBook = nil; activeNamespace = nil
        let files = try LocalFiles(root: folder)
        for name in try FileManager.default.contentsOfDirectory(atPath: folder.path) where name.hasPrefix(prefix) && (name.hasSuffix(".sqlite") || name.hasSuffix(".sqlite.dedup-v1")) {
            try FileManager.default.removeItem(at: files.url(named: name))
        }
    }
}
