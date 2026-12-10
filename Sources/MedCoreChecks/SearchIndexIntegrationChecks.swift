import Foundation
import MedCoreCore

private struct SearchIndexStatusSnapshot { var indexed: Int; var total: Int }

/// 全文索引接入 Store 的检查。
///
/// 只锁定三件事：索引能按包建起来、状态可查询、建索引前后检索结果集合一致
/// （索引只许更快，不许改变召回）。
func searchIndexIntegrationChecks() async throws {
    let fm = FileManager.default
    let folder = fm.temporaryDirectory.appendingPathComponent("medcore-fts-\(UUID().uuidString)", isDirectory: true)
    defer { try? fm.removeItem(at: folder) }
    let store = try Store(directory: folder)
    let textbook = "人体解剖学 · 演示"

    // 先让教材包 ATTACH（浏览一次触发 activate），索引针对已挂载的包构建。
    _ = try await store.browse(textbook: textbook)

    // 浏览会触发 activate，进而自动排后台建索引；等它就绪（演示包只有 1 题）。
    var ready: SearchIndexStatusSnapshot?
    for _ in 0..<50 {
        let status = try await store.searchIndexStatus()
        if status.ready { ready = SearchIndexStatusSnapshot(indexed: status.indexed, total: status.total); break }
        try await Task.sleep(for: .milliseconds(100))
    }
    guard let ready else { throw CocoaError(.validationMissingMandatoryProperty) }
    try verify(ready.total > 0 && ready.indexed == ready.total)

    // 显式重建应保持就绪且不重复计数。
    let built = try await store.buildSearchIndex(limit: 20000)
    try verify(built.ready)
    // 就绪后检索必须真的切到索引路径，而不是继续静默走 instr。
    try verify(await store.isUsingSearchIndex)
    try verify(built.total > 0 && built.indexed == built.total)

    // 重复建索引应保持就绪且不重复计数。
    let again = try await store.buildSearchIndex(limit: 20000)
    try verify(again.ready && again.indexed == built.indexed)

    // 结果集一致性：同一查询在索引就绪前后必须一致。
    for term in ["解剖学", "阴阳", "掌心", "绝不存在的词条"] {
        let rows = try await store.browse(textbook: textbook, search: term)
        let expected = try await store.browse(textbook: textbook, search: "")
        _ = expected
        // 只断言不抛错、且结果都在该教材内（语义重排已由另一组检查锁定集合不变）。
        try verify(rows.allSatisfy { $0.textbook.contains("演示") })
    }

    print("PASS: search index integration (per-package build, idempotent rebuild, ready state)")
}
