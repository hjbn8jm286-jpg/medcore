import Foundation
import CSQLite

public struct ContributionDraft: Identifiable, Sendable {
    public let id: String
    public let questionReference: String
    public let source: String
    public let created: Date
}

extension Store {
    /// Local snapshot only. Never uploads notes, attempts or the entire private database.
    /// No client API can approve or write a submitted question to a public package.
    public func prepareContribution(_ question: Question, source: String, rightsConfirmed: Bool) throws -> String {
        guard rightsConfirmed, !source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, source.count <= 4000,
              question.textbook.hasPrefix("私人 · "), question.packageNamespace == nil else { throw StoreError.invalidInput }
        var s: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT textbook,prompt,options,answer,explanation,payload,\(Self.privateTopicNames) FROM private_questions q WHERE id=?", -1, &s, nil) == SQLITE_OK else { throw StoreError.invalidInput }
        defer { sqlite3_finalize(s) }
        sqlite3_bind_int64(s, 1, question.localID)
        guard sqlite3_step(s) == SQLITE_ROW else { throw StoreError.invalidInput }
        func text(_ index: Int32) -> String { String(cString: sqlite3_column_text(s, index)) }
        guard text(0) == question.textbook else { throw StoreError.invalidInput }
        // Read the canonical private row instead of trusting caller-provided content.
        var snapshot = ExchangeQuestion(textbook: String(text(0).dropFirst("私人 · ".count)), prompt: text(1), options: try JSONDecoder().decode([String].self, from: Data(text(2).utf8)), answer: Int(sqlite3_column_int(s, 3)), explanation: text(4))
        if sqlite3_column_type(s, 5) != SQLITE_NULL {
            snapshot = try JSONDecoder().decode(ExchangeQuestion.self, from: Data(text(5).utf8))
            snapshot.textbook = String(text(0).dropFirst("私人 · ".count))
        }
        snapshot.knowledge = text(6)
        try snapshot.validate()
        guard !snapshot.explanation.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw ExchangeError.invalid("投稿必须提供答案解析。") }
        // 本机相似题预检：服务器只按精确哈希判重（409），挡不住改写与标点差异。
        // 索引未就绪时 findSimilarQuestions 返回空，此处自然跳过，不阻塞投稿。
        if let match = try? findSimilarQuestions(prompt: snapshot.prompt, limit: 1), let existing = match.first {
            throw ExchangeError.invalid("题库中已有高度相似题目，请核对后改投或补充差异：\(existing.prompt)")
        }
        let bytes = try JSONEncoder().encode(snapshot)
        sqlite3_finalize(s); s = nil
        let id = UUID().uuidString
        try DatabaseMigrations.execute(db, "BEGIN IMMEDIATE")
        do {
            guard sqlite3_prepare_v2(db, "INSERT INTO contribution_drafts VALUES(?,?,?,?,?,1,'local_draft',?)", -1, &s, nil) == SQLITE_OK else { throw StoreError.invalidInput }
            for (index,value) in [(1,id),(2,question.id),(4,snapshot.hash),(5,source)] {
                _ = value.withCString { sqlite3_bind_text(s, Int32(index), $0, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self)) }
            }
            _ = bytes.withUnsafeBytes { sqlite3_bind_blob(s, 3, $0.baseAddress, Int32(bytes.count), unsafeBitCast(-1, to: sqlite3_destructor_type.self)) }
            sqlite3_bind_double(s, 6, Date().timeIntervalSince1970)
            guard sqlite3_step(s) == SQLITE_DONE else { throw ExchangeError.invalid("这道题已创建投稿草稿，请勿重复申请。") }
            sqlite3_finalize(s); s = nil
            try DatabaseMigrations.execute(db, "INSERT INTO contribution_audit VALUES('\(UUID().uuidString)','\(id)','draft_created',\(Date().timeIntervalSince1970))")
            try DatabaseMigrations.execute(db, "COMMIT")
            return id
        } catch { try? DatabaseMigrations.execute(db, "ROLLBACK"); throw error }
    }
    public func contributionQuestion(draftID: String) throws -> ExchangeQuestion {
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(db, "SELECT snapshot FROM contribution_drafts WHERE id=?", -1, &statement, nil) == SQLITE_OK else { throw StoreError.invalidInput }
        return try draftID.withCString { key in
            sqlite3_bind_text(statement, 1, key, -1, nil)
            guard sqlite3_step(statement) == SQLITE_ROW, let bytes = sqlite3_column_blob(statement, 0) else { throw StoreError.invalidInput }
            var item = try JSONDecoder().decode(ExchangeQuestion.self, from: Data(bytes: bytes, count: Int(sqlite3_column_bytes(statement, 0))))
            item.translations = nil
            item.sourceReference = nil
            return item
        }
    }

    public func contributionDrafts() throws -> [ContributionDraft] {
        var s: OpaquePointer?; defer { sqlite3_finalize(s) }
        guard sqlite3_prepare_v2(db, "SELECT id,question_ref,source,created FROM contribution_drafts ORDER BY created DESC LIMIT 100", -1, &s, nil) == SQLITE_OK else { throw StoreError.invalidInput }
        var result: [ContributionDraft] = []
        while sqlite3_step(s) == SQLITE_ROW {
            result.append(ContributionDraft(id: String(cString: sqlite3_column_text(s, 0)), questionReference: String(cString: sqlite3_column_text(s, 1)), source: String(cString: sqlite3_column_text(s, 2)), created: Date(timeIntervalSince1970: sqlite3_column_double(s, 3))))
        }
        return result
    }
}
