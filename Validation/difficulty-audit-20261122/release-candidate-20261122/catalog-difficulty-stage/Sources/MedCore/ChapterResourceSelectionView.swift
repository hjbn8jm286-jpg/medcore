import SwiftUI
import MedCoreCore

/// The outline follows the selected published edition. Package names belong only in the installed list.
struct ChapterResourceSelectionView: View {
    let isActive: Bool
    var findRequest = UUID()
    let title: String
    let resources: [InstalledResource]
    let busy: Bool
    let onOpen: (InstalledResource) -> Void
    let onRemove: (InstalledResource) -> Void
    var favoriteOpenRequest: FavoriteOpenRequest?
    let onPaper: (ApprovedTextbook, String) -> Void
    let onEdition: (ApprovedTextbook) -> Void
    var onReadOriginal: ((ApprovedTextbook) -> Void)? = nil
    @State private var highlightedID: UUID?
    @State private var expanded: Set<String> = []
    @State private var selectedBookID: String?
    @FocusState private var searchFocus: Bool
    @State private var query = ""
    @AppStorage(StudyLanguage.preference) private var language = "zh-Hans"
    private var versions: [ApprovedTextbook] { ApprovedTextbook.books[title] ?? [] }
    private var current: ApprovedTextbook? { versions.first { $0.editionID == selectedBookID } ?? versions.first { $0.editionID == StudyEditionPreference.saved(title) } ?? versions.first }
    private func matches(_ text: String) -> Bool {
        query.isEmpty || text.localizedStandardContains(query) || CatalogLanguage.title(text, language).localizedStandardContains(query)
    }
    private func installed(in version: ApprovedTextbook) -> [InstalledResource] {
        resources.filter { editionMatches($0, version) }.sorted { ChapterDirectory.precedes(ChapterDirectory.title($0), ChapterDirectory.title($1)) }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            CatalogLabel(title).font(.headline)
            HStack {
                TextField("查找章节", text: $query).textFieldStyle(.roundedBorder).focused($searchFocus)
                    .onChange(of: findRequest) { if isActive { searchFocus = true } }
                VoiceSearchButton(query: $query, active: isActive)
            }
            if let current {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        editionPicker(current)
                        editionActions(current)
                    }.fixedSize(horizontal: true, vertical: false)
                    VStack(alignment: .leading, spacing: 8) {
                        editionPicker(current)
                        editionActions(current)
                    }
                }
                if let url = URL(string: current.source) {
                    Link(current.isbn.isEmpty ? current.authors : current.authors + " · ISBN " + current.isbn, destination: url).font(.caption)
                }
                outline(current)
            } else { CatalogLabel("章节目录待接入") }
        }
        .onChange(of: current?.editionID, initial: true) { _, _ in
            expanded.removeAll(); highlightedID = nil
            if let current { onEdition(current) }
        }
        .task(id: favoriteOpenRequest?.id) {
            guard let resource = favoriteOpenRequest?.resource, resource.subject == title else { return }
            query = ""
            if resource.kind == "approvedEdition" { selectedBookID = resource.edition }
            if resource.kind == "installedEdition", let pack = resources.first(where: { $0.textbookID.uuidString == resource.edition }) {
                selectedBookID = versions.first(where: { editionMatches(pack, $0) })?.editionID
                highlightedID = pack.id
            }
        }
    }
    private func editionPicker(_ current: ApprovedTextbook) -> some View {
        HStack {
            if versions.count > 1 {
                Picker("教材版本", selection: Binding(get: { current.editionID }, set: { id in selectedBookID = id; if let edition = versions.first(where: { $0.editionID == id }) { StudyEditionPreference.remember(edition) } })) {
                    ForEach(versions, id: \.editionID) { version in CatalogLabel(version.editionLabel).tag(version.editionID) }
                }
                .accessibilityValue(Text(verbatim: CatalogLanguage.title(current.editionLabel, language)))
            } else { CatalogLabel(current.editionLabel) }
            ResourceFavoriteButton(identity: ResourceFavorites.key("approvedEdition", title, current.editionID)).help("收藏此版本")
        }
    }
    private func editionActions(_ current: ApprovedTextbook) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack { editionActionButtons(current) }.fixedSize(horizontal: true, vertical: false)
            VStack(alignment: .leading, spacing: 5) { editionActionButtons(current) }
        }
    }
    @ViewBuilder private func editionActionButtons(_ current: ApprovedTextbook) -> some View {
        if [LocalTextbookOriginal.edition, LocalIllustratedTextbook.edition].contains(current.editionID), let onReadOriginal {
            Button("在右侧读原文", systemImage: "book.pages") { onReadOriginal(current) }
        }
        Button("组卷模考") { onPaper(current, "") }
    }
    private func outline(_ version: ApprovedTextbook) -> some View {
        let packs = installed(in: version)
        let visible = version.chapters.filter { matches($0.title) || $0.sections.contains(where: matches) }
        let other = resources.filter { resource in !versions.contains { editionMatches(resource, $0) } && matches(ChapterDirectory.title(resource)) }
        return ScrollViewReader { proxy in
            List {
                Section {
                    if version.chapters.isEmpty { CatalogLabel("章节目录待接入") }
                    else if visible.isEmpty { ContentUnavailableView.search(text: query) }
                    ForEach(visible, id: \.title) { node in
                        Button {
                            if !expanded.insert(node.title).inserted { expanded.remove(node.title) }
                            if let pack = packs.first(where: { version.chapter(matching: ChapterDirectory.title($0).components(separatedBy: " · ")[0])?.title == node.title }) {
                                highlightedID = pack.id
                                proxy.scrollTo(pack.id, anchor: .center)
                            }
                        } label: {
                            HStack {
                                if !node.sections.isEmpty { Image(systemName: expanded.contains(node.title) || !query.isEmpty ? "chevron.down" : "chevron.right") }
                                CatalogLabel(node.title); Spacer()
                                if !node.sections.isEmpty { Text(verbatim: String(node.sections.count)).foregroundStyle(.secondary) }
                            }.contentShape(Rectangle())
                        }.buttonStyle(HoverButtonStyle()).contextMenu { Button("从本章组卷") { onPaper(version, node.title) } }
                        if expanded.contains(node.title) || !query.isEmpty {
                            ForEach(node.sections.filter { matches(node.title) || matches($0) }, id: \.self) { section in CatalogLabel(section).padding(.leading, 22) }
                        }
                    }
                } header: { CatalogLabel("章节目录") }
                Section {
                    let shown = packs.filter { matches(ChapterDirectory.title($0)) || $0.id == highlightedID }
                    if shown.isEmpty { CatalogLabel("当前版本没有匹配的已安装章节").foregroundStyle(.secondary) }
                    ForEach(shown) { installedRow($0) }
                    ForEach(Array(Set(packs.map(\.textbookID))).sorted(by: { $0.uuidString < $1.uuidString }), id: \.self) { edition in
                        HStack {
                            ResourceFavoriteButton(identity: ResourceFavorites.key("installedEdition", title, edition.uuidString))
                            CatalogLabel("收藏当前资源版本")
                        }
                    }
                } header: { CatalogLabel("已安装资源") }
                if !other.isEmpty {
                    Section { ForEach(other) { installedRow($0) } } header: { CatalogLabel("其他已安装题库") }
                }
            }.frame(minHeight: 220)
        }
    }
    private func installedRow(_ resource: InstalledResource) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: 10) {
                installedInfo(resource).frame(minWidth: 200, maxWidth: .infinity, alignment: .leading)
                installedActions(resource).fixedSize(horizontal: true, vertical: false)
            }
            VStack(alignment: .leading, spacing: 8) {
                installedInfo(resource)
                installedActions(resource)
            }
        }.padding(.vertical, 4).id(resource.id)
            .listRowBackground(highlightedID == resource.id ? Color.accentColor.opacity(0.16) : Color.clear)
    }
    private func installedInfo(_ resource: InstalledResource) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            CatalogLabel(ChapterDirectory.title(resource)).fixedSize(horizontal: false, vertical: true)
            ViewThatFits(in: .horizontal) {
                HStack { installedStatus(resource); installedCounts(resource) }.fixedSize(horizontal: true, vertical: false)
                VStack(alignment: .leading, spacing: 3) { installedStatus(resource); installedCounts(resource) }
            }.font(.caption).foregroundStyle(.secondary)
        }
    }
    private func installedStatus(_ resource: InstalledResource) -> some View {
        HStack {
            CatalogLabel(resource.fileAvailable ? "已安装" : "文件缺失")
            Text(verbatim: "v\(resource.version)")
            Text(verbatim: ByteCountFormatter.string(fromByteCount: resource.diskBytes, countStyle: .file))
        }
    }
    private func installedCounts(_ resource: InstalledResource) -> some View {
        HStack { Text("\(resource.questionCount) 题"); Text("\(resource.knowledgeCount) 条知识点") }
    }
    private func installedActions(_ resource: InstalledResource) -> some View {
        HStack {
            Button { onOpen(resource) } label: { CatalogLabel("学习") }.disabled(!resource.fileAvailable || resource.questionCount == 0 || busy)
            Button { onRemove(resource) } label: { CatalogLabel("移除…") }.disabled(busy)
        }
    }
}
