import Foundation
import MedCoreCore

func examParserChecks() async throws {
    let inline = """
    复习卷
    一、单选题
    1、相同通用题干
    A、
    甲
    B、
    乙
    正确答案：
    B
    二、多选题
    1、相同通用题干
    A、丙
    B、丁
    正确答案：AB
    """
    let report = try InlineChoiceParser.parse(inline, source: "模式检查")
    try verify(report.questions.count == 2 && report.questions[0].answer == 1 && report.questions[1].answerIndices == [0,1])
    try verify(report.questions[0].contentHash != report.questions[1].contentHash)
    let numbered = """
    测试教材 · 综合试卷
    一、单项选择题
    1.（较易）题目甲？
    A. 甲
    B. 乙
    答：________
    参考答案与解析
    1.（A1型单选·较易） B
    解析：原文解析
    第一章 / 知识点 · TEST-1
    """
    let parsed = try NumberedExamParser.parse(numbered)
    try verify(parsed.questions.count == 1 && parsed.questions[0].answer == 1 && parsed.questions[0].chapter == "第一章")
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let store = try Store(directory: root)
    let manifest = try await store.installAnatomyDevelopmentChapter(report.questions)
    let rows = try await store.page(textbook: "人体解剖学 · 第一节 运动系统")
    try verify(rows.count == 2 && manifest.developmentOnly == true && rows[1].answerIndices == [0,1] && rows[1].developmentOnly)
    let correct = try await store.recordStructuredAnswer(rows[1], selected: [1,0], text: "", selfReviewed: nil, elapsed: 3)
    try verify(correct)
    let wrong = try await store.recordStructuredAnswer(rows[1], selected: [0], text: "", selfReviewed: nil, elapsed: 4)
    try verify(!wrong)
    let mistakes = try await store.page(textbook: "人体解剖学 · 第一节 运动系统", mistakes: true)
    try verify(mistakes.count == 1)
    print("PASS: both exam layouts, section-local numbering, option-aware dedup, mixed public development package, exact-set grading")
}
