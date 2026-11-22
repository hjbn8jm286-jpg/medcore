import Foundation
import CSQLite

/// Private source metadata, not a public textbook package, PDF, or question body.
/// Identity is the immutable private source title, matching existing question references.
/// Rename is an explicit new source, never a hidden bulk rewrite of question IDs.
public struct PrivateTextbookMetadata: Sendable {
    public let title: String
    public let summary: String
    public init(title: String, summary: String = "") { self.title=title; self.summary=summary }
}
extension Store {
    func ensurePrivateTextbook(title: String) throws {
        try writePrivateTextbook(title: title, summary: "", insertOnly: true)
    }
    private func writePrivateTextbook(title: String, summary: String, insertOnly: Bool) throws {
        guard title.hasPrefix("私人 · "), title.utf8.count > "私人 · ".utf8.count,
              title.utf8.count <= 500, summary.utf8.count <= 100000,
              !title.contains("\u{0000}"), !summary.contains("\u{0000}") else { throw StoreError.invalidInput }
        var s: OpaquePointer?; defer { sqlite3_finalize(s) }
        let sql = insertOnly
            ? "INSERT OR IGNORE INTO private_textbooks(id,title,summary) VALUES(?,?,?)"
            : "INSERT INTO private_textbooks(id,title,summary) VALUES(?,?,?) ON CONFLICT(id) DO UPDATE SET summary=excluded.summary"
        guard sqlite3_prepare_v2(db,sql,-1,&s,nil) == SQLITE_OK else { throw StoreError.invalidInput }
        for (i,v) in [title,title,summary].enumerated() {
            _ = v.withCString { sqlite3_bind_text(s,Int32(i+1),$0,-1,unsafeBitCast(-1,to:sqlite3_destructor_type.self)) }
        }
        guard sqlite3_step(s) == SQLITE_DONE else { throw StoreError.invalidInput }
    }
    public func savePrivateTextbook(_ value: PrivateTextbookMetadata, scope: String) throws {
        guard try privateSyncOwnership(scope:scope) else { throw SyncFailure.invalidAccount }
        try writePrivateTextbook(title:value.title,summary:value.summary,insertOnly:false)
    }
    /// Deletes metadata only. Private questions and public packages never cascade.
    public func removePrivateTextbook(title: String, scope: String) throws {
        guard try privateSyncOwnership(scope:scope) else { throw SyncFailure.invalidAccount }
        var s: OpaquePointer?; defer { sqlite3_finalize(s) }
        guard sqlite3_prepare_v2(db,"DELETE FROM private_textbooks WHERE id=?",-1,&s,nil) == SQLITE_OK else { throw StoreError.invalidInput }
        _ = title.withCString { sqlite3_bind_text(s,1,$0,-1,unsafeBitCast(-1,to:sqlite3_destructor_type.self)) }
        guard sqlite3_step(s) == SQLITE_DONE else { throw StoreError.invalidInput }
    }
}
