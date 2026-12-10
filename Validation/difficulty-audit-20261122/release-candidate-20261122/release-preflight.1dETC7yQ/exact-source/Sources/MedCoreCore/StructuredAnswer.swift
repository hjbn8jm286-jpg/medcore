import Foundation
import CSQLite

struct RecordedResponse: Codable {
    let selectedIndices: [Int]
    let text: String
    let grading: String
}
extension Store {
    public func latestStructuredResponse(for questionID: String) throws -> (choices: Set<Int>, text: String)? {
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(db, "SELECT response FROM attempts WHERE question_id=? ORDER BY created DESC,id DESC LIMIT 1", -1, &statement, nil) == SQLITE_OK else { throw StoreError.invalidInput }
        sqlite3_bind_text(statement, 1, questionID, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
        let status = sqlite3_step(statement)
        guard status == SQLITE_ROW || status == SQLITE_DONE else { throw StoreError.invalidInput }
        guard status == SQLITE_ROW, let value = sqlite3_column_text(statement, 0) else { return nil }
        let response = try JSONDecoder().decode(RecordedResponse.self, from: Data(String(cString: value).utf8))
        return (Set(response.selectedIndices), response.text)
    }
    func hasSubmission(_ id: UUID, question: String) throws -> Bool {
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(db, "SELECT question_id FROM attempts WHERE id=?", -1, &statement, nil) == SQLITE_OK else { throw StoreError.invalidInput }
        _ = id.uuidString.withCString { sqlite3_bind_text(statement, 1, $0, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self)) }
        switch sqlite3_step(statement) {
        case SQLITE_DONE: return false
        case SQLITE_ROW:
            guard String(cString: sqlite3_column_text(statement, 0)) == question else { throw StoreError.invalidInput }
            return true
        default: throw StoreError.invalidInput
        }
    }
    /// Objective multi/true-false use exact-set grading. Other kinds require explicit self-review.
    public func recordStructuredAnswer(_ q: Question, selected: [Int], text: String, selfReviewed: Bool?, elapsed: TimeInterval, submissionID: UUID? = nil) throws -> Bool {
        guard elapsed.isFinite, elapsed >= 0, text.count <= 100_000, q.kind != "单选", selected.allSatisfy({ q.options.indices.contains($0) }), Set(selected).count == selected.count else { throw StoreError.invalidInput }
        let row = ExchangeQuestion(question: q)
        let objective = ["多选","判断"].contains(q.kind)
        let correct: Bool
        if objective {
            let expected = try row.validatedObjectiveAnswerIndices()
            guard !selected.isEmpty || submissionID != nil else { throw StoreError.invalidInput }
            correct = Set(selected) == Set(expected)
        } else {
            try row.validate()
            guard let grade = selfReviewed else { throw StoreError.invalidInput }
            correct = grade
        }
        let response = RecordedResponse(selectedIndices: selected.sorted(), text: text, grading: objective ? "automatic_exact_set" : "self_review")
        let payload = String(decoding: try JSONEncoder().encode(response), as: UTF8.self)
        let id = (submissionID ?? UUID()).uuidString; let now = Date().timeIntervalSince1970
        try DatabaseMigrations.execute(db, "BEGIN IMMEDIATE")
        do {
            if let submissionID, try hasSubmission(submissionID, question: q.id) {
                try DatabaseMigrations.execute(db, "COMMIT"); return correct
            }
            var s: OpaquePointer?
            guard sqlite3_prepare_v2(db, "INSERT INTO attempts(id,question_id,choice,correct,created,elapsed,response) VALUES(?,?,?,?,?,?,?)", -1, &s, nil) == SQLITE_OK else { throw StoreError.invalidInput }
            defer { sqlite3_finalize(s) }
            for (index,value) in [(1,id),(2,q.id),(7,payload)] { _ = value.withCString { sqlite3_bind_text(s, Int32(index), $0, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self)) } }
            sqlite3_bind_int(s, 3, Int32(selected.first ?? -1)); sqlite3_bind_int(s, 4, correct ? 1 : 0); sqlite3_bind_double(s, 5, now); sqlite3_bind_double(s, 6, elapsed)
            guard sqlite3_step(s) == SQLITE_DONE else { throw StoreError.invalidInput }
            let changed = objective ? try updateObjectiveMistake(q.id, correct:correct, now:now) : false
            let event: [String: String] = ["attemptID":id,"questionID":q.id,"response":payload,"created":String(now),"elapsed":String(elapsed)]
            let eventJSON = String(decoding: try JSONEncoder().encode(event), as: UTF8.self)
            try DatabaseMigrations.execute(db, "INSERT INTO outbox VALUES('\(id)','\(eventJSON.replacingOccurrences(of: "'", with: "''"))',\(now))")
            try DatabaseMigrations.execute(db, "COMMIT")
            schedulePracticeReport()
            if changed { notifyMistake(q.id) }
            return correct
        } catch { try? DatabaseMigrations.execute(db, "ROLLBACK"); throw error }
    }
}
