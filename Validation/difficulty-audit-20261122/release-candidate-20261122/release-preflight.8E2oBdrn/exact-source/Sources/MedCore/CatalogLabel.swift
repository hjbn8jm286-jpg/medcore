import SwiftUI
import MedCoreCore

enum LocalAssets {
    static func read<T: Decodable>(_ name: String, as type: T.Type) -> T? {
        guard let url = Bundle.main.url(forResource: name, withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }
}
enum CatalogLanguage {
    static let english = LocalAssets.read("CatalogEnglish", as: [String:String].self) ?? [:]
    private final class BundleCache: @unchecked Sendable {
        private let lock = NSLock()
        private var bundles: [String: Bundle] = [:]
        func bundle(for code: String) -> Bundle? {
            lock.lock()
            if let existing = bundles[code] { lock.unlock(); return existing }
            lock.unlock()
            let found = Bundle.main.path(forResource: code, ofType: "lproj").flatMap(Bundle.init(path:))
            lock.lock()
            defer { lock.unlock() }
            if let existing = bundles[code] { return existing }
            if let found { bundles[code] = found }
            return found
        }
    }
    private static let cache = BundleCache()
    static func current(_ key: String, _ args: CVarArg...) -> String {
        let code = UserDefaults.standard.string(forKey: StudyLanguage.preference) ?? "zh-Hans"
        let template = format(key, code)
        return args.isEmpty ? template : String(format: template, locale: Locale(identifier: code), arguments: args)
    }
    static func format(_ key: String, _ code: String) -> String {
        cache.bundle(for: code)?.localizedString(forKey: key, value: key, table: nil) ?? key
    }
    static func catalogEntry(_ key: String, _ code: String) -> String? {
        guard let bundle = cache.bundle(for: code) else { return nil }
        let missing = "__medcore_missing_catalog_entry__"
        let value = bundle.localizedString(forKey: key, value: missing, table: "TextbookCatalog")
        return value == missing ? nil : value
    }
    static func title(_ text: String, _ code: String) -> String {
        if let entry = catalogEntry(text, code) { return entry }
        let localized = format(text, code)
        if localized != text { return localized }
        if code == "zh-Hant" { return text.applyingTransform(StringTransform("Hans-Hant"), reverse: false) ?? text }
        if StudyLanguage.reviewedOnly.contains(code) { return title(text, "en") }
        guard code == "en" else { return text }
        if let title = english[text] { return title }
        if let path = Bundle.main.path(forResource: "en", ofType: "lproj"), let bundle = Bundle(path: path) {
            let value = bundle.localizedString(forKey: text, value: text, table: nil)
            if value != text { return value }
        }
        if text.hasPrefix("第"), let space = text.firstIndex(of: " "), let unit = text[..<space].last, "章节".contains(unit) {
            let formatter = NumberFormatter(); formatter.locale = Locale(identifier: "zh_CN"); formatter.numberStyle = .spellOut
            if let n = formatter.number(from: String(text[..<space].dropFirst().dropLast())) {
                return (unit == "章" ? "Chapter " : "Section ") + n.stringValue + " · " + title(String(text[text.index(after: space)...]), code)
            }
        }
        return text
    }
}
struct CatalogLabel: View {
    let source: String
    init(_ value: String) { source = value }
    @AppStorage(StudyLanguage.preference) private var language = "zh-Hans"
    var body: some View {
        if let entry = CatalogLanguage.catalogEntry(source, language) { Text(verbatim: entry) }
        else if StudyLanguage.fixed.contains(language) || StudyLanguage.reviewedOnly.contains(language) || CatalogLanguage.format(source, language) != source { Text(verbatim: CatalogLanguage.title(source, language)) }
        else { Text(verbatim: source) }
    }
}

private struct MedicalGlossary: Decodable { let reference: URL; let terms: [String:String] }
private struct ReviewedItem: Decodable {
    let prompt, explanation: String
    let options, translation: [String]
    let references: [URL]
}
enum QuestionLanguage {
    private static let glossary = LocalAssets.read("MedicalTerms", as: [String:MedicalGlossary].self) ?? [:]
    private static let entries = LocalAssets.read("QuestionTranslations", as: [String:[ReviewedItem]].self)?.mapValues { Dictionary(grouping: $0, by: \.prompt) } ?? [:]
    static func display(_ source: String, question: Question, language: String) -> String {
        if let reviewed = ReviewedQuizLocalizations.display(source, question: question, language: language) { return reviewed }
        if let edited = CuratedTCMTranslation.display(source, question: question, language: language) { return edited }
        if let edition = question.translations?[language], edition.options.count == question.options.count,
           !edition.references.isEmpty, edition.references.allSatisfy({ $0.scheme == "https" }),
           edition.sourceDigest == LocalizedQuestion.digest(prompt:question.prompt,options:question.options,explanation:question.explanation,answerText:question.answerText) {
            let text: String?
            if source == question.prompt { text = edition.prompt }
            else if let index = question.options.firstIndex(of:source) { text = edition.options[index] }
            else if source == question.explanation { text = edition.explanation }
            else if source == question.answerText { text = edition.answerText }
            else { text = nil }
            if let text, !text.isEmpty, (glossary[language]?.terms ?? [:]).allSatisfy({ term, locked in
                term.count < 2 || !source.contains(term) || text.localizedCaseInsensitiveContains(locked)
            }) { return text }
        }
        if language == "zh-Hant" { return CatalogLanguage.title(source, language) }
        guard let entry = entries[language]?[question.prompt]?.first(where: { $0.options == question.options && $0.explanation == question.explanation }),
              entry.translation.count == entry.options.count + 2, !entry.references.isEmpty else { return source }
        let original = [entry.prompt] + entry.options + [entry.explanation]
        guard let i = original.firstIndex(of: source) else { return source }
        let value = entry.translation[i]
        for (term, locked) in glossary[language]?.terms ?? [:] where source.contains(term) {
            // The single character 膈 also occurs within 膈神经 (phrenic nerve).
            if term.count > 1 && !value.localizedCaseInsensitiveContains(locked) { return source }
        }
        return value
    }
}
struct QuestionTranslation<Content: View>: View {
    let question: Question
    let source: String
    @ViewBuilder var content: (String) -> Content
    @AppStorage(StudyLanguage.preference) private var language = "zh-Hans"
    @Environment(\.questionContentTranslationEnabled) private var translationEnabled
    var body: some View {
        QuestionContentTranslationView(question: question, source: source, language: language, enabled: translationEnabled, content: content)
    }
}
