#if DEBUG
import AppKit
import SwiftUI
import MedCoreCore

/// Actual multi-choice practice before/after mounting; English is component-only,
/// not a claim that the complete exam view was exercised.
@MainActor func checkContentExplanations() async throws {
    struct Fixture: Decodable { let questions: [Question] }
    struct Failure: Error { let name: String }
    func require(_ value: Bool, _ name: String) throws { if !value { throw Failure(name: name) } }
    let fixture = try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: ContentTranslationCache.defaultRoot.deletingLastPathComponent().appendingPathComponent("MedCoreContentAdaptationInputs/questions38.json")))
    guard let question = fixture.questions.first(where: { $0.kind == "多选" && !$0.explanation.isEmpty }) else { throw Failure(name: "actual multi-choice fixture unavailable") }
    let fingerprint = VerifiedTextbookLinks.fingerprint(question)
    let options = question.options, indices = question.answerIndices, answer = question.answer
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("medcore-explanation-check-" + UUID().uuidString)
    let suite = "MedCore.ExplanationCheck." + UUID().uuidString
    guard let defaults = UserDefaults(suiteName: suite) else { throw Failure(name: "isolated defaults") }
    defaults.set(false, forKey: RubricReview.enabledKey)
    defaults.set("zh-Hant", forKey: StudyLanguage.preference)
    defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: root) }
    let store = try Store(directory: root)
    let beforeCount = try await store.personalSummary().attempts
    func practice(_ result: Bool?, translated: Bool) -> AnyView {
        AnyView(MixedQuestionPractice(glossary: [:], question: question, store: store, result: result,
            completed: { _ in }, selected: .constant([]), busy: .constant(false), written: .constant(""))
            .environment(\.questionContentTranslationEnabled, translated)
            .defaultAppStorage(defaults).padding(12))
    }
    let host = NSHostingView(rootView: practice(nil, translated: true))
    host.sizingOptions = []
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 1500), styleMask: [.titled], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false; window.contentView = host
    defer { window.contentView = nil; window.close() }
    host.frame = NSRect(x: 0, y: 0, width: 900, height: 1500)
    func strings(_ node: NSView) -> [String] { (node as? NSTextView).map { [$0.string] } ?? node.subviews.flatMap(strings) }
    func settle(_ expected: String) async throws {
        for _ in 0..<30 {
            host.layoutSubtreeIfNeeded()
            if strings(host).contains(expected) { return }
            try await Task.sleep(for: .milliseconds(100))
        }
        throw Failure(name: "actual mounted explanation text missing")
    }
    host.layoutSubtreeIfNeeded()
    try await Task.sleep(for: .milliseconds(200))
    let hant = QuestionLanguage.display(question.explanation, question: question, language: "zh-Hant")
    try require(!strings(host).contains(question.explanation) && !strings(host).contains(hant), "no explanation before result")
    host.rootView = practice(true, translated: true)
    try await settle(hant)
    host.rootView = practice(true, translated: false)
    try await settle(question.explanation)
    try require(VerifiedTextbookLinks.fingerprint(question) == fingerprint && question.options == options && question.answerIndices == indices && question.answer == answer, "source/keys/options unchanged")
    try require(try await store.personalSummary().attempts == beforeCount, "mounting does not record a submission")
    // Exact actual approved Q5 explanation, cache-only expected value: never invoke
    // a missing model or a live provider to manufacture a passing test.
    let q5 = try BundledUrinaryQuestions.all()[4]
    try require(ContentTranslationCache.shared.cachedFieldCount(texts: [q5.explanation], target: "en") == 1, "English Q5 explanation must already be cached")
    let expected = try await ContentTranslationCache.shared.translate(texts: [q5.explanation], target: "en")[0]
    defaults.set("en", forKey: StudyLanguage.preference)
    host.rootView = AnyView(QuestionContentTranslationView(question: q5, source: q5.explanation, language: "en", enabled: true) {
        SelectableQuestionText(source: $0, query: "", context: q5.textbook, explanation: true)
    }.defaultAppStorage(defaults))
    try await settle(QuestionLanguage.display(q5.explanation, question: q5, language: "en") == q5.explanation ? expected : QuestionLanguage.display(q5.explanation, question: q5, language: "en"))
    host.rootView = AnyView(QuestionContentTranslationView(question: q5, source: q5.explanation, language: "en", enabled: false) {
        SelectableQuestionText(source: $0, query: "", context: q5.textbook, explanation: true)
    }.defaultAppStorage(defaults))
    try await settle(q5.explanation)
    try require(!window.isVisible, "never shown or focused")
    print("Explanation native checks: actual multi-choice before/after, Hant/original, immutable keys/order; actual Q5 English/original component cache-only. Full exam UI not asserted; no submission or credential access.")
}
#endif
