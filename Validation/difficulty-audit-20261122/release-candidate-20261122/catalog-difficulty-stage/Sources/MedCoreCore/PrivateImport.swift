import Foundation
import CSQLite

public struct PrivateImportReceipt: Sendable {
    public let inserted: Int
    public let duplicates: Int
    public let textbook: String
    public let localID: Int64
}

extension Store {
    /// Preview uses the same validator; commit repeats checks within a single transaction.
    public func importQuestions(_ questions: [ExchangeQuestion]) throws -> Int {
        try importQuestionsWithReceipt(questions).inserted
    }

    public func importQuestionsWithReceipt(_ questions: [ExchangeQuestion]) throws -> PrivateImportReceipt {
        guard !questions.isEmpty, questions.count <= 100_000 else { throw StoreError.invalidInput }
        for q in questions { try q.validate(allowPendingAnswer: true) }
        try DatabaseMigrations.execute(db, "BEGIN IMMEDIATE")
        do {
            var inserted = 0
            var firstNew: (String, Int64)?
            let encoder = JSONEncoder()
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(db, "INSERT INTO private_questions(textbook,prompt,options,answer,explanation,stem_hash,payload) VALUES(?,?,?,?,?,?,?) ON CONFLICT(textbook,stem_hash) DO NOTHING", -1, &statement, nil) == SQLITE_OK else { throw StoreError.invalidInput }
            defer { sqlite3_finalize(statement) }
            for q in questions {
                sqlite3_reset(statement)
                let book = q.textbook.hasPrefix("私人 · ") ? q.textbook : "私人 · " + q.textbook
                try ensurePrivateTextbook(title: book)
                // Edition is deliberately not part of the historical content ID.
                // A duplicate must never silently inherit or overwrite a different
                // binding, including binding a previously unbound import.
                var existing: OpaquePointer?
                guard sqlite3_prepare_v2(db, "SELECT payload FROM private_questions WHERE textbook=? AND stem_hash=?", -1, &existing, nil) == SQLITE_OK else { throw StoreError.invalidInput }
                do {
                    defer { sqlite3_finalize(existing) }
                    for (offset, value) in [book, q.contentHash].enumerated() {
                        _ = value.withCString { sqlite3_bind_text(existing, Int32(offset + 1), $0, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self)) }
                    }
                    let status = sqlite3_step(existing)
                    if status == SQLITE_ROW {
                        let old = try JSONDecoder().decode(ExchangeQuestion.self, from: Data(String(cString: sqlite3_column_text(existing, 0)).utf8))
                        guard old.catalogEditionID == q.catalogEditionID else {
                            throw ExchangeError.invalid("同一来源已有此题，但教材版本绑定不同（包括尚未绑定的旧题）。未修改旧题；请使用独立来源名称导入，或保留原有版本绑定。")
                        }
                    } else if status != SQLITE_DONE { throw StoreError.invalidInput }
                }
                var payload = q
                payload.knowledge = nil
                let options = String(decoding: try encoder.encode(q.options), as: UTF8.self)
                for (index, value) in [book,q.prompt,options,String(q.answer),q.explanation,q.contentHash,String(decoding: try encoder.encode(payload), as: UTF8.self)].enumerated() {
                    _ = value.withCString { sqlite3_bind_text(statement, Int32(index + 1), $0, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self)) }
                }
                guard sqlite3_step(statement) == SQLITE_DONE else { throw StoreError.invalidInput }
                if sqlite3_changes(db) > 0 {
                    let id = sqlite3_last_insert_rowid(db)
                    if firstNew == nil { firstNew = (book, id) }
                    try Self.linkTopics(db,schema:"main",book:book,chapter:q.chapter ?? "",names:q.knowledge ?? "",question:id)
                    inserted += 1
                }
            }
            let destination: (String, Int64)
            if let firstNew { destination = firstNew }
            else {
                let q = questions[0]
                let book = q.textbook.hasPrefix("私人 · ") ? q.textbook : "私人 · " + q.textbook
                var lookup: OpaquePointer?
                defer { sqlite3_finalize(lookup) }
                guard sqlite3_prepare_v2(db, "SELECT id FROM private_questions WHERE textbook=? AND stem_hash=?", -1, &lookup, nil) == SQLITE_OK else { throw StoreError.invalidInput }
                for (index, value) in [book, q.contentHash].enumerated() {
                    _ = value.withCString { sqlite3_bind_text(lookup, Int32(index+1), $0, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self)) }
                }
                guard sqlite3_step(lookup) == SQLITE_ROW else { throw StoreError.invalidInput }
                destination = (book, sqlite3_column_int64(lookup, 0))
            }
            try DatabaseMigrations.execute(db, "COMMIT")
            AppLog.event(.importCompleted)
            return PrivateImportReceipt(inserted: inserted, duplicates: questions.count - inserted, textbook: destination.0, localID: destination.1)
        } catch { try? DatabaseMigrations.execute(db, "ROLLBACK"); throw error }
    }
}

extension Store {
    public func completeAnswerKey(_ question: Question, indices: [Int]) throws -> Question {
        let sorted = Array(Set(indices)).sorted()
        guard question.textbook.hasPrefix("私人 · "), question.needsAnswerKey,
              let first = sorted.first, sorted.allSatisfy(question.options.indices.contains) else { throw StoreError.invalidInput }
        var exchange = ExchangeQuestion(question: question)
        exchange.kind = sorted.count > 1 ? "多选" : question.kind
        exchange.answer = first
        exchange.answerIndices = sorted
        try exchange.validate()
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        let sql = """
        UPDATE private_questions SET answer=?, stem_hash=?,
          payload=json_set(payload,'$.answer',?,'$.answerIndices',json(?),'$.kind',?)
        WHERE id=? AND textbook=? AND answer=-1 AND json_array_length(payload,'$.answerIndices')=0
        """
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { throw StoreError.invalidInput }
        sqlite3_bind_int(statement, 1, Int32(first))
        sqlite3_bind_int(statement, 3, Int32(first))
        sqlite3_bind_int64(statement, 6, question.localID)
        let encoded = String(decoding: try JSONEncoder().encode(sorted), as: UTF8.self)
        for (index, value) in [(2,exchange.contentHash),(4,encoded),(5,exchange.kind!), (7,question.textbook)] {
            _ = value.withCString { sqlite3_bind_text(statement, Int32(index), $0, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self)) }
        }
        guard sqlite3_step(statement) == SQLITE_DONE, sqlite3_changes(db) == 1,
              let updated = try page(textbook: question.textbook, after: question.localID - 1).first, updated.id == question.id else {
            throw ExchangeError.invalid("无法保存答案，请刷新后核对题目。")
        }
        return updated
    }
}
