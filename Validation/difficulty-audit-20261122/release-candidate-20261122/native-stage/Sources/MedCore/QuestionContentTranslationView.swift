import SwiftUI
import MedCoreCore

private struct QuestionContentTranslationEnabledKey: EnvironmentKey {
    static let defaultValue = false
}
extension EnvironmentValues {
    var questionContentTranslationEnabled: Bool {
        get { self[QuestionContentTranslationEnabledKey.self] }
        set { self[QuestionContentTranslationEnabledKey.self] = newValue }
    }
}

/// Deliberately separate from answer buttons: toggling must never submit an answer.
struct QuestionContentTranslationControls: View {
    @Binding var showTranslation: Bool
    @AppStorage(StudyLanguage.preference) private var language = "zh-Hans"
    var body: some View {
        HStack(spacing: 8) {
            Button(InterfaceLanguage.text(showTranslation ? "显示原文" : "显示译文", language)) { showTranslation.toggle() }
                .buttonStyle(PointerButtonStyle(.borderless))
            if showTranslation {
                Text(InterfaceLanguage.text(StudyLanguage.reviewedOnly.contains(language) ? "只显示已核验译文" : language == "zh-Hant" ? "繁简字形转换" : language == "zh-Hans" ? "当前语言显示原文" : "机器译文，仅供参考", language))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }.onChange(of: language, initial: true) { showTranslation = language != "zh-Hans" }
    }
}

/// This receives only the currently visible field, never unseen answers/explanations.
struct QuestionContentTranslationView<Content: View>: View {
    let question: Question
    let source: String
    let language: String
    let enabled: Bool
    @ViewBuilder var content: (String) -> Content
    @State private var result: String?
    @State private var resultKey = ""
    @State private var statusKey = ""
    @State private var diagnostic:String?
    private var reviewed: String { QuestionLanguage.display(source, question: question, language: language) }
    private var requestKey: String { question.id + "\u{1e}" + language + "\u{1e}" + String(enabled) + "\u{1e}" + source + "\u{1e}" + reviewed }
    private var needsMachine: Bool { enabled && language != "zh-Hans" && language != "zh-Hant" && !StudyLanguage.reviewedOnly.contains(language) && reviewed == source && !source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            content(!enabled ? source : resultKey == requestKey ? (result ?? reviewed) : reviewed)
            if enabled && needsMachine && resultKey == requestKey && !statusKey.isEmpty {
                Text(verbatim:diagnostic.map{InterfaceLanguage.format("翻译未完成：%@",language,$0)} ?? InterfaceLanguage.text(statusKey, language)).font(.caption2).foregroundStyle(.secondary)
            } else if enabled && language != "zh-Hans" && language != "zh-Hant" && reviewed != source {
                Text(CuratedTCMTranslation.display(source, question: question, language: language) != nil ? CuratedTCMTranslation.provenance : InterfaceLanguage.text("已审校译文", language)).font(.caption2).foregroundStyle(.secondary)
            } else if enabled && StudyLanguage.reviewedOnly.contains(language) && !source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text(verbatim: InterfaceLanguage.text(StudyLanguage.unavailableReviewedContentKey, language)).font(.caption2).foregroundStyle(.secondary)
            }
        }
        .task(id: requestKey) {
            let key = requestKey
            result = nil; resultKey = key; statusKey = "";diagnostic=nil
            guard needsMachine else { return }
            statusKey = "正在本机翻译…"
            do {
                let translated = try await QuestionVisibleFieldTranslation.run(source: source, language: language) { texts, target in
                    try await ContentTranslationCache.shared.translate(texts: texts, target: target, source: "zh-Hans")
                }
                try Task.checkCancellation()
                guard resultKey == key else { return }
                result = translated; statusKey = ""
            } catch is CancellationError { }
            catch {
                guard !Task.isCancelled, resultKey == key else { return }
                result = nil
                statusKey = (error as? OnDeviceContentTranslation.Failure)?.uiKey ?? "当前语言显示原文"
                diagnostic=(error as? OnDeviceContentTranslation.Failure)?.diagnostic
            }
        }
    }
}

/// Injection seam checks the exact visible field and preserves failure/cancellation.
enum QuestionVisibleFieldTranslation {
    enum Failure: Error { case malformedResult }
    @MainActor static func run(source: String, language: String,
        translator: ([String], String) async throws -> [String]) async throws -> String {
        try Task.checkCancellation()
        let values = try await translator([source], language)
        try Task.checkCancellation()
        guard values.count == 1, let value = values.first, !value.isEmpty else { throw Failure.malformedResult }
        return value
    }
}

@MainActor func checkQuestionVisibleFieldTranslation() async throws {
    enum Failure: Error { case failed(String), unavailable }
    func require(_ value: Bool, _ key: String) throws { if !value { throw Failure.failed(key) } }
    var calls = 0
    let visible = "SYNTHETIC_VISIBLE_OPTION"
    let result = try await QuestionVisibleFieldTranslation.run(source: visible, language: "de") { texts, language in
        calls += 1
        try require(texts == [visible] && language == "de", "only visible field, exact target")
        try require(!texts.joined().contains("HIDDEN_ANSWER"), "no hidden answer supplied")
        return ["SYNTHETIC_TRANSLATED_OPTION"]
    }
    try require(result == "SYNTHETIC_TRANSLATED_OPTION" && calls == 1, "one request/order")
    do {
        _ = try await QuestionVisibleFieldTranslation.run(source: visible, language: "fr") { _,_ in throw Failure.unavailable }
        throw Failure.failed("unavailable must propagate")
    } catch Failure.unavailable { }
    do {
        _ = try await QuestionVisibleFieldTranslation.run(source: visible, language: "fr") { _,_ in ["one", "extra"] }
        throw Failure.failed("extra output rejected")
    } catch QuestionVisibleFieldTranslation.Failure.malformedResult { }
    let cancelled = Task { @MainActor in
        while !Task.isCancelled { await Task.yield() }
        return try await QuestionVisibleFieldTranslation.run(source: visible, language: "en") { _,_ in
            calls += 1; return ["must not run"]
        }
    }
    cancelled.cancel()
    do { _ = try await cancelled.value; throw Failure.failed("cancelled request") }
    catch is CancellationError { }
    try require(calls == 1, "cancel before translator/no send")
    var suspended: CheckedContinuation<[String], Never>?
    var staleResultDelivered = false
    let inFlight = Task { @MainActor in
        let value = try await QuestionVisibleFieldTranslation.run(source: visible, language: "fr") { _,_ in
            await withCheckedContinuation { suspended = $0 }
        }
        staleResultDelivered = true
        return value
    }
    while suspended == nil { await Task.yield() }
    // Simulate changing language while a non-cooperative translator is still working.
    inFlight.cancel()
    suspended?.resume(returning: ["OLD_LANGUAGE_RESULT"])
    suspended = nil
    do { _ = try await inFlight.value; throw Failure.failed("in-flight cancellation") }
    catch is CancellationError { }
    try require(!staleResultDelivered, "late translator result must not escape cancellation")
    print("Question translation: visible-field injection, target/order, unavailable, malformed output and cancellation pass; synthetic only")
}
