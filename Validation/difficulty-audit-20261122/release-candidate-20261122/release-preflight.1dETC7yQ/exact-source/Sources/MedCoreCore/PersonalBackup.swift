import Foundation
import CSQLite

public enum BackupError: Error { case invalidBackup, databaseBusy, incompatibleVersion }
extension Store {
    /// SQLite backup API captures a consistent private snapshot, including uncheckpointed WAL data.
    public func writePersonalBackup(to destination: URL) throws {
        try PersonalExamArchive.coordinated {
        try PersonalExamArchive.recover(root: folder, db: db)
        let output = destination.standardizedFileURL.resolvingSymlinksInPath().path
        guard !output.hasPrefix(folder.standardizedFileURL.resolvingSymlinksInPath().path + "/") else { throw BackupError.invalidBackup }
        let staging = FileManager.default.temporaryDirectory.appendingPathComponent("MedCoreBackup-" + UUID().uuidString + ".sqlite")
        defer { try? FileManager.default.removeItem(at: staging) }
        var target: OpaquePointer?
        guard sqlite3_open(staging.path, &target) == SQLITE_OK else { sqlite3_close(target); throw BackupError.invalidBackup }
        do {
            guard let backup = sqlite3_backup_init(target, "main", db, "main") else { throw BackupError.databaseBusy }
            let status = sqlite3_backup_step(backup, -1)
            let finish = sqlite3_backup_finish(backup)
            guard status == SQLITE_DONE, finish == SQLITE_OK else { throw BackupError.databaseBusy }
            try PersonalExamArchive.capture(root: folder, into: target)
            try DatabaseMigrations.execute(target, "PRAGMA application_id=1296256850")
            sqlite3_close(target); target = nil
            let data = try Data(contentsOf: staging, options: .mappedIfSafe)
            try data.write(to: destination, options: .atomic)
        } catch { sqlite3_close(target); throw error }
        }
    }
    /// Replaces private records only. Installed public resources remain managed by this machine.
    /// Caller must create a safety backup and obtain in-app confirmation before invoking.
    public func restorePersonalBackup(from input: URL) throws {
        try PersonalExamArchive.coordinated {
        try PersonalExamArchive.recover(root: folder, db: db)
        let source = FileManager.default.temporaryDirectory.appendingPathComponent("MedCoreRecovery-" + UUID().uuidString + ".sqlite")
        try FileManager.default.copyItem(at: input, to: source)
        defer { try? FileManager.default.removeItem(at: source) }
        var backup: OpaquePointer?
        guard sqlite3_open_v2(source.absoluteString + "?immutable=1", &backup, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil) == SQLITE_OK else { sqlite3_close(backup); throw BackupError.invalidBackup }
        defer { sqlite3_close(backup) }
        func scalar(_ sql: String) throws -> String {
            var s: OpaquePointer?; defer { sqlite3_finalize(s) }
            guard sqlite3_prepare_v2(backup, sql, -1, &s, nil) == SQLITE_OK, sqlite3_step(s) == SQLITE_ROW, let text = sqlite3_column_text(s, 0) else { throw ExchangeError.invalid("备份校验失败：\(sql) · \(String(cString: sqlite3_errmsg(backup)))") }
            return String(cString: text)
        }
        guard try scalar("PRAGMA application_id") == "1296256850", try scalar("PRAGMA quick_check") == "ok" else { throw BackupError.invalidBackup }
        guard let storedVersion = Int(try scalar("PRAGMA user_version")), (5...DatabaseMigrations.currentVersion).contains(storedVersion) else { throw BackupError.incompatibleVersion }
        if storedVersion < DatabaseMigrations.currentVersion {
            // Upgrade only our temporary copy, leaving the user's backup file unchanged.
            sqlite3_close(backup); backup = nil
            guard sqlite3_open_v2(source.path, &backup, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK else { throw BackupError.invalidBackup }
            try DatabaseMigrations.upgrade(backup)
            try DatabaseMigrations.execute(backup, "PRAGMA journal_mode=DELETE")
            sqlite3_close(backup); backup = nil
            guard sqlite3_open_v2(source.absoluteString + "?immutable=1", &backup, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil) == SQLITE_OK else { throw BackupError.invalidBackup }
        }
        let examEntries = try PersonalExamArchive.read(backup)
        let hasTopics = try scalar("SELECT count(*) FROM sqlite_master WHERE type='table' AND name IN ('study_topic','question_topic')") == "2"
        let tables = ["private_textbooks", "private_knowledge", "private_questions", "attempts", "mistakes", "annotations", "outbox", "contribution_drafts", "contribution_audit"]
        for table in tables { guard try scalar("SELECT type FROM sqlite_master WHERE name='\(table)'") == "table" else { throw BackupError.invalidBackup } }
        let path = (source.absoluteString + "?mode=ro&immutable=1").replacingOccurrences(of: "'", with: "''")
        try DatabaseMigrations.execute(db, "ATTACH DATABASE '\(path)' AS recovery")
        defer { try? DatabaseMigrations.execute(db, "DETACH DATABASE recovery") }
        let examStage = try examEntries.map { try PersonalExamArchive.stage($0, root: folder) }
        do {
            try DatabaseMigrations.execute(db, "BEGIN IMMEDIATE")
            try ensureFocusHistory()
            try DatabaseMigrations.execute(db, "DELETE FROM main.focus_reviews")
            if try scalar("SELECT count(*) FROM sqlite_master WHERE type='table' AND name='focus_reviews'") == "1" {
                try DatabaseMigrations.execute(db, "INSERT INTO main.focus_reviews SELECT id,completed,record FROM recovery.focus_reviews")
            }
            try DatabaseMigrations.execute(db,"DELETE FROM question_archive")
            if try scalar("SELECT count(*) FROM sqlite_master WHERE type='table' AND name='question_archive'") == "1" {
                try DatabaseMigrations.execute(db,"INSERT INTO question_archive SELECT reference,prompt FROM recovery.question_archive")
            }
            for table in tables.reversed() { try DatabaseMigrations.execute(db, "DELETE FROM main.\(table)") }
            for table in tables { try DatabaseMigrations.execute(db, "INSERT INTO main.\(table) SELECT * FROM recovery.\(table)") }
            try DatabaseMigrations.execute(db,"DELETE FROM main.question_topic; DELETE FROM main.study_topic")
            if hasTopics {
                try DatabaseMigrations.execute(db,"INSERT INTO main.study_topic SELECT * FROM recovery.study_topic; INSERT INTO main.question_topic SELECT * FROM recovery.question_topic")
            } else {
                try Self.indexTopics(db,book:nil)
            }
            try DatabaseMigrations.execute(db,"UPDATE private_questions SET payload=json_remove(payload,'$.knowledge') WHERE json_type(payload,'$.knowledge') IS NOT NULL")
            // AUTOINCREMENT must remain above restored private ids.
            try DatabaseMigrations.execute(db, "UPDATE sqlite_sequence SET seq=(SELECT coalesce(max(id),0) FROM private_questions) WHERE name='private_questions'")
            var check: OpaquePointer?
            guard sqlite3_prepare_v2(db, "PRAGMA main.foreign_key_check", -1, &check, nil) == SQLITE_OK else { throw BackupError.invalidBackup }
            let integrity = sqlite3_step(check); sqlite3_finalize(check)
            guard integrity == SQLITE_DONE else { throw BackupError.invalidBackup }
            if let examStage { try PersonalExamArchive.install(id: examStage, root: folder, db: db) }
            try invalidatePrivateSyncAfterRestore()
            try DatabaseMigrations.execute(db, "COMMIT")
        } catch {
            try? DatabaseMigrations.execute(db, "ROLLBACK")
            try PersonalExamArchive.recover(root: folder, db: db)
            throw error
        }
        try PersonalExamArchive.recover(root: folder, db: db)
        }
    }
}
