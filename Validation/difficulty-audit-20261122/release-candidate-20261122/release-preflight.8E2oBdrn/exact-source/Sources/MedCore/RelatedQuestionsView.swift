import SwiftUI
import NaturalLanguage
import MedCoreCore

struct RelatedQuestionsView: View {
    let store: Store
    let point: KnowledgePoint
    let books: [String]
    let resources: [InstalledResource]
    let open: (Question) -> Void
    let unlink: (String) -> Void
    @State private var linked = [(String, Question?)]()
    @State private var matches = [Question]()
    @State private var busy = true
    @State private var error = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment:.leading) {
            HStack { Text("关联题目").font(.title2.bold()); Spacer(); Button("关闭") { dismiss() } }
            Text(verbatim: point.title).foregroundStyle(.secondary)
            if busy { ProgressView() }
            List {
                if !linked.isEmpty {
                    Section("已绑定") {
                        ForEach(linked, id: \.0) { ref, q in
                            HStack {
                                if let q { row(q) } else { Text("对应题库尚未安装") }
                                Spacer()
                                if !point.isPublic {
                                    Button("解除关联") { unlink(ref); linked.removeAll { $0.0 == ref } }
                                }
                            }
                        }
                    }
                }
                if !matches.isEmpty { Section(point.textbook.isEmpty ? "相关题目" : "同教材的相关题目") { ForEach(matches) { q in row(q) } } }
                if !busy && linked.isEmpty && matches.isEmpty { Text("已安装题库中暂无匹配题目") }
            }
            if !error.isEmpty { Text(verbatim:error).foregroundStyle(.secondary) }
        }.padding(18).frame(minWidth:520,minHeight:400)
        .task { await load() }
    }
    private func row(_ q: Question) -> some View {
        Button { dismiss(); open(q) } label: {
            VStack(alignment:.leading,spacing:3) {
                Text(verbatim:q.prompt).lineLimit(2)
                let resource = resources.first { $0.displayTitle == q.textbook }
                Text(verbatim:[resource?.subjectTitle ?? q.textbook,ChapterDirectory.practiceLabel(q.chapter, edition: resource?.textbookID)].filter { !$0.isEmpty }.joined(separator:" · ")).font(.caption).foregroundStyle(.secondary)
            }.frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle())
        }.buttonStyle(HoverButtonStyle())
    }
    private func load() async {
        defer { busy = false }
        do {
            var seen = Set<String>()
            for ref in point.questionReferences where seen.insert(ref).inserted {
                let q = try await store.resolveQuestion(ref)
                linked.append((ref,q))
                if let q { seen.insert(q.id) }
            }
            let origin = resources.first { $0.displayTitle == point.textbook }
            let subject = origin?.subjectTitle ?? point.textbook.replacingOccurrences(of:"私人 · ",with:"")
            let selectedEdition = point.editionID.flatMap { id in ApprovedTextbook.books[subject]?.first { $0.editionID == id } }
            let sources: Set<String>
            if subject.isEmpty {
                sources = Set(books)
            } else {
                let packages = resources.filter { pack in
                    guard pack.subjectTitle == subject, pack.fileAvailable, pack.questionCount > 0 else { return false }
                    if point.editionID != nil { return selectedEdition.map { editionMatches(pack, $0) } ?? false }
                    return origin == nil || pack.textbookID == origin?.textbookID
                }.map(\.displayTitle)
                let names = [subject, "私人 · " + subject, subject + " · 演示"]
                sources = Set(packages + books.filter { point.editionID == nil && names.contains($0) })
            }
            let skip = Set(["概述","作用","关于","简述","特点","主要","组成","总结","哪些","下列","包括","知识点","复习笔记","笔记","复习"])
            func terms(from text: String) -> [String] {
                let tokenizer = NLTokenizer(unit: .word); tokenizer.string = text
                let words = tokenizer.tokens(for: text.startIndex..<text.endIndex).map { String(text[$0]) }
                var seen = Set<String>()
                return ([text] + MedicalSearch.highlights(text, context: subject) + words).filter {
                    (2...60).contains($0.count) && !skip.contains($0) && text.localizedStandardContains($0) && seen.insert($0).inserted
                }
            }
            let titleTerms = terms(from: point.title.trimmingCharacters(in: .whitespacesAndNewlines))
            let bodyTerms = terms(from: String(point.body.prefix(240))).filter { !titleTerms.contains($0) }
            let terms = Array(titleTerms.prefix(4)) + Array(bodyTerms.prefix(4))
            var ranked = [String:(Question,Int)]()
            for source in sources.sorted() {
                for term in terms {
                    try Task.checkCancellation()
                    for q in try await store.browse(textbook:source,search:term,hideArchived:true) where !seen.contains(q.id) {
                        let fields = [q.knowledge,q.prompt,q.explanation]
                        let termScore = zip(fields,[6,4,1]).reduce(0) { sum, pair in sum + (pair.0.localizedStandardContains(term) ? pair.1 : 0) }
                        if termScore > 0 {
                            let chapterBonus = !q.chapter.isEmpty && point.chapter.contains(q.chapter) ? 2 : 0
                            ranked[q.id] = (q,(ranked[q.id]?.1 ?? 0) + termScore * (titleTerms.contains(term) ? 2 : 1) + chapterBonus)
                        }
                    }
                }
            }
            matches = ranked.values.sorted { $0.1 == $1.1 ? $0.0.id < $1.0.id : $0.1 > $1.1 }.prefix(40).map(\.0)
        } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
    }
}
