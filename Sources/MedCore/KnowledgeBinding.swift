import SwiftUI
import MedCoreCore
import NaturalLanguage

struct KnowledgeBinding: View {
    @AppStorage(RubricReview.enabledKey) private var smartEnabled = true
    @Binding var point: KnowledgePoint
    let store: Store
    @State private var identifying = false
    private var editionID: String { point.editionID ?? "" }
    @State private var suggestions = [Match]()
    @State private var searched = false
    @State private var ai = false
    struct Match: Hashable, Sendable {
        let subject, path, edition, label: String
        let score: Int
    }
    nonisolated static func matches(title: String, body: String, subject: String, edition: String) -> [Match] {
        let subjects = subject.isEmpty ? SubjectResourcePlan.builtIn.map(\.title) : [subject]
        func clean(_ text: String) -> String {
            text.replacingOccurrences(of: #"^第[一二三四五六七八九十百零〇0-9]+[章节篇编]\s*"#, with: "", options: .regularExpression)
        }
        let tokenizer = NLTokenizer(unit: .word)
        tokenizer.string = title
        let titleWords = Set(tokenizer.tokens(for: title.startIndex..<title.endIndex).map { String(title[$0]) }.filter {
            $0.count >= 2 && !["关于","简述","特点","知识点","作用","概述","组成","结构","功能","生理","主要"].contains($0)
        })
        var found = [Match]()
        for name in subjects {
            for version in ApprovedTextbook.books[name] ?? [] where edition.isEmpty || version.editionID == edition {
                for chapter in version.chapters {
                    for section in [""] + chapter.sections {
                        let term = clean(section.isEmpty ? chapter.title : section)
                        guard term.count >= 2, !["概述","绪论","总论","其他","概论","概况"].contains(term) else { continue }
                        var score = title.contains(term) ? 20 + min(12,term.count) : body.contains(term) ? min(12,term.count) : 0
                        if score == 0 {
                            let overlap = titleWords.filter { term.contains($0) }
                            if !overlap.isEmpty { score = overlap.reduce(0) { $0 + min(6, $1.count) } }
                        }
                        if name == "中医基础理论", term == "外感病因",
                           ["六淫","风邪","寒邪","暑邪","湿邪","燥邪","火邪"].contains(where: { title.contains($0) || body.contains($0) }) { score += 32 }
                        if score > 0 { found.append(Match(subject:name, path:[chapter.title,section].filter { !$0.isEmpty }.joined(separator:" / "),edition:version.editionID,label:version.editionLabel,score:score)) }
                    }
                }
            }
        }
        return Array(found.sorted { $0.score != $1.score ? $0.score > $1.score : ($0.subject,$0.path,$0.edition) < ($1.subject,$1.path,$1.edition) }.prefix(12))
    }
    private func recognize() async {
        guard !identifying else { return }
        identifying = true; defer { identifying = false }
        let input = point
        let title = input.title, body = input.body, subject = input.textbook, edition = input.editionID ?? ""
        var results = await Task.detached(priority: .userInitiated) {
            Self.matches(title: title, body: body, subject: subject, edition: edition)
        }.value
        if !title.trimmingCharacters(in: .whitespaces).isEmpty,
           let resources = try? await store.installedResources() {
            for pack in resources where pack.fileAvailable && pack.knowledgeCount > 0 && (subject.isEmpty || pack.subjectTitle == subject) {
                guard let version = ApprovedTextbook.books[pack.subjectTitle]?.first(where: { editionMatches(pack,$0) }),
                      edition.isEmpty || version.editionID == edition,
                      let hits = try? await store.publicKnowledge(textbook: pack.displayTitle, search: title) else { continue }
                for hit in hits where hit.title.localizedStandardContains(title) || hit.body.localizedStandardContains(title) {
                    let name = ChapterDirectory.practiceLabel(hit.chapter, edition: pack.textbookID)
                    guard let chapter = version.chapters.first(where: { $0.title == name || ChapterDirectory.bare($0.title) == name }) else { continue }
                    let section = ChapterDirectory.sectionTitle(topic: hit.title, chapter: name, subject: pack.subjectTitle, edition: pack.textbookID, catalogEdition: version.editionID)
                    let path = [chapter.title, section].compactMap { $0 }.joined(separator: " / ")
                    results.append(Match(subject: version.subject,path: path,edition: version.editionID,label: version.editionLabel,score: section == nil ? 14 : 36))
                }
            }
        }
        guard !Task.isCancelled, point.id == input.id, point.title == title, point.body == body, point.textbook == subject, point.editionID == input.editionID else { return }
        var seen = Set<String>()
        suggestions = Array(results.sorted { $0.score == $1.score ? ($0.edition,$0.path) < ($1.edition,$1.path) : $0.score > $1.score }.filter { seen.insert($0.edition + "|" + $0.path).inserted }.prefix(12))
        searched = true
    }

    private var referenceDirectory: String {
        guard !point.textbook.isEmpty, let books = ApprovedTextbook.books[point.textbook] else {
            return SubjectResourcePlan.builtIn.map(\.displayTitle).joined(separator: "、")
        }
        let chosen = books.filter { editionID.isEmpty || $0.editionID == editionID }
        return String(chosen.map { book in
            ([book.editionLabel] + book.chapters.map { c in ([c.title] + c.sections).joined(separator: " / ") }).joined(separator: "\n")
        }.joined(separator: "\n\n").prefix(16000))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                KnowledgeBookPicker(titles: SubjectResourcePlan.builtIn.map(\.title), selected: point.textbook.isEmpty ? nil : point.textbook, publicLayer:true) { title in
                    if point.textbook != title { point.textbook = title ?? ""; point.chapter = ""; point.editionID = nil; suggestions = []; searched = false }
                }
                if let versions = ApprovedTextbook.books[point.textbook] {
                    Picker("教材版本", selection:Binding(get: { editionID }, set: { value in point.editionID = value.isEmpty ? nil : value; point.chapter = "" })) {
                        Text("全部版本").tag("")
                        ForEach(versions,id:\.editionID) { CatalogLabel($0.editionLabel).tag($0.editionID) }
                    }.labelsHidden().onChange(of: editionID) { suggestions = []; searched = false }
                }
            }
            HStack {
                TextField("章节 / 分类",text:$point.chapter)
                Button("识别教材章节") {
                    Task { await recognize() }
                }.disabled(identifying || point.title.isEmpty && point.body.isEmpty)
                if identifying { ProgressView().controlSize(.small) }
            }
            if searched {
                if suggestions.isEmpty { Text("目录中暂无明确匹配").foregroundStyle(.secondary); if smartEnabled { Button("辅助定位") { ai = true } } }
                ForEach(suggestions,id:\.self) { item in
                    Button { point.textbook=item.subject; point.chapter=item.path; point.editionID=item.edition; searched=false } label: {
                        VStack(alignment:.leading) { Text(item.subject + " · " + item.path); Text(item.label).font(.caption).foregroundStyle(.secondary) }
                    }.buttonStyle(HoverButtonStyle())
                }
            }
        }.sheet(isPresented:$ai) { DeepSeekDesk(material: [point.title, point.body, point.textbook, referenceDirectory].joined(separator:"\n"), prompt:"只从所附目录选择与知识点相符的教材及章、节，引用候选目录原文。缺少依据时提示选择教材或补充材料。", attach:true) }
    }
}
