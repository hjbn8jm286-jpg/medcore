import SwiftUI
import MedCoreCore

struct CatalogLabel: View {
    let source: String
    init(_ value: String) { source = value }
    @AppStorage(StudyLanguage.preference) private var language = "zh-Hans"
    var body: some View {
        if let entry = CatalogLanguage.catalogEntry(source, language) { Text(verbatim: entry) }
        else if StudyLanguage.fixed.contains(language) || CatalogLanguage.format(source, language) != source { Text(verbatim: CatalogLanguage.title(source, language)) }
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
