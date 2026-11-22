import Foundation
import MedCoreCore

func mistakeStreakChecks() async throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at:folder) }
    let store = try Store(directory:folder)
    let book = "人体解剖学 · 演示"
    let q = try await store.page(textbook:book)[0]
    let wrong = (q.answer + 1) % q.options.count
    for choice in [wrong,q.answer,q.answer,wrong,q.answer,q.answer] { try await store.answer(q,choice:choice) }
    let reopened = try Store(directory:folder)
    try verify(try await reopened.isMistake(q.id))
    try await reopened.addMistake(q.id)
    try await reopened.answer(q,choice:q.answer)
    try verify(try await store.isMistake(q.id) == false)
    try await store.answer(q,choice:wrong)
    try await store.answer(q,choice:q.answer)
    try verify(try await store.isMistake(q.id))
    var essay = ExchangeQuestion(textbook:"手动管理",prompt:"简述",options:[],answer:0,explanation:"")
    essay.kind = "简答"; essay.answerText = "参考要点"
    _ = try await store.importQuestions([essay])
    let written = try await store.page(textbook:"私人 · 手动管理")[0]
    func review(_ value: Bool) async throws {
        _ = try await store.recordStructuredAnswer(written,selected:[],text:"作答",selfReviewed:value,elapsed:1)
    }
    try await review(false)
    try verify(try await store.isMistake(written.id) == false)
    try await store.addMistake(written.id)
    for _ in 0..<3 { try await review(true) }
    try verify(try await store.isMistake(written.id))
    try await store.removeMistake(written.id)
    try verify(try await store.isMistake(written.id) == false)
    try await store.addMistake(written.id)
    try await store.removeMistakes([written.id])
    try verify(try await store.isMistake(q.id))
    try verify(try await store.isMistake(written.id) == false)
    try await store.addMistake(written.id)
    let before = try await store.personalSummary()
    try await store.clearMistakes()
    let after = try await reopened.personalSummary()
    try verify(after.mistakes == 0 && before.attempts == after.attempts && before.privateQuestions == after.privateQuestions)
    print("PASS: selected mistake removal and cross-textbook clearing preserve history and questions")
    print("PASS: consecutive objective answers, reset on error, reopen, reentry and manual subjective membership")
}
