import Foundation
import MedCoreCore

func browseChecks() async throws {
    var focus = ExamFocus()
    focus.didResign()
    focus.didResign()
    try verify(focus.departures == 1 && !focus.ended)
    focus.didActivate()
    focus.didResign()
    focus.didActivate()
    focus.didResign()
    try verify(focus.ended && focus.departures == 2)
    let exchangeFixture = ExchangeQuestion(textbook:"解剖",prompt:"符号 {=}？",options:["甲","乙"],answer:1,explanation:"验证解析")
    for format in [QuestionExchange.Format.jsonl,.pb,.gift,.md,.tex,.parquet] {
        let data = try QuestionExchange.encode([exchangeFixture,exchangeFixture],format:format,teacher:true)
        if format == .parquet, let path=ProcessInfo.processInfo.environment["MEDCORE_PARQUET_FIXTURE"] {
            try data.write(to:URL(fileURLWithPath:path))
        }
        if [.md,.tex].contains(format) {
            let edited=String(decoding:data,as:UTF8.self).replacingOccurrences(of:"验证解析",with:"修改后的解析")
            let changed=try QuestionExchange.decode(Data(edited.utf8),format:format)
            try verify(changed.first?.explanation=="修改后的解析")
        }
        let student=try QuestionExchange.encode([exchangeFixture],format:format,teacher:false)
        try verify(student.range(of:Data("验证解析".utf8))==nil)
        let parsed = try QuestionExchange.decode(data,format:format)
        try verify(parsed.count==2 && parsed.allSatisfy{$0.prompt==exchangeFixture.prompt && $0.answer==1 && $0.explanation==exchangeFixture.explanation})
    }
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let store = try Store(directory: root)
    _ = try await store.importQuestions([
        ExchangeQuestion(textbook: "界面测试", prompt: "Alpha 100%", options: ["a","b"], answer: 0, explanation: "解释一"),
        ExchangeQuestion(textbook: "界面测试", prompt: "另一题", options: ["a","b"], answer: 1, explanation: "解释二")
    ])
    let rows = try await store.browse(textbook: "私人 · 界面测试", search: "alpha")
    try verify(rows.count == 1 && rows[0].prompt == "Alpha 100%")
    try await store.recordAnswer(rows[0], choice: 0, elapsed: 12.5)
    let attempts = try await store.recentAttempts()
    try verify(attempts.first?.elapsed == 12.5)
    let literal = try await store.browse(textbook: "私人 · 界面测试", search: "%")
    try verify(literal.count == 1)
    try await store.saveAnnotation(rows[0].id, value: .init(favorite: true, mastered: true))
    let favorites = try await store.browse(textbook: "私人 · 界面测试", favorites: true)
    try verify(favorites.count == 1)
    let pending = try await store.browse(textbook: "私人 · 界面测试", favorites: true, pendingOnly: true)
    try verify(pending.isEmpty)
    let publicRows = try await store.browse(textbook: "人体解剖学 · 演示", chapter: "基础", difficulty: 1)
    try verify(publicRows.count == 1 && publicRows[0].kind == "单选" && publicRows[0].chapter == "基础")
    let mismatched = try await store.browse(textbook: "人体解剖学 · 演示", difficulty: 5)
    try verify(mismatched.isEmpty)
    var mixed = (1...52).map { index in
        ExchangeQuestion(textbook: "题型目录", prompt: "测试题目编号\(index)", options: ["甲","乙"], answer: 0, explanation: "解析")
    }
    mixed[51].kind = "判断"
    _ = try await store.importQuestions(mixed)
    let counts = try await store.questionKindCounts(textbook: "私人 · 题型目录", pendingOnly: false, search: "", chapter: "", difficulty: 0, topicID: "", excludedKinds: [], hideArchived: true)
    let judgments = try await store.browse(textbook: "私人 · 题型目录", kind: "判断")
    try verify(counts == ["单选":51, "判断":1] && judgments.count == 1 && judgments[0].kind == "判断")
    let samples = (0..<14).map { index in
        var item = ExchangeQuestion(textbook: "错题分布", prompt: "练习题\(index)", options: ["甲", "乙"], answer: 0, explanation: "解析")
        item.knowledge = index < 10 ? "考点甲" : (index < 12 ? "考点乙" : "考点丙")
        return item
    }
    _ = try await store.importQuestions(samples)
    let topics = try await store.topics(textbook: "私人 · 错题分布")
    let sectionTopics = topics.filter { $0.name == "考点乙" || $0.name == "考点丙" }
    let sectionRows = try await store.browse(textbook: "私人 · 错题分布", topicID: sectionTopics.map(\.id).joined(separator: ","))
    try verify(sectionRows.count == 4 && Set(sectionRows.map(\.knowledge)) == ["考点乙","考点丙"])
    let candidates = try await store.page(textbook: "私人 · 错题分布")
    for question in candidates { try await store.addMistake(question.id) }
    let paper = try await store.paper(textbook: "私人 · 错题分布", count: 6, mistakes: true)
    try verify(Set(paper.map(\.id)).count == 6)
    try verify(Dictionary(grouping: paper, by: \.knowledge).values.map(\.count).sorted() == [2,2,2])
    try verify(zip(paper, paper.dropFirst()).allSatisfy { $0.knowledge != $1.knowledge })
    print("PASS: bounded browsing, literal search, favorites/mastery filters, public metadata and difficulty")
}
