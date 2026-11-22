import Foundation
import CSQLite

public struct PersonalSummary: Sendable {
    public let privateKnowledge: Int
    public let privateQuestions: Int
    public let attempts: Int
    public let mistakes: Int
    public let favorites: Int
    public let notes: Int
}
public struct PersonalRecord: Identifiable, Sendable {
    public let id: String
    public let note: String
    public let favorite: Bool
    public let mastered: Bool
    public let mistake: Bool
}
public enum PersonalFilter: String, CaseIterable, Sendable { case all = "全部", mistakes = "错题", favorites = "收藏", notes = "备注", mastered = "已掌握" }
extension Store {
    public func personalSummary() throws -> PersonalSummary {
        func count(_ table: String, condition: String = "1") throws -> Int {
            var s: OpaquePointer?; defer { sqlite3_finalize(s) }
            guard sqlite3_prepare_v2(db, "SELECT count(*) FROM \(table) WHERE \(condition)", -1, &s, nil) == SQLITE_OK, sqlite3_step(s) == SQLITE_ROW else { throw StoreError.invalidInput }
            return Int(sqlite3_column_int64(s, 0))
        }
        return try PersonalSummary(privateKnowledge: count("private_knowledge", condition: "deleted=0"), privateQuestions: count("private_questions"), attempts: count("attempts"), mistakes: count("mistakes"), favorites: count("annotations",condition: "favorite=1"), notes: count("annotations",condition: "length(note)>0"))
    }
    public func personalRecords(filter: PersonalFilter, after: String = "") throws -> [PersonalRecord] {
        let condition: String
        switch filter {
        case .all: condition = "1"
        case .mistakes: condition = "m.question_id IS NOT NULL"
        case .favorites: condition = "a.favorite=1"
        case .notes: condition = "length(a.note)>0"
        case .mastered: condition = "a.mastered=1"
        }
        let sql = """
        WITH refs AS (SELECT question_id FROM annotations UNION SELECT question_id FROM mistakes)
        SELECT r.question_id,coalesce(a.note,''),coalesce(a.favorite,0),coalesce(a.mastered,0),m.question_id IS NOT NULL
        FROM refs r LEFT JOIN annotations a ON a.question_id=r.question_id LEFT JOIN mistakes m ON m.question_id=r.question_id
        WHERE r.question_id>? AND \(condition) ORDER BY r.question_id LIMIT 50
        """
        var s: OpaquePointer?; defer { sqlite3_finalize(s) }
        guard sqlite3_prepare_v2(db, sql, -1, &s, nil) == SQLITE_OK else { throw StoreError.invalidInput }
        _ = after.withCString { sqlite3_bind_text(s, 1, $0, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self)) }
        var result: [PersonalRecord] = []
        while sqlite3_step(s) == SQLITE_ROW { result.append(PersonalRecord(id: String(cString: sqlite3_column_text(s, 0)), note: String(cString: sqlite3_column_text(s, 1)), favorite: sqlite3_column_int(s, 2) != 0, mastered: sqlite3_column_int(s, 3) != 0, mistake: sqlite3_column_int(s, 4) != 0)) }
        return result
    }
    public func resolveQuestion(_ reference: String) throws -> Question? {
        if let portable = PrivateQuestionReference(reference) { return try resolvePrivateReference(portable) }
        guard let separator = reference.lastIndex(of: ":"), let id = Int64(reference[reference.index(after: separator)...]), id > 0 else { return nil }
        let namespace = String(reference[..<separator])
        // Resolve the namespace before attaching a package, including legacy name-based identities.
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, "SELECT title, filename FROM installed_packages WHERE package_id=?", -1, &stmt, nil) == SQLITE_OK else { throw StoreError.invalidInput }
        _ = namespace.withCString { sqlite3_bind_text(stmt, 1, $0, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self)) }
        if sqlite3_step(stmt) == SQLITE_ROW {
            let book = String(cString: sqlite3_column_text(stmt, 0))
            let filename = String(cString: sqlite3_column_text(stmt, 1))
            guard FileManager.default.fileExists(atPath: folder.appendingPathComponent(filename).path) else { return nil }
            sqlite3_finalize(stmt); stmt = nil
            return try page(textbook: book, after: id - 1).first { $0.id == reference }
        }
        for book in try textbooks() where QuestionIdentity.reference(package: book, localID: id) == reference {
            return try page(textbook: book, after: id - 1).first { $0.id == reference }
        }
        return nil // Referenced public chapter may not be installed on this machine.
    }
}

public struct AttemptRecord: Identifiable, Sendable {
    public let id: String
    public let questionReference: String
    public let elapsed: TimeInterval
    public let correct: Bool
    public let choice: Int
    public let created: Date
}
extension Store {
    public func recentAttempts(skipping: Int = 0) throws -> [AttemptRecord] {
        var s: OpaquePointer?; defer { sqlite3_finalize(s) }
        guard sqlite3_prepare_v2(db, "SELECT id,question_id,correct,created,elapsed,choice FROM attempts ORDER BY created DESC,id DESC LIMIT 100 OFFSET ?", -1, &s, nil) == SQLITE_OK else { throw StoreError.invalidInput }
        sqlite3_bind_int64(s, 1, Int64(max(0, skipping)))
        var rows: [AttemptRecord] = []
        while sqlite3_step(s) == SQLITE_ROW { rows.append(AttemptRecord(id: String(cString: sqlite3_column_text(s, 0)), questionReference: String(cString: sqlite3_column_text(s, 1)), elapsed: sqlite3_column_double(s, 4), correct: sqlite3_column_int(s, 2) != 0, choice: Int(sqlite3_column_int(s, 5)), created: Date(timeIntervalSince1970: sqlite3_column_double(s, 3)))) }
        return rows
    }
}
