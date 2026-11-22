import Foundation
import CSQLite

extension Store {
    public func setArchive(_ id: String, prompt: String?) throws {
        let sql = prompt == nil ? "DELETE FROM question_archive WHERE reference=?" : "INSERT OR REPLACE INTO question_archive(reference,prompt) VALUES(?,?)"
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db,sql,-1,&stmt,nil) == SQLITE_OK else { throw StoreError.invalidInput }
        sqlite3_bind_text(stmt,1,id,-1,unsafeBitCast(-1,to:sqlite3_destructor_type.self))
        if let prompt { sqlite3_bind_text(stmt,2,prompt,-1,unsafeBitCast(-1,to:sqlite3_destructor_type.self)) }
        guard sqlite3_step(stmt) == SQLITE_DONE else { throw StoreError.invalidInput }
        NotificationCenter.default.post(name: Self.archiveChanged, object: nil)
    }
    public static let archiveChanged = Notification.Name("MedCore.QuestionArchiveChanged")
    public func archivedQuestions() throws -> [(id:String,prompt:String)] {
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db,"SELECT reference,prompt FROM question_archive ORDER BY rowid DESC",-1,&stmt,nil) == SQLITE_OK else { throw StoreError.invalidInput }
        var rows: [(String,String)] = []
        while sqlite3_step(stmt) == SQLITE_ROW { rows.append((String(cString: sqlite3_column_text(stmt,0)),String(cString: sqlite3_column_text(stmt,1)))) }
        return rows
    }
}
