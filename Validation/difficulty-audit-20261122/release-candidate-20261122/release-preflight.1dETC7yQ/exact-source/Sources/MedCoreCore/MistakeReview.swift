import Foundation
import CSQLite

extension Store {
    public static let mistakeChanged = Notification.Name("MedCore.mistakeChanged")

    // A new membership or an incorrect objective answer starts a fresh streak.
    static let thirdCorrect = """
        EXISTS (SELECT 1 FROM attempts a WHERE a.question_id=mistakes.question_id
                AND a.created>=mistakes.updated AND a.correct=1
                AND (a.response IS NULL OR a.response='' OR json_extract(a.response,'$.grading')='automatic_exact_set')
                LIMIT 1 OFFSET 2)
        """

    public func isMistake(_ id: String) throws -> Bool {
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db,"SELECT 1 FROM mistakes WHERE question_id=?",-1,&stmt,nil) == SQLITE_OK else { throw StoreError.invalidInput }
        sqlite3_bind_text(stmt,1,id,-1,unsafeBitCast(-1,to:sqlite3_destructor_type.self))
        switch sqlite3_step(stmt) { case SQLITE_ROW: return true; case SQLITE_DONE: return false; default: throw StoreError.invalidInput }
    }

    public func removeMistake(_ id: String) throws {
        try DatabaseMigrations.execute(db,"DELETE FROM mistakes WHERE question_id='\(id.replacingOccurrences(of:"'",with:"''"))'")
        notifyMistake(id)
    }

    public func clearMistakes() throws {
        try DatabaseMigrations.execute(db, "DELETE FROM main.mistakes")
        NotificationCenter.default.post(name: Self.mistakeChanged, object: nil)
    }

    public func removeMistakes(_ ids: Set<String>) throws {
        guard !ids.isEmpty else { return }
        let json = String(decoding: try JSONEncoder().encode(ids), as: UTF8.self)
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        let sql = "DELETE FROM main.mistakes WHERE question_id IN (SELECT value FROM json_each(?))"
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK,
              sqlite3_bind_text(statement, 1, json, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self)) == SQLITE_OK,
              sqlite3_step(statement) == SQLITE_DONE else { throw StoreError.invalidInput }
        NotificationCenter.default.post(name: Self.mistakeChanged, object: nil)
    }

    func updateObjectiveMistake(_ id: String, correct: Bool, now: Double) throws -> Bool {
        let escaped = id.replacingOccurrences(of:"'",with:"''")
        if correct {
            try DatabaseMigrations.execute(db,"DELETE FROM mistakes WHERE question_id='\(escaped)' AND " + Self.thirdCorrect)
        } else {
            try DatabaseMigrations.execute(db,"INSERT INTO mistakes(question_id,updated) VALUES('\(escaped)',\(now)) ON CONFLICT(question_id) DO UPDATE SET updated=excluded.updated")
        }
        return sqlite3_changes(db) != 0
    }
    func notifyMistake(_ id:String) { NotificationCenter.default.post(name:Self.mistakeChanged, object:id) }
}
