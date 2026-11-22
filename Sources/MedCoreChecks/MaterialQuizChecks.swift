import Foundation
import MedCoreCore

func materialQuizChecks() async throws {
    let material = "练习文本第一段。练习文本第二段。"
    let json = #"""
    [{"kind":"单选","prompt":"测试一","options":["甲","乙"],"answerIndices":[1],"explanation":"见第一段。","quote":"练习文本第一段"},
     {"kind":"多选","prompt":"测试二","options":["甲","乙","丙"],"answerIndices":[0,2],"explanation":"见第二段。","quote":"练习文本第二段"},
     {"kind":"简答","prompt":"测试三","answerText":"甲","scoringPoints":["甲"],"explanation":"见第一段。","quote":"练习文本第一段"}]
    """#
    func decode(_ text: String) throws -> [ExchangeQuestion] {
        try MaterialQuiz.decode(text, material: material, textbook:"测验测试",chapter:"测试章",source:"测试资料",count:3,kinds:["单选","多选","简答"])
    }
    for bad in [json.replacingOccurrences(of:"练习文本第一段",with:"不存在的引文"), json.replacingOccurrences(of:"[0,2]",with:"[0,0]"),
                json.replacingOccurrences(of:"测试二",with:"测试一"), json.replacingOccurrences(of:"[1]",with:"[12]")] {
        try verify((try? decode(bad)) == nil)
    }
    let rows = try decode(json)
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = try Store(directory: dir)
    let quiz = try await store.savePracticeQuiz(rows)
    let one = #"[{"kind":"单选","prompt":"另一种情境","options":["甲","乙"],"answerIndices":[1],"explanation":"见原文。","quote":"练习文本第一段"}]"#
    try verify(try MaterialQuiz.decodeFollowUp(one, reference: material, original: quiz[0]).answer == 1)
    for bad in [one.replacingOccurrences(of: "另一种情境", with: " 测试一？"), one.replacingOccurrences(of: "练习文本第一段", with: "未提供的依据")] {
        try verify((try? MaterialQuiz.decodeFollowUp(bad, reference: material, original: quiz[0])) == nil)
    }
    print("PASS: follow-up drill accepts a new question and rejects a repeated stem or invented quotation")
    let again = try await store.savePracticeQuiz(rows)
    try verify(quiz.map(\.id) == again.map(\.id) && quiz.count == 3)
    try verify(quiz.allSatisfy { $0.textbook == "私人 · 测验测试" && $0.sourceReference?.hasPrefix("测试资料") == true })
    try await store.answer(quiz[0], choice:0)
    try verify(try await store.isMistake(quiz[0].id))
    try verify(try await store.recordStructuredAnswer(quiz[1],selected:[0,2],text:"",selfReviewed:nil,elapsed:1))
    try verify(!(try await store.recordStructuredAnswer(quiz[2],selected:[],text:"乙",selfReviewed:false,elapsed:1)))
    try verify(!(try await store.isMistake(quiz[2].id)))
    try verify(try await store.practiceReport() == nil)
    for _ in 0..<97 { try await store.answer(quiz[0],choice:1) }
    let report = try await store.practiceReport()
    try verify(report?.totalErrors == 2 && report?.share == 1 && report?.attempts == 100)
    try await store.answer(quiz[0],choice:0)
    try verify(try await store.practiceReport()?.totalErrors == 2)
    try verify(try await store.mistakeMaterial(book:quiz[0].textbook,topic:"测试章").contains("实际作答：甲"))
    let formulas = ["四君子汤","六君子汤","异功散"]
    let related = formulas.map { term -> ExchangeQuestion in
        var row = ExchangeQuestion(textbook: "方剂专项回归", prompt: term + "的组成是？", options: ["甲","乙"], answer: 0, explanation: "")
        row.knowledge = term
        return row
    }
    let drill = try await store.savePracticeQuiz(related)
    try await store.answer(drill[0], choice: 1)
    try await store.answer(drill[1], choice: 1)
    let focus = try await store.focusedPractice()
    try verify(focus?.topic == "脾胃气虚类方剂" && Set(focus?.questions.map(\.id) ?? []) == Set(drill.map(\.id)))
    let extra = (0..<8).map { i -> ExchangeQuestion in
        var row = related[0]
        row.prompt = "四君子汤练习题" + String(i)
        return row
    }
    _ = try await store.savePracticeQuiz(extra)
    let book = drill[0].textbook
    try verify(try await store.focusLesson(book: book, edition: "另一版") == nil)
    guard let lesson = try await store.focusLesson(book: book) else { throw StoreError.invalidInput }
    try verify(lesson.questions.count == 5 && lesson.material.contains("实际作答：乙"))
    let id = UUID(), start = Date().addingTimeInterval(-4 * 86400)
    let scores = Dictionary(uniqueKeysWithValues: lesson.questions.map { ($0.id, true) })
    try await store.finishFocus(lesson, id: id, answers: scores, now: start)
    try await store.finishFocus(lesson, id: id, answers: scores, now: start)
    let before = try await store.focusFollowUps(book: book)
    try verify(before.count == 1 && before[0].checkpoint.correct == 5 && before[0].available.count > 0)
    let reserved = before[0].available[0]
    try verify(!lesson.questions.contains { $0.id == reserved.id })
    try await store.answer(reserved, choice: 1)
    try await store.answer(reserved, choice: 0)
    let reopened = try Store(directory: dir)
    let after = try await reopened.focusFollowUps(book: book)
    try verify(after.count == 1 && after[0].answered == 1 && after[0].correct == 0)
    let expired = try await reopened.focusFollowUps(book: book, now: start.addingTimeInterval(8 * 86400))
    try verify(expired[0].available.isEmpty && expired[0].answered == 1)
    try verify(report?.distribution.first?.errors == 2 && report?.distribution.first?.attempts == 100)
    let backup = dir.appendingPathExtension("backup")
    defer { try? FileManager.default.removeItem(at: backup) }
    try await reopened.writePersonalBackup(to: backup)
    let restored = try Store(directory: dir.appendingPathComponent("restored"))
    try await restored.restorePersonalBackup(from: backup)
    let restoredRows = try await restored.focusFollowUps(book: book)
    try verify(restoredRows.count == 1 && restoredRows[0].answered == 1 && restoredRows[0].checkpoint.id == id)
    try verify(lesson.diagnosticQuestion.contains("组成"))
    print("PASS: targeted practice edition scope, actual choices, five questions, separate retest pool, first-response scoring, expiry, persistence and idempotence")
    print("PASS: grounded material quizzes, private identity on retry, objective and subjective records")
}
