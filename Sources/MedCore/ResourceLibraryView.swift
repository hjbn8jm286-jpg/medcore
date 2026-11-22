import SwiftUI
import AppKit
import MedCoreCore

struct ResourceLibraryView: View {
    var refreshID = UUID()
    var homeRequest: UUID? = nil
    var findRequest = UUID()
    let store: Store
    let onOpen: (String) -> Void
    let onChange: () -> Void
    var embedded = false
    var isActive = true
    var onClose: (() -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    @Binding var selectedTextbook: String?
    var favoriteOpenRequest: FavoriteOpenRequest?
    let onPaper: (ApprovedTextbook, String) -> Void
    let onEdition: (ApprovedTextbook) -> Void
    var onReadOriginal: ((ApprovedTextbook) -> Void)? = nil
    @State private var counts: [String:Int]?
    @State private var countedVersions: [String] = []
    @State private var installed: [InstalledResource] = []
    @FocusState private var searchFocus: Bool
    @State private var query = ""
    @State private var lastTextbook: String?
    @State private var error: String?
    @State private var busy = false
    @State private var favoritesOnly = false
    @AppStorage(ResourceFavorites.preferenceKey()) private var favorites = "[]"
    @AppStorage(StudyLanguage.preference) private var language = "zh-Hans"
    private func matches(_ plan: SubjectResourcePlan) -> Bool {
        if favoritesOnly && !ResourceFavorites.decode(favorites).contains(ResourceFavorites.key("subject", plan.title)) { return false }
        let names = [plan.title, plan.displayTitle, CatalogLanguage.title(plan.title, language), CatalogLanguage.title(plan.displayTitle, language)] + plan.aliases + [plan.clinicalGroup].compactMap { $0 }
        return query.isEmpty || names.contains { $0.localizedStandardContains(query) }
    }
    private var otherTitles: [String] {
        Array(Set(installed.map(\.subjectTitle))).filter { title in
            !SubjectResourcePlan.builtIn.contains(where: { $0.title == title })
                && (query.isEmpty || title.localizedStandardContains(query))
                && (!favoritesOnly || ResourceFavorites.decode(favorites).contains(ResourceFavorites.key("subject", title)))
        }.sorted()
    }
    @ViewBuilder private var headerActions: some View {
        if selectedTextbook != nil {
            Button("返回教材", systemImage: "chevron.left") { selectedTextbook = nil }
        }
        Button { closeWorkspace() } label: { CatalogLabel(embedded ? "返回学习" : "关闭") }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            CatalogLabel(SubjectResourcePlan.builtIn.first { $0.title == selectedTextbook }?.displayTitle ?? selectedTextbook ?? "教材资源库")
                .font(.title2.bold())
                .fixedSize(horizontal: false, vertical: true)
            ViewThatFits(in: .horizontal) {
                HStack { headerActions }.fixedSize(horizontal: true, vertical: false)
                VStack(alignment: .leading, spacing: 6) { headerActions }
            }
            ZStack {
            if let selectedTextbook = selectedTextbook ?? lastTextbook {
                VStack(alignment: .leading, spacing: 12) {
                if let plan = SubjectResourcePlan.builtIn.first(where: { $0.title == selectedTextbook }) { RemoteChapters(subject:plan,store:store) { Task { await refresh(); onChange() } }.id(plan.id) }
                ChapterResourceSelectionView(isActive:isActive, findRequest: findRequest, title: selectedTextbook, resources: installed.filter { $0.subjectTitle == selectedTextbook }, busy: busy, onOpen: { resource in onOpen(resource.displayTitle); closeWorkspace() }, onRemove: remove, favoriteOpenRequest: favoriteOpenRequest, onPaper: onPaper, onEdition: onEdition, onReadOriginal: onReadOriginal)
                    .id(selectedTextbook)
                }.modifier(WorkspaceVisibility(active: self.selectedTextbook != nil))
            }
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 7) {
                    HStack {
                        TextField("查找教材", text: $query).textFieldStyle(.roundedBorder)
                            .focused($searchFocus).onChange(of: findRequest) { searchFocus = true }
                        VoiceSearchButton(query: $query, active: isActive)
                    }
                    Toggle("仅看收藏", isOn: $favoritesOnly).toggleStyle(.checkbox)
                }
                CatalogLabel("先选择教材，再选择对应版本和章节资源包。未下载章节不创建题库文件。").font(.caption).foregroundStyle(.secondary)
                List {
                    if !SubjectResourcePlan.builtIn.contains(where: matches) && otherTitles.isEmpty {
                        ContentUnavailableView.search(text: query)
                    }
                    ForEach(SubjectResourcePlan.categories) { category in
                        let courses = category.courses.filter(matches)
                        if !courses.isEmpty {
                        Section { ForEach(courses) { plan in
                        HStack {
                        ResourceFavoriteButton(identity: ResourceFavorites.key("subject", plan.title))
                        Button { selectedTextbook = plan.title } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 4) {
                                    CatalogLabel(plan.displayTitle).font(.headline)
                                    if let group = plan.clinicalGroup { CatalogLabel(group).font(.caption).foregroundStyle(.secondary) }
                                    ViewThatFits(in: .horizontal) {
                                        HStack(spacing: 4) { questionCount(plan.title); Text("·"); packageCount(plan.title) }
                                            .fixedSize(horizontal: true, vertical: false)
                                        VStack(alignment: .leading, spacing: 2) { questionCount(plan.title); packageCount(plan.title) }
                                    }.font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Image(systemName: "chevron.right").foregroundStyle(.secondary)
                            }.padding(.vertical, 6).contentShape(Rectangle())
                        }.buttonStyle(HoverButtonStyle())

                        }
                    }
                        } header: { CatalogLabel(category.title) }
                        }
                    }
                    let others = otherTitles
                    if !others.isEmpty {
                        Section("其他教材") {
                            ForEach(others, id: \.self) { title in HStack { ResourceFavoriteButton(identity: ResourceFavorites.key("subject", title)); Button { selectedTextbook = title } label: { HStack { CatalogLabel(title); Text("\(counts?[title] ?? 0) 题").foregroundStyle(.secondary); Spacer(); Image(systemName: "chevron.right") } }.buttonStyle(HoverButtonStyle()) } }
                        }
                    }
                }.id(homeRequest)
            }.modifier(WorkspaceVisibility(active: selectedTextbook == nil))
            }
        }.padding(20).frame(idealWidth: embedded ? nil : 820, maxWidth: .infinity, idealHeight: embedded ? nil : 660, maxHeight: .infinity)
        .onChange(of: selectedTextbook) { old, new in lastTextbook = new ?? old }
        .onChange(of: homeRequest) { query = ""; searchFocus = false; lastTextbook = nil }
        .task(id: refreshID) {
            guard isActive else { return }
            await refresh(force:true)
            if await PublicChapterUpdater.shared.refreshInstalled(store:store, force:true) { await refresh(force:true); onChange() }
        }
        .onChange(of: isActive) { if isActive && counts == nil { Task { await refresh() } } }
        .alert("资源操作未完成", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) { Button("好") { error = nil } } message: { Text(error ?? "") }
    }
    private func questionCount(_ title: String) -> some View {
        HStack(spacing: 3) { Text(verbatim: counts.map { ($0[title] ?? 0).formatted() } ?? "…"); CatalogLabel("题") }
    }
    private func packageCount(_ title: String) -> some View {
        HStack(spacing: 3) { Text(verbatim: installed.lazy.filter { $0.subjectTitle == title }.count.formatted()); CatalogLabel("已安装资源包") }
    }
    private func closeWorkspace() {
        if let onClose { onClose() } else { dismiss() }
    }
    private func refresh(force:Bool = false) async {
        do { installed = try await store.installedResources()
            let versions = installed.map { "\($0.id)/\($0.version)/\($0.fileAvailable)" }
            if force || counts == nil || versions != countedVersions {
                counts = try await store.subjectQuestionCounts()
                countedVersions = versions
            } } catch { self.error = error.localizedDescription }
    }
    private func remove(_ resource: InstalledResource) {
        Task {
            guard await NativePanels.confirm(title: "移除“\(resource.displayTitle)”的资源文件？", detail: "将释放本机题库资源空间。私人错题、备注、收藏与答题记录继续保留，重新安装同一资源后可重新关联。", action: "移除") else { return }
            busy = true; defer { busy = false }
            do { try await store.removePackage(resource.id); await refresh(); onChange() }
            catch { self.error = error.localizedDescription }
        }
    }
}
