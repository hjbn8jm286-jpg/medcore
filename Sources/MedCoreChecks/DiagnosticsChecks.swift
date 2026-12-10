import Foundation
import MedCoreCore

/// 诊断报告检查（D4）。
///
/// 最重要的一条：报告里**不得出现任何用户内容**。
/// 这里故意写入醒目的敏感串，然后断言导出的文本里一个都找不到。
func diagnosticsChecks() async throws {
    let fm = FileManager.default
    let folder = fm.temporaryDirectory.appendingPathComponent("medcore-diag-\(UUID().uuidString)", isDirectory: true)
    defer { try? fm.removeItem(at: folder) }
    let store = try Store(directory: folder)

    // 敏感标记：题干、解析、笔记、收藏、知识点正文、账号邮箱。
    let secretPrompt = "SECRET_PROMPT_题干_9f3a"
    let secretNote = "SECRET_NOTE_私人备注_b71c"
    let secretKnowledge = "SECRET_KNOWLEDGE_知识点正文_d40e"
    let secretAccount = "secret-user@example.com"

    _ = try await store.importQuestions([
        ExchangeQuestion(textbook: "诊断检查", prompt: secretPrompt, options: ["SECRET_OPTION_1", "乙"], answer: 0, explanation: secretKnowledge)
    ])
    guard let question = try await store.page(textbook: "私人 · 诊断检查").first else { throw StoreError.invalidInput }
    try await store.answer(question, choice: 1)
    try await store.saveAnnotation(question.id, value: .init(note: secretNote, favorite: true))
    let point = KnowledgePoint(title: secretKnowledge, body: secretKnowledge, textbook: "私人 · 诊断检查", chapter: "一")
    try await store.saveKnowledge(point)
    _ = try await store.privateSyncOwnership(scope: secretAccount, claim: true)

    AppLog.event(.storageOpened)
    AppLog.event(.searchIndexBuilt)
    AppLog.failure(.requestFailed, correlationID: UUID())

    let report = try await store.diagnosticsReport(appVersion: "1.0.0", build: "200",
                                                   macOS: "26.7.3", locale: "zh-Hans", eventLimit: 20)
    let text = report.text
    try verify(!text.isEmpty)

    // 1. 任何用户内容都不得出现。
    for secret in [secretPrompt, secretNote, secretKnowledge, secretAccount, "SECRET_OPTION_1"] {
        try verify(!text.contains(secret))
    }
    // 2. 常见泄漏面：绝对路径、令牌、URL。
    try verify(!text.contains(folder.path))
    try verify(!text.contains("token"))
    try verify(!text.contains("http"))

    // 3. 计数正确。
    try verify(report.counts.privateQuestions == 1)
    try verify(report.counts.attempts == 1)
    try verify(report.counts.mistakes == 1)
    try verify(report.counts.favorites == 1)
    try verify(report.counts.notes == 1)
    try verify(report.counts.privateKnowledge == 1)

    // 4. 事件只含固定名与时间，且有条数上限。
    try verify(!report.recentEvents.isEmpty && report.recentEvents.count <= 20)
    let allowed = Set(AppLog.Event.allCases.map(\.rawValue))
    for line in report.recentEvents {
        let name = line.split(separator: " ").last.map(String.init) ?? ""
        try verify(allowed.contains(name))
    }

    // 5. 环缓冲有界：连续写 500 次后只保留上限内。
    for _ in 0..<500 { AppLog.event(.syncCompleted) }
    try verify(AppLog.recentEvents(limit: 1_000).count <= 200)
    AppLog.clearRecentEvents()
    try verify(AppLog.recentEvents().isEmpty)

    print("PASS: diagnostics (no user content, no paths/tokens, counts accurate, event ring bounded)")
}
