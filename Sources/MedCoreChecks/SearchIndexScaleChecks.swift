import CryptoKit
import CSQLite
import Foundation
import MedCoreCore

/// 全文索引在真实公开包路径上的规模检查。
///
/// 造一个 2 万题的合成教材包（与安装包相同的表结构），走 `browse(search:)` 实测：
/// 索引就绪后检索应稳定在毫秒级，且结果只来自该教材。
func searchIndexScaleChecks() async throws {
    let fm = FileManager.default
    let folder = fm.temporaryDirectory.appendingPathComponent("medcore-fts-scale-\(UUID().uuidString)", isDirectory: true)
    defer { try? fm.removeItem(at: folder) }
    let store = try Store(directory: folder)
    let textbook = "合成性能 · 索引"
    let count = 20_000
    let filename = SHA256.hash(data: Data(textbook.utf8)).map { String(format: "%02x", $0) }.joined() + ".sqlite"

    // 1. 造包：与 Store 期望的 schema 一致。
    var package: OpaquePointer?
    guard sqlite3_open(folder.appendingPathComponent(filename).path, &package) == SQLITE_OK, let package else {
        throw CocoaError(.fileWriteUnknown)
    }
    defer { sqlite3_close(package) }
    let schema = """
    CREATE TABLE IF NOT EXISTS questions(id INTEGER PRIMARY KEY, textbook TEXT NOT NULL, prompt TEXT NOT NULL,
      options TEXT NOT NULL, answer INTEGER NOT NULL, explanation TEXT NOT NULL, chapter TEXT NOT NULL DEFAULT '基础',
      knowledge TEXT NOT NULL DEFAULT '基础概念', kind TEXT NOT NULL DEFAULT '单选', difficulty INTEGER NOT NULL DEFAULT 1,
      stem_hash TEXT NOT NULL UNIQUE);
    """
    guard sqlite3_exec(package, schema, nil, nil, nil) == SQLITE_OK else { throw CocoaError(.fileReadCorruptFile) }
    guard sqlite3_exec(package, "BEGIN", nil, nil, nil) == SQLITE_OK else { throw CocoaError(.fileReadCorruptFile) }
    for index in 1...count {
        let prompt = "第\(index)题：膝关节由股骨下端与胫骨上端构成，属滑车关节"
        let hash = SHA256.hash(data: Data(prompt.utf8)).map { String(format: "%02x", $0) }.joined()
        let sql = "INSERT INTO questions VALUES(\(index),'\(textbook)','\(prompt)','[\"对\",\"错\"]',0,'合成解析','第\(index % 10)章','膝关节','单选',1,'\(hash)')"
        guard sqlite3_exec(package, sql, nil, nil, nil) == SQLITE_OK else { throw CocoaError(.fileWriteUnknown) }
    }
    guard sqlite3_exec(package, "COMMIT", nil, nil, nil) == SQLITE_OK else { throw CocoaError(.fileWriteUnknown) }

    // 2. 登记到主库的 packages 表（与内置包同一注册方式）。
    var main: OpaquePointer?
    guard sqlite3_open(folder.appendingPathComponent("private-v2.sqlite").path, &main) == SQLITE_OK, let main else {
        throw CocoaError(.fileWriteUnknown)
    }
    defer { sqlite3_close(main) }
    let register = "INSERT OR IGNORE INTO packages(name,filename) VALUES('\(textbook)','\(filename)')"
    guard sqlite3_exec(main, register, nil, nil, nil) == SQLITE_OK else { throw CocoaError(.fileWriteUnknown) }

    // 3. 首次浏览触发 activate 与后台建索引，等就绪。
    _ = try await store.browse(textbook: textbook)
    var status = try await store.searchIndexStatus()
    var waited = 0
    while !status.ready, waited < 600 {
        try await Task.sleep(for: .milliseconds(100))
        status = try await store.searchIndexStatus()
        waited += 1
    }
    try verify(status.ready)
    try verify(status.total == count && status.indexed == count)
    try verify(await store.isUsingSearchIndex)

    // 4. 实测检索延迟：罕见词、中频词、无结果。
    for term in ["第19999题", "膝关节", "绝不存在的词条"] {
        var warm = 0.0
        var count = 0
        for pass in 0..<2 {
            let started = Date()
            let rows = try await store.browse(textbook: textbook, search: term)
            let elapsed = -started.timeIntervalSinceNow * 1000
            if pass == 1 { warm = elapsed }
            count = rows.count
            try verify(rows.allSatisfy { $0.textbook == textbook })
        }
        // 预热后的延迟才是用户感知值；首次包含语句预热。
        try verify(warm < 100)
        print(String(format: "  「%@」：%d 条，热 %.1fms", term, count, warm))
    }
    print("PASS: search index at scale (\(count) 题合成包，索引就绪后检索毫秒级)")
}
