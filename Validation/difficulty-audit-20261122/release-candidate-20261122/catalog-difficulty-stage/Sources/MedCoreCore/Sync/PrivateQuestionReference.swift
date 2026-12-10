import Foundation
import CSQLite

/// Uses the same (textbook, stem_hash) uniqueness rule as private imports.
struct PrivateQuestionReference {
    let bookHash: String
    let stemHash: String

    init?(_ reference: String) {
        let parts = reference.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0] == "private",
              parts.dropFirst().allSatisfy({ part in
                  part.utf8.count == 64 && part.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
              }) else { return nil }
        bookHash = String(parts[1])
        stemHash = String(parts[2])
    }
}

extension Store {
    func portablePrivateReference(_ local: String) throws -> String? {
        if let mapped = try syncMappedReference(local) { return mapped }
        let parts = local.split(separator: ":")
        guard parts.count == 2, parts[0].count == 64, let id = Int64(parts[1]), id > 0 else { return nil }
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(db, "SELECT textbook,stem_hash FROM main.private_questions WHERE id=?", -1, &statement, nil) == SQLITE_OK else { throw StoreError.invalidInput }
        sqlite3_bind_int64(statement, 1, id)
        switch sqlite3_step(statement) {
        case SQLITE_DONE: return nil
        case SQLITE_ROW:
            let book = String(cString: sqlite3_column_text(statement, 0))
            guard QuestionIdentity.reference(package: book, localID: id) == local else { return nil }
            return "private:" + parts[0] + ":" + String(cString: sqlite3_column_text(statement, 1))
        default: throw StoreError.invalidInput
        }
    }

    func resolvePrivateReference(_ reference: PrivateQuestionReference) throws -> Question? {
        let canonical="private:"+reference.bookHash+":"+reference.stemHash
        if let local=try syncMappedReference(canonical,reverse:true) { return try resolveQuestion(local) }
        for book in try textbooks() where book.hasPrefix("私人 · ") {
            guard CryptoService.sha256(Data(book.utf8)) == reference.bookHash else { continue }
            var statement: OpaquePointer?
            defer { sqlite3_finalize(statement) }
            guard sqlite3_prepare_v2(db, "SELECT id FROM main.private_questions WHERE textbook=? AND stem_hash=?", -1, &statement, nil) == SQLITE_OK else { throw StoreError.invalidInput }
            for (index, value) in [book, reference.stemHash].enumerated() {
                _ = value.withCString { sqlite3_bind_text(statement, Int32(index + 1), $0, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self)) }
            }
            switch sqlite3_step(statement) {
            case SQLITE_DONE: return nil
            case SQLITE_ROW:
                let id = sqlite3_column_int64(statement, 0)
                return try page(textbook: book, after: id - 1).first { $0.localID == id }
            default: throw StoreError.invalidInput
            }
        }
        return nil
    }

    func portableKnowledge(_ point: KnowledgePoint) throws -> KnowledgeSyncPayload {
        var portable = point
        portable.questionReferences = try point.questionReferences.map { try portablePrivateReference($0) ?? $0 }
        return KnowledgeSyncPayload(point: portable)
    }
}
