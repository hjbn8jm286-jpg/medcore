import Foundation
import CryptoKit
import CSQLite

extension Store {
    /// Install a newly approved, local shared question package. Not an upload,
    /// a medical review, or a replacement/updater for an existing package.
    public func installApprovedLocalQuestions(_ questions: [ExchangeQuestion], subject: String, editionID: String,
                                              packageID: UUID, textbookID: UUID) throws -> PackageManifest {
        guard (1...10_000).contains(questions.count), packageID != textbookID,
              !subject.isEmpty, subject.utf8.count <= 512, subject == subject.trimmingCharacters(in: .whitespacesAndNewlines),
              !subject.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains),
              !subject.hasPrefix("私人 · "),
              !editionID.isEmpty, editionID.count <= 128, editionID == editionID.trimmingCharacters(in: .whitespacesAndNewlines),
              !editionID.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else {
            throw PackageError.invalidManifest
        }

        var hashes = Set<String>()
        for q in questions {
            try q.validate()
            guard q.textbook == subject, q.catalogEditionID == editionID,
                  let chapter = q.chapter, !chapter.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !chapter.contains("\0"),
                  !([q.prompt, q.explanation, q.knowledge ?? ""] + q.options).contains(where: { $0.contains("\0") })
            else { throw PackageError.invalidDatabase }
            guard hashes.insert(q.contentHash).inserted else { throw PackageError.identityConflict }
        }

        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        // Never update an existing package or occupy an already-used book identity.
        func rejectExistingIdentity() throws {
            var query: OpaquePointer?
            defer { sqlite3_finalize(query) }
            guard sqlite3_prepare_v2(db, "SELECT 1 FROM installed_packages WHERE package_id=? OR title=? OR textbook_id=? LIMIT 1", -1, &query, nil) == SQLITE_OK
            else { throw PackageError.invalidDatabase }
            for (i, value) in [packageID.uuidString, subject, textbookID.uuidString].enumerated() {
                guard value.withCString({ sqlite3_bind_text(query, Int32(i + 1), $0, -1, transient) }) == SQLITE_OK
                else { throw PackageError.invalidDatabase }
            }
            switch sqlite3_step(query) {
            case SQLITE_DONE: break
            case SQLITE_ROW: throw PackageError.identityConflict
            default: throw PackageError.invalidDatabase
            }
        }
        try rejectExistingIdentity()
        guard !(try textbooks()).contains(subject) else { throw PackageError.identityConflict }

        let root = FileManager.default.temporaryDirectory.appendingPathComponent("MedCoreApprovedLocal-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("questions.sqlite")
        func makeDatabase() throws {
            var database: OpaquePointer?
            defer { sqlite3_close_v2(database) }
            guard sqlite3_open_v2(file.path, &database, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil) == SQLITE_OK
            else { throw PackageError.invalidDatabase }
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
            try DatabaseMigrations.execute(database, """
            PRAGMA user_version=2;
            CREATE TABLE questions(id INTEGER PRIMARY KEY,textbook TEXT NOT NULL,prompt TEXT NOT NULL,options TEXT NOT NULL,answer INTEGER NOT NULL,explanation TEXT NOT NULL,chapter TEXT NOT NULL,knowledge TEXT NOT NULL,kind TEXT NOT NULL,difficulty INTEGER NOT NULL,stem_hash TEXT NOT NULL UNIQUE,payload TEXT NOT NULL CHECK(json_valid(payload)));
            CREATE INDEX scope_page ON questions(chapter,kind,difficulty,id);
            CREATE TABLE knowledge_points(id TEXT PRIMARY KEY,title TEXT NOT NULL,body TEXT NOT NULL,chapter TEXT NOT NULL,question_ids TEXT NOT NULL CHECK(json_valid(question_ids)));
            BEGIN;
            """)
            var row: OpaquePointer?
            defer { sqlite3_finalize(row) }
            guard sqlite3_prepare_v2(database, "INSERT INTO questions VALUES(?,?,?,?,?,?,?,?,?,?,?,?)", -1, &row, nil) == SQLITE_OK
            else { throw PackageError.invalidDatabase }
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            for (index, q) in questions.enumerated() {
                guard let chapter = q.chapter,
                      sqlite3_reset(row) == SQLITE_OK, sqlite3_clear_bindings(row) == SQLITE_OK,
                      sqlite3_bind_int64(row, 1, Int64(index + 1)) == SQLITE_OK
                else { throw PackageError.invalidDatabase }
                // Schema v2 requires a nonempty browse label; a missing label uses
                // the actual chapter, without creating or asserting a knowledge point.
                let knowledge = q.knowledge.flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 } ?? chapter
                let values = [q.textbook, q.prompt, String(decoding: try encoder.encode(q.options), as: UTF8.self),
                              String(q.answer), q.explanation, chapter, knowledge, q.kind ?? "单选",
                              String(q.difficulty ?? 3), q.contentHash, String(decoding: try encoder.encode(q), as: UTF8.self)]
                for (offset, value) in values.enumerated() {
                    guard value.withCString({ sqlite3_bind_text(row, Int32(offset + 2), $0, -1, transient) }) == SQLITE_OK
                    else { throw PackageError.invalidDatabase }
                }
                guard sqlite3_step(row) == SQLITE_DONE else { throw PackageError.invalidDatabase }
            }
            try DatabaseMigrations.execute(database, "COMMIT")
        }
        try makeDatabase()
        let key = Curve25519.Signing.PrivateKey()
        var manifest = PackageManifest(packageID: packageID, textbookID: textbookID, title: subject, contentVersion: 1,
                                       schemaVersion: 2, questionCount: Int64(questions.count),
                                       sha256: CryptoService.sha256(try Data(contentsOf: file)))
        manifest.catalogEditionID = editionID
        manifest.developmentOnly = false
        manifest.medicallyReviewed = false
        manifest.knowledgeCount = 0
        let bytes = try JSONEncoder().encode(manifest)
        return try installPackage(database: file, manifest: bytes, signature: key.signature(for: bytes), trustedPublisherKey: key.publicKey.rawRepresentation)
    }

    /// Rebuild an already-installed local approved package at a higher contentVersion.
    /// Row IDs follow the supplied array order, so existing items must stay first and in id order.
    public func updateApprovedLocalQuestions(_ questions: [ExchangeQuestion], subject: String, editionID: String,
                                             packageID: UUID, textbookID: UUID, contentVersion: Int) throws -> PackageManifest {
        guard contentVersion > 1, (1...10_000).contains(questions.count), packageID != textbookID,
              !subject.isEmpty, subject.utf8.count <= 512, subject == subject.trimmingCharacters(in: .whitespacesAndNewlines),
              !subject.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains),
              !subject.hasPrefix("私人 · "),
              !editionID.isEmpty, editionID.count <= 128, editionID == editionID.trimmingCharacters(in: .whitespacesAndNewlines),
              !editionID.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else {
            throw PackageError.invalidManifest
        }

        var hashes = Set<String>()
        for q in questions {
            try q.validate()
            guard q.textbook == subject, q.catalogEditionID == editionID,
                  let chapter = q.chapter, !chapter.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !chapter.contains("\0"),
                  !([q.prompt, q.explanation, q.knowledge ?? ""] + q.options).contains(where: { $0.contains("\0") })
            else { throw PackageError.invalidDatabase }
            guard hashes.insert(q.contentHash).inserted else { throw PackageError.identityConflict }
        }

        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        var query: OpaquePointer?
        defer { sqlite3_finalize(query) }
        guard sqlite3_prepare_v2(db, "SELECT version, json_extract(CAST(manifest AS TEXT),'$.catalogEditionID'), textbook_id, title, chapter_id FROM installed_packages WHERE package_id=?", -1, &query, nil) == SQLITE_OK,
              packageID.uuidString.withCString({ sqlite3_bind_text(query, 1, $0, -1, transient) }) == SQLITE_OK else {
            throw PackageError.invalidDatabase
        }
        guard sqlite3_step(query) == SQLITE_ROW else { throw PackageError.identityConflict }
        let currentVersion = Int(sqlite3_column_int64(query, 0))
        let currentEdition = sqlite3_column_text(query, 1).map { String(cString: $0) } ?? ""
        let currentTextbook = sqlite3_column_text(query, 2).map { String(cString: $0) } ?? ""
        let currentTitle = sqlite3_column_text(query, 3).map { String(cString: $0) } ?? ""
        guard currentVersion < contentVersion,
              currentEdition == editionID,
              currentTextbook == textbookID.uuidString,
              currentTitle == subject,
              sqlite3_column_type(query, 4) == SQLITE_NULL else {
            throw PackageError.identityConflict
        }

        let root = FileManager.default.temporaryDirectory.appendingPathComponent("MedCoreApprovedLocal-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("questions.sqlite")
        try writeApprovedQuestionDatabase(questions, to: file)
        let key = Curve25519.Signing.PrivateKey()
        var manifest = PackageManifest(packageID: packageID, textbookID: textbookID, title: subject, contentVersion: contentVersion,
                                       schemaVersion: 2, questionCount: Int64(questions.count),
                                       sha256: CryptoService.sha256(try Data(contentsOf: file)))
        manifest.catalogEditionID = editionID
        manifest.developmentOnly = false
        manifest.medicallyReviewed = false
        manifest.knowledgeCount = 0
        let bytes = try JSONEncoder().encode(manifest)
        return try installPackage(database: file, manifest: bytes, signature: key.signature(for: bytes), trustedPublisherKey: key.publicKey.rawRepresentation)
    }

    public func approvedPackageQuestions(packageID: UUID) throws -> [ExchangeQuestion] {
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        var query: OpaquePointer?
        defer { sqlite3_finalize(query) }
        guard sqlite3_prepare_v2(db, "SELECT filename FROM installed_packages WHERE package_id=?", -1, &query, nil) == SQLITE_OK,
              packageID.uuidString.withCString({ sqlite3_bind_text(query, 1, $0, -1, transient) }) == SQLITE_OK,
              sqlite3_step(query) == SQLITE_ROW,
              let filename = sqlite3_column_text(query, 0) else {
            throw PackageError.invalidDatabase
        }
        let file = folder.appendingPathComponent(String(cString: filename))
        var database: OpaquePointer?
        defer { sqlite3_close_v2(database) }
        guard sqlite3_open_v2(file.path, &database, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { throw PackageError.invalidDatabase }
        var row: OpaquePointer?
        defer { sqlite3_finalize(row) }
        guard sqlite3_prepare_v2(database, "SELECT payload FROM questions ORDER BY id", -1, &row, nil) == SQLITE_OK else { throw PackageError.invalidDatabase }
        let decoder = JSONDecoder()
        var questions: [ExchangeQuestion] = []
        while sqlite3_step(row) == SQLITE_ROW {
            guard let bytes = sqlite3_column_text(row, 0) else { throw PackageError.invalidDatabase }
            questions.append(try decoder.decode(ExchangeQuestion.self, from: Data(String(cString: bytes).utf8)))
        }
        return questions
    }

    fileprivate func writeApprovedQuestionDatabase(_ questions: [ExchangeQuestion], to file: URL) throws {
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        var database: OpaquePointer?
        defer { sqlite3_close_v2(database) }
        guard sqlite3_open_v2(file.path, &database, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil) == SQLITE_OK
        else { throw PackageError.invalidDatabase }
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        try DatabaseMigrations.execute(database, """
        PRAGMA user_version=2;
        CREATE TABLE questions(id INTEGER PRIMARY KEY,textbook TEXT NOT NULL,prompt TEXT NOT NULL,options TEXT NOT NULL,answer INTEGER NOT NULL,explanation TEXT NOT NULL,chapter TEXT NOT NULL,knowledge TEXT NOT NULL,kind TEXT NOT NULL,difficulty INTEGER NOT NULL,stem_hash TEXT NOT NULL UNIQUE,payload TEXT NOT NULL CHECK(json_valid(payload)));
        CREATE INDEX scope_page ON questions(chapter,kind,difficulty,id);
        CREATE TABLE knowledge_points(id TEXT PRIMARY KEY,title TEXT NOT NULL,body TEXT NOT NULL,chapter TEXT NOT NULL,question_ids TEXT NOT NULL CHECK(json_valid(question_ids)));
        BEGIN;
        """)
        var row: OpaquePointer?
        defer { sqlite3_finalize(row) }
        guard sqlite3_prepare_v2(database, "INSERT INTO questions VALUES(?,?,?,?,?,?,?,?,?,?,?,?)", -1, &row, nil) == SQLITE_OK
        else { throw PackageError.invalidDatabase }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        for (index, q) in questions.enumerated() {
            guard let chapter = q.chapter,
                  sqlite3_reset(row) == SQLITE_OK, sqlite3_clear_bindings(row) == SQLITE_OK,
                  sqlite3_bind_int64(row, 1, Int64(index + 1)) == SQLITE_OK
            else { throw PackageError.invalidDatabase }
            let knowledge = q.knowledge.flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 } ?? chapter
            let values = [q.textbook, q.prompt, String(decoding: try encoder.encode(q.options), as: UTF8.self),
                          String(q.answer), q.explanation, chapter, knowledge, q.kind ?? "单选",
                          String(q.difficulty ?? 3), q.contentHash, String(decoding: try encoder.encode(q), as: UTF8.self)]
            for (offset, value) in values.enumerated() {
                guard value.withCString({ sqlite3_bind_text(row, Int32(offset + 2), $0, -1, transient) }) == SQLITE_OK
                else { throw PackageError.invalidDatabase }
            }
            guard sqlite3_step(row) == SQLITE_DONE else { throw PackageError.invalidDatabase }
        }
        try DatabaseMigrations.execute(database, "COMMIT")
    }
}
