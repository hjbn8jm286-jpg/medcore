import Combine
import SwiftUI
import AppKit
import MedCoreCore

enum StudyScope: String, CaseIterable {
    case all = "题库资源", mistakes = "错题复习", favorites = "我的收藏"
    var icon: String {
        switch self {
        case .all: "square.stack"
        case .mistakes: "arrow.triangle.2.circlepath"
        case .favorites: "star"
        }
    }
}

struct StudyView: View {
    @Environment(\.locale) var locale
    @Environment(\.openSettings) var openSettings
    @FocusState var searchFocused: Bool
    @State var notificationPage: NavigationPage?
    @State var store: Store?
    @State var focusedPractice: FocusedPractice?
    @State var practiceRevision = 0
    @AppStorage(RubricReview.enabledKey) var smartEnabled = true
    @State var books: [String] = []
    @State var book = ""
    @State var chapters: [String] = []
    @State var chapter = ""
    @State var scope = StudyScope.all
    @State var query = ""
    @State var difficulty = 0
    @State var pendingOnly = false
    @AppStorage("study.showArchived") var showArchived = false
    @State var noteRequest = UUID()
    @State var inlinePaperOpen = false
    @State var paperDetached = false
    @State var paperReturnWorkspace = WorkspaceDestination.study
    @State var paperContext: InlinePaperContext?
    struct InlinePaperContext {
        let textbook: String
        let mistakes: Bool
        let edition: ApprovedTextbook?
        let chapter: String
        let section: String
    }
    @State var originalTextOpen = false
    @State var originalReturnWorkspace = WorkspaceDestination.study
    @State var readerSuppressedKey: String?
    @State var originalTextEdition = LocalTextbookOriginal.edition
    @State var expandedFilters = false
    @State var questions: [Question] = []
    @AppStorage("study.excludedKinds") var excludedKindsText = ""
    var excludedKinds: Set<String> { Set(excludedKindsText.split(separator: "|").map(String.init)) }
    @State var showAllQuestions = false
    @State var selectedKind = ""
    @State var kindCounts: [String: Int] = [:]
    var browsingKinds: Bool { scope == .all && showAllQuestions }
    var kindDirectory: Bool { browsingKinds && selectedKind.isEmpty }
    let kindOrder = ["单选","多选","判断","配伍","填空","名词解释","简答","论述"]
    var visibleKinds: [String] {
        kindOrder.filter { kindCounts[$0] != nil } + kindCounts.keys.filter { !kindOrder.contains($0) }.sorted()
    }
    var topicDirectory: Bool {
        !chapterQuestions && !showAllQuestions && topicID.isEmpty && scope == .all && query.isEmpty && difficulty == 0 && !pendingOnly
    }
    @State var topicID = ""
    @State var topicChoices: [StudyTopic] = []
    @State var sectionChoices: [String: [String: String]] = [:]
    @State var expandedChapters: Set<String> = []
    var selectedSectionTitle: String? {
        sectionChoices[chapter]?.first { $0.value == topicID }?.key
    }
    @State var chapterQuestions = false
    @State var originalTextPage: Int? = nil
    @State var loadFailureKey: String?
    @State var detachedQuestion: Question?
    @State var detachedStartedAt = Date()
    @State var lastDetailQuestion: Question?
    @State var catalogChapter = ""
    // nil shows the section directory; an empty string opens all questions in the chapter.
    @State var catalogSection: String?
    @State var editionPages = EditionPracticePages()
    @State var directoryReturnRow: String?
    @State var lastFilterQuery = ""
    @State var choosingInstalledBank = false
    @State var courseGroups: Set<String> = []
    @State var browsingTextbookEditions = true
    @State var editionShowsKinds = false
    @State var practiceCatalogSubject: String?
    @State var directoryEdition = ""
    @State var directoryQuery = ""
    enum MistakeRemoval { case all, selection(Set<String>) }
    @State var mistakeRemoval: MistakeRemoval?

    var catalogActive: Bool { browsingTextbookEditions && scope == .all }
    var catalogLeaf: Bool { catalogActive && (editionShowsKinds ? !selectedKind.isEmpty : catalogSection != nil) }
    var catalogDirectoryReady: Bool { catalogActive && !catalogLeaf && !editionShowsKinds }
    var currentEdition: ApprovedTextbook? {
        guard let subject = practiceCatalogSubject, let versions = ApprovedTextbook.books[subject] else { return nil }
        return versions.first { $0.editionID == directoryEdition } ??
            versions.first { $0.editionID == StudyEditionPreference.saved(subject) } ??
            versions.first { version in installedBooks.contains { $0.questionCount > 0 && editionMatches($0, version) } } ?? versions.first
    }

    func openSubject(_ name: String?) {
        browsingTextbookEditions = true; practiceCatalogSubject = name
        selectedKind = ""; directoryEdition = ""; directoryQuery = ""; catalogChapter = ""; catalogSection = nil; editionShowsKinds = false
        expandedQuestion = false
    }

    func openInstalledChapter(_ name: String) {
        if let pack = activeResource, let edition = ApprovedTextbook.books[pack.subjectTitle]?.first(where: { editionMatches(pack, $0) }),
           let item = edition.chapters.first(where: { $0.title == ChapterDirectory.practiceLabel(name, edition: pack.textbookID) || ChapterDirectory.bare($0.title) == name }) {
            openSubject(edition.subject)
            directoryEdition = edition.editionID; catalogChapter = item.title; catalogSection = ""
            return
        }
        chapter = name; topicID = ""; anchor = 0
        chapterQuestions = sectionChoices[name, default: [:]].isEmpty
    }

    var bankTitle: String {
        if let resource = activeResource { return resource.subjectTitle + " · " + ChapterDirectory.title(resource) }
        return book
    }

    @State var selectedIDs: Set<String> = []
    @State var listOptionKeys = PassthroughSubject<(String, Int), Never>()
    @FocusState var listFocused: Bool
    @State var selection: String?
    @State var retainedMistakeID: String?
    @State var importedTarget: (key: String, question: Question)?

    func selectOne(_ id: String?) {
        if let retained = retainedMistakeID, retained != id {
            questions.removeAll { $0.id == retained }
            retainedMistakeID = nil
        }
        selection = id
        selectedIDs = id.map { [$0] } ?? []
    }

    @State var answers: [String: Int] = [:]
    @State var loading = false
    struct StudyPage {
        let rows: [Question], selection: String?, selected: Set<String>
        let topics: [StudyTopic], sections: [String: [String: String]], chapters: [String]
        let expanded: Set<String>, kinds: [String: Int], more: Bool
        let editionPages: EditionPracticePages
    }
    @State var pages: [String: StudyPage] = [:]
    @State var restoreKey: String?
    @State var scrollToQuestion: String?

    func rememberPage() {
        guard !loadedFilterKey.isEmpty, retainedMistakeID == nil else { return }
        if pages.count >= 12, let key = pages.keys.first { pages.removeValue(forKey: key) }
        pages[loadedFilterKey] = StudyPage(rows: questions, selection: selection, selected: selectedIDs, topics: topicChoices, sections: sectionChoices, chapters: chapters, expanded: expandedChapters, kinds: kindCounts, more: hasMore, editionPages: editionPages)
    }

    @State var loadedFilterKey = ""
    @State var hasMore = false
    @State var requestID = UUID()
    @State var anchor: Int64 = 0
    @State var saving: Set<String> = []
    @State var error: String?
    @State var sheet: WorkspaceSheet?
    @State var knowledgeQuestion = ""
    @State var knowledgeContext: Question?
    @State var knowledgeLinkRequest = UUID()
    @State var findRequest = UUID()
    @State var privateKnowledgeRequest: UUID?
    @State var knowledgeCreateRequest = UUID()
    @State var installedBooks: [InstalledResource] = []
    @State var exchangeRequest: WorkspaceCommand?
    @State var exchangeToken = UUID()
    @State var incomingFiles: [URL] = []
    @State var workspace = WorkspaceDestination.study
    @State var translationProgressOpen = false
    @State var adaptationTargets: [String] = []
    @State var refreshID = UUID()
    @State var studyRefresh: Task<Void, Never>?
    @State var libraryBook: String?
    @State var libraryPaperEdition: ApprovedTextbook?
    @State var libraryPaperChapter = ""
    @State var favoriteTab = FavoriteTab.questions
    @State var favoriteOpenRequest: FavoriteOpenRequest?
    @State var expandedQuestion = false
    @State var columns: NavigationSplitViewVisibility = .all
    @State var previousColumns: NavigationSplitViewVisibility = .all
    @State var homeRequests: [WorkspaceDestination: UUID] = [:]

    private struct Route: Equatable {
        let workspace: WorkspaceDestination
        let scope: StudyScope
        let book, chapter, topic, kind: String
        let all, expanded: Bool
        let libraryBook: String?
        let search: String
        let level: Int
        let pending: Bool
        let groups: Set<String>
        let catalog: Bool, catalogKinds: Bool, chapterQuestions: Bool
        let subject: String?, edition: String, catalogChapter: String, section: String?, directoryQuery: String
        let studyHome: UUID?
    }
    private var route: Route { Route(workspace: workspace, scope: scope, book: book, chapter: chapter, topic: topicID, kind: selectedKind, all: showAllQuestions, expanded: expandedQuestion, libraryBook: libraryBook, search: query, level: difficulty, pending: pendingOnly, groups: courseGroups, catalog: browsingTextbookEditions, catalogKinds: editionShowsKinds, chapterQuestions: chapterQuestions, subject: practiceCatalogSubject, edition: directoryEdition, catalogChapter: catalogChapter, section: catalogSection, directoryQuery: directoryQuery, studyHome: homeRequests[.study]) }
    @State private var past: [Route] = []
    @State private var future: [Route] = []
    @State private var replay: Route?

    private func traverse(forward: Bool) {
        guard let target = forward ? future.popLast() : past.popLast() else { return }
        if forward { past.append(route) } else { future.append(route) }
        rememberPage()
        directoryReturnRow = catalogSection.flatMap { $0.isEmpty ? nil : $0 } ?? (catalogChapter.isEmpty ? nil : catalogChapter)
        replay = target
        courseGroups = target.groups
        browsingTextbookEditions = target.catalog; practiceCatalogSubject = target.subject
        directoryEdition = target.edition; directoryQuery = target.directoryQuery; editionShowsKinds = target.catalogKinds
        catalogChapter = target.catalogChapter; catalogSection = target.section; chapterQuestions = target.chapterQuestions
        workspace = target.workspace; scope = target.scope; book = target.book
        chapter = target.chapter; topicID = target.topic; showAllQuestions = target.all; selectedKind = target.kind
        query = target.search; difficulty = target.level; pendingOnly = target.pending; homeRequests[.study] = target.studyHome
        expandedQuestion = target.expanded; libraryBook = target.libraryBook
        restoreKey = loadedFilterKey != filterKey ? filterKey : nil
    }

    @State var startedAt = Date()
    enum WorkspaceSheet: String, Identifiable { case paste; var id: String { rawValue } }
    enum WorkspaceDestination: String {
        case study, resources, personal, exchange, knowledge
        var title: String {
            switch self {
            case .study: "MedCore"
            case .resources: "教材资源库"
            case .personal: "个人管理"
            case .exchange: "导入与导出"
            case .knowledge: "知识点"
            }
        }
    }

    var selectedQuestion: Question? {
        guard loadedFilterKey == filterKey || importedTarget?.key == filterKey else { return nil }
        return questions.first { $0.id == selection }
    }
    var activeResource: InstalledResource? {
        installedBooks.first { $0.displayTitle == book }
    }
    var filterKey: String {
        if catalogActive {
            return ["edition", practiceCatalogSubject ?? "", currentEdition?.editionID ?? "", catalogChapter, catalogSection ?? "<directory>", String(editionShowsKinds), selectedKind, excludedKindsText, String(showArchived), installedBooks.map { "\($0.id):\($0.version)" }.joined(separator: ",")].joined(separator: "|")
        }
        return "\(chapterQuestions)|\(book)|\(scope.rawValue)|\(query)|\(chapter)|\(difficulty)|\(pendingOnly)|\(topicID)|\(excludedKindsText)|\(showArchived)|\(browsingKinds)|\(selectedKind)|\(homeRequests[.study]?.uuidString ?? "")"
    }

    private var layout: some View {
        NavigationSplitView(columnVisibility: $columns) {
            sidebar.textSelection(.disabled)
                .background(AppPalette.sidebar)
                .navigationSplitViewColumnWidth(min: 175, ideal: 192, max: 240)
        } detail: {
            ZStack {
                VStack(spacing: 0) {
                    if scope == .favorites && !expandedQuestion {
                        Picker("我的收藏", selection: $favoriteTab) {
                            ForEach(FavoriteTab.allCases, id: \.self) { tab in CatalogLabel(tab.rawValue).tag(tab) }
                        }.labelsHidden().pickerStyle(.segmented).frame(width: 260).padding(8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Divider()
                    }
                    ZStack {
                        HSplitView {
                            questionColumn.id(homeRequests[.study]).frame(minWidth: expandedQuestion ? 0 : 225, idealWidth: expandedQuestion ? 0 : 260, maxWidth: expandedQuestion ? 0 : 360).clipped().accessibilityHidden(expandedQuestion)
                            studyDetail.frame(minWidth: 400, maxWidth: .infinity, maxHeight: .infinity)
                        }.opacity(scope == .favorites && favoriteTab != .questions ? 0 : 1)
                            .allowsHitTesting(!(scope == .favorites && favoriteTab != .questions))
                        if scope == .favorites && favoriteTab != .questions {
                            List {
                                SavedResourceRows(editions: favoriteTab == .editions) { resource in
                                    favoriteOpenRequest = FavoriteOpenRequest(resource: resource)
                                    libraryBook = resource.subject
                                    workspace = .resources
                                }
                            }
                        }
                    }
                }.modifier(WorkspaceVisibility(active: workspace == .study))
                if let store {
                    KnowledgeView(refreshID: refreshID, homeRequest: homeRequests[.knowledge], command: exchangeRequest, commandToken: exchangeToken, onPracticeTopic: { source, point in
                        chooseBook(source); scope = .all; pendingOnly = false; topicID = point.id; expandedFilters = true
                    }, findRequest: findRequest, store: store, books: books, resources: installedBooks, currentQuestion: knowledgeQuestion.isEmpty ? selectedQuestion : knowledgeContext, active: workspace == .knowledge, linkedQuestion: knowledgeQuestion, linkedRequest: knowledgeLinkRequest, createRequest: knowledgeCreateRequest, privateRequest: privateKnowledgeRequest, onOpenQuestion: openPersonalQuestion)
                        .modifier(WorkspaceVisibility(active: workspace == .knowledge))
                    ResourceLibraryView(refreshID: refreshID, homeRequest: homeRequests[.resources], findRequest: findRequest, store: store, onOpen: { chooseBook($0) }, onChange: { Task { await refreshBooks() } }, embedded: true, isActive: workspace == .resources, onClose: { workspace = .study }, selectedTextbook: $libraryBook, favoriteOpenRequest: favoriteOpenRequest, onPaper: { version, chapter in
                        libraryPaperEdition = version; libraryPaperChapter = chapter; openPaperInline()
                    }, onEdition: { version in libraryPaperEdition = version; libraryPaperChapter = "" }, onReadOriginal: { version in openOriginalInline(version.editionID) })
                        .modifier(WorkspaceVisibility(active: workspace == .resources))
                    PersonalCenterView(refreshID: refreshID, homeRequest: homeRequests[.personal], store: store, onOpen: openPersonalQuestion, onPrivateBank: { name in chooseBook(name); showAllQuestions = true }, onPrivateKnowledge: { knowledgeQuestion = ""; privateKnowledgeRequest = UUID(); workspace = .knowledge }, onRestore: { Task { await refreshBooks() } }, embedded: true, isActive: workspace == .personal, onClose: { workspace = .study }, focusedPractice: focusedPractice)
                        .modifier(WorkspaceVisibility(active: workspace == .personal))
                        .onReceive(NotificationCenter.default.publisher(for: Store.practiceRecorded).receive(on: RunLoop.main)) { event in
                            if event.object as? URL == store.folder { practiceRevision += 1 }
                        }
                        .task(id: smartEnabled ? practiceRevision : nil) {
                            guard smartEnabled else { focusedPractice = nil; return }
                            do {
                                try await Task.sleep(for: .milliseconds(250))
                                let drill = try await store.focusedPractice()
                                try Task.checkCancellation()
                                if let drill { try ExamShelf(root: store.folder).saveFocused(drill) }
                                focusedPractice = drill
                            } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
                        }
                    ExchangeView(refreshID: refreshID, homeRequest: homeRequests[.exchange], request: exchangeRequest, token: exchangeToken, incomingFiles: $incomingFiles, store: store, textbook: book, mistakes: scope == .mistakes, onImport: { Task { await refreshBooks() } }, openImportedQuestion: openPersonalQuestion, embedded: true, isActive: workspace == .exchange, onClose: { workspace = .study })
                        .modifier(WorkspaceVisibility(active: workspace == .exchange))
                }
            }
        }
    }

    private var toolbarLayout: some View {
        layout.focusedSceneValue(\.navigateMedCore, { page in if sheet == nil { navigate(page) } })
        .focusedSceneValue(\.workspaceActions, WorkspaceActions(enabled: commandEnabled, perform: perform))
        .onReceive(DistributedNotificationCenter.default().publisher(for: Notification.Name("MedCore.classroom.importedKnowledge"))) { _ in
            knowledgeQuestion = ""; privateKnowledgeRequest = UUID(); workspace = .knowledge; refreshID = UUID()
        }
        .onReceive(NotificationCenter.default.publisher(for: .importedStudyNote)) { _ in
            knowledgeQuestion = ""; privateKnowledgeRequest = UUID(); workspace = .knowledge; refreshID = UUID()
        }
        .onChange(of: sheet) { if sheet == nil { openNotificationPage() } }
        .onOpenURL { url in
            if url.scheme == "medcore", url.host == "study" {
                switch url.path {
                case "/mistakes": notificationPage = .mistakes
                case "/resources": notificationPage = .resources
                default: return
                }
                openNotificationPage()
                return
            }
            guard url.isFileURL else { return }
            if !incomingFiles.contains(url) { incomingFiles.append(url) }
            workspace = .exchange
        }
        .navigationTitle(Text(verbatim: CatalogLanguage.title(workspace == .study ? scope.rawValue : workspace.title, locale.identifier)))
        .toolbar(workspace == .study && expandedQuestion ? .hidden : .automatic, for: .windowToolbar)
        .toolbar {
            ToolbarItemGroup(placement: .navigation) {
                Button { traverse(forward: false) } label: { Image(systemName: "chevron.left") }.studyShortcut("后退").disabled(past.isEmpty).help("后退").accessibilityLabel("后退").buttonStyle(PointerButtonStyle(.automatic))
                Button { traverse(forward: true) } label: { Image(systemName: "chevron.right") }.studyShortcut("前进").disabled(future.isEmpty).help("前进").accessibilityLabel("前进").buttonStyle(PointerButtonStyle(.automatic))
            }
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    refreshID = UUID()
                    if workspace == .study {
                        studyRefresh?.cancel()
                        requestID = UUID()
                        studyRefresh = Task {
                            if let q = selectedQuestion, let index = questions.firstIndex(where: { $0.id == q.id }), index >= 50 {
                                anchor = questions[(index / 50) * 50].localID - 1
                            }
                            await refreshBooks()
                        }
                    }
                } label: { Image(systemName: "arrow.clockwise") }.studyShortcut("刷新当前页面").help("刷新当前页面").accessibilityLabel("刷新当前页面").buttonStyle(PointerButtonStyle(.automatic))
                Button { translationProgressOpen = true } label: { Label(InterfaceLanguage.text("翻译进度", locale.identifier), systemImage: "character.bubble") }.buttonStyle(PointerButtonStyle(.automatic))
                    .popover(isPresented: $translationProgressOpen) { ContentAdaptationProgressView { refreshID = UUID() } }
                Button { openOriginalInline(currentEdition?.editionID ?? LocalTextbookOriginal.edition) } label: { Label("教材原文", systemImage: "book.pages") }.buttonStyle(PointerButtonStyle(.automatic))
                Button { openPaperInline() } label: { Label("组卷模考", systemImage: "doc.badge.clock") }.disabled(store == nil).help("从当前教材或错题本组卷").buttonStyle(PointerButtonStyle(.automatic))
                Button { workspace = .exchange } label: { Label("导入与导出", systemImage: "square.and.arrow.up") }.disabled(store == nil).buttonStyle(PointerButtonStyle(.automatic))
            }
        }
    }

    private var loadedLayout: some View {
        toolbarLayout.sheet(item: $sheet) { item in if let store { workspaceSheet(item, store: store) } }
        .modifier(PrivateSyncBootstrap(store: store))
        .task {
            do {
                #if DEBUG
                let initialWorkspace = CommandLine.arguments.first { $0.hasPrefix("--workspace-check=") }.flatMap { WorkspaceDestination(rawValue: String($0.dropFirst("--workspace-check=".count))) }
                let checking = CommandLine.arguments.contains("--ui-check") || initialWorkspace != nil
                #else
                let initialWorkspace: WorkspaceDestination? = nil
                let checking = false
                #endif
                let directory = checking ? FileManager.default.temporaryDirectory.appendingPathComponent("MedCoreUI-" + UUID().uuidString) : nil
                let value = if let directory { try Store(directory: directory) } else { try await PrivateSyncRuntime.currentLibrary() }
                if checking {
                    let existing = try Store()
                    let title = "人体解剖学 · 第一节 运动系统"
                    if try await existing.textbooks().contains(title) {
                        var copied: [ExchangeQuestion] = []; var cursor: Int64 = 0
                        while true { let page = try await existing.page(textbook: title, after: cursor); if page.isEmpty { break }; copied += page.map { ExchangeQuestion(question: $0) }; cursor = page.last!.localID }
                        _ = try await value.installAnatomyDevelopmentChapter(copied)
                    }
                } else {
                    do {
                        try await value.installBundledAnatomyPractice()
                    }
                    catch { self.error = error.localizedDescription }
                }
                // 无论走哪条迁移分支，都要补装内置公共包并为缺记录的题目补算难度。
                // installBundledAnatomyPractice 依据 migration_log 幂等，重复调用只做版本检查。
                do {
                    try await value.installBundledAnatomyPractice()
                    _ = try await value.populateQuestionLevels()
                } catch { self.error = error.localizedDescription }
                store = value; installedBooks = try await value.installedResources(); books = try await value.textbooks(); book = books.first ?? ""
                if let initialWorkspace { workspace = initialWorkspace }
                openNotificationPage()
            }
            catch { self.error = error.localizedDescription }
        }
        .task(id: locale.identifier) {
            while !Task.isCancelled {
                let available = await ContentTranslationAvailability.installedTargets(preferred: locale.identifier)
                guard !Task.isCancelled else { return }
                if available != adaptationTargets { ContentAdaptationCoordinator.retryUnavailable(); adaptationTargets = available }
                do { try await Task.sleep(for: .seconds(60)) } catch { return }
            }
        }
        .task(id: "\(store == nil)|\(locale.identifier)|\(refreshID)|\(adaptationTargets.joined(separator: ","))") {
            guard let store else { return }
            do {
                // Changing language must keep the window interactive. Inventory runs
                // in this background task and must not wait for every translation job.
                await Task.yield()
                for target in adaptationTargets {
                    try Task.checkCancellation()
                    try await ContentAdaptationCoordinator.rescan(store: store, language: target)
                }
            }
            catch is CancellationError { }
            catch { /* Foreground study remains usable; the next import/refresh resumes. */ }
        }
        .task(id: store == nil) {
            guard let store else { return }
            while !Task.isCancelled {
                RemoteAnnouncements.shared.refresh()
                if await PublicChapterUpdater.shared.refreshInstalled(store: store) { await refreshBooks() }
                await DriveQuestionSync.shared.synchronize(store: store)
                do { try await Task.sleep(for: .seconds(90)) } catch { return }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("MedCoreContentSourceChanged"))) { _ in refreshID = UUID() }
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("MedCore.privateSyncChanged")).debounce(for: .milliseconds(250), scheduler: RunLoop.main)) { _ in Task { await refreshBooks() } }
        .onReceive(NotificationCenter.default.publisher(for: Connectivity.changed)) { _ in
            RemoteAnnouncements.shared.refresh()
            if let store { Task { if await PublicChapterUpdater.shared.refreshInstalled(store: store) { await refreshBooks() }; await DriveQuestionSync.shared.synchronize(store: store) } }
        }
        .task(id: filterKey) {
            let queryChanged = lastFilterQuery != query
            lastFilterQuery = query
            if catalogDirectoryReady {
                let key = filterKey
                requestID = UUID()
                questions = []
                kindCounts = [:]
                editionPages = EditionPracticePages()
                hasMore = false
                selectOne(nil)
                loadFailureKey = nil
                loadedFilterKey = key
                loading = false
                restoreKey = nil
                return
            }
            if queryChanged && !query.isEmpty && restoreKey != filterKey {
                do { try await Task.sleep(for: .milliseconds(120)) } catch { return }
            }
            if restoreKey == filterKey, let page = pages[filterKey] {
                requestID = UUID(); loading = false
                questions = page.rows; selection = page.selection; selectedIDs = page.selected
                topicChoices = page.topics; sectionChoices = page.sections; chapters = page.chapters
                editionPages = page.editionPages; expandedChapters = page.expanded; kindCounts = page.kinds; hasMore = page.more
                loadedFilterKey = filterKey; scrollToQuestion = page.selection
            } else {
                if loadedFilterKey != filterKey { rememberPage() }
                await load()
            }
            restoreKey = nil
        }
        .onChange(of: workspace) {
            if workspace == .study { startedAt = Date() }
            else {
                searchFocused = false
                if retainedMistakeID != nil { selectOne(questions.first { $0.id != retainedMistakeID }?.id) }
            }
        }
    }

    var body: some View {
        loadedLayout.onReceive(NotificationCenter.default.publisher(for: Store.mistakeChanged)) { _ in if scope == .mistakes { Task { await load(preserveReview: true) } } }
        .onReceive(NotificationCenter.default.publisher(for: Store.archiveChanged).receive(on: RunLoop.main)) { _ in pages.removeAll(); practiceRevision += 1; Task { await load() } }
        .onChange(of: route) { old, new in
            if replay == new { replay = nil; return }; replay = nil
            if old.workspace == new.workspace && old.book == new.book && old.chapter == new.chapter && old.topic == new.topic && old.kind == new.kind && old.all == new.all && old.expanded == new.expanded && old.libraryBook == new.libraryBook && old.scope == new.scope && old.studyHome == new.studyHome && old.catalog == new.catalog && old.catalogKinds == new.catalogKinds && old.chapterQuestions == new.chapterQuestions && old.subject == new.subject && old.edition == new.edition && old.catalogChapter == new.catalogChapter && old.section == new.section { return }
            if old.book.isEmpty && !new.book.isEmpty && old.workspace == new.workspace && old.subject == new.subject { return }
            past.append(old)
            if past.count > 100 { past.removeFirst() }
            future.removeAll()
        }
        .onChange(of: workspace == .study && expandedQuestion) { _, expanded in
            if expanded { previousColumns = columns; columns = .detailOnly } else { columns = previousColumns }
        }
        .onChange(of: query) { anchor = 0 }
        .onChange(of: chapter) { anchor = 0; if !chapter.isEmpty && selectedSectionTitle == nil && !topicChoices.contains(where: { $0.id == topicID && $0.chapter == chapter }) { topicID = "" } }
        .onChange(of: topicID) { anchor = 0 }
        .onChange(of: difficulty) { anchor = 0 }
        .onChange(of: selection) {
            startedAt = Date()
            if let retained = retainedMistakeID, retained != selection {
                questions.removeAll { $0.id == retained }; retainedMistakeID = nil
            }
        }
        .alert("操作未完成", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) { Button("好") { error = nil } } message: { Text(error ?? "") }
        .frame(minWidth: 1050, minHeight: 640)
    }

    private func commandEnabled(_ command: WorkspaceCommand) -> Bool {
        guard store != nil, sheet == nil else { return false }
        if workspace == .study && scope == .favorites && favoriteTab != .questions {
            switch command { case .mistake, .archive, .note, .chapter, .filters, .previous, .next: return false; default: break }
        }
        switch command {
        case .mistake, .archive, .note: return workspace == .study && selectedQuestion != nil
        case .archived: return workspace == .study && scope == .all
        case .chapter: return workspace == .study
        default: break
        }
        if workspace == .knowledge, command != .paper { return true }
        switch command {
        case .previous: return workspace == .study && selection != questions.first?.id && selectedQuestion != nil
        case .next: return workspace == .study && selectedQuestion != nil
        case .paper: return store != nil
        case .exporting, .printQuestions: return !book.isEmpty
        case .filters: return workspace == .study
        default: return true
        }
    }

    private func perform(_ command: WorkspaceCommand) {
        guard commandEnabled(command) else { return }
        if workspace == .knowledge, command != .newKnowledge && command != .paper {
            exchangeRequest = command; exchangeToken = UUID(); return
        }
        switch command {
        case .open, .importing, .exporting, .printQuestions:
            workspace = .exchange
            exchangeRequest = command
            exchangeToken = UUID()
        case .mistake, .archive:
            guard let store, let question = selectedQuestion else { return }
            Task {
                do {
                    if command == .mistake { try await store.addMistake(question.id) }
                    else { try await store.setArchive(question.id, prompt: question.prompt) }
                } catch { self.error = error.localizedDescription }
            }
        case .note: noteRequest = UUID()
        case .chapter:
            expandedQuestion = false; columns = .all
            if catalogActive { editionShowsKinds = false; directoryReturnRow = catalogChapter; catalogChapter = ""; catalogSection = nil }
            else { expandedFilters = true }
        case .archived: anchor = 0; showArchived.toggle()
        case .paper: openPaperInline()
        case .filters: expandedFilters.toggle()
        case .next: nextQuestion()
        case .previous: previousQuestion()
        case .newKnowledge:
            knowledgeQuestion = ""; workspace = .knowledge; knowledgeCreateRequest = UUID()
        }
    }

    func openHome(_ destination: WorkspaceDestination, studyScope: StudyScope = .all) {
        homeRequests[destination] = UUID()
        if destination == .study {
            browsingTextbookEditions = studyScope == .all
            openSubject(nil); browsingTextbookEditions = studyScope == .all; chapterQuestions = false; courseGroups = []
            scope = studyScope
            if studyScope == .favorites { favoriteTab = .questions }
            chapter = ""; topicID = ""; selectedKind = ""; query = ""
            difficulty = 0; pendingOnly = false; anchor = 0
            expandedQuestion = false; expandedFilters = false; showAllQuestions = false
            expandedChapters.removeAll()
            selectOne(nil)
            searchFocused = false
        } else if destination == .knowledge {
            privateKnowledgeRequest = nil
            knowledgeQuestion = ""
        } else if destination == .resources {
            libraryBook = nil
        }
        workspace = destination
    }

    private func openNotificationPage() {
        guard store != nil, sheet == nil, let page = notificationPage else { return }
        notificationPage = nil
        navigate(page)
    }

    private func navigate(_ page: NavigationPage) {
        switch page {
        case .practice, .mistakes, .favorites:
            openHome(.study, studyScope: page == .practice ? .all : page == .mistakes ? .mistakes : .favorites)
        case .knowledge: openHome(.knowledge)
        case .resources: openHome(.resources)
        case .personal: openHome(.personal)
        case .search:
            if workspace == .knowledge || workspace == .resources { findRequest = UUID(); return }
            workspace = .study
            Task { @MainActor in
                await Task.yield()
                searchFocused = true
            }
        }
    }
}
