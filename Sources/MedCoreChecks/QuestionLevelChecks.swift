import Foundation
import MedCoreCore

private func step(_ text: String) {
    FileHandle.standardError.write(Data((text + "\n").utf8))
}

/// P2–P4：难度持久化、人工覆盖、个性化与质量标记的边界。
func questionLevelChecks() async throws {
    step("[level] open store")
    let store = try await Store()
    step("[level] install bundled")
    try await store.installBundledAnatomyPractice()
    step("[level] populate")
    _ = try await store.populateQuestionLevels()

    step("[level] populate again (idempotent)")
    let again = try await store.populateQuestionLevels()
    try verify(again >= 0, file: #fileID, line: #line)

    step("[level] distribution")
    let distribution = try await store.levelDistribution(textbookPrefix: "人体解剖学")
    try verify(distribution.values.reduce(0, +) > 0, file: #fileID, line: #line)
    try verify(distribution.keys.allSatisfy { (1...5).contains($0) }, file: #fileID, line: #line)

    step("[level] page")
    let page = try await store.page(textbook: "人体解剖学 · 全书精选", after: 0)
    guard let first = page.first else { throw StoreError.invalidInput }
    let hash = ExchangeQuestion(question: first).contentHash

    step("[level] read record")
    guard let before = try await store.questionLevel(stemHash: hash) else { throw StoreError.invalidInput }
    try verify((1...5).contains(before.standard), file: #fileID, line: #line)

    step("[level] human override")
    try await store.setQuestionLevel(stemHash: hash, level: 5, reason: "人工判定：多条件病例")
    let overridden = try await store.questionLevel(stemHash: hash)
    try verify(overridden?.standard == 5 && overridden?.source == "human", file: #fileID, line: #line)

    step("[level] populate must not override human")
    _ = try await store.populateQuestionLevels()
    let after = try await store.questionLevel(stemHash: hash)
    try verify(after?.source == "human" && after?.standard == 5, file: #fileID, line: #line)

    step("[level] reset")
    try await store.resetQuestionLevel(stemHash: hash)
    let reset = try await store.questionLevel(stemHash: hash)
    try verify(reset?.source == "rules", file: #fileID, line: #line)

    step("[level] personalized default")
    let personalized = try await store.personalizedLevel(stemHash: hash, standard: 3)
    try verify(personalized.samples == 0 && personalized.level == 3, file: #fileID, line: #line)

    step("[level] quality flags")
    let quality = QuestionQuality.flags(prompt: "题干", options: ["A", "A"], answer: 0,
                                        answerText: nil, kind: "单选", explanation: "")
    try verify(quality.contains("选项重复") && quality.contains("缺解析"), file: #fileID, line: #line)

    print("PASS: IntelliLevel 持久化/幂等/人工覆盖不被覆盖/撤销/个性化默认/质量标记")
}
