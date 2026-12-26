#if DEBUG
import Foundation
import MedCoreCore

/// Real persistence APIs, strictly isolated synthetic questions and temporary Store.
/// Does not mount SwiftUI or assert actual run-loop timer behavior in hidden views.
@MainActor
func checkInlineExamPersistence() async throws {
    struct Failure: Error { let name: String }
    func require(_ ok: Bool, _ name: String) throws { if !ok { throw Failure(name: name) } }
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("MedCore-InlineExam-" + UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = try Store(directory: root)
    var rows: [ExchangeQuestion] = []
    for i in 0..<2 {
        var row = ExchangeQuestion(textbook: "Synthetic inline exam isolation", prompt: "Synthetic persistence question \(i)", options: ["Synthetic A", "Synthetic B"], answer: 0, explanation: "Synthetic only")
        row.kind = "单选"; row.answerIndices = [0]
        rows.append(row)
    }
    let receipt = try await store.importQuestionsWithReceipt(rows)
    let questions = try await store.browse(textbook: receipt.textbook)
    try require(questions.count == 2, "two isolated native questions")
    var rules = ExamRules(); rules.name = "Synthetic reopen fixture"; rules.minutes = 1; rules.strict = false
    let paper = FixedExam(rules: rules, items: questions.map { FixedExam.Item(question: $0, points: 2) })
    let shelf = ExamShelf(root: root)
    try shelf.save(paper)
    let start = Date(timeIntervalSince1970: 1_000_000)
    var attempt = ExamAttempt(paper: paper, now: start)
    let id = attempt.id, eventIDs = attempt.events, deadline = attempt.deadline
    attempt.responses[questions[0].id] = .init(selected: [0], text: "", mark: nil)
    attempt.cursor = 1; attempt.departures = 1
    try shelf.save(&attempt)
    let reopenedShelf = ExamShelf(root: root)
    guard let restoredPaper = try reopenedShelf.all(.papers, as: FixedExam.self).first,
          var restored = try reopenedShelf.all(.attempts, as: ExamAttempt.self).first else { throw Failure(name: "missing persisted fixture") }
    try require(restoredPaper.id == paper.id && restored.paperID == paper.id && restored.id == id, "paper and attempt identities preserved")
    try require(restored.events == eventIDs, "submission IDs preserved")
    try require(restored.cursor == 1 && restored.responses[questions[0].id]?.selected == [0] && restored.departures == 1, "answers cursor departures preserved")
    try require(restored.started == start && restored.deadline == deadline && deadline == start.addingTimeInterval(60), "absolute deadline never restarted")
    try require(Date() >= restored.deadline && !restored.submitted, "expired reopen remains expired, model does not auto-finalize")
    var stale = restored
    restored.responses[questions[1].id] = .init(selected: [1], text: "", mark: nil)
    try reopenedShelf.save(&restored)
    var rejected = false
    do { stale.cursor = 0; try reopenedShelf.save(&stale) } catch { rejected = true }
    try require(rejected, "stale second owner rejected rather than overriding answers")
    restored.submitted = true; try reopenedShelf.save(&restored)
    let before = try await store.personalSummary().attempts
    // Same stable event IDs used by ExamSessionView.finish; simulate retry after
    // an interrupted partial commit, not a second user attempt.
    try await store.recordAnswer(questions[0], choice: 0, elapsed: 0, submissionID: restored.events[0])
    for _ in 0..<2 {
        for (index, question) in questions.enumerated() {
            let choice = restored.responses[question.id]?.selected.first ?? -1
            try await store.recordAnswer(question, choice: choice, elapsed: 0, submissionID: restored.events[index])
        }
    }
    try require(try await store.personalSummary().attempts == before + 2, "partial finalize and retry produce only two answer records")
    restored.recorded = true; try reopenedShelf.save(&restored)
    guard let finished = try ExamShelf(root: root).all(.attempts, as: ExamAttempt.self).first else { throw Failure(name: "missing completed attempt") }
    try require(finished.id == id && finished.submitted && finished.recorded && finished.events == eventIDs && finished.deadline == deadline, "completed reopen retains flags and identity")
    try require(restoredPaper.items.compactMap(finished.score).reduce(0,+) == 2, "score retained across reopen")
    let reopenedStore = try Store(directory: root)
    try await reopenedStore.recordAnswer(questions[0], choice: 0, elapsed: 0, submissionID: finished.events[0])
    try require(try await reopenedStore.personalSummary().attempts == before + 2, "reopened Store retry remains idempotent")
    print("Inline exam persistence: 12 checks passed (isolated actual APIs; hidden UI/timer delivery not exercised)")
}
#endif
