import Foundation
import MedCoreCore

/// 语义向量预计算（B）的端到端检查。
///
/// 验证：分批可续跑、覆盖率达到 100%、跨进程持久化、吞吐量可测。
/// 若系统未安装中文句子模型则跳过（不作为失败）。
func vectorPrewarmChecks() async throws {
    guard QuestionEmbedding.isAvailable else {
        print("SKIP: question embedding model unavailable (系统未安装中文句子模型)")
        return
    }
    let fm = FileManager.default
    let folder = fm.temporaryDirectory.appendingPathComponent("medcore-prewarm-\(UUID().uuidString)", isDirectory: true)
    defer { try? fm.removeItem(at: folder) }
    let count = 40
    let textbook = "私人 · 语义基准"
    var batches = 0
    var elapsed: TimeInterval = 0

    do {
        let store = try Store(directory: folder)
        let records = (0..<count).map {
            ExchangeQuestion(textbook: textbook, prompt: "第\($0)题：膝关节由股骨下端与胫骨上端构成",
                             options: ["对", "错"], answer: 0, explanation: "合成语料，仅用于向量管线验证。")
        }
        try verify(try await store.importQuestions(records) == count)

        // 0. 记录重排前的结果集：向量重排只允许改变顺序，不允许改变召回集合。
        let beforeRerank = try await store.browse(textbook: textbook, search: "膝关节")

        // 1. 分批预计算：每批 10 条，直到没有新增。
        var total = 0
        let started = Date()
        while true {
            let batch = try await store.prewarmVectors(textbook: textbook, limit: 10)
            total += batch.embedded
            batches += 1
            try verify(batch.revision == QuestionEmbedding.revision)
            if batch.embedded == 0 { break }
            try verify(batches <= count) // 防死循环
        }
        elapsed = -started.timeIntervalSinceNow
        try verify(total == count)

        // 2. 覆盖率达到 100%，且第二次调用不再重复计算。
        let coverage = try await store.vectorCoverage(textbook: textbook)
        try verify(coverage.total == count && coverage.embedded == count)
        let repeatBatch = try await store.prewarmVectors(textbook: textbook, limit: 10)
        try verify(repeatBatch.embedded == 0)

        // 2.5 有向量后检索会走语义重排：结果集合必须与重排前完全一致。
        let afterRerank = try await store.browse(textbook: textbook, search: "膝关节")
        try verify(Set(beforeRerank.map(\.id)) == Set(afterRerank.map(\.id)))
    }

    // 3. 持久化：重新打开 Store 后向量仍在（侧库文件落盘）。
    let reopened = try Store(directory: folder)
    let persisted = try await reopened.vectorCoverage(textbook: textbook)
    try verify(persisted.total == count && persisted.embedded == count)

    let throughput = Double(count) / max(elapsed, 0.001)
    print(String(format: "PASS: vector prewarm (%d 题分 %d 批，%.2fs，%.1f 题/秒，重开仍覆盖 %d/%d)",
                 count, batches, elapsed, throughput, persisted.embedded, persisted.total))
}
