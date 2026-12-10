import Foundation
import CSQLite

/// 语义检索的向量存储与候选集排序。
///
/// 为什么需要它：现有 `semantic_*` SQL 函数在 `OR` 分支里逐行求值，实测
/// 2 万题罕见词查询耗时 230 秒（冷）/ 2.9 秒（热）。即使把向量全部预计算好，
/// 逐行 SQL 调用仍是 148µs/行，百万题约 150 秒/次——**数据库行级函数不是向量检索的载体**。
///
/// 因此拆成两件事：
/// 1. **预计算**（B）：入库时算好向量并按 reference 持久化，查询时不再计算；
/// 2. **候选集求值**（C）：查询先用 FTS5/条件收窄，只对候选集做余弦排序，
///    成本与候选数成正比，而不是与全库行数成正比。
///
/// 索引结构保持线性扫描（候选集通常 ≤ 数千），后续可在此之上叠加 ANN。
public final class QuestionVectorStore {
    private let db: OpaquePointer
    /// 模型修订号：换模型后旧向量必须整体失效，不能混用。
    public let revision: String

    /// 向量维度由第一次写入决定，之后必须一致。
    public private(set) var dimension: Int?

    public init(directory: URL, revision: String, fileName: String = "search-vectors.sqlite") throws {
        self.revision = revision
        var handle: OpaquePointer?
        let url = directory.appendingPathComponent(fileName)
        guard sqlite3_open_v2(url.path, &handle, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil) == SQLITE_OK, let handle else {
            throw VectorError.openFailed
        }
        db = handle
        try execute("""
        PRAGMA journal_mode=WAL;
        CREATE TABLE IF NOT EXISTS vectors(
            reference TEXT PRIMARY KEY,
            revision TEXT NOT NULL,
            dimension INTEGER NOT NULL,
            vector BLOB NOT NULL
        );
        CREATE INDEX IF NOT EXISTS vectors_revision ON vectors(revision);
        """)
    }
    deinit { sqlite3_close(db) }

    public enum VectorError: Error { case openFailed, invalidVector, sqlite }

    private func execute(_ sql: String) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw VectorError.sqlite }
    }

    /// 写入或覆盖一条向量。维度不一致直接拒绝，避免混入不同模型的向量。
    public func upsert(reference: String, vector: [Float]) throws {
        guard !vector.isEmpty, vector.count <= 4096 else { throw VectorError.invalidVector }
        if let dimension, dimension != vector.count { throw VectorError.invalidVector }
        dimension = vector.count
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, "INSERT OR REPLACE INTO vectors VALUES(?,?,?,?)", -1, &statement, nil) == SQLITE_OK else {
            throw VectorError.sqlite
        }
        defer { sqlite3_finalize(statement) }
        let copy = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        sqlite3_bind_text(statement, 1, reference, -1, copy)
        sqlite3_bind_text(statement, 2, revision, -1, copy)
        sqlite3_bind_int(statement, 3, Int32(vector.count))
        _ = vector.withUnsafeBytes { sqlite3_bind_blob(statement, 4, $0.baseAddress, Int32($0.count), copy) }
        guard sqlite3_step(statement) == SQLITE_DONE else { throw VectorError.sqlite }
    }

    /// 读取一条向量；修订号不匹配视为未命中。
    public func vector(for reference: String) -> [Float]? {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT revision,dimension,vector FROM vectors WHERE reference=?", -1, &statement, nil) == SQLITE_OK else {
            return nil
        }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_text(statement, 1, reference, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
        guard sqlite3_step(statement) == SQLITE_ROW,
              let storedRevision = sqlite3_column_text(statement, 0).map({ String(cString: $0) }),
              storedRevision == revision else { return nil }
        let count = Int(sqlite3_column_int(statement, 1))
        guard count > 0, let blob = sqlite3_column_blob(statement, 2),
              sqlite3_column_bytes(statement, 2) == count * MemoryLayout<Float>.size else { return nil }
        return Array(UnsafeBufferPointer(start: blob.assumingMemoryBound(to: Float.self), count: count))
    }

    public var count: Int {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT count(*) FROM vectors WHERE revision=?", -1, &statement, nil) == SQLITE_OK else { return 0 }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_text(statement, 1, revision, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
        guard sqlite3_step(statement) == SQLITE_ROW else { return 0 }
        return Int(sqlite3_column_int64(statement, 0))
    }

    /// 从候选 reference 里挑出还没有向量的那些，用于后台预计算时跳过已完成的部分。
    public func missing(among references: [String]) -> [String] {
        references.filter { vector(for: $0) == nil }
    }

    /// 只在给定候选集上做余弦相似度排序（C 的核心：成本随候选数增长，而非全库）。
    ///
    /// - Returns: 按相似度降序的前 `limit` 个 reference 及分数；低于 `threshold` 的丢弃。
    public func rank(query: [Float], among references: [String], limit: Int = 50, threshold: Float = 0.82) -> [(reference: String, score: Float)] {
        guard !query.isEmpty, limit > 0 else { return [] }
        let queryNorm = sqrt(query.reduce(0) { $0 + $1 * $1 })
        guard queryNorm > 0 else { return [] }
        let unitQuery = query.map { $0 / queryNorm }
        var scored: [(String, Float)] = []
        scored.reserveCapacity(min(references.count, 4096))
        for reference in references {
            guard let vector = vector(for: reference), vector.count == unitQuery.count else { continue }
            let norm = sqrt(vector.reduce(0) { $0 + $1 * $1 })
            guard norm > 0 else { continue }
            var dot: Float = 0
            for index in 0..<vector.count { dot += vector[index] * unitQuery[index] }
            let score = dot / norm
            if score >= threshold { scored.append((reference, score)) }
        }
        return scored.sorted { $0.1 > $1.1 }.prefix(limit).map { (reference: $0.0, score: $0.1) }
    }

    /// 清理其他模型修订留下的向量，避免换模型后空间与命中混淆。
    public func dropForeignRevisions() throws {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, "DELETE FROM vectors WHERE revision<>?", -1, &statement, nil) == SQLITE_OK else {
            throw VectorError.sqlite
        }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_text(statement, 1, revision, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
        _ = sqlite3_step(statement)
    }
}
