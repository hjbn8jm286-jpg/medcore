import SwiftUI
import MedCoreCore

/// Published editions, local private banks and unbound installed banks are distinct sources.
struct ExamCatalog {
    let books: [String]
    let resources: [InstalledResource]
    var privateBanks: [String] { books.filter { $0.hasPrefix("私人 · ") } }
    func edition(of pack: InstalledResource) -> ApprovedTextbook? {
        ApprovedTextbook.books[pack.subjectTitle]?.first { editionMatches(pack, $0) }
    }
    var unboundBanks: [String] {
        books.filter { book in
            !book.hasPrefix("私人 · ") && !resources.contains { $0.displayTitle == book && edition(of: $0) != nil }
        }
    }
    func preferred(_ subject: String) -> ApprovedTextbook? {
        let versions = ApprovedTextbook.books[subject] ?? []
        return versions.first { version in
            resources.contains { $0.fileAvailable && $0.questionCount > 0 && editionMatches($0, version) }
        } ?? versions.first
    }
    func resolve(book: String, editionID: String) -> ApprovedTextbook? {
        if !editionID.isEmpty {
            return ApprovedTextbook.books.values.lazy.flatMap { $0 }.first { $0.editionID == editionID }
        }
        if let pack = resources.first(where: { $0.displayTitle == book }) { return edition(of: pack) }
        return preferred(book)
    }
    func restore(_ rules: inout ExamRules, incoming: ApprovedTextbook? = nil, inferChapter: Bool = false) {
        guard let version = incoming ?? resolve(book: rules.book, editionID: rules.edition) else { return }
        let pack = resources.first { $0.displayTitle == rules.book }
        let old = rules
        rules.useEdition(version)
        rules.noChaptersSelected = old.noChaptersSelected
        var requested = old.chapters
        if requested.isEmpty, inferChapter, old.noChaptersSelected != true, let name = pack?.chapterTitle, version.chapter(matching: name) != nil {
            requested = [name]
        }
        for name in requested {
            guard let node = version.chapter(matching: name) else { continue }
            rules.chapters.insert(node.title)
            let prior = old.sectionFilter(in: name)
            let matched = node.sections.filter { child in prior.contains(child) || prior.contains(ChapterDirectory.bare(child)) }
            if !matched.isEmpty {
                if rules.sectionsByChapter == nil { rules.sectionsByChapter = [:] }
                rules.sectionsByChapter?[node.title] = Set(matched)
            } else if !prior.isEmpty {
                // A historical template may refer to a removed section or an old topic ID.
                // Keep its restriction until the user selects a new chapter or section.
                if rules.sectionsByChapter == nil { rules.sectionsByChapter = [:] }
                rules.sectionsByChapter?[node.title] = prior
            }
        }
        if !requested.isEmpty && rules.chapters.isEmpty {
            // Never broaden a saved narrow exam to the entire edition silently.
            rules.chapters = requested
        }
    }

}

extension ExamRules {
    var includesWholeBook: Bool { chapters.isEmpty && noChaptersSelected != true }
    mutating func clearRange() { chapters = []; sectionsByChapter = nil; section = ""; noChaptersSelected = false }
    mutating func setAllChapters(_ selected: Bool) {
        clearRange()
        noChaptersSelected = !selected
    }
    mutating func useEdition(_ version: ApprovedTextbook) {
        book = version.subject; edition = version.editionID; clearRange()
    }
    func sectionFilter(in chapter: String) -> Set<String> {
        if let value = sectionsByChapter?[chapter] { return value }
        return chapters.count == 1 && chapters.contains(chapter) && !section.isEmpty ? [section] : []
    }
    mutating func selectChapter(_ chapter: String, among titles: [String]) {
        if includesWholeBook { chapters = Set(titles) }
        let wasWhole = chapters.contains(chapter) && sectionFilter(in: chapter).isEmpty
        if wasWhole { chapters.remove(chapter) } else { chapters.insert(chapter) }
        noChaptersSelected = chapters.isEmpty
        sectionsByChapter?[chapter] = nil
        section = ""
        normalizeSelection(titles)
    }
    mutating func selectSection(_ name: String, in chapter: ApprovedTextbook.Chapter, among titles: [String]) {
        let all = Set(chapter.sections)
        guard all.contains(name) else { return }
        if includesWholeBook { chapters = Set(titles) }
        var picked = sectionFilter(in: chapter.title)
        if picked.isEmpty, chapters.contains(chapter.title) { picked = all }
        if !picked.insert(name).inserted { picked.remove(name) }
        section = ""
        if sectionsByChapter == nil { sectionsByChapter = [:] }
        if picked.isEmpty { chapters.remove(chapter.title) } else { chapters.insert(chapter.title) }
        noChaptersSelected = chapters.isEmpty
        sectionsByChapter?[chapter.title] = picked.isEmpty || picked == all ? nil : picked
        normalizeSelection(titles)
    }
    private mutating func normalizeSelection(_ titles: [String]) {
        if !chapters.isEmpty, chapters == Set(titles), sectionsByChapter?.isEmpty != false { clearRange() }
    }
}

struct ExamScopeControls: View {
    @AppStorage(StudyLanguage.preference) private var interfaceLanguage = "zh-Hans"
    private func ui(_ key: String) -> String { InterfaceLanguage.text(key, interfaceLanguage) }
    @Binding var rules: ExamRules
    let catalog: ExamCatalog
    let rawChapters: [String]
    @Binding var expanded: Bool
    @Environment(\.locale) private var locale
    @State private var openChapters: Set<String> = []
    private enum Source: String { case editions = "教材题库", personal = "私人题库", unbound = "其他已安装题库" }
    private var source: Source {
        if !rules.edition.isEmpty || rules.book.isEmpty { return .editions }
        return catalog.privateBanks.contains(rules.book) ? .personal : .unbound
    }
    private var version: ApprovedTextbook? { catalog.resolve(book: rules.book, editionID: rules.edition) }
    private var chapters: [ApprovedTextbook.Chapter] {
        if let version { return version.chapters }
        return rawChapters.sorted(by: ChapterDirectory.precedes).map { .init(title: $0, sections: []) }
    }
    private func use(_ version: ApprovedTextbook) {
        let defaultName = rules.book + (rules.mistakes ? "错题专项" : "模拟卷")
        if rules.name.isEmpty || rules.name == defaultName { rules.name = version.subject + (rules.mistakes ? "错题专项" : "模拟卷") }
        rules.useEdition(version); openChapters = []
    }
    private func selectBank(_ name: String) {
        rules.edition = ""; rules.book = name; rules.clearRange(); openChapters = []
    }
    private var rangeTitle: String {
        guard !rules.chapters.isEmpty else { return ui(rules.noChaptersSelected == true ? "选择章节" : "全部章节") }
        let printed = chapters.filter { rules.chapters.contains($0.title) }.map { row in
            let picked = rules.sectionFilter(in: row.title)
            return ([CatalogLanguage.title(row.title, locale.identifier)] + row.sections.filter { picked.contains($0) }.map { CatalogLanguage.title($0, locale.identifier) }).joined(separator: " / ")
        }
        let missing = rules.chapters.subtracting(chapters.map(\.title)).sorted(by: ChapterDirectory.precedes)
        return (printed + missing).joined(separator: "、")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            if !catalog.privateBanks.isEmpty || !catalog.unboundBanks.isEmpty {
                Picker(ui("题库来源"), selection: Binding(get: { source }, set: { choice in
                    switch choice {
                    case .editions:
                        if let version = catalog.resources.compactMap({ entry in catalog.edition(of: entry) }).first ?? SubjectResourcePlan.builtIn.first.flatMap({ catalog.preferred($0.title) }) { use(version) }
                    case .personal: if let book = catalog.privateBanks.first { selectBank(book) }
                    case .unbound: if let book = catalog.unboundBanks.first { selectBank(book) }
                    }
                })) {
                    Text(ui("教材题库")).tag(Source.editions)
                    if !catalog.privateBanks.isEmpty { Text(ui("私人题库")).tag(Source.personal) }
                    if !catalog.unboundBanks.isEmpty { Text(ui("其他已安装题库")).tag(Source.unbound) }
                }.pickerStyle(.segmented).fixedSize()
            }
            if source == .editions {
                Picker(ui("教材"), selection: Binding(get: { version?.subject ?? "" }, set: { subject in
                    if let next = catalog.preferred(subject) { use(next) }
                })) {
                    if version == nil { Text(ui("选择教材")).tag("") }
                    ForEach(SubjectResourcePlan.categories) { group in
                        Section { ForEach(group.courses) { course in CatalogLabel(course.displayTitle).tag(course.title) } }
                        header: { CatalogLabel(group.title) }
                    }
                }
                if let version {
                    Picker(ui("教材版本"), selection: Binding(get: { version.editionID }, set: { id in
                        if let next = ApprovedTextbook.books[version.subject]?.first(where: { $0.editionID == id }) { use(next) }
                    })) {
                        ForEach(ApprovedTextbook.books[version.subject] ?? [], id: \.editionID) { item in CatalogLabel(item.editionLabel).tag(item.editionID) }
                    }
                }
            } else {
                Picker(ui("题库"), selection: Binding(get: { rules.book }, set: { selectBank($0) })) {
                    ForEach(source == .personal ? catalog.privateBanks : catalog.unboundBanks, id: \.self) { book in
                        CatalogLabel(book.hasPrefix("私人 · ") ? String(book.dropFirst("私人 · ".count)) : book).tag(book)
                    }
                }
            }
            if source != .editions || version != nil {
            DisclosureGroup(isExpanded: $expanded) {
                VStack(alignment: .leading, spacing: 5) {
                    if !chapters.isEmpty {
                        Toggle(ui("全选"), isOn: Binding(get: { rules.includesWholeBook }, set: { rules.setAllChapters($0) }))
                        Divider()
                    }
                    if chapters.isEmpty { Text(ui("暂无章节目录")).foregroundStyle(.secondary) }
                    ForEach(chapters, id: \.title) { chapter in chapterRow(chapter) }
                }.frame(maxWidth: .infinity, alignment: .leading)
            } label: { Text(verbatim: rangeTitle).lineLimit(2) }
            .disclosureGroupStyle(FullRowDisclosure())
            }
            Toggle(ui("仅从错题本抽取"), isOn: $rules.mistakes)
        }
        .onChange(of: rules.edition, initial: true) { _, _ in openChapters = rules.chapters }
    }
    private func chapterRow(_ chapter: ApprovedTextbook.Chapter) -> some View {
        let selected = rules.includesWholeBook || rules.chapters.contains(chapter.title)
        let titles = chapters.map(\.title)
        let sections = rules.sectionFilter(in: chapter.title)
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                Toggle(isOn: Binding(get: { selected && sections.isEmpty }, set: { _ in rules.selectChapter(chapter.title, among: titles) })) { CatalogLabel(chapter.title) }.labelsHidden().accessibilityLabel(CatalogLanguage.title(chapter.title, locale.identifier))
                Button {
                    if chapter.sections.isEmpty { rules.selectChapter(chapter.title, among: titles) }
                    else if !openChapters.insert(chapter.title).inserted { openChapters.remove(chapter.title) }
                } label: {
                    HStack {
                        CatalogLabel(chapter.title)
                        if !sections.isEmpty { Text(verbatim: "(\(sections.count)/\(chapter.sections.count))").foregroundStyle(.secondary) }
                        Spacer()
                        if !chapter.sections.isEmpty { Image(systemName: openChapters.contains(chapter.title) ? "chevron.down" : "chevron.forward").foregroundStyle(.secondary) }
                    }.contentShape(Rectangle())
                }.buttonStyle(HoverButtonStyle())
            }
            if openChapters.contains(chapter.title) {
                ForEach(chapter.sections, id: \.self) { section in
                    Toggle(isOn: Binding(get: { selected && (sections.isEmpty || sections.contains(section)) }, set: { _ in rules.selectSection(section, in: chapter, among: titles) })) {
                        CatalogLabel(section)
                    }.padding(.leading, 24)
                }
            }
        }
    }
}
