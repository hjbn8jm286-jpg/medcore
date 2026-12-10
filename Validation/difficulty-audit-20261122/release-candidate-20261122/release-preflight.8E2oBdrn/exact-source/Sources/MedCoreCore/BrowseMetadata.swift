import Foundation
import CSQLite

extension Store {
    public func chapters(textbook: String) throws -> [String] {
        let isPrivate = textbook.hasPrefix("私人 · ")
        if !isPrivate { try activate(textbook) }
        var s: OpaquePointer?; defer { sqlite3_finalize(s) }
        guard sqlite3_prepare_v2(db, isPrivate ? "SELECT DISTINCT json_extract(payload,'$.chapter') AS chapter FROM private_questions WHERE textbook=? AND chapter IS NOT NULL AND chapter!='' ORDER BY chapter LIMIT 1000" : "SELECT DISTINCT review_value(stem_hash,2,chapter) AS displayChapter FROM publicbank.questions WHERE chapter!='' ORDER BY displayChapter LIMIT 1000", -1, &s, nil) == SQLITE_OK else { throw StoreError.invalidInput }
        if isPrivate { _ = textbook.withCString { sqlite3_bind_text(s, 1, $0, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self)) } }
        var result: [String] = []
        while sqlite3_step(s) == SQLITE_ROW { result.append(String(cString: sqlite3_column_text(s, 0))) }
        return result
    }
}
