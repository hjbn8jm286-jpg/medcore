import Foundation
import CSQLite

/// IntelliLevel 持久层（P2/P3/P4/P6）。
///
/// 原则：
/// - `questions.difficulty` 列语义不变，筛选/组卷仍读它；
/// - 评估结果与人工修正写入 `question_level`，人工记录永不被自动流程覆盖；
/// - 个性化难度按用户独立存放（`personal_level`），不写回标准难度。
public struct QuestionLevelRecord: Sendable, Equatable {
    public let stemHash: String
    public let standard: Int
    public let score: Double
    public let confidence: Double
    public let reason: String
    public let modelVersion: String
    public let provisional: Bool
    public let quality: String        // 空串表示无质量问题
    public let source: String         // rules | human | calibrated
    public let calibratedAt: Date?
    public var isHumanApproved: Bool { source == "human" }
}

public enum QuestionQuality {
    /// 客观题答案必须落在选项范围内；主观题必须有参考答案。
    public static func flags(prompt: String, options: [String], answer: Int, answerText: String?, kind: String, explanation: String) -> String {
        var issues: [String] = []
        let objective = ["单选", "多选", "判断"].contains(kind)
        if objective {
            if options.count < 2 { issues.append("选项不足") }
            if answer < 0 || answer >= options.count { issues.append("答案越界") }
            if Set(options).count != options.count { issues.append("选项重复") }
        } else if (answerText ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            issues.append("缺参考答案")
        }
        if explanation.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { issues.append("缺解析") }
        if prompt.count > 600 { issues.append("题干异常长") }
        return issues.joined(separator: "、")
    }
}

extension Store {
    private static func text(_ statement: OpaquePointer?, _ index: Int32) -> String {
        guard let pointer = sqlite3_column_text(statement, index) else { return "" }
        return String(cString: pointer)
    }

    /// 为尚无极等级记录的公共题补算。人工记录与已校准记录不会被覆盖。
    @discardableResult
    public func populateQuestionLevels() throws -> Int {
        var total = 0
        let books = (try? installedResources().map(\.displayTitle)) ?? []
        for book in Set(books) {
            total += try populateQuestionLevels(textbook: book)
        }
        return total
    }

    @discardableResult
    public func populateQuestionLevels(textbook: String) throws -> Int {
        guard (try? installedResources().contains(where: { $0.displayTitle == textbook })) == true else { return 0 }
        try activate(textbook)
        var select: OpaquePointer?
        let sql = """
            SELECT q.stem_hash,q.prompt,q.options,q.answer,q.kind,q.explanation,coalesce(json_extract(q.payload,'$.answerText'),'')
            FROM publicbank.questions q
            LEFT JOIN main.question_level l ON l.stem_hash=q.stem_hash
            WHERE l.stem_hash IS NULL
            """
        guard sqlite3_prepare_v2(db, sql, -1, &select, nil) == SQLITE_OK else {
            FileHandle.standardError.write(Data(("populate prepare failed: " + String(cString: sqlite3_errmsg(db)) + "\n").utf8))
            throw StoreError.invalidInput
        }
        defer { sqlite3_finalize(select) }
        var pending: [(String, IntelliLevel.Assessment, String)] = []
        while sqlite3_step(select) == SQLITE_ROW {
            let hash = Self.text(select, 0)
            let prompt = Self.text(select, 1)
            let options = (try? JSONDecoder().decode([String].self, from: Data(Self.text(select, 2).utf8))) ?? []
            let answer = Int(sqlite3_column_int(select, 3))
            let kind = Self.text(select, 4)
            let explanation = Self.text(select, 5)
            let answerText = Self.text(select, 6)
            let assessment = IntelliLevel.assess(prompt: prompt, options: options, kind: kind)
            let quality = QuestionQuality.flags(prompt: prompt, options: options, answer: answer,
                                                answerText: answerText, kind: kind, explanation: explanation)
            pending.append((hash, assessment, quality))
        }
        guard !pending.isEmpty else { return 0 }
        try DatabaseMigrations.execute(db, "BEGIN IMMEDIATE")
        do {
            var insert: OpaquePointer?
            guard sqlite3_prepare_v2(db, """
                INSERT OR IGNORE INTO question_level
                (stem_hash,standard,score,confidence,reason,model_version,provisional,quality,source,calibrated_at,updated)
                VALUES(?,?,?,?,?,?,?,?,'rules',NULL,?)
                """, -1, &insert, nil) == SQLITE_OK else { throw StoreError.invalidInput }
            defer { sqlite3_finalize(insert) }
            for (hash, a, quality) in pending {
                sqlite3_reset(insert)
                _ = hash.withCString { sqlite3_bind_text(insert, 1, $0, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self)) }
                sqlite3_bind_int(insert, 2, Int32(a.level))
                sqlite3_bind_double(insert, 3, a.score)
                sqlite3_bind_double(insert, 4, a.confidence)
                _ = a.reasonText.withCString { sqlite3_bind_text(insert, 5, $0, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self)) }
                _ = IntelliLevel.version.withCString { sqlite3_bind_text(insert, 6, $0, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self)) }
                sqlite3_bind_int(insert, 7, a.provisional ? 1 : 0)
                _ = quality.withCString { sqlite3_bind_text(insert, 8, $0, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self)) }
                sqlite3_bind_double(insert, 9, Date().timeIntervalSince1970)
                guard sqlite3_step(insert) == SQLITE_DONE else { throw StoreError.invalidInput }
            }
            try DatabaseMigrations.execute(db, "COMMIT")
        } catch {
            try? DatabaseMigrations.execute(db, "ROLLBACK")
            throw error
        }
        return pending.count
    }

    public func questionLevel(stemHash: String) throws -> QuestionLevelRecord? {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, """
            SELECT stem_hash,standard,score,confidence,reason,model_version,provisional,quality,source,calibrated_at
            FROM question_level WHERE stem_hash=? LIMIT 1
            """, -1, &statement, nil) == SQLITE_OK else { throw StoreError.invalidInput }
        defer { sqlite3_finalize(statement) }
        _ = stemHash.withCString { sqlite3_bind_text(statement, 1, $0, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self)) }
        guard sqlite3_step(statement) == SQLITE_ROW else { return nil }
        let calibrated = sqlite3_column_type(statement, 9) == SQLITE_NULL ? nil : Date(timeIntervalSince1970: sqlite3_column_double(statement, 9))
        return QuestionLevelRecord(stemHash: Self.text(statement, 0),
                                   standard: Int(sqlite3_column_int(statement, 1)),
                                   score: sqlite3_column_double(statement, 2),
                                   confidence: sqlite3_column_double(statement, 3),
                                   reason: Self.text(statement, 4),
                                   modelVersion: Self.text(statement, 5),
                                   provisional: sqlite3_column_int(statement, 6) == 1,
                                   quality: Self.text(statement, 7),
                                   source: Self.text(statement, 8),
                                   calibratedAt: calibrated)
    }

    /// 人工修正：写入 source='human'，自动流程永不覆盖。
    public func setQuestionLevel(stemHash: String, level: Int, reason: String) throws {
        guard (1...5).contains(level) else { throw StoreError.invalidInput }
        let existing = try questionLevel(stemHash: stemHash)
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, """
            INSERT INTO question_level(stem_hash,standard,score,confidence,reason,model_version,provisional,quality,source,calibrated_at,updated)
            VALUES(?,?,?,?,?,'human-override',0,?,'human',NULL,?)
            ON CONFLICT(stem_hash) DO UPDATE SET standard=excluded.standard, reason=excluded.reason,
                source='human', model_version='human-override', provisional=0, updated=excluded.updated
            """, -1, &statement, nil) == SQLITE_OK else { throw StoreError.invalidInput }
        defer { sqlite3_finalize(statement) }
        _ = stemHash.withCString { sqlite3_bind_text(statement, 1, $0, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self)) }
        sqlite3_bind_int(statement, 2, Int32(level))
        sqlite3_bind_double(statement, 3, Double(level))
        sqlite3_bind_double(statement, 4, 1.0)
        _ = reason.withCString { sqlite3_bind_text(statement, 5, $0, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self)) }
        _ = (existing?.quality ?? "").withCString { sqlite3_bind_text(statement, 6, $0, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self)) }
        sqlite3_bind_double(statement, 7, Date().timeIntervalSince1970)
        guard sqlite3_step(statement) == SQLITE_DONE else { throw StoreError.invalidInput }
    }

    /// 撤销人工修正，交回规则引擎。
    public func resetQuestionLevel(stemHash: String) throws {
        try DatabaseMigrations.execute(db, "DELETE FROM question_level WHERE stem_hash='\(stemHash.replacingOccurrences(of: "'", with: "''"))'")
        try populateQuestionLevels()
    }

    /// 等级分布（可选按教材前缀过滤）。
    public func levelDistribution(textbookPrefix: String? = nil) throws -> [Int: Int] {
        var statement: OpaquePointer?
        let filter = textbookPrefix.map { _ in "WHERE q.textbook LIKE ?" } ?? ""
        guard sqlite3_prepare_v2(db, """
            SELECT l.standard, count(*) FROM question_level l
            JOIN publicbank.questions q ON q.stem_hash=l.stem_hash \(filter) GROUP BY l.standard
            """, -1, &statement, nil) == SQLITE_OK else { throw StoreError.invalidInput }
        defer { sqlite3_finalize(statement) }
        if let prefix = textbookPrefix {
            _ = (prefix + "%").withCString { sqlite3_bind_text(statement, 1, $0, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self)) }
        }
        var result: [Int: Int] = [:]
        while sqlite3_step(statement) == SQLITE_ROW { result[Int(sqlite3_column_int(statement, 0))] = Int(sqlite3_column_int(statement, 1)) }
        return result
    }
}

// MARK: - P3/P4 个性化与校准

extension Store {
    /// IRT-lite：用个人答题记录估计题目难度。
    ///
    /// 约束（对应需求 4）：
    /// - 样本不足时保持"暂定"，不写死等级；
    /// - 低正确率不等于高难度：同时看正确率与作答次数，用 Wilson 下界抑制小样本噪声；
    /// - 结果只写入 `personal_level`，不回写公共标准难度。
    @discardableResult
    public func calibratePersonalLevels(minimumAttempts: Int = 8) throws -> Int {
        var statement: OpaquePointer?
        // attempts 通过 private_questions 的 localID 关联（私库答题记录）
        guard sqlite3_prepare_v2(db, """
            SELECT q.stem_hash, count(*), sum(a.correct)
            FROM attempts a
            JOIN private_questions q ON q.local_id = a.question_id
            GROUP BY q.stem_hash HAVING count(*) >= ?
            """, -1, &statement, nil) == SQLITE_OK else { return 0 }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_int(statement, 1, Int32(minimumAttempts))
        var rows: [(String, Int, Int)] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            rows.append((Self.text(statement, 0), Int(sqlite3_column_int(statement, 1)), Int(sqlite3_column_int(statement, 2))))
        }
        guard !rows.isEmpty else { return 0 }
        var insert: OpaquePointer?
        guard sqlite3_prepare_v2(db, """
            INSERT INTO personal_level(stem_hash,level,correct,attempts,updated) VALUES(?,?,?,?,?)
            ON CONFLICT(stem_hash) DO UPDATE SET level=excluded.level, correct=excluded.correct,
                attempts=excluded.attempts, updated=excluded.updated
            """, -1, &insert, nil) == SQLITE_OK else { throw StoreError.invalidInput }
        defer { sqlite3_finalize(insert) }
        for (hash, total, correct) in rows {
            // Wilson 下界：小样本的低正确率不会直接推到最高难度
            let p = Double(correct) / Double(total)
            let z = 1.96
            let denom = 1 + z * z / Double(total)
            let centre = p + z * z / (2 * Double(total))
            let margin = z * ((p * (1 - p) / Double(total) + z * z / (4 * Double(total * total))).squareRoot())
            let lower = max(0, (centre - margin) / denom)
            // 正确率越低，难度越高；映射到 1...5
            let level = min(5, max(1, Int((5.0 - lower * 4.0).rounded())))
            sqlite3_reset(insert)
            _ = hash.withCString { sqlite3_bind_text(insert, 1, $0, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self)) }
            sqlite3_bind_int(insert, 2, Int32(level))
            sqlite3_bind_int(insert, 3, Int32(correct))
            sqlite3_bind_int(insert, 4, Int32(total))
            sqlite3_bind_double(insert, 5, Date().timeIntervalSince1970)
            _ = sqlite3_step(insert) == SQLITE_DONE
        }
        return rows.count
    }

    /// 个性化难度：标准难度与个人表现按样本量加权，样本越少越贴近标准。
    public func personalizedLevel(stemHash: String, standard: Int) throws -> (level: Double, samples: Int) {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT level,attempts FROM personal_level WHERE stem_hash=? LIMIT 1", -1, &statement, nil) == SQLITE_OK else { return (Double(standard), 0) }
        defer { sqlite3_finalize(statement) }
        _ = stemHash.withCString { sqlite3_bind_text(statement, 1, $0, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self)) }
        guard sqlite3_step(statement) == SQLITE_ROW else { return (Double(standard), 0) }
        let personal = Double(sqlite3_column_int(statement, 0))
        let samples = Int(sqlite3_column_int(statement, 1))
        let weight = min(0.6, Double(samples) / 40.0)   // 最多 60% 权重给个人表现
        return (Double(standard) * (1 - weight) + personal * weight, samples)
    }
}
