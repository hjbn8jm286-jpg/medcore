#if DEBUG
import Foundation
import MedCoreCore

/// 考试中断恢复检查。
///
/// 覆盖：作答/计时落盘往返、恢复选择（跳过已交卷、跳过试卷已删除的记录）、
/// 超时判定与剩余时间。选卷逻辑已抽到 `ExamResume`，这里是它的行为兜底。
@MainActor
func checkExamResume() async throws {
    struct Failure: Error { let message: String }
    func require(_ value: Bool, _ message: String) throws {
        if !value {
            FileHandle.standardError.write("[exam-resume] FAILED: \(message)\n".data(using: .utf8)!)
            throw Failure(message: message)
        }
    }

    let root = FileManager.default.temporaryDirectory.appendingPathComponent("MedCore-ExamResume-" + UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = try Store(directory: root)
    let inputs = (0..<3).map { index in
        ExchangeQuestion(textbook: "Synthetic resume", prompt: "Synthetic resume item \(index)",
                         options: ["甲", "乙"], answer: 0, explanation: "Synthetic only")
    }
    let receipt = try await store.importQuestionsWithReceipt(inputs)
    let questions = try await store.browse(textbook: receipt.textbook)
    try require(questions.count == 3, "three isolated questions")

    var rules = ExamRules(); rules.name = "Synthetic resume paper"; rules.minutes = 30
    let paper = FixedExam(rules: rules, items: questions.map { FixedExam.Item(question: $0, points: 1) })
    let shelf = ExamShelf(root: root); try shelf.save(paper)

    // 1. 作答与进度落盘，重开 shelf 后完整还原。
    var attempt = ExamAttempt(paper: paper, now: Date())
    attempt.cursor = 2
    attempt.departures = 1
    attempt.responses[paper.items[0].id] = .init(selected: [0], text: "")
    attempt.responses[paper.items[2].id] = .init(selected: [], text: "主观作答内容", mark: nil)
    try shelf.save(&attempt)

    let reopened = ExamShelf(root: root)
    let loaded = try reopened.all(.attempts, as: ExamAttempt.self)
    try require(loaded.count == 1, "one attempt persisted")
    let restored = loaded[0]
    try require(restored.id == attempt.id, "attempt identity preserved")
    try require(restored.paperID == paper.id, "paper identity preserved")
    try require(restored.cursor == 2 && restored.departures == 1, "cursor and departures preserved")
    try require(abs(restored.deadline.timeIntervalSince(attempt.deadline)) < 0.001, "deadline preserved")
    try require(restored.responses[paper.items[0].id]?.selected == [0], "objective answer preserved")
    try require(restored.responses[paper.items[2].id]?.text == "主观作答内容", "subjective answer preserved")

    // 2. 恢复选择：未交卷且试卷在 → 命中。
    guard let match = ExamResume.interrupted(attempts: loaded, papers: [paper]) else {
        throw Failure(message: "resume should match a live attempt")
    }
    try require(match.attempt.id == restored.id, "resume selects the live attempt")

    // 3. 已交卷的记录不得被恢复。
    var recorded = restored; recorded.recorded = true
    try shelf.save(&recorded)
    try require(ExamResume.interrupted(attempts: try reopened.all(.attempts, as: ExamAttempt.self), papers: [paper]) == nil,
                "recorded attempt must not resume")

    // 4. 试卷被删除时的关键回归：最新的未完成记录指向不存在的试卷，
    //    不得挡住后面那条可恢复的记录。
    // 另造一张试卷并只保存记录、不放进 papers 列表，模拟"试卷被删除"。
    var rulesB = rules; rulesB.name = "Deleted paper"
    let paperB = FixedExam(rules: rulesB, items: questions.map { FixedExam.Item(question: $0, points: 1) })
    var orphan = ExamAttempt(paper: paperB, now: Date())
    orphan.responses[paperB.items[1].id] = .init(selected: [1], text: "")
    try shelf.save(&orphan)
    try require(ExamResume.interrupted(attempts: [orphan], papers: []) == nil, "orphaned attempt without paper is skipped")
    try require(ExamResume.interrupted(attempts: [orphan], papers: [paper]) == nil, "attempt referencing a missing paper is skipped")
    var recoverable = ExamAttempt(paper: paper, now: Date())
    recoverable.responses[paper.items[0].id] = .init(selected: [1], text: "")
    let ordered = [orphan, recoverable]   // 越新越靠前，第一条试卷已不存在
    try require(ExamResume.interrupted(attempts: ordered, papers: [paper])?.attempt.id == recoverable.id,
                "resume must skip the orphan and pick the next recoverable attempt")

    // 5. 超时与剩余时间。
    let expired = ExamAttempt(paper: paper, now: Date().addingTimeInterval(-3600))
    try require(ExamResume.isExpired(expired), "expired attempt detected")
    try require(ExamResume.remaining(expired) == 0, "remaining clamped to zero")
    try require(!ExamResume.isExpired(attempt) && ExamResume.remaining(attempt) > 0, "live attempt keeps remaining time")

    print("PASS: exam resume (persistence roundtrip, orphan-paper skip, recorded exclusion, expiry)")
}
#endif
