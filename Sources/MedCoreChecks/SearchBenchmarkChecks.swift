import Foundation
import MedCoreCore

/// 检索路径的真实耗时基准。
///
/// 用途：在接入 FTS5 之前，先量清"现在一次搜索到底慢在哪"。
/// 检索条件由 `MedicalSearch.predicate` 生成，形如
/// `instr(...) OR (instr(...) AND instr(...)) OR semantic_published(...)`，
/// 其中 `semantic_*` 会对未命中的每一行计算一次句子向量，
/// 因此罕见词（越大比例的行走 semantic 分支）最能暴露真实成本。
func searchBenchmarkChecks() async throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("medcore-search-bench-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    let count = 20_000
    let store = try Store(directory: folder)
    let records = (0..<count).map {
        ExchangeQuestion(textbook: "私人 · 检索基准", prompt: "批量验证第\($0)题关于关节与骨学的合成内容",
                         options: ["甲", "乙"], answer: 0, explanation: "合成解析，不作为医学内容。")
    }
    let importStarted = Date()
    try verify(try await store.importQuestions(records) == count)
    print(String(format: "  导入 %d 题：%.2fs", count, -importStarted.timeIntervalSinceNow))

    // 命中的题只有一条，其余行必须走到 semantic 分支——正是最坏情况。
    // 每项跑两次：第二次用于区分"逐行算向量"与"命中向量缓存"的成本。
    for (label, term) in [("罕见词", "第19999题"), ("无结果", "绝不存在的词条"), ("中频词", "关节")] {
        var timings: [Double] = []
        var hits = 0
        for _ in 0..<2 {
            let started = Date()
            let rows = try await store.browse(textbook: "私人 · 检索基准", search: term)
            timings.append(-started.timeIntervalSinceNow)
            hits = rows.count
        }
        let cold = timings[0] * 1000, warm = timings[1] * 1000
        let perRow = timings[0] / Double(count) * 1_000_000
        print(String(format: "  %@「%@」：%d 条，冷 %.0fms / 热 %.0fms（冷 %.1fµs/行）", label, term, hits, cold, warm, perRow))
    }
    print("PASS: search benchmark (\(count) 题，含 semantic 分支成本)")
}
