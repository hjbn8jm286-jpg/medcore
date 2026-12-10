import CryptoKit
import CSQLite
import Foundation
import MedCoreCore

/// 相似题识别检查（B3）。
///
/// 纯函数部分锁定归一化与阈值行为；集成部分造一个含近重复题的合成包，
/// 验证"索引召回 → Jaccard 精排"能找到改写题、且不误报无关题。
func similarQuestionChecks() async throws {
    // 1. 归一化：去空白、标点、数字，折叠全半角与大小写。
    try verify(SimilarQuestionFinder.normalize("膝关节由（股骨）下端构成 2") == "膝关节由股骨下端构成")
    try verify(SimilarQuestionFinder.normalize("ＡＢＣ　关节") == "abc关节")

    // 2. 相似度语义。
    let base = "膝关节由股骨下端与胫骨上端构成，属于滑车关节"
    let punctuated = "膝关节由股骨下端、胫骨上端构成，是滑车关节"
    let reordered = "构成滑车关节的膝关节，由股骨下端与胫骨上端组成"
    let unrelated = "呼吸系统包括鼻、咽、喉、气管、支气管和肺"
    let nearScore = SimilarQuestionFinder.similarity(base, punctuated)
    let reorderScore = SimilarQuestionFinder.similarity(base, reordered)
    let unrelatedScore = SimilarQuestionFinder.similarity(base, unrelated)
    try verify(nearScore > 0.8)
    try verify(reorderScore < 0.5 && reorderScore > 0.2 && reorderScore < nearScore)
    try verify(unrelatedScore < 0.15)
    // 阈值必须把"标点/虚词改写"判为重复、把"语序重排"排除在自动去重之外。
    try verify(nearScore >= SimilarQuestionFinder.defaultThreshold)
    try verify(reorderScore < SimilarQuestionFinder.defaultThreshold)
    try verify(SimilarQuestionFinder.isSimilar(base, punctuated))
    try verify(!SimilarQuestionFinder.isSimilar(base, unrelated))

    // 3. 空输入不得判为重复。
    try verify(SimilarQuestionFinder.similarity("", "") == 0)
    try verify(SimilarQuestionFinder.similarity("", base) == 0)

    // 4. 候选召回表达式可编译，且短题干返回 nil（交给调用方放弃）。
    let expression = SimilarQuestionFinder.candidateExpression(base)
    try verify(expression != nil && expression!.contains(" OR "))
    try verify(SimilarQuestionFinder.candidateExpression("骨") == nil)

    // 5. 集成：合成包 + 全文索引 → 找到近重复、排除无关、按相似度降序。
    let fm = FileManager.default
    let folder = fm.temporaryDirectory.appendingPathComponent("medcore-similar-\(UUID().uuidString)", isDirectory: true)
    defer { try? fm.removeItem(at: folder) }
    let store = try Store(directory: folder)
    let textbook = "合成相似 · 索引"
    let prompts = [base, punctuated, "肩关节由肱骨头与肩胛骨关节盂构成，运动灵活", unrelated]
    let filename = SHA256.hash(data: Data(textbook.utf8)).map { String(format: "%02x", $0) }.joined() + ".sqlite"

    var package: OpaquePointer?
    guard sqlite3_open(folder.appendingPathComponent(filename).path, &package) == SQLITE_OK, let package else {
        throw CocoaError(.fileWriteUnknown)
    }
    defer { sqlite3_close(package) }
    guard sqlite3_exec(package, "CREATE TABLE questions(id INTEGER PRIMARY KEY, textbook TEXT NOT NULL, prompt TEXT NOT NULL, options TEXT NOT NULL, answer INTEGER NOT NULL, explanation TEXT NOT NULL, chapter TEXT NOT NULL DEFAULT '基础', knowledge TEXT NOT NULL DEFAULT '基础概念', kind TEXT NOT NULL DEFAULT '单选', difficulty INTEGER NOT NULL DEFAULT 1, stem_hash TEXT NOT NULL UNIQUE);", nil, nil, nil) == SQLITE_OK else {
        throw CocoaError(.fileReadCorruptFile)
    }
    for (index, prompt) in prompts.enumerated() {
        let hash = SHA256.hash(data: Data(prompt.utf8)).map { String(format: "%02x", $0) }.joined()
        let sql = "INSERT INTO questions VALUES(\(index + 1),'\(textbook)','\(prompt)','[\"对\",\"错\"]',0,'合成解析','第一章','膝关节','单选',1,'\(hash)')"
        guard sqlite3_exec(package, sql, nil, nil, nil) == SQLITE_OK else { throw CocoaError(.fileWriteUnknown) }
    }
    var main: OpaquePointer?
    guard sqlite3_open(folder.appendingPathComponent("private-v2.sqlite").path, &main) == SQLITE_OK, let main else {
        throw CocoaError(.fileWriteUnknown)
    }
    defer { sqlite3_close(main) }
    guard sqlite3_exec(main, "INSERT OR IGNORE INTO packages(name,filename) VALUES('\(textbook)','\(filename)')", nil, nil, nil) == SQLITE_OK else {
        throw CocoaError(.fileWriteUnknown)
    }

    _ = try await store.browse(textbook: textbook)
    var status = try await store.searchIndexStatus()
    var waited = 0
    while !status.ready, waited < 200 {
        try await Task.sleep(for: .milliseconds(100))
        status = try await store.searchIndexStatus()
        waited += 1
    }
    try verify(status.ready)

    let hits = try await store.findSimilarQuestions(prompt: base, limit: 5, threshold: 0.6)
    try verify(!hits.isEmpty)
    // 题库里存着 base 本身：完全相同应当以 1.0 排在最前（查重的正向用例）。
    try verify(hits[0].prompt == base && hits[0].similarity > 0.99)
    // 标点/虚词改写应被识别，且达到默认去重阈值。
    guard let near = hits.first(where: { $0.prompt == punctuated }) else {
        throw NSError(domain: "SimilarQuestionCheck", code: 1, userInfo: [NSLocalizedDescriptionKey: "近重复题未被召回"])
    }
    try verify(near.similarity >= SimilarQuestionFinder.defaultThreshold)
    try verify(hits.allSatisfy { $0.prompt != unrelated })
    try verify(hits[0].similarity >= hits.last!.similarity)

    // 6. 投稿入口的相似题预检：改写题被拦、无关题放行。
    let privateTextbook = "投稿预检"
    _ = try await store.importQuestions([
        ExchangeQuestion(textbook: privateTextbook, prompt: punctuated, options: ["对", "错"], answer: 0, explanation: "解析"),
        ExchangeQuestion(textbook: privateTextbook, prompt: "中药学中四气指寒热温凉四种药性", options: ["对", "错"], answer: 0, explanation: "解析")
    ])
    let privateRows = try await store.page(textbook: "私人 · " + privateTextbook)
    try verify(privateRows.count == 2)
    guard let duplicate = privateRows.first(where: { $0.prompt == punctuated }),
          let unrelatedQuestion = privateRows.first(where: { $0.prompt.hasPrefix("中药学") }) else {
        throw NSError(domain: "SimilarQuestionCheck", code: 2, userInfo: [NSLocalizedDescriptionKey: "私有题导入失败"])
    }
    var blocked = false
    do { _ = try await store.prepareContribution(duplicate, source: "本人原创", rightsConfirmed: true) }
    catch { blocked = true }
    try verify(blocked)
    let draft = try await store.prepareContribution(unrelatedQuestion, source: "本人原创", rightsConfirmed: true)
    try verify(!draft.isEmpty)

    print(String(format: "PASS: similar questions (normalization, exact 1.00 / paraphrase %.2f / reorder %.2f / unrelated %.2f, index recall + Levenshtein)",
                 nearScore, reorderScore, unrelatedScore))
}
