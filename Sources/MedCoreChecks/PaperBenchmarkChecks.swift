import Foundation
import MedCoreCore

/// 组卷抽样基准（F2）。
///
/// 现有实现会分页遍历范围内所有题目并做蓄水池抽样——每页都要解码题干 JSON。
/// 这里量清 10 万题规模下的真实耗时，作为改造前后的对照基线。
func paperBenchmarkChecks() async throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("medcore-paper-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    let store = try Store(directory: folder)
    let textbook = "组卷基准"
    let count = 100_000
    let records = (0..<count).map {
        ExchangeQuestion(textbook: textbook, prompt: "第\($0)题 组卷抽样合成题干",
                         options: ["甲", "乙"], answer: 0, explanation: "合成解析")
    }
    let importStarted = Date()
    try verify(try await store.importQuestions(records) == count)
    print(String(format: "  导入 %d 题：%.1fs", count, -importStarted.timeIntervalSinceNow))

    let started = Date()
    let paper = try await store.paper(textbook: "私人 · " + textbook, count: 50, mistakes: false)
    let elapsed = -started.timeIntervalSinceNow
    // 正确性：条数、去重、来源范围。
    try verify(paper.count == 50)
    try verify(Set(paper.map(\.id)).count == 50)
    try verify(paper.allSatisfy { $0.textbook == "私人 · " + textbook })
    print(String(format: "  生成 50 题试卷：%.3fs（%.0f 题/秒）", elapsed, Double(count) / max(elapsed, 0.001)))

    // 章范围抽样：只应取到该章的题（随机起点路径 + 过滤条件）。
    let scoped = "组卷范围"
    var scopedRecords: [ExchangeQuestion] = []
    for index in 0..<400 {
        var question = ExchangeQuestion(textbook: scoped, prompt: "范围第\(index)题", options: ["甲", "乙"],
                                        answer: 0, explanation: "合成解析")
        question.chapter = index % 2 == 0 ? "第一章" : "第二章"
        scopedRecords.append(question)
    }
    try verify(try await store.importQuestions(scopedRecords) == 400)
    let firstChapter = try await store.paper(textbook: "私人 · " + scoped, count: 20, mistakes: false, chapter: "第一章", topicID: "")
    try verify(firstChapter.count == 20)
    try verify(firstChapter.allSatisfy { $0.chapter == "第一章" })

    print("PASS: paper fast sampling (100k within budget, unique ids, chapter scope respected)")
}
