import Foundation
import NaturalLanguage

/// Entries contain only excerpts from installed public knowledge packages.
public actor PublicGlossary {
    public static let shared = PublicGlossary()
    private var cached: [UUID:(Int,[String:String])] = [:]
    static func index(_ points: [KnowledgePoint], into entries: inout [String:String]) {
        let tokenizer = NLTokenizer(unit: .word)
        tokenizer.setLanguage(.simplifiedChinese)
        for point in points where point.isPublic {
            for fragment in point.body.components(separatedBy: CharacterSet(charactersIn: "。；！？\n")) {
                let sentence = fragment.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !sentence.isEmpty else { continue }
                tokenizer.string = sentence
                var terms = MedicalSearch.glossaryWords.filter { sentence.contains($0) }
                if sentence.contains(point.title) { terms.append(point.title) }
                tokenizer.enumerateTokens(in: sentence.startIndex..<sentence.endIndex) { range, _ in
                    let word = String(sentence[range])
                    if word.count >= 2 && !["包括","位于","之间","通过","主要","组成","称为","可以","作用","部分"].contains(word) { terms.append(word) }
                    return true
                }
                for term in terms where term.count <= 40 {
                    if let old = entries[term], (old.hasPrefix(term) ? 0 : 1, old.count) <= (sentence.hasPrefix(term) ? 0 : 1, sentence.count) { continue }
                    entries[term] = sentence
                }
            }
        }
    }
    public func matches(_ question: Question, store: Store) async throws -> [String:String] {
        let packs = try await store.installedResources()
        let subject = packs.first { $0.displayTitle == question.textbook }?.subjectTitle ?? question.textbook.replacingOccurrences(of:"私人 · ",with:"")
        let text = question.prompt + "\n" + question.explanation
        var matches: [String:String] = [:]
        for pack in packs.filter({ $0.subjectTitle == subject && $0.knowledgeCount > 0 && $0.fileAvailable }).sorted(by:{ ($0.displayTitle == question.textbook ? 0 : 1) < ($1.displayTitle == question.textbook ? 0 : 1) }) {
            if cached[pack.id]?.0 != pack.version {
                var index: [String:String] = [:], cursor = ""
                while true {
                    try Task.checkCancellation()
                    let page = try await store.publicKnowledge(textbook:pack.displayTitle, after:cursor)
                    Self.index(page, into:&index)
                    guard page.count == 50, let last = page.last else { break }
                    cursor = last.id
                }
                cached[pack.id] = (pack.version,index)
            }
            for (term, sentence) in cached[pack.id]?.1 ?? [:] where matches[term] == nil && text.contains(term) { matches[term] = sentence }
        }
        return matches
    }
}
