import Foundation
import MedCoreCore
import CSQLite

func personalBackupChecks() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let source = try Store(directory: root.appendingPathComponent("source"))
    let fixture = ExchangeQuestion(textbook: "备份测试", prompt: "备份题", options: ["a","b"], answer: 0, explanation: "解析")
    _ = try await source.importQuestions([fixture])
    let rows = try await source.page(textbook: "私人 · 备份测试")
    let q = rows[0]
    try await source.answer(q, choice: 1)
    try await source.saveAnnotation(q.id, value: .init(note: "迁移备注", favorite: true))
    _ = try await source.prepareContribution(q, source: "原创", rightsConfirmed: true)
    let backup = root.appendingPathComponent("backup.sqlite")
    try await source.writePersonalBackup(to: backup)
    let target = try Store(directory: root.appendingPathComponent("target"))
    _ = try await target.importQuestions([ExchangeQuestion(textbook: "旧数据", prompt: "应被替换", options: ["a","b"], answer: 0, explanation: "")])
    try await target.restorePersonalBackup(from: backup)
    let summary = try await target.personalSummary()
    try verify(summary.privateQuestions == 1 && summary.attempts == 1 && summary.mistakes == 1 && summary.favorites == 1 && summary.notes == 1)
    let records = try await target.personalRecords(filter: .favorites)
    try verify(records.count == 1 && records[0].note == "迁移备注")
    let resolved = try await target.resolveQuestion(q.id)
    try verify(resolved?.prompt == "备份题")
    let drafts = try await target.contributionDrafts()
    try verify(drafts.count == 1)
    let attempts = try await target.recentAttempts()
    try verify(attempts.count == 1 && !attempts[0].correct)
    let corrupt = root.appendingPathComponent("corrupt.sqlite")
    try Data("invalid".utf8).write(to: corrupt)
    var rejected = false
    do { try await target.restorePersonalBackup(from: corrupt) } catch { rejected = true }
    try verify(rejected)
    let after = try await target.personalSummary()
    try verify(after.attempts == 1 && after.privateQuestions == 1)
    let malformed = root.appendingPathComponent("malformed.sqlite")
    try FileManager.default.copyItem(at: backup, to: malformed)
    var db: OpaquePointer?
    guard sqlite3_open(malformed.path, &db) == SQLITE_OK else { throw StoreError.invalidInput }
    let status = sqlite3_exec(db, "ALTER TABLE attempts ADD COLUMN unexpected TEXT", nil, nil, nil)
    sqlite3_close(db)
    try verify(status == SQLITE_OK)
    rejected = false
    do { try await target.restorePersonalBackup(from: malformed) } catch { rejected = true }
    try verify(rejected)
    let rolledBack = try await target.personalSummary()
    try verify(rolledBack.attempts == 1 && rolledBack.favorites == 1)
    let oldBackup = root.appendingPathComponent("schema9.sqlite")
    try FileManager.default.copyItem(at: backup, to: oldBackup)
    guard sqlite3_open(oldBackup.path, &db) == SQLITE_OK else { throw StoreError.invalidInput }
    let oldStatus = sqlite3_exec(db, "DROP TABLE private_knowledge; DROP TABLE private_textbooks; DELETE FROM schema_history WHERE version>9; PRAGMA user_version=9", nil, nil, nil)
    sqlite3_close(db); try verify(oldStatus == SQLITE_OK)
    try await target.restorePersonalBackup(from: oldBackup)
    let migrated = try await target.personalSummary(); try verify(migrated.attempts == 1)
    let publicBooks = try await target.page(textbook: "人体解剖学 · 演示")
    try verify(publicBooks.count == 1)
    print("PASS: WAL-safe private backup, fresh-device restore, records/drafts preserved, invalid backup rejection, public isolation")
}


// Synthetic-only fixtures. Raw JSON byte equality covers future fields, item order,
// answer/event IDs, timer state and metadata without depending on the GUI target.
func examSnapshotBackupChecks() async throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent("ExamBackupCheck-" + UUID().uuidString)
    defer { try? fm.removeItem(at: root) }
    let sourceRoot = root.appendingPathComponent("source")
    let targetRoot = root.appendingPathComponent("target")
    let source = try Store(directory: sourceRoot)
    let target = try Store(directory: targetRoot)
    let paper = UUID().uuidString, attempt = UUID().uuidString, template = UUID().uuidString
    let original: [String: Data] = [
        "papers/\(paper).json": Data("{\"id\":\"\(paper)\",\"rules\":{\"name\":\"合成试卷\",\"minutes\":30,\"edition\":\"v6\"},\"items\":[{\"question\":{\"prompt\":\"第二题先出\",\"options\":[\"B\",\"A\"]},\"points\":4},{\"question\":{\"prompt\":\"第一题后出\"},\"points\":3}]}".utf8),
        "templates/\(template).json": Data("{\"id\":\"\(template)\",\"name\":\"跨章模板\",\"counts\":{\"多选\":2}}".utf8),
        "attempts/\(attempt).json": Data("{\"id\":\"\(attempt)\",\"paperID\":\"\(paper)\",\"events\":[\"event-2\",\"event-1\"],\"responses\":{\"question-2\":{\"selected\":[1],\"text\":\"合成答案\",\"mark\":3}},\"revision\":7,\"cursor\":1,\"deadline\":123456789,\"recorded\":true}".utf8)
    ]
    func write(_ files: [String: Data], to folder: URL) throws {
        for (name, data) in files {
            let path = folder.appendingPathComponent("Exams").appendingPathComponent(name)
            try fm.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: path)
        }
    }
    func matches(_ files: [String: Data], in folder: URL) throws {
        for (name, data) in files {
            let path = folder.appendingPathComponent("Exams").appendingPathComponent(name)
            try verify(fm.fileExists(atPath: path.path))
            try verify(try Data(contentsOf: path) == data)
        }
    }
    func sql(_ file: URL, _ statement: String) throws {
        var db: OpaquePointer?
        guard sqlite3_open(file.path, &db) == SQLITE_OK else { throw StoreError.invalidInput }
        defer { sqlite3_close(db) }
        try verify(sqlite3_exec(db, statement, nil, nil, nil) == SQLITE_OK)
    }
    try write(original, to: sourceRoot)
    // Finder writes these harmless view metadata files when browsing the shelf.
    try Data("synthetic Finder metadata".utf8).write(to: sourceRoot.appendingPathComponent("Exams/.DS_Store"))
    try Data("synthetic Finder metadata".utf8).write(to: sourceRoot.appendingPathComponent("Exams/papers/.DS_Store"))
    let backup = root.appendingPathComponent("new.sqlite")
    try await source.writePersonalBackup(to: backup)
    // Collision: restored backup wins, then repeated recovery is idempotent.
    try write(["papers/\(paper).json": Data("{\"id\":\"\(paper)\",\"stale\":true}".utf8)], to: targetRoot)
    try await target.restorePersonalBackup(from: backup)
    try matches(original, in: targetRoot)
    try await target.restorePersonalBackup(from: backup)
    try matches(original, in: targetRoot)
    // A legacy backup has no archive table; do not erase the target's exam files.
    let legacy = root.appendingPathComponent("legacy.sqlite")
    try fm.copyItem(at: backup, to: legacy)
    try sql(legacy, "DROP TABLE personal_exam_archive")
    try await target.restorePersonalBackup(from: legacy)
    try matches(original, in: targetRoot)
    // SQL restore failure must leave both existing exam files and DB intact.
    let malformed = root.appendingPathComponent("bad-schema.sqlite")
    try fm.copyItem(at: backup, to: malformed)
    try sql(malformed, "ALTER TABLE attempts ADD COLUMN unexpected TEXT")
    var rejected = false
    do { try await target.restorePersonalBackup(from: malformed) } catch { rejected = true }
    try verify(rejected); try matches(original, in: targetRoot)
    // Reject hostile paths and broken paper links before touching the target.
    for (index, mutation) in [
        "UPDATE personal_exam_archive SET path='../escape.json' WHERE path LIKE 'papers/%'",
        "UPDATE personal_exam_archive SET payload=CAST('{\"id\":\"\(attempt)\",\"paperID\":\"\(UUID().uuidString)\"}' AS BLOB) WHERE path LIKE 'attempts/%'"
    ].enumerated() {
        let invalid = root.appendingPathComponent("invalid-\(index).sqlite")
        try fm.copyItem(at: backup, to: invalid); try sql(invalid, mutation)
        rejected = false
        do { try await target.restorePersonalBackup(from: invalid) } catch { rejected = true }
        try verify(rejected); try matches(original, in: targetRoot)
    }

    // Force an SQL failure after the directory swap, not only during table restore.
    let privateDB = targetRoot.appendingPathComponent("private-v2.sqlite")
    try sql(privateDB, "CREATE TRIGGER reject_exam_marker BEFORE INSERT ON personal_exam_restore BEGIN SELECT RAISE(ABORT,'synthetic failure'); END")
    let changed = ["papers/\(paper).json": Data("{\"id\":\"\(paper)\",\"local\":true}".utf8)]
    try write(changed, to: targetRoot)
    _ = try await target.importQuestions([ExchangeQuestion(textbook: "保留检查", prompt: "失败后仍在", options: ["a","b"], answer: 0, explanation: "")])
    rejected = false
    do { try await target.restorePersonalBackup(from: backup) } catch { rejected = true }
    try verify(rejected); try matches(changed, in: targetRoot)
    let preserved = try await target.personalSummary(); try verify(preserved.privateQuestions == 1)
    try sql(privateDB, "DROP TRIGGER reject_exam_marker")
    // Simulate interruption on either side of COMMIT using isolated shelf folders.
    for committed in [false, true] {
        let recoveryRoot = root.appendingPathComponent(committed ? "committed" : "interrupted")
        _ = try Store(directory: recoveryRoot)
        try write(original, to: recoveryRoot)
        let token = UUID().uuidString
        try fm.moveItem(at: recoveryRoot.appendingPathComponent("Exams"), to: recoveryRoot.appendingPathComponent(".exam-old-" + token))
        try write(changed, to: recoveryRoot)
        let journal = Data("{\"id\":\"\(token)\",\"hadOriginal\":true}".utf8)
        try journal.write(to: recoveryRoot.appendingPathComponent(".exam-restore.json"))
        if committed {
            try sql(recoveryRoot.appendingPathComponent("private-v2.sqlite"), "CREATE TABLE personal_exam_restore(id TEXT PRIMARY KEY); INSERT INTO personal_exam_restore VALUES('\(token)')")
        }
        _ = try Store(directory: recoveryRoot)
        try matches(committed ? changed : original, in: recoveryRoot)
        try verify(!fm.fileExists(atPath: recoveryRoot.appendingPathComponent(".exam-restore.json").path))
        try verify(!fm.fileExists(atPath: recoveryRoot.appendingPathComponent(".exam-old-" + token).path))
    }
    // Refuse a symlinked shelf entry; don't read through it into unrelated files.
    let symbolicRoot = root.appendingPathComponent("symlink")
    let symbolicStore = try Store(directory: symbolicRoot)
    let symbolicPapers = symbolicRoot.appendingPathComponent("Exams/papers")
    try fm.createDirectory(at: symbolicPapers, withIntermediateDirectories: true)
    try fm.createSymbolicLink(at: symbolicPapers.appendingPathComponent(paper + ".json"), withDestinationURL: sourceRoot.appendingPathComponent("Exams/papers/" + paper + ".json"))
    rejected = false
    do { try await symbolicStore.writePersonalBackup(to: root.appendingPathComponent("symlink.sqlite")) } catch { rejected = true }
    try verify(rejected)

    // A newly written empty archive is an intentional empty snapshot, unlike legacy.
    let empty = try Store(directory: root.appendingPathComponent("empty"))
    let emptyBackup = root.appendingPathComponent("empty.sqlite")
    try await empty.writePersonalBackup(to: emptyBackup)
    try await target.restorePersonalBackup(from: emptyBackup)
    try verify(!fm.fileExists(atPath: targetRoot.appendingPathComponent("Exams/papers/\(paper).json").path))
    print("PASS: exam snapshot bytes/order/metadata/answers, collision, idempotence, legacy preservation, SQL rollback before/after file swap, interrupted restore recovery, symlink/path/link rejection, empty snapshot")
}
