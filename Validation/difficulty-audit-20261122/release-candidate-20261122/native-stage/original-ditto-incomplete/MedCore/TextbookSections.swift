import MedCoreCore

struct TextbookSection: Identifiable {
    struct Chapter: Identifiable {
        let id: String
        let title: String
        var sidebarTitle: String {
            title == "第一章 运动系统 · 第四节 肌学" ? "第一章 运动系统" : title
        }
        var hasSource = true
    }
    let id: String
    let chapters: [Chapter]
    static func build(_ books: [String], resources: [InstalledResource], publicKnowledge: Bool = false) -> [Self] {
        let byName = Dictionary(grouping: resources, by: \.displayTitle)
        var groups: [String: [Chapter]] = [:]
        for book in books {
            let pack = byName[book]?.first
            if !publicKnowledge, pack?.chapterTitle?.hasSuffix("知识点") == true, pack?.questionCount == 0 { continue }
            let demo = book.hasSuffix(" · 演示")
            let subject = pack?.subjectTitle ?? (demo ? String(book.dropLast(" · 演示".count)) : book)
            var title = pack.map(ChapterDirectory.title) ?? (demo ? "演示题库" : "整本题库")
            if publicKnowledge {
                guard let pack, pack.fileAvailable, pack.knowledgeCount > 0 else { continue }
                if pack.textbookID == ChapterDirectory.anatomyEdition,
                   let chapter = ChapterDirectory.anatomy.first(where: { $0.aliases.contains(pack.chapterTitle ?? "") }) {
                    title = chapter.title
                }
            }
            groups[subject, default: []].append(Chapter(id: book, title: title))
        }
        if publicKnowledge, let subject = SubjectResourcePlan.builtIn.first(where: { $0.id == "anatomy" }) {
            let available = Set((groups[subject.title] ?? []).map(\.title))
            for entry in ChapterDirectory.anatomy where !available.contains(entry.title) {
                groups[subject.title, default: []].append(Chapter(id: "catalog/\(ChapterDirectory.anatomyEdition)/\(entry.title)", title: entry.title, hasSource: false))
            }
        }
        return groups.keys.sorted().map { Self(id:$0, chapters:groups[$0]!.sorted { ChapterDirectory.precedes($0.title, $1.title) }) }
    }
}
