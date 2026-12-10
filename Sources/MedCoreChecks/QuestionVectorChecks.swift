import Foundation
import MedCoreCore

/// 向量存储与候选集排序检查。
///
/// 锁定两件事：向量读写/修订号隔离正确；排序只在给定候选集上发生
/// （这是"百万题不再逐行算语义"的前提）。
func questionVectorStoreChecks() throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent("medcore-vectors-\(UUID().uuidString)", isDirectory: true)
    try fm.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }

    let store = try QuestionVectorStore(directory: root, revision: "model-v1")

    // 1. 读写往返。
    try store.upsert(reference: "q:a", vector: [1, 0])
    try store.upsert(reference: "q:b", vector: [0.6, 0.8])
    try store.upsert(reference: "q:c", vector: [0, 1])
    try verify(store.vector(for: "q:a") == [1, 0])
    try verify(store.vector(for: "缺失") == nil)
    try verify(store.count == 3)

    // 2. 维度必须一致，避免不同模型的向量混用。
    var rejected = false
    do { try store.upsert(reference: "q:d", vector: [1, 0, 0]) } catch { rejected = true }
    try verify(rejected)

    // 3. 候选集排序：只在传入的 reference 里选，且按余弦降序。
    let ranked = store.rank(query: [1, 0], among: ["q:a", "q:b", "q:c"], limit: 3, threshold: 0)
    try verify(ranked.map(\.reference) == ["q:a", "q:b", "q:c"])
    try verify(abs(ranked[0].score - 1.0) < 0.0001)
    try verify(abs(ranked[2].score) < 0.0001)

    // 4. 阈值过滤：0.82 只留下 q:a。
    let strict = store.rank(query: [1, 0], among: ["q:a", "q:b", "q:c"], threshold: 0.82)
    try verify(strict.map(\.reference) == ["q:a"])

    // 5. 不在候选集里的向量不参与排序（C 的关键语义）。
    try store.upsert(reference: "q:outside", vector: [1, 0])
    let scoped = store.rank(query: [1, 0], among: ["q:c"], threshold: 0)
    // q:c 自身在候选集内（分数 0 也被 threshold 0 放行），但 q:outside 分数更高也不得入选。
    try verify(scoped.map(\.reference) == ["q:c"])

    // 6. missing() 用于后台预计算时跳过已完成部分。
    try verify(store.missing(among: ["q:a", "q:new1", "q:new2"]) == ["q:new1", "q:new2"])

    // 7. 换模型修订号后旧向量不作为命中，且可以整体清理。
    let upgraded = try QuestionVectorStore(directory: root, revision: "model-v2")
    try verify(upgraded.vector(for: "q:a") == nil)
    try verify(upgraded.count == 0)
    try upgraded.dropForeignRevisions()
    try verify(upgraded.count == 0)

    // 8. 候选集规模与耗时的基本关系：5000 个候选应在毫秒级完成，
    //    证明成本随候选数增长，而不是随全库行数增长。
    let batch = (0..<5_000).map { "q:bulk-\($0)" }
    for (index, reference) in batch.enumerated() {
        try store.upsert(reference: reference, vector: [Float(index % 7), 1])
    }
    let started = Date()
    let bulk = store.rank(query: [1, 0], among: batch, limit: 50, threshold: 0)
    let elapsed = -started.timeIntervalSinceNow
    try verify(bulk.count == 50)
    try verify(elapsed < 2.0)

    print(String(format: "PASS: question vector store (dimension guard, revision isolation, candidate-scoped ranking, 5000 candidates in %.0fms)",
                 elapsed * 1000))
}
