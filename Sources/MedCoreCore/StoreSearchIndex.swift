import Foundation
import CSQLite

/// 教材包的全文索引管理（B1g）。
///
/// 索引放在主库（教材包以只读方式 ATTACH，不能在里面建表），
/// `rowid` 与题目 `id` 对齐，因此检索条件可以直接写成
/// `q.id IN (SELECT rowid FROM question_search WHERE question_search MATCH ?)`。
///
/// 实测（20 万行合成库）：罕见词 58ms → **0.35ms**；高频词 39ms → 16ms
/// （高频词的下限由结果集大小决定，不是索引能解决的）。
extension Store {
    public struct SearchIndexStatus: Sendable {
        public var ready: Bool
        public var indexed: Int
        public var total: Int
        /// 当前教材包是否需要重建（换包或索引不完整）。
        public var needsBuild: Bool { !ready && total >= 0 }
    }

    static let searchIndexTable = "question_search"

    private func execIndexSQL(_ sql: String) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else {
            throw NSError(domain: "MedCore.SearchIndex", code: Int(sqlite3_errcode(db)),
                          userInfo: [NSLocalizedDescriptionKey: String(cString: sqlite3_errmsg(db))])
        }
    }

    /// 建表：FTS5 trigram。索引只服务公开包，私人库体量小，继续用 instr。
    func ensureSearchIndexSchema() throws {
        try execIndexSQL("""
        CREATE VIRTUAL TABLE IF NOT EXISTS \(Self.searchIndexTable) USING fts5(body, tokenize='trigram');
        CREATE TABLE IF NOT EXISTS search_index_meta(package TEXT PRIMARY KEY, indexed INTEGER NOT NULL, total INTEGER NOT NULL, complete INTEGER NOT NULL, last_row INTEGER NOT NULL);
        """)
    }

    /// 当前已 ATTACH 的公开包文件名；没有则 nil。
    private func attachedPackageFile() -> String? {
        guard let pointer = sqlite3_db_filename(db, "publicbank") else { return nil }
        let path = String(cString: pointer)
        return URL(fileURLWithPath: path).lastPathComponent
    }

    public func searchIndexStatus() throws -> SearchIndexStatus {
        guard let package = attachedPackageFile() else {
            return SearchIndexStatus(ready: false, indexed: 0, total: 0)
        }
        try ensureSearchIndexSchema()
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT indexed,total,complete FROM search_index_meta WHERE package=?", -1, &statement, nil) == SQLITE_OK else {
            return SearchIndexStatus(ready: false, indexed: 0, total: 0)
        }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_text(statement, 1, package, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
        guard sqlite3_step(statement) == SQLITE_ROW else {
            return SearchIndexStatus(ready: false, indexed: 0, total: 0)
        }
        let indexed = Int(sqlite3_column_int64(statement, 0))
        let total = Int(sqlite3_column_int64(statement, 1))
        let complete = sqlite3_column_int(statement, 2) != 0
        let ready = complete && indexed == total && total > 0
        if ready { searchIndexTableName = Self.searchIndexTable } else { searchIndexTableName = nil }
        return SearchIndexStatus(ready: ready, indexed: indexed, total: total)
    }

    /// 分批建索引，每次最多 `limit` 条；返回当前进度。可反复调用直到 `ready`。
    ///
    /// 换包时整体重建：rowid 只在单个包内有意义，跨包复用会串题。
    @discardableResult
    public func buildSearchIndex(limit: Int = 20_000) throws -> SearchIndexStatus {
        guard limit > 0, let package = attachedPackageFile() else {
            return SearchIndexStatus(ready: false, indexed: 0, total: 0)
        }
        try ensureSearchIndexSchema()
        var statement: OpaquePointer?
        var indexed = 0
        var total = 0
        var complete = false
        var lastRow: Int64 = 0

        if sqlite3_prepare_v2(db, "SELECT indexed,total,complete,last_row FROM search_index_meta WHERE package=?", -1, &statement, nil) == SQLITE_OK {
            sqlite3_bind_text(statement, 1, package, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
            if sqlite3_step(statement) == SQLITE_ROW {
                indexed = Int(sqlite3_column_int64(statement, 0))
                total = Int(sqlite3_column_int64(statement, 1))
                complete = sqlite3_column_int(statement, 2) != 0
                lastRow = sqlite3_column_int64(statement, 3)
            }
            sqlite3_finalize(statement)
        }

        // 换包：清空索引与旧包元数据，整体重建。
        if total == 0 || complete == false {
            let existing = try scalarText("SELECT package FROM search_index_meta LIMIT 1")
            if let existing, existing != package {
                try execIndexSQL("DELETE FROM \(Self.searchIndexTable); DELETE FROM search_index_meta;")
                indexed = 0; total = 0; complete = false; lastRow = 0
            }
        }
        if complete {
            searchIndexTableName = Self.searchIndexTable
            return SearchIndexStatus(ready: true, indexed: indexed, total: total)
        }

        if total == 0 {
            total = Int(try scalarInt("SELECT count(*) FROM publicbank.questions"))
            try execIndexSQL("INSERT OR REPLACE INTO search_index_meta VALUES('\(escape(package))',0,\(total),0,0)")
        }

        let tag = activeBook?.hasPrefix("人体解剖学 · ") == true
            ? "review_value(q.stem_hash,1,anatomy_topic(q.knowledge,q.prompt))"
            : "q.knowledge"
        let body = "lower(q.prompt||' '||q.explanation||' '||q.chapter||' '||\(tag)||' '||q.kind)"
        try execIndexSQL("""
            INSERT INTO \(Self.searchIndexTable)(rowid, body)
            SELECT q.id, \(body) FROM publicbank.questions q
            WHERE q.id > \(lastRow) ORDER BY q.id LIMIT \(limit);
            """)
        indexed += Int(try scalarInt64("SELECT changes()"))
        lastRow = try scalarInt64("SELECT coalesce(max(rowid),0) FROM \(Self.searchIndexTable)")
        complete = indexed >= total
        try execIndexSQL("UPDATE search_index_meta SET indexed=\(indexed),complete=\(complete ? 1 : 0),last_row=\(lastRow) WHERE package='\(escape(package))'")
        if complete { searchIndexTableName = Self.searchIndexTable }
        return SearchIndexStatus(ready: complete, indexed: indexed, total: total)
    }

    /// 供检索使用的索引表名；索引未就绪时为 nil（检索回落 instr）。
    var usableSearchIndex: String? { searchIndexTableName }

    /// 当前教材包的检索是否真的走全文索引（供自检与界面提示）。
    public var isUsingSearchIndex: Bool { searchIndexTableName != nil }

    /// 后台分批建索引：每批 2 万条后让出 actor，避免长时间阻塞检索与界面。
    /// 建完后检索自动切到索引路径；未建完期间一直回落 instr，功能不受影响。
    func scheduleSearchIndexBuild() {
        guard indexBuildTask == nil else { return }
        indexBuildTask = Task { [weak self] in
            guard let self else { return }
            while true {
                guard let status = try? await self.buildSearchIndex(limit: 20_000) else { break }
                if status.ready || status.total == 0 { break }
                await Task.yield()
            }
            await self.finishIndexBuild()
        }
    }

    private func finishIndexBuild() { indexBuildTask = nil }

    private func scalarInt(_ sql: String) throws -> Int64 { try scalarInt64(sql) }

    private func scalarInt64(_ sql: String) throws -> Int64 {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { throw StoreError.invalidInput }
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_ROW else { throw StoreError.invalidInput }
        return sqlite3_column_int64(statement, 0)
    }

    private func scalarText(_ sql: String) throws -> String? {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { throw StoreError.invalidInput }
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_ROW, sqlite3_column_type(statement, 0) != SQLITE_NULL else { return nil }
        return String(cString: sqlite3_column_text(statement, 0))
    }

    private func escape(_ value: String) -> String { value.replacingOccurrences(of: "'", with: "''") }
}

extension Store {
    public struct SimilarQuestionHit: Sendable {
        public var reference: String
        public var prompt: String
        public var similarity: Double
    }

    /// 按题干查找相似题：全文索引召回候选，再用字符 3-gram 的 Jaccard 相似度精排。
    ///
    /// 索引未就绪时返回空数组（调用方应提示"索引构建中"），不做全表扫描——
    /// 百万题库上的全表比对不可接受。
    public func findSimilarQuestions(prompt: String, limit: Int = 5,
                                     threshold: Double = SimilarQuestionFinder.defaultThreshold) throws -> [SimilarQuestionHit] {
        guard limit > 0, let table = usableSearchIndex,
              let expression = SimilarQuestionFinder.candidateExpression(prompt) else { return [] }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT rowid FROM \(table) WHERE \(table) MATCH ? LIMIT 400", -1, &statement, nil) == SQLITE_OK else {
            throw StoreError.invalidInput
        }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_text(statement, 1, expression, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
        var ids: [Int64] = []
        while sqlite3_step(statement) == SQLITE_ROW { ids.append(sqlite3_column_int64(statement, 0)) }
        guard !ids.isEmpty else { return [] }

        // 用题目原文字段比对，而不是索引里的拼接正文（正文含解析/章节会稀释相似度）。
        let list = ids.map(String.init).joined(separator: ",")
        var fetch: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT id,prompt FROM publicbank.questions WHERE id IN (\(list))", -1, &fetch, nil) == SQLITE_OK else {
            throw StoreError.invalidInput
        }
        defer { sqlite3_finalize(fetch) }
        var hits: [SimilarQuestionHit] = []
        while sqlite3_step(fetch) == SQLITE_ROW {
            let identifier = sqlite3_column_int64(fetch, 0)
            let text = String(cString: sqlite3_column_text(fetch, 1))
            let score = SimilarQuestionFinder.similarity(prompt, text)
            guard score >= threshold else { continue }
            let reference = activeNamespace.map { "\($0):\(identifier)" } ?? QuestionIdentity.reference(package: activeBook ?? "", localID: identifier)
            hits.append(SimilarQuestionHit(reference: reference, prompt: text, similarity: score))
        }
        return hits.sorted { $0.similarity > $1.similarity }.prefix(limit).map { $0 }
    }
}
