import Foundation
import CSQLite

/// Serializes the file shelf with backup/restore in this process. Never reads the
/// user's default data directory: callers supply the Store's explicit root.
public enum PersonalExamArchive {
    private static let lock = NSRecursiveLock()
    public static func coordinated<T>(_ body: () throws -> T) rethrows -> T {
        lock.lock(); defer { lock.unlock() }; return try body()
    }
    private static let kinds = Set(["papers", "templates", "attempts"])
    private static let limit = 256 * 1024 * 1024
    struct Entry { let path: String; let data: Data }
    private static func validate(_ entries: [Entry]) throws {
        var papers = Set<String>(), links = [String](), seen = Set<String>()
        var bytes = 0
        for entry in entries {
            let parts = entry.path.split(separator: "/", omittingEmptySubsequences: false)
            guard parts.count == 2, kinds.contains(String(parts[0])), parts[1].hasSuffix(".json"),
                  let id = UUID(uuidString: String(parts[1].dropLast(5))),
                  seen.insert(String(parts[0]) + "/" + id.uuidString).inserted else { throw BackupError.invalidBackup }
            bytes += entry.data.count
            guard bytes <= limit, let json = try JSONSerialization.jsonObject(with: entry.data) as? [String: Any],
                  let storedID = json["id"] as? String, UUID(uuidString: storedID) == id else { throw BackupError.invalidBackup }
            if parts[0] == "papers" { papers.insert(id.uuidString) }
            if parts[0] == "attempts" {
                guard let paper = json["paperID"] as? String, let paperID = UUID(uuidString: paper) else { throw BackupError.invalidBackup }
                links.append(paperID.uuidString)
            }
        }
        guard links.allSatisfy({ papers.contains($0) }) else { throw BackupError.invalidBackup }
    }
    private static func regular(_ url: URL, directory: Bool) throws {
        let values = try url.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey, .isRegularFileKey])
        guard values.isSymbolicLink != true,
              directory ? values.isDirectory == true : values.isRegularFile == true else { throw BackupError.invalidBackup }
    }
    static func capture(root: URL, into db: OpaquePointer?) throws {
        let fm = FileManager.default, exams = root.appendingPathComponent("Exams")
        var entries = [Entry](), total = 0
        if fm.fileExists(atPath: exams.path) {
            try regular(exams, directory: true)
            for directory in try fm.contentsOfDirectory(at: exams, includingPropertiesForKeys: nil) {
                if directory.lastPathComponent == ".DS_Store" { continue } // Finder view metadata, not a saved exam.
                guard kinds.contains(directory.lastPathComponent) else { throw BackupError.invalidBackup }
                try regular(directory, directory: true)
                for file in try fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.fileSizeKey]) {
                    if file.lastPathComponent == ".DS_Store" { continue }
                    try regular(file, directory: false)
                    total += try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? limit + 1
                    guard total <= limit else { throw BackupError.invalidBackup }
                    entries.append(Entry(path: directory.lastPathComponent + "/" + file.lastPathComponent, data: try Data(contentsOf: file)))
                }
            }
        }
        try validate(entries)
        try DatabaseMigrations.execute(db, "CREATE TABLE personal_exam_archive(path TEXT PRIMARY KEY, payload BLOB NOT NULL)")
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, "INSERT INTO personal_exam_archive VALUES(?,?)", -1, &statement, nil) == SQLITE_OK else { throw BackupError.invalidBackup }
        defer { sqlite3_finalize(statement) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for entry in entries {
            sqlite3_reset(statement); sqlite3_clear_bindings(statement)
            sqlite3_bind_text(statement, 1, entry.path, -1, transient)
            _ = entry.data.withUnsafeBytes { sqlite3_bind_blob(statement, 2, $0.baseAddress, Int32($0.count), transient) }
            guard sqlite3_step(statement) == SQLITE_DONE else { throw BackupError.invalidBackup }
        }
    }
    static func read(_ db: OpaquePointer?) throws -> [Entry]? {
        var query: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT count(*) FROM sqlite_master WHERE name='personal_exam_archive' AND type='table'", -1, &query, nil) == SQLITE_OK else { throw BackupError.invalidBackup }
        guard sqlite3_step(query) == SQLITE_ROW else { sqlite3_finalize(query); throw BackupError.invalidBackup }
        let exists = sqlite3_column_int(query, 0) == 1; sqlite3_finalize(query)
        if !exists { return nil } // Legacy backups must not erase any existing shelf.
        guard sqlite3_prepare_v2(db, "SELECT path,payload FROM personal_exam_archive", -1, &query, nil) == SQLITE_OK else { throw BackupError.invalidBackup }
        defer { sqlite3_finalize(query) }
        var entries = [Entry](), status = sqlite3_step(query), total = 0
        while status == SQLITE_ROW {
            let count = Int(sqlite3_column_bytes(query, 1)); total += count
            guard total <= limit, let path = sqlite3_column_text(query, 0),
                  sqlite3_column_type(query, 1) == SQLITE_BLOB, count > 0,
                  let bytes = sqlite3_column_blob(query, 1) else { throw BackupError.invalidBackup }
            entries.append(Entry(path: String(cString: path), data: Data(bytes: bytes, count: count)))
            status = sqlite3_step(query)
        }
        guard status == SQLITE_DONE else { throw BackupError.invalidBackup }
        try validate(entries); return entries
    }
    private struct Journal: Codable { let id: String; let hadOriginal: Bool }
    private static let journalName = ".exam-restore.json"
    /// Recovery runs when opening a Store. The SQLite marker commits together with
    /// private records; a terminated restore is rolled back or finalized accordingly.
    static func recover(root: URL, db: OpaquePointer?) throws {
        let fm = FileManager.default, path = root.appendingPathComponent(journalName)
        guard fm.fileExists(atPath: path.path) else { return }
        try regular(path, directory: false)
        let journal = try JSONDecoder().decode(Journal.self, from: Data(contentsOf: path))
        guard UUID(uuidString: journal.id) != nil else { throw BackupError.invalidBackup }
        let old = root.appendingPathComponent(".exam-old-" + journal.id)
        let stage = root.appendingPathComponent(".exam-stage-" + journal.id)
        let current = root.appendingPathComponent("Exams")
        var query: OpaquePointer?
        var committed = false
        if sqlite3_prepare_v2(db, "SELECT id FROM personal_exam_restore WHERE id=?", -1, &query, nil) == SQLITE_OK {
            sqlite3_bind_text(query, 1, journal.id, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
            committed = sqlite3_step(query) == SQLITE_ROW
        }
        sqlite3_finalize(query)
        if committed {
            if fm.fileExists(atPath: old.path) { try fm.removeItem(at: old) }
        } else if fm.fileExists(atPath: old.path) {
            if fm.fileExists(atPath: current.path) { try fm.removeItem(at: current) }
            try fm.moveItem(at: old, to: current)
        } else if !journal.hadOriginal && !fm.fileExists(atPath: stage.path) {
            if fm.fileExists(atPath: current.path) { try fm.removeItem(at: current) }
        }
        if fm.fileExists(atPath: stage.path) { try fm.removeItem(at: stage) }
        try fm.removeItem(at: path)
    }
    static func stage(_ entries: [Entry], root: URL) throws -> String {
        let fm = FileManager.default, id = UUID().uuidString
        let stage = root.appendingPathComponent(".exam-stage-" + id)
        do {
            for kind in kinds { try fm.createDirectory(at: stage.appendingPathComponent(kind), withIntermediateDirectories: true) }
            for entry in entries { try entry.data.write(to: stage.appendingPathComponent(entry.path), options: .atomic) }
            let exams = root.appendingPathComponent("Exams")
            let hadOriginal = fm.fileExists(atPath: exams.path)
            if hadOriginal { try regular(exams, directory: true) }
            try JSONEncoder().encode(Journal(id: id, hadOriginal: hadOriginal)).write(to: root.appendingPathComponent(journalName), options: .atomic)
            return id
        } catch { try? fm.removeItem(at: stage); throw error }
    }
    static func install(id: String, root: URL, db: OpaquePointer?) throws {
        let fm = FileManager.default, current = root.appendingPathComponent("Exams")
        if fm.fileExists(atPath: current.path) { try fm.moveItem(at: current, to: root.appendingPathComponent(".exam-old-" + id)) }
        try fm.moveItem(at: root.appendingPathComponent(".exam-stage-" + id), to: current)
        try DatabaseMigrations.execute(db, "CREATE TABLE IF NOT EXISTS personal_exam_restore(id TEXT PRIMARY KEY); DELETE FROM personal_exam_restore; INSERT INTO personal_exam_restore VALUES('\(id)')")
    }
}
