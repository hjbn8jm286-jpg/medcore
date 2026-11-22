import Combine
import SwiftUI
import AppKit
import MedCoreCore

private enum StudyScope: String, CaseIterable { case all = "题库资源", mistakes = "错题复习", favorites = "我的收藏"
    var icon: String { switch self { case .all: "square.stack"; case .mistakes: "arrow.triangle.2.circlepath"; case .favorites: "star" } }
}

struct StudyView: View {
    @Environment(\.locale) private var locale
    @Environment(\.openSettings) private var openSettings
    @FocusState private var searchFocused: Bool
    @State private var notificationPage: NavigationPage?
    @State private var store: Store?
    @State private var focusedPractice: FocusedPractice?
    @State private var practiceRevision = 0
    @AppStorage(RubricReview.enabledKey) private var smartEnabled = true
    @State private var books: [String] = []
    @State private var book = ""
    @State private var chapters: [String] = []
    @State private var chapter = ""
    @State private var scope = StudyScope.all
    @State private var query = ""
    @State private var difficulty = 0
    @State private var pendingOnly = false
    @AppStorage("study.showArchived") private var showArchived = false
    @State private var noteRequest = UUID()
    @State private var inlinePaperOpen = false
    @State private var paperDetached = false
    @State private var paperReturnWorkspace = WorkspaceDestination.study
    @State private var paperContext: InlinePaperContext?
    private struct InlinePaperContext {
        let textbook: String
        let mistakes: Bool
        let edition: ApprovedTextbook?
        let chapter: String
        let section: String
    }
    @State private var originalTextOpen = false
    @State private var originalReturnWorkspace = WorkspaceDestination.study
    @State private var readerSuppressedKey: String?
    @State private var originalTextEdition = LocalTextbookOriginal.edition
    @State private var expandedFilters = false
    @State private var questions: [Question] = []
    @AppStorage("study.excludedKinds") private var excludedKindsText = ""
    private var excludedKinds: Set<String> { Set(excludedKindsText.split(separator:"|").map(String.init)) }
    @State private var showAllQuestions = false
    @State private var selectedKind = ""
    @State private var kindCounts: [String:Int] = [:]
    private var browsingKinds: Bool { scope == .all && showAllQuestions }
    private var kindDirectory: Bool { browsingKinds && selectedKind.isEmpty }
    private let kindOrder = ["单选","多选","判断","配伍","填空","名词解释","简答","论述"]
    private var visibleKinds: [String] {
        kindOrder.filter { kindCounts[$0] != nil } + kindCounts.keys.filter { !kindOrder.contains($0) }.sorted()
    }
    private var topicDirectory: Bool {
        !chapterQuestions && !showAllQuestions && topicID.isEmpty && scope == .all && query.isEmpty && difficulty == 0 && !pendingOnly
    }
    @State private var topicID = ""
    @State private var topicChoices: [StudyTopic] = []
    @State private var sectionChoices: [String:[String:String]] = [:]
    @State private var expandedChapters: Set<String> = []
    private var selectedSectionTitle: String? {
        sectionChoices[chapter]?.first { $0.value == topicID }?.key
    }
    @State private var chapterQuestions = false
    @State private var originalTextPage: Int? = nil
    @State private var loadFailureKey: String?
    @State private var detachedQuestion: Question?
    @State private var detachedStartedAt = Date()
    @State private var lastDetailQuestion: Question?
    @State private var catalogChapter = ""
    @State private var catalogDifficulty = 0
    // nil shows the section directory; an empty string opens all questions in the chapter.
    @State private var catalogSection: String?
    @State private var editionPages = EditionPracticePages()
    @State private var directoryReturnRow: String?
    @State private var lastFilterQuery = ""
    @State private var choosingInstalledBank = false
    @State private var courseGroups: Set<String> = []
    private var catalogActive: Bool { browsingTextbookEditions && scope == .all }
    private var catalogLeaf: Bool { catalogActive && (editionShowsKinds ? !selectedKind.isEmpty : catalogSection != nil) }
    private var catalogDirectoryReady: Bool { catalogActive && !catalogLeaf && !editionShowsKinds }
    private var currentEdition: ApprovedTextbook? {
        guard let subject = practiceCatalogSubject, let versions = ApprovedTextbook.books[subject] else { return nil }
        return versions.first { $0.editionID == directoryEdition } ??
            versions.first { $0.editionID == StudyEditionPreference.saved(subject) } ??
            versions.first { version in installedBooks.contains { $0.questionCount > 0 && editionMatches($0, version) } } ?? versions.first
    }
    private func openSubject(_ name: String?) {
        browsingTextbookEditions = true; practiceCatalogSubject = name
        selectedKind = ""; directoryEdition = ""; directoryQuery = ""; catalogChapter = ""; catalogSection = nil; editionShowsKinds = false; catalogDifficulty = 0
        expandedQuestion = false
    }
    private func openInstalledChapter(_ name: String) {
        if let pack = activeResource, let edition = ApprovedTextbook.books[pack.subjectTitle]?.first(where: { editionMatches(pack, $0) }),
           let item = edition.chapters.first(where: { $0.title == ChapterDirectory.practiceLabel(name, edition: pack.textbookID) || ChapterDirectory.bare($0.title) == name }) {
            openSubject(edition.subject)
            directoryEdition = edition.editionID; catalogChapter = item.title; catalogSection = ""
            return
        }
        chapter = name; topicID = ""; anchor = 0
        chapterQuestions = sectionChoices[name, default: [:]].isEmpty
    }
    private var bankTitle: String {
        if let resource = activeResource { return resource.subjectTitle + " · " + ChapterDirectory.title(resource) }
        return book
    }
    @State private var selectedIDs: Set<String> = []
    @State private var listOptionKeys = PassthroughSubject<(String, Int), Never>()
    @FocusState private var listFocused: Bool
    @State private var selection: String?
    @State private var retainedMistakeID: String?
    @State private var importedTarget: (key: String, question: Question)?
    private func selectOne(_ id: String?) {
        if let retained = retainedMistakeID, retained != id {
            questions.removeAll { $0.id == retained }
            retainedMistakeID = nil
        }
        selection = id
        selectedIDs = id.map { [$0] } ?? []
    }
    @State private var answers: [String: Int] = [:]
    @State private var loading = false
    private struct StudyPage {
        let rows: [Question], selection: String?, selected: Set<String>
        let topics: [StudyTopic], sections: [String:[String:String]], chapters: [String]
        let expanded: Set<String>, kinds: [String:Int], more: Bool
        let editionPages: EditionPracticePages
    }
    @State private var pages: [String:StudyPage] = [:]
    @State private var restoreKey: String?
    @State private var scrollToQuestion: String?
    private func rememberPage() {
        guard !loadedFilterKey.isEmpty, retainedMistakeID == nil else { return }
        if pages.count >= 12, let key = pages.keys.first { pages.removeValue(forKey: key) }
        pages[loadedFilterKey] = StudyPage(rows: questions, selection: selection, selected: selectedIDs, topics: topicChoices, sections: sectionChoices, chapters: chapters, expanded: expandedChapters, kinds: kindCounts, more: hasMore, editionPages: editionPages)
    }
    @State private var loadedFilterKey = ""
    @State private var hasMore = false
    @State private var requestID = UUID()
    @State private var anchor: Int64 = 0
    @State private var saving: Set<String> = []
    @State private var error: String?
    @State private var sheet: WorkspaceSheet?
    @State private var knowledgeQuestion = ""
    @State private var knowledgeContext: Question?
    @State private var knowledgeLinkRequest = UUID()
    @State private var findRequest = UUID()
    @State private var privateKnowledgeRequest: UUID?
    @State private var knowledgeCreateRequest = UUID()
    @State private var installedBooks: [InstalledResource] = []
    @State private var exchangeRequest: WorkspaceCommand?
    @State private var exchangeToken = UUID()
    @State private var incomingFiles: [URL] = []
    @State private var workspace = WorkspaceDestination.study
    @State private var translationProgressOpen = false
    @State private var adaptationTargets:[String] = []
    @State private var refreshID = UUID()
    @State private var studyRefresh: Task<Void,Never>?
    @State private var libraryBook: String?
    @State private var libraryPaperEdition: ApprovedTextbook?
    @State private var libraryPaperChapter = ""
    @State private var favoriteTab = FavoriteTab.questions
    @State private var favoriteOpenRequest: FavoriteOpenRequest?
    @State private var expandedQuestion = false
    @State private var columns: NavigationSplitViewVisibility = .all
    @State private var previousColumns: NavigationSplitViewVisibility = .all
    private struct Route: Equatable {
        let workspace: WorkspaceDestination
        let scope: StudyScope
        let book, chapter, topic, kind: String
        let all, expanded: Bool
        let libraryBook: String?
        let search: String
        let level: Int, catalogLevel: Int
        let pending: Bool
        let groups: Set<String>
        let catalog: Bool, catalogKinds: Bool, chapterQuestions: Bool
        let subject: String?, edition: String, catalogChapter: String, section: String?, directoryQuery: String
        let studyHome: UUID?
    }
    private var route: Route { Route(workspace: workspace, scope: scope, book: book, chapter: chapter, topic: topicID, kind: selectedKind, all: showAllQuestions, expanded: expandedQuestion, libraryBook: libraryBook, search: query, level: difficulty, catalogLevel: catalogDifficulty, pending: pendingOnly, groups: courseGroups, catalog: browsingTextbookEditions, catalogKinds: editionShowsKinds, chapterQuestions: chapterQuestions, subject: practiceCatalogSubject, edition: directoryEdition, catalogChapter: catalogChapter, section: catalogSection, directoryQuery: directoryQuery, studyHome: homeRequests[.study]) }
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
        query = target.search; difficulty = target.level; catalogDifficulty = target.catalogLevel; pendingOnly = target.pending; homeRequests[.study] = target.studyHome
        expandedQuestion = target.expanded; libraryBook = target.libraryBook
        restoreKey = loadedFilterKey != filterKey ? filterKey : nil
    }
    @State private var startedAt = Date()
    private enum WorkspaceSheet: String, Identifiable { case paste; var id: String { rawValue } }
    private enum WorkspaceDestination: String { case study, resources, personal, exchange, knowledge
        var title: String { switch self { case .study: "MedCore"; case .resources: "教材资源库"; case .personal: "个人管理"; case .exchange: "导入与导出"; case .knowledge: "知识点" } }
    }
    private var selectedQuestion: Question? { guard loadedFilterKey == filterKey || importedTarget?.key == filterKey else { return nil }; return questions.first { $0.id == selection } }
    private var activeResource: InstalledResource? {
        installedBooks.first { $0.displayTitle == book }
    }
    private var filterKey: String {
        if catalogActive { return ["edition", practiceCatalogSubject ?? "", currentEdition?.editionID ?? "", catalogChapter, catalogSection ?? "<directory>", String(editionShowsKinds), selectedKind, String(catalogDifficulty), excludedKindsText, String(showArchived), installedBooks.map { "\($0.id):\($0.version)" }.joined(separator: ",")].joined(separator: "|") }
        return "\(chapterQuestions)|\(book)|\(scope.rawValue)|\(query)|\(chapter)|\(difficulty)|\(pendingOnly)|\(topicID)|\(excludedKindsText)|\(showArchived)|\(browsingKinds)|\(selectedKind)|\(homeRequests[.study]?.uuidString ?? "")" }
    private var layout: some View {
        NavigationSplitView(columnVisibility: $columns) {
            sidebar.textSelection(.disabled).navigationSplitViewColumnWidth(min: 175, ideal: 192, max: 240)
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
                            List { SavedResourceRows(editions: favoriteTab == .editions) { resource in
                                favoriteOpenRequest = FavoriteOpenRequest(resource: resource)
                                libraryBook = resource.subject
                                workspace = .resources
                            } }
                        }
                    }
                }.modifier(WorkspaceVisibility(active: workspace == .study))
                if let store {
                    KnowledgeView(refreshID:refreshID, homeRequest: homeRequests[.knowledge], command: exchangeRequest, commandToken: exchangeToken, onPracticeTopic: { source, point in
                        chooseBook(source); scope = .all; pendingOnly = false; topicID = point.id; expandedFilters = true
                    }, findRequest: findRequest, store: store, books: books, resources: installedBooks, currentQuestion: knowledgeQuestion.isEmpty ? selectedQuestion : knowledgeContext, active: workspace == .knowledge, linkedQuestion: knowledgeQuestion, linkedRequest: knowledgeLinkRequest, createRequest: knowledgeCreateRequest, privateRequest: privateKnowledgeRequest, onOpenQuestion: openPersonalQuestion)
                        .modifier(WorkspaceVisibility(active: workspace == .knowledge))
                    ResourceLibraryView(refreshID:refreshID, homeRequest: homeRequests[.resources], findRequest: findRequest, store: store, onOpen: { chooseBook($0) }, onChange: { Task { await refreshBooks() } }, embedded: true, isActive: workspace == .resources, onClose: { workspace = .study }, selectedTextbook: $libraryBook, favoriteOpenRequest: favoriteOpenRequest, onPaper: { version, chapter in
                        libraryPaperEdition = version; libraryPaperChapter = chapter; openPaperInline()
                    }, onEdition: { version in libraryPaperEdition = version; libraryPaperChapter = "" }, onReadOriginal: { version in openOriginalInline(version.editionID) })
                        .modifier(WorkspaceVisibility(active: workspace == .resources))
                    PersonalCenterView(refreshID:refreshID, homeRequest: homeRequests[.personal], store: store, onOpen: openPersonalQuestion, onPrivateBank: { name in chooseBook(name); showAllQuestions = true }, onPrivateKnowledge: { knowledgeQuestion = ""; privateKnowledgeRequest = UUID(); workspace = .knowledge }, onRestore: { Task { await refreshBooks() } }, embedded: true, isActive: workspace == .personal, onClose: { workspace = .study }, focusedPractice: focusedPractice)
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
                    ExchangeView(refreshID:refreshID, homeRequest: homeRequests[.exchange], request: exchangeRequest, token: exchangeToken, incomingFiles: $incomingFiles, store: store, textbook: book, mistakes: scope == .mistakes, onImport: { Task { await refreshBooks() } }, openImportedQuestion: openPersonalQuestion, embedded: true, isActive: workspace == .exchange, onClose: { workspace = .study })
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
                } label: { Image(systemName:"arrow.clockwise") }.studyShortcut("刷新当前页面").help("刷新当前页面").accessibilityLabel("刷新当前页面").buttonStyle(PointerButtonStyle(.automatic))
                Button { translationProgressOpen=true } label: { Label(InterfaceLanguage.text("翻译进度",locale.identifier),systemImage:"character.bubble") }.buttonStyle(PointerButtonStyle(.automatic))
                    .popover(isPresented:$translationProgressOpen) { ContentAdaptationProgressView { refreshID=UUID() } }
                Button { openOriginalInline(currentEdition?.editionID ?? LocalTextbookOriginal.edition) } label: { Label("教材原文", systemImage: "book.pages") }.buttonStyle(PointerButtonStyle(.automatic))
                Button { openPaperInline() } label: { Label("组卷模考", systemImage: "doc.badge.clock") }.disabled(store == nil).help("从当前教材或错题本组卷").buttonStyle(PointerButtonStyle(.automatic))
                Button { workspace = .exchange } label: { Label("导入与导出", systemImage: "square.and.arrow.up") }.disabled(store == nil).buttonStyle(PointerButtonStyle(.automatic))
            }
        }
    }
    private var loadedLayout: some View {
        toolbarLayout.sheet(item: $sheet) { item in if let store { workspaceSheet(item, store: store) } }
        .modifier(PrivateSyncBootstrap(store:store))
        .task {
            do {
                let initialWorkspace = CommandLine.arguments.first { $0.hasPrefix("--workspace-check=") }.flatMap { WorkspaceDestination(rawValue: String($0.dropFirst("--workspace-check=".count))) }
                let checking = CommandLine.arguments.contains("--ui-check") || initialWorkspace != nil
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
                    do { try await value.installBundledAnatomyPractice() }
                    catch { self.error = error.localizedDescription }
                }
                store = value; installedBooks = try await value.installedResources(); books = try await value.textbooks(); book = books.first ?? ""
                if let initialWorkspace { workspace = initialWorkspace }
                openNotificationPage()
            }
            catch { self.error = error.localizedDescription }
        }
        .task(id:locale.identifier) {
            while !Task.isCancelled {
                let available=await ContentTranslationAvailability.installedTargets(preferred:locale.identifier)
                guard !Task.isCancelled else {return}
                if available != adaptationTargets {ContentAdaptationCoordinator.retryUnavailable();adaptationTargets=available}
                do {try await Task.sleep(for:.seconds(60))} catch {return}
            }
        }
        .task(id: "\(store == nil)|\(locale.identifier)|\(refreshID)|\(adaptationTargets.joined(separator:","))") {
            guard let store else { return }
            do {
                // Changing language must keep the window interactive. Inventory runs
                // in this background task and must not wait for every translation job.
                try await Task.yield()
                for target in adaptationTargets {
                    try Task.checkCancellation()
                    try await ContentAdaptationCoordinator.rescan(store:store,language:target)
                }
            }
            catch is CancellationError { }
            catch { /* Foreground study remains usable; the next import/refresh resumes. */ }
        }
        .task(id: store == nil) {
            guard let store else { return }
            while !Task.isCancelled {
                RemoteAnnouncements.shared.refresh()
                if await PublicChapterUpdater.shared.refreshInstalled(store:store) { await refreshBooks() }
                await DriveQuestionSync.shared.synchronize(store: store)
                do { try await Task.sleep(for: .seconds(90)) } catch { return }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("MedCoreContentSourceChanged"))) { _ in refreshID=UUID() }
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("MedCore.privateSyncChanged")).debounce(for:.milliseconds(250),scheduler:RunLoop.main)) { _ in Task { await refreshBooks() } }
        .onReceive(NotificationCenter.default.publisher(for: Connectivity.changed)) { _ in
            RemoteAnnouncements.shared.refresh()
            if let store { Task { if await PublicChapterUpdater.shared.refreshInstalled(store:store) { await refreshBooks() }; await DriveQuestionSync.shared.synchronize(store: store) } }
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
            if old.workspace == new.workspace && old.book == new.book && old.chapter == new.chapter && old.topic == new.topic && old.kind == new.kind && old.all == new.all && old.expanded == new.expanded && old.libraryBook == new.libraryBook && old.scope == new.scope && old.studyHome == new.studyHome && old.catalog == new.catalog && old.catalogKinds == new.catalogKinds && old.catalogLevel == new.catalogLevel && old.chapterQuestions == new.chapterQuestions && old.subject == new.subject && old.edition == new.edition && old.catalogChapter == new.catalogChapter && old.section == new.section { return }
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
    @State private var homeRequests: [WorkspaceDestination: UUID] = [:]

    private func openHome(_ destination: WorkspaceDestination, studyScope: StudyScope = .all) {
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
    private var sidebar: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    sidebarHeading("学习")
                    ForEach(StudyScope.allCases, id: \.self) { value in
                        sidebarRow(navText(value.rawValue), icon: value.icon, selected: workspace == .study && scope == value) {
                            openHome(.study, studyScope: value)
                        }
                    }
                    sidebarRow(navText("组卷模考"), icon: "doc.badge.clock", selected: inlinePaperOpen) { openPaperInline() }
                    sidebarRow(navText("知识点"), icon: "text.book.closed", selected: workspace == .knowledge) {
                        openHome(.knowledge)
                    }
                    sidebarHeading("教材与题库")
                    VStack(alignment: .leading, spacing: 2) {
                        sidebarRow(InterfaceLanguage.format("全部教材（%lld）", locale.identifier, Int64(SubjectResourcePlan.builtIn.count)), icon: "books.vertical", selected: workspace == .resources && libraryBook == nil) { openHome(.resources) }
                        SidebarRowLabel(title: navText("切换已安装教材"), icon: "books.vertical", accessory: "chevron.up.chevron.down")
                            .accessibilityHidden(true)
                            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 5))
                            .overlay {
                                SidebarControl(title: navText("切换已安装教材")) { choosingInstalledBank.toggle() }
                            }
                            .popover(isPresented: $choosingInstalledBank) { installedBankPicker }
                        if let section = sidebarSubject {
                            DisclosureGroup {
                                sidebarContents(section)
                            } label: { SidebarRowLabel(title: CatalogLanguage.title(section.id, locale.identifier), icon: section.id.hasPrefix("私人 · ") ? "lock.doc" : "book.closed") }
                        }
                    }.disclosureGroupStyle(SidebarDisclosureStyle())
                    sidebarHeading("工作空间")
                    sidebarRow(navText("教材资源库"), icon: "books.vertical", selected: workspace == .resources) { openHome(.resources) }
                    sidebarRow(navText("个人管理"), icon: "person.crop.circle", selected: workspace == .personal) { openHome(.personal) }
                    sidebarRow(navText("导入与导出"), icon: "square.and.arrow.up", selected: workspace == .exchange) { openHome(.exchange) }
                }.padding(.horizontal, 8)
            }
            VStack(alignment: .leading, spacing: 2) {
                sidebarRow(navText("设置"), icon: "gearshape", selected: false) {
                    openSettings(); NotificationCenter.default.post(name: MedCoreSettings.showHome, object: nil)
                }
                HStack(spacing: 8) {
                    Circle().fill(.green).frame(width: 5, height: 5).frame(width: 18)
                    Text(navText("本机保存")); Spacer(); Image(systemName: "internaldrive")
                }.font(.caption).foregroundStyle(.secondary).padding(.horizontal, 8).frame(minHeight: 24)
            }.padding(.horizontal, 8).padding(.bottom, 6)

        }
    }
    private var sidebarSubject: TextbookSection? {
        let installed = TextbookSection.build(books, resources: installedBooks)
        if catalogActive, let subject = practiceCatalogSubject {
            return installed.first { $0.id == subject } ?? TextbookSection(id: subject, chapters: [])
        }
        return installed.first { section in section.chapters.contains { $0.id == book } }
    }

    private func selectTextbook(_ subject: String) {
        choosingInstalledBank = false
        inlinePaperOpen = false
        originalTextOpen = false
        openHome(.study)
        openSubject(subject)
    }

    private var installedBankPicker: some View {
        let installed = TextbookSection.build(books, resources: installedBooks)
        let installedNames = Set(installed.map(\.id))
        return ScrollView {
            VStack(alignment: .leading, spacing: 4) {
                if !installed.isEmpty {
                    sidebarHeading("已安装")
                    ForEach(installed) { section in
                        if SubjectResourcePlan.builtIn.contains(where: { $0.title == section.id }) {
                            textbookSwitchRow(section.id)
                        } else {
                            DisclosureGroup {
                                bankControls(section.chapters, menu: false)
                            } label: { CatalogLabel(section.id) }
                        }
                    }
                }
                ForEach(SubjectResourcePlan.categories) { category in
                    let remaining = category.courses.filter { !installedNames.contains($0.title) }
                    if !remaining.isEmpty {
                        DisclosureGroup {
                            ForEach(remaining) { course in
                                textbookSwitchRow(course.title, label: course.displayTitle)
                            }
                        } label: { CatalogLabel(category.title).font(.headline) }
                    }
                }
            }.padding(12)
        }.frame(width: 320, height: 430).disclosureGroupStyle(SidebarDisclosureStyle())
    }

    private func textbookSwitchRow(_ subject: String, label: String? = nil) -> some View {
        Button { selectTextbook(subject) } label: {
            SidebarRowLabel(title: CatalogLanguage.title(label ?? subject, locale.identifier), icon: "book.closed",
                            accessory: catalogActive && practiceCatalogSubject == subject ? "checkmark" : "chevron.forward")
        }.buttonStyle(HoverButtonStyle())
    }

    private func navText(_ key: String) -> String { InterfaceLanguage.text(key, locale.identifier) }
    private func sidebarHeading(_ title: String) -> some View {
        Text(navText(title)).font(.caption.weight(.semibold)).foregroundStyle(.secondary).padding(.leading, 8).padding(.top, 9)
    }
    private func sidebarRow(_ title: String, icon: String? = nil, selected: Bool, action: @escaping () -> Void) -> some View {
        SidebarRowLabel(title: CatalogLanguage.title(title, locale.identifier), icon: icon, selected: selected)
            .foregroundStyle(selected ? Color.accentColor : .primary)
            .accessibilityHidden(true)
            .background(selected ? Color.accentColor.opacity(0.1) : .clear, in: RoundedRectangle(cornerRadius: 5))
            .overlay { SidebarControl(title: title, icon: icon, selected: selected, action: action) }

    }
    @ViewBuilder private func sidebarContents(_ section: TextbookSection, menu: Bool = false) -> some View {
        if let versions = ApprovedTextbook.books[section.id],
           let edition = (catalogActive && practiceCatalogSubject == section.id ? currentEdition : nil)
                ?? versions.first(where: { $0.editionID == StudyEditionPreference.saved(section.id) })
                ?? versions.first(where: { version in installedBooks.contains { $0.questionCount > 0 && editionMatches($0, version) } })
                ?? versions.first {
            ForEach(edition.chapters, id: \.title) { entry in
                chapterControl(entry.title, menu: menu, selected: workspace == .study && catalogActive && practiceCatalogSubject == section.id && catalogChapter == entry.title) {
                    let level = catalogActive && currentEdition?.editionID == edition.editionID && practiceCatalogSubject == section.id ? catalogDifficulty : 0
                    openHome(.study); openSubject(section.id)
                    directoryEdition = edition.editionID; catalogChapter = entry.title; catalogDifficulty = level
                    catalogSection = entry.sections.isEmpty ? "" : nil
                }
            }
            if edition.chapters.isEmpty { CatalogLabel("章节目录待接入").foregroundStyle(.secondary) }
            let other = section.chapters.filter { item in
                guard let pack = installedBooks.first(where: { $0.displayTitle == item.id }), editionMatches(pack, edition) else { return false }
                return !edition.chapters.contains { $0.title == item.sidebarTitle || item.title.hasPrefix($0.title + " · ") }
            }
            if !other.isEmpty {
                if menu {
                    Menu("复习与其他题库") { bankControls(other, menu: true) }
                } else {
                    DisclosureGroup("复习与其他题库") { bankControls(other, menu: false) }
                }
            }
        } else if section.chapters.isEmpty { CatalogLabel("章节目录待接入")
        } else {
            bankControls(section.chapters, menu: menu)
        }
    }
    @ViewBuilder private func chapterControl(_ title: String, menu: Bool, selected: Bool, action: @escaping () -> Void) -> some View {
        if menu { Button(action: action) { CatalogLabel(title) } }
        else { sidebarRow(title, selected: selected, action: action) }
    }
    private func bankControls(_ items: [TextbookSection.Chapter], menu: Bool) -> some View {
        ForEach(items) { item in
            chapterControl(item.sidebarTitle, menu: menu, selected: workspace == .study && book == item.id && chapter.isEmpty) {
                choosingInstalledBank = false
                chooseBook(item.id)
            }
        }
    }
    private enum MistakeRemoval { case all, selection(Set<String>) }
    @State private var mistakeRemoval: MistakeRemoval?
    private var mistakeMenu: some View {
        Menu {
            Button("移除所选错题…") { mistakeRemoval = .selection(selectedIDs) }.disabled(selectedIDs.isEmpty)
            Button("清空错题本…", role: .destructive) { mistakeRemoval = .all }
        } label: { Label("管理错题", systemImage: "ellipsis.circle") }
        .menuStyle(.borderlessButton).fixedSize()
        .alert("移除错题标记？", isPresented: Binding(get: { mistakeRemoval != nil }, set: { if !$0 { mistakeRemoval = nil } }), presenting: mistakeRemoval) { action in
            Button("取消", role: .cancel) {}
            Button("移除", role: .destructive) {
                Task {
                    do {
                        switch action {
                        case .all: try await store?.clearMistakes()
                        case .selection(let ids): try await store?.removeMistakes(ids)
                        }
                    } catch { self.error = error.localizedDescription }
                }
            }
        } message: { action in
            switch action {
            case .all: Text("将清空所有教材的错题标记，保留题目、答题记录、收藏和笔记。")
            case .selection(let ids): Text("将移除所选的 \(ids.count) 条错题标记。")
            }
        }
    }
    @State private var browsingTextbookEditions = true
    @State private var editionShowsKinds = false
    @State private var practiceCatalogSubject: String?

    @State private var directoryEdition = ""
    @State private var directoryQuery = ""

    private var subjectMenu: some View {
        Menu {
            ForEach(SubjectResourcePlan.categories) { category in
                Menu {
                    ForEach(category.courses) { course in
                        Button {
                            openSubject(course.title)
                        } label: { CatalogLabel(course.displayTitle) }
                    }
                } label: { CatalogLabel(category.title) }
            }
        } label: { CatalogLabel("教材版本") }.controlSize(.small)
    }

    @ViewBuilder private var questionColumn: some View {
        if browsingTextbookEditions, scope == .all, practiceCatalogSubject == nil {
            VStack(alignment: .leading) {
                CatalogLabel("全部教材").font(.title3.weight(.semibold)).padding([.horizontal, .top], 12)
                if smartEnabled, let store {
                    FocusReviewCard(store: store, revision: practiceRevision, dueOnly: true).padding(.horizontal, 12)
                }
                List {
                    ForEach(SubjectResourcePlan.categories) { category in
                        DirectoryRow(title: category.title, expanded: courseGroups.contains(category.id)) {
                            if !courseGroups.insert(category.id).inserted { courseGroups.remove(category.id) }
                        }
                        if courseGroups.contains(category.id) {
                            ForEach(category.courses) { course in
                                DirectoryRow(title: course.displayTitle) { openSubject(course.title) }.padding(.leading, 14)
                            }
                        }
                    }
                }
            }
        } else if browsingTextbookEditions, scope == .all, let subject = practiceCatalogSubject {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Button { openSubject(nil) } label: { Image(systemName: "chevron.left") }
                        .accessibilityLabel("返回题库")
                    CatalogLabel(SubjectResourcePlan.builtIn.first { $0.title == subject }?.displayTitle ?? subject).font(.headline)
                    Spacer()
                    subjectMenu
                }
                if let versions = ApprovedTextbook.books[subject], let current = currentEdition {
                    Picker("教材版本", selection: Binding(get: { current.editionID }, set: { id in if let edition = versions.first(where: { $0.editionID == id }) { StudyEditionPreference.remember(edition) }; selectedKind = ""; directoryEdition = id; directoryQuery = ""; catalogChapter = ""; catalogSection = nil; catalogDifficulty = 0 })) {
                        ForEach(versions, id: \.editionID) { version in CatalogLabel(version.editionLabel).tag(version.editionID) }
                    }.labelsHidden()
                    if current.editionID == LocalTextbookOriginal.edition || current.editionID == LocalIllustratedTextbook.edition {
                        Button { openOriginalInline(current.editionID) } label: { Label("教材原文 · 在右侧打开", systemImage: "book.pages") }
                    }
                    if current.editionID == LocalIllustratedTextbook.edition { Text("含1道既有演示题的本版补充核验；不是教材原题，保留原身份与学习记录。").font(.caption).foregroundStyle(.secondary) }
                    Picker("浏览方式", selection: Binding(get: { editionShowsKinds }, set: { editionShowsKinds = $0; selectedKind = "" })) {
                        Text(navText("章节资源")).tag(false); Text(navText("全部题型")).tag(true)
                    }.pickerStyle(.segmented)
                    Picker("难度", selection: $catalogDifficulty) {
                        Text(navText("全部难度")).tag(0)
                        ForEach(1...5, id: \.self) { Text(NavigationInterfaceTranslations.difficultyLabel($0, locale.identifier)).tag($0) }
                    }.controlSize(.small)
                    if editionShowsKinds {
                        editionKindDirectory
                    } else {
                        editionDirectory(current)
                    }
                } else { CatalogLabel("章节目录待接入"); Spacer() }
            }.padding(10)
        } else { practiceColumn }
    }

    @ViewBuilder private var editionKindDirectory: some View {
        if !catalogChapter.isEmpty { CatalogLabel(catalogChapter).font(.headline) }
        if let section = catalogSection, !section.isEmpty { CatalogLabel(section).font(.callout) }
        if !selectedKind.isEmpty {
            DirectoryRow(title: navText("全部题型"), back: true) { selectedKind = "" }
            Text(navText(selectedKind)).font(.headline)
        }
        if loadedFilterKey != filterKey || (loading && questions.isEmpty) {
            Spacer()
        } else if selectedKind.isEmpty {
            List(kindOrder + kindCounts.keys.filter { !kindOrder.contains($0) }.sorted(), id: \.self) { kind in
                let count = kindCounts[kind, default: 0]
                Button { selectedKind = kind } label: {
                    HStack {
                        Text(navText(kind))
                        Spacer()
                        Text(InterfaceLanguage.format("%lld 题", locale.identifier, Int64(count))).monospacedDigit().foregroundStyle(.secondary)
                    }.contentShape(Rectangle())
                }.buttonStyle(HoverButtonStyle()).disabled(count == 0)
            }
        } else if questions.isEmpty {
            CatalogLabel(navText("当前范围暂无题目")).foregroundStyle(.secondary)
            Spacer()
        } else { questionRows }
    }

    @ViewBuilder private func editionDirectory(_ edition: ApprovedTextbook, showsQuestionRows: Bool = true) -> some View {
        if catalogChapter.isEmpty {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
                TextField(navText("查找章节"), text: $directoryQuery).textFieldStyle(.plain)
                if !directoryQuery.isEmpty {
                    Button { directoryQuery = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(HoverButtonStyle()).foregroundStyle(.secondary).accessibilityLabel(Text(navText("清空搜索")))
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 8))
            let matches: (String) -> Bool = { value in
                directoryQuery.isEmpty || value.localizedStandardContains(directoryQuery) ||
                    CatalogLanguage.title(value, locale.identifier).localizedStandardContains(directoryQuery)
            }
            let visible = edition.chapters.filter { matches($0.title) || $0.sections.contains(where: matches) }
            if visible.isEmpty {
                if edition.chapters.isEmpty { CatalogLabel("章节目录待接入") }
                else { ContentUnavailableView.search(text: directoryQuery) }
                Spacer()
            } else {
                ScrollViewReader { proxy in
                    List(visible, id: \.title) { item in
                        DirectoryRow(title: item.title) {
                            var transaction = Transaction(); transaction.disablesAnimations = true
                            withTransaction(transaction) {
                                catalogChapter = item.title
                                catalogSection = item.sections.isEmpty ? "" : nil
                            }
                        }.id(item.title)
                        if !directoryQuery.isEmpty {
                            ForEach(item.sections.filter(matches), id: \.self) { section in
                                DirectoryRow(title: section) {
                                    catalogChapter = item.title
                                    catalogSection = section
                                }.padding(.leading, 16)
                            }
                        }
                    }.onAppear { if let row = directoryReturnRow { proxy.scrollTo(row) } }
                }
            }
        } else {
            let sections = edition.chapters.first { $0.title == catalogChapter }?.sections ?? []
            DirectoryRow(title: navText("章节目录"), back: true) {
                directoryReturnRow = catalogChapter; catalogChapter = ""; catalogSection = nil
            }
            CatalogLabel(catalogChapter).font(.headline)
            if !sections.isEmpty {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach([""] + sections, id: \.self) { section in
                                Button {
                                    catalogSection = section
                                } label: {
                                    HStack {
                                        CatalogLabel(section.isEmpty ? navText("本章全部题目") : section)
                                        Spacer(minLength: 4)
                                        if catalogSection == section { Image(systemName: "checkmark") }
                                    }
                                    .padding(.horizontal, 8).padding(.vertical, 4)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(catalogSection == section ? Color.accentColor.opacity(0.12) : .clear,
                                                in: RoundedRectangle(cornerRadius: 5))
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(HoverButtonStyle()).textSelection(.disabled)
                                .accessibilityAddTraits(catalogSection == section ? .isSelected : [])
                                .id(section)
                            }
                        }
                    }
                    .frame(maxHeight: catalogSection == nil ? .infinity : 170, alignment: .top)
                    .onAppear { if let row = catalogSection ?? directoryReturnRow { proxy.scrollTo(row) } }
                }
            }
            if catalogSection != nil && showsQuestionRows {
                Divider()
                if loadedFilterKey != filterKey || (loading && questions.isEmpty) {
                    Spacer()
                } else if questions.isEmpty {
                    CatalogLabel(navText("当前范围暂无题目")).foregroundStyle(.secondary); Spacer()
                } else { questionRows }
            }
        }
    }
    private var practiceColumn: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    CatalogLabel(scope == .all ? bankTitle : scope.rawValue).font(.headline).lineLimit(2)
                    Spacer()
                    if scope == .all { subjectMenu }
                    if scope == .mistakes { mistakeMenu } }
                if scope == .mistakes, smartEnabled, let store {
                    FocusReviewCard(store: store, book: book, edition: activeResource?.catalogEditionID ?? "", revision: practiceRevision).id(book)
                }
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
                    TextField(navText("搜索当前题库"), text: $query).textFieldStyle(.plain).focused($searchFocused)
                    VoiceSearchButton(query:$query, active:workspace == .study)
                    if !query.isEmpty {
                        Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                            .buttonStyle(HoverButtonStyle()).foregroundStyle(.secondary).accessibilityLabel(Text(verbatim: navText("清空搜索")))
                    }
                }
                .padding(.horizontal, 10).padding(.vertical, 8)
                .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(searchFocused ? Color.accentColor.opacity(0.65) : Color.primary.opacity(0.10)))
                SearchCompletions(query: $query, context: book, focused: searchFocused)
                HStack {
                    Group { if kindDirectory { Text(InterfaceLanguage.format("%lld 题", locale.identifier, Int64(kindCounts.values.reduce(0,+)))) } else { Text(InterfaceLanguage.format("已载入 %lld 题", locale.identifier, Int64(questions.count))) } }.font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button { expandedFilters.toggle() } label: { Label(navText("筛选"), systemImage: "line.3.horizontal.decrease") }.buttonStyle(PointerButtonStyle(.bordered)).controlSize(.small).tint(expandedFilters ? Color.accentColor : .secondary)
                }
                if expandedFilters {
                    Picker("章节", selection: $chapter) { Text(navText("全部章节")).tag(""); if !chapter.isEmpty && !chapters.contains(chapter) { Text(chapter).tag(chapter) }; ForEach(chapters, id: \.self) { CatalogLabel(ChapterDirectory.practiceLabel($0, edition: activeResource?.textbookID)).tag($0) } }.controlSize(.small)
                    Picker("考点", selection: $topicID) { Text(navText("全部考点")).tag(""); if let title = selectedSectionTitle, !topicChoices.contains(where: { $0.id == topicID }) { CatalogLabel(title).tag(topicID) }; ForEach(topicChoices.filter { chapter.isEmpty || $0.chapter == chapter }) { point in Text("\(point.name)（\(point.count)题）").tag(point.id) } }.controlSize(.small)
                    Menu {
                        ForEach(["单选","多选","判断","配伍","填空","名词解释","简答","论述"],id: \.self) { kind in
                            Toggle(isOn: Binding(get:{!excludedKinds.contains(kind)},set:{ include in
                                var excluded = excludedKinds
                                if include { excluded.remove(kind) } else { excluded.insert(kind) }
                                excludedKindsText = excluded.sorted().joined(separator:"|"); anchor = 0
                            })) { Text(navText(kind)) }
                        }
                        Button("包含全部题型") { excludedKindsText = "" }
                    } label: { Text(navText(excludedKinds.isEmpty ? "题型 · 全部" : "题型 · 已筛选")) }.controlSize(.small)
                    Picker("难度", selection: $difficulty) { Text(navText("全部难度")).tag(0); ForEach(1...5, id: \.self) { Text(NavigationInterfaceTranslations.difficultyLabel($0, locale.identifier)).tag($0) } }.controlSize(.small)
                    if scope == .all { Toggle("包含归档题", isOn: $showArchived).toggleStyle(.checkbox).font(.caption) }
                    Toggle("仅未掌握", isOn: $pendingOnly).font(.caption).toggleStyle(.checkbox)
                }
            }.padding(14)
            Divider()
            if topicDirectory && (!chapters.isEmpty || loading) {
                List {
                    if chapter.isEmpty {
                        DirectoryRow(title: navText("全部题型")) { selectedKind = ""; anchor = 0; showAllQuestions = true }
                        ForEach(chapters, id: \.self) { name in
                            DirectoryRow(title: ChapterDirectory.practiceLabel(name, edition: activeResource?.textbookID)) { openInstalledChapter(name) }
                        }
                    } else {
                        DirectoryRow(title: navText("章节目录"), back: true) { chapter = ""; topicID = ""; anchor = 0 }
                        DirectoryRow(title: navText("本章全部题目")) { chapterQuestions = true }
                        ForEach((sectionChoices[chapter] ?? [:]).keys.sorted(by: ChapterDirectory.precedes), id: \.self) { title in
                            DirectoryRow(title: title) { topicID = sectionChoices[chapter]?[title] ?? ""; anchor = 0 }
                        }
                    }
                }
                .focusedValue(\.pasteQuestions, { sheet = .paste })
            } else {
            if browsingKinds && !selectedKind.isEmpty {
                Button { selectedKind = ""; anchor = 0 } label: { Label(navText("全部题型"), systemImage: "chevron.left"); Text(navText(selectedKind)) }.buttonStyle(HoverButtonStyle()).padding(6)
            } else if scope == .all && query.isEmpty {
                Button {
                    if chapterQuestions && chapter.isEmpty, let pack = activeResource,
                       let edition = ApprovedTextbook.books[pack.subjectTitle]?.first(where: { editionMatches(pack, $0) }) {
                        openSubject(pack.subjectTitle); directoryEdition = edition.editionID; return
                    }
                    if chapterQuestions && chapter.isEmpty && chapters.isEmpty { openSubject(nil) }
                    difficulty = 0; pendingOnly = false
                    if chapterQuestions && (sectionChoices[chapter] ?? [:]).isEmpty { chapter = "" }; chapterQuestions = false; topicID = ""; selectedKind = ""; showAllQuestions = false
                } label: {
                    HStack { Image(systemName: "chevron.left"); Text(navText("章节目录")); if let selectedSectionTitle { CatalogLabel(selectedSectionTitle) } }
                }.buttonStyle(HoverButtonStyle())
            }
            if kindDirectory {
                List(visibleKinds, id: \.self) { kind in
                    Button { anchor = 0; selectedKind = kind } label: {
                        HStack {
                            Text(navText(kind))
                            Spacer()
                            Text(InterfaceLanguage.format("%lld 题", locale.identifier, Int64(kindCounts[kind] ?? 0))).monospacedDigit().foregroundStyle(.secondary)
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                        }.contentShape(Rectangle())
                    }.buttonStyle(HoverButtonStyle())
                }.listStyle(.inset).focusedValue(\.pasteQuestions, { sheet = .paste })
            } else {
                questionRows
            }
            }
            if (kindDirectory ? kindCounts.isEmpty : questions.isEmpty) && !loading { Label(navText(query.isEmpty ? "当前范围暂无题目" : "没有匹配结果，可点选上方联想词或放宽筛选"),
                      systemImage: query.isEmpty ? "tray" : "magnifyingglass")
                    .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity).padding(14)
                    .background(.quaternary.opacity(0.25), in: RoundedRectangle(cornerRadius: 10))
                    .padding(.horizontal, 14).padding(.bottom, 12) }
        }.background(Color(nsColor: .controlBackgroundColor))
    }
    @ViewBuilder private var questionRows: some View {
            ScrollViewReader { proxy in
            List(selection: Binding(get: { selectedIDs }, set: { ids in
                let previous = selectedIDs
                selectedIDs = ids
                if let id = ids.subtracting(previous).first, ids.count == 1 {
                    selection = id
                    if !query.isEmpty, let store { Task { try? await store.recordSearchOpen(id) } }
                } else if selection.map(ids.contains) != true {
                    selection = questions.first { ids.contains($0.id) }?.id
                }
            })) {
                ForEach(questions) { question in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("#\(String(question.localID))")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                        QuestionTranslation(question: question, source: question.prompt) { Text(verbatim: $0).help($0) }
                            .lineLimit(2)
                            .font(.callout)
                            .layoutPriority(1)
                        Spacer(minLength: 2)
                        Text(NavigationInterfaceTranslations.difficultyLabel(question.difficulty, locale.identifier))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .fixedSize()
                        if let choice = answers[question.id] {
                            let correct = choice == question.answer
                            Image(systemName: correct ? "checkmark.circle.fill" : "xmark.circle.fill")
                                .foregroundStyle(correct ? .green : .orange)
                                .accessibilityLabel(correct ? "答对" : "答错")
                        }
                    }
                    .padding(.vertical, 3)
                    .contentShape(Rectangle()).textSelection(.disabled)
                    .id(question.id).tag(question.id)
                    .task(id: question.id == questions.last?.id && workspace == .study && hasMore && loadedFilterKey == filterKey ? filterKey : nil) {
                        let key = filterKey
                        guard question.id == questions.last?.id, workspace == .study, hasMore, loadedFilterKey == key else { return }
                        do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
                        guard !Task.isCancelled, workspace == .study, filterKey == key, questions.last?.id == question.id else { return }
                        await load(more: true)
                    }
                }
            }.listStyle(.inset)
            .focused($listFocused)
            .answerOptionKeys(count: selectedQuestion?.options.count ?? 0,
                              enabled: listFocused && workspace == .study && selectedIDs.count == 1 && sheet == nil
                                  && selectedQuestion.map { !$0.needsAnswerKey && answers[$0.id] == nil && ["单选","多选","判断"].contains($0.kind) } == true) { index in
                if let id = selectedQuestion?.id { listOptionKeys.send((id, index)) }
            }
            .focusedValue(\.pasteQuestions, { sheet = .paste })
            .focusedValue(\.copyQuestions, selectedIDs.isEmpty ? nil : { copySelectedQuestions() })
            .task(id: scrollToQuestion) { if let id = scrollToQuestion { await Task.yield(); proxy.scrollTo(id); scrollToQuestion = nil } }
            }
            if selectedIDs.count > 1 {
                HStack {
                    Text("已选 \(selectedIDs.count) 题").foregroundStyle(.secondary)
                    Spacer()
                    Button("复制所选题目") { copySelectedQuestions() }
                }.font(.caption).padding(.horizontal, 12).padding(.vertical, 5)
            }
            if hasMore { Divider(); Button(navText("加载更多题目")) { Task { await load(more: true) } }.buttonStyle(HoverButtonStyle()).font(.callout).padding(12).disabled(loading) }
    }
    private func copySelectedQuestions() {
        let contents = questions.filter { selectedIDs.contains($0.id) }.map { q in
            ([q.prompt] + q.options.enumerated().map { i, option in
                let label = i < 26 ? String(UnicodeScalar(65 + i)!) : String(i + 1)
                return label + ". " + option
            }).joined(separator: "\n")
        }.joined(separator: "\n\n")
        guard !contents.isEmpty else { return }
        let rows = questions.filter { selectedIDs.contains($0.id) }.map(ExchangeQuestion.init(question:))
        NSPasteboard.general.clearContents()
        if let data = try? JSONEncoder().encode(rows) { NSPasteboard.general.setData(data, forType: PasteQuestionsView.type) }
        NSPasteboard.general.setString(contents, forType: .string)
    }
    private var displayedDetailQuestion: Question? { detachedQuestion ?? selectedQuestion ?? lastDetailQuestion }
    private var detailMode: StudyPanePolicy.Mode {
        StudyPanePolicy.mode(catalog: catalogActive, chapterSelected: !catalogChapter.isEmpty,
            kinds: editionShowsKinds, loading: loading, current: catalogDirectoryReady || loadedFilterKey == filterKey,
            failed: loadFailureKey == filterKey, questionCount: questions.count, hasSelection: selectedQuestion != nil)
    }
    private func openPaperInline() {
        if paperContext == nil {
            let library = workspace == .resources && libraryBook != nil
            let edition = library ? (libraryPaperEdition?.subject == libraryBook ? libraryPaperEdition : libraryBook.flatMap { ApprovedTextbook.books[$0]?.first }) : (workspace == .study && catalogActive ? currentEdition : nil)
            let choosingBook = workspace == .study && catalogActive && practiceCatalogSubject == nil
            paperContext = InlinePaperContext(textbook: library ? (libraryBook ?? "") : (choosingBook ? "" : book),
                mistakes: !library && scope == .mistakes, edition: edition,
                chapter: library ? libraryPaperChapter : (edition == nil ? chapter : catalogChapter),
                section: library ? "" : (edition == nil ? (activeResource == nil ? topicID : selectedSectionTitle ?? "") : catalogSection ?? ""))
        }
        paperReturnWorkspace = workspace
        originalTextOpen = false; inlinePaperOpen = true; workspace = .study
    }
    private func returnFromPaper() {
        inlinePaperOpen = false
        workspace = paperReturnWorkspace
    }
    private func openOriginalInline(_ edition: String) {
        originalReturnWorkspace = workspace
        originalTextEdition = edition; originalTextPage = nil
        inlinePaperOpen = false; originalTextOpen = true; readerSuppressedKey = nil; workspace = .study
    }
    private func returnFromOriginal() {
        originalTextOpen = false; readerSuppressedKey = filterKey
        workspace = originalReturnWorkspace
    }
    private var readerWanted: Bool { !inlinePaperOpen && StudyPanePolicy.showsReader(explicit:originalTextOpen, automatic:detailMode, suppressed:readerSuppressedKey == filterKey) }
    private var questionWanted: Bool { !inlinePaperOpen && StudyPanePolicy.showsQuestion(explicit:originalTextOpen, automatic:detailMode) }
    private var studyDetail: some View {
        ZStack {
            if let context = paperContext, let store {
                DetachablePane(title: navText("组卷模考"), language: locale.identifier, onDetachedChange: { paperDetached = $0 }) {
                    PaperView(store: store, textbook: context.textbook, mistakes: context.mistakes,
                        books: books, resources: installedBooks, edition: context.edition,
                        chapter: context.chapter, section: context.section, embedded: true, isInteractive: paperDetached || (inlinePaperOpen && workspace == .study && !(scope == .favorites && favoriteTab != .questions)), onClose: returnFromPaper)
                }.opacity(inlinePaperOpen ? 1 : 0).allowsHitTesting(inlinePaperOpen)
                    .accessibilityHidden(!inlinePaperOpen)
            }
            VStack(spacing: 4) {
                if originalTextOpen {
                    HStack {
                        Button(navText("返回原题 / 目录"), systemImage: "arrow.left") { returnFromOriginal() }
                        Spacer()
                        Text(navText("教材已在主窗口右侧打开；拖出仅在主动操作后发生。")).font(.caption).foregroundStyle(.secondary)
                    }.padding(.horizontal, 12)
                }
                InlineTextbookPane(edition: originalTextOpen ? originalTextEdition : currentEdition?.editionID ?? "",
                    heading: originalTextOpen ? "" : catalogSection.flatMap { $0.isEmpty ? nil : $0 } ?? catalogChapter, active: readerWanted, markStore: store)
            }.opacity(readerWanted ? 1 : 0).allowsHitTesting(readerWanted)
                .accessibilityHidden(!readerWanted)
            DetachablePane(title: navText("做题"), language: locale.identifier, onDetachedChange: { outside in
                if outside { detachedQuestion = selectedQuestion ?? lastDetailQuestion; detachedStartedAt = startedAt }
                else { detachedQuestion = nil }
            }) {
                if let question = displayedDetailQuestion, let store {
            QuestionStudyDetail(listOptionKeys: listOptionKeys, noteRequest: noteRequest, query: query, question: question, resource: installedBooks.first { $0.displayTitle == question.textbook }, store: store, answer: answers[question.id], saving: saving.contains(question.id), onAnswer: { submit($0, question: question) }, onKnowledge: { create in knowledgeContext = question; knowledgeQuestion = question.id; knowledgeLinkRequest=UUID(); workspace = .knowledge; if create { knowledgeCreateRequest = UUID() } }, onMixedCompleted: { correct in answers[question.id] = correct ? question.answer : -999 }, expanded: expandedQuestion, onExpand: { expandedQuestion.toggle() }, onArchive: { Task { do { try await store.setArchive(question.id, prompt: question.prompt) } catch { self.error = error.localizedDescription } } }, onNext: { if detachedQuestion == nil { nextQuestion() } }, onPrevious: { if detachedQuestion == nil { previousQuestion() } }, autofocus: questionWanted && workspace == .study && !searchFocused && !listFocused, isActive: detachedQuestion != nil || (questionWanted && workspace == .study && !(scope == .favorites && favoriteTab != .questions)), onPersonalChange: { if scope == .favorites || pendingOnly { Task { await load() } } }, onKeyCompleted: { updated in
                if let index = questions.firstIndex(where: { $0.id == updated.id }) { questions[index] = updated }
            }, onSaveFailure: { error = $0 }, retainedForReview: retainedMistakeID == question.id).id(question.id)
                    if detachedQuestion != nil {
                        Text(navText("此窗口保留原题；返回主窗后可切换下一题。")).font(.caption).foregroundStyle(.secondary)
                    }
                } else { Text(navText("选择题目后可在此作答。")) }
            }.opacity(questionWanted ? 1 : 0).allowsHitTesting(questionWanted)
                .accessibilityHidden(!questionWanted)
            if !inlinePaperOpen && !readerWanted && !questionWanted {
                if loadFailureKey == filterKey {
                    ContentUnavailableView(navText("题目未能载入"),systemImage:"exclamationmark.triangle",description:Text(navText("读取失败，未当作零题打开原文。请重选范围后重试。")))
                } else {
                    ContentUnavailableView(navText(catalogActive ? (editionShowsKinds ? "请选择题型" : "章节目录") : "选择教材或题目"),systemImage:"book")
                }
            }
        }.onChange(of:filterKey) { originalTextOpen = false; inlinePaperOpen = false; readerSuppressedKey = nil }
        .onChange(of:selectedQuestion?.id,initial:true) { _,_ in
            if let selectedQuestion { lastDetailQuestion=selectedQuestion }
        }
    }
    @ViewBuilder private func workspaceSheet(_ item: WorkspaceSheet, store: Store) -> some View {
        switch item {
        case .paste:
            PasteQuestionsView(store: store, initialBook: activeResource?.subjectTitle ?? book) { target in
                scope = .all; pendingOnly = false
                chooseBook(target)
                Task { await refreshBooks() }
            }
        }
    }
    private func openPersonalQuestion(_ q: Question) {
        workspace = .study; scope = .all; chapterQuestions = false; topicID = ""; query = ""; chapter = ""; difficulty = 0; pendingOnly = false
        browsingTextbookEditions = false; showAllQuestions = true; selectedKind = q.kind; anchor = q.localID - 1; book = q.textbook; questions = [q]; selectOne(q.id); importedTarget = (filterKey, q); scrollToQuestion = q.id
        Task { await load() }
    }
    private func chooseBook(_ title: String) {
        inlinePaperOpen = false; originalTextOpen = false
        openHome(.study); browsingTextbookEditions = false; book = title
        chapterQuestions = true
        if let pack = activeResource, let edition = ApprovedTextbook.books[pack.subjectTitle]?.first(where: { editionMatches(pack, $0) }) {
            StudyEditionPreference.remember(edition)
        }
    }
    private func refreshBooks() async {
        guard let store else { return }
        pages.removeAll()
        refreshID = UUID()
        do { installedBooks = try await store.installedResources(); books = try await store.textbooks(); if !books.contains(book) { book = books.first ?? "" }; await load() } catch { self.error = error.localizedDescription }
    }
    @MainActor private func load(more: Bool = false, preserveReview: Bool = false) async {
        guard let store, catalogActive || !book.isEmpty else { return }
        if more && (loading || !hasMore || loadedFilterKey != filterKey) { return }
        // Only a chapter directory is on screen; wait until a section or 题型 leaf is chosen.
        if !more, catalogActive, !catalogLeaf, !editionShowsKinds {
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
            return
        }
        let token = UUID(); requestID = token; let key = filterKey
        let reviewQuestion = scope == .mistakes && loadedFilterKey == key && (preserveReview || retainedMistakeID != nil) ? selectedQuestion : nil
        let reviewIndex = questions.firstIndex { $0.id == selection } ?? 0
        if loadedFilterKey != key { retainedMistakeID = nil }
        loading = true; loadFailureKey = nil
        defer { if requestID == token { loading = false } }
        do {
            if catalogActive {
                let level = catalogDifficulty
                var cursor = more ? editionPages : EditionPracticePages()
                var rows = [Question]()
                var counts = [String: Int]()
                if (catalogLeaf || editionShowsKinds), let edition = currentEdition {
                    if !more {
                        cursor = try await EditionPracticePages.prepare(store: store, edition: edition, chapter: catalogChapter, section: catalogSection ?? "", packs: installedBooks)
                    }
                    if editionShowsKinds && selectedKind.isEmpty {
                        counts = try await store.questionKindCounts(in: cursor.sources, excluded: excludedKinds, hideArchived: !showArchived, difficulty: level)
                    } else {
                        rows = try await cursor.next(store: store, excluded: excludedKinds, hideArchived: !showArchived, kind: editionShowsKinds ? selectedKind : "", difficulty: level)
                    }
                }
                guard key == filterKey, requestID == token, !Task.isCancelled else { return }
                kindCounts = counts; editionPages = cursor; hasMore = catalogLeaf && cursor.hasMore; loadedFilterKey = key
                if more { questions += rows } else { questions = rows }
                if !questions.contains(where: { $0.id == selection }) { selectOne(questions.first?.id) }
                return
            }
            let counts = kindDirectory ? try await store.questionKindCounts(textbook: book, pendingOnly: pendingOnly, search: query, chapter: chapter, difficulty: difficulty, topicID: topicID, excludedKinds: excludedKinds, hideArchived: !showArchived) : [:]
            guard requestID == token, key == filterKey, !Task.isCancelled else { return }
            let rows = kindDirectory ? [] : try await store.browse(textbook: book, after: more ? questions.last?.localID ?? 0 : anchor, mistakes: scope == .mistakes, favorites: scope == .favorites, pendingOnly: pendingOnly, search: query, chapter: chapter, difficulty: difficulty, topicID: topicID, excludedKinds: excludedKinds, hideArchived: scope == .all && !showArchived, kind: browsingKinds ? selectedKind : "")
            guard requestID == token, key == filterKey, !Task.isCancelled else { return }
            hasMore = rows.count == 50
            if more { questions += rows } else {
                let choices = try await store.topics(textbook: book)
                let available = try await store.chapters(textbook: book)
                var keepReview = false
                if let reviewQuestion, selection == reviewQuestion.id, !rows.contains(where: { $0.id == reviewQuestion.id }) {
                    keepReview = try await !store.isMistake(reviewQuestion.id)
                }
                guard requestID == token, key == filterKey, !Task.isCancelled else { return }
                kindCounts = counts
                topicChoices = choices
                let edition = activeResource?.textbookID
                var sectionIDs: [String:[String:[String]]] = [:]
                for point in choices {
                    if let section = ChapterDirectory.sectionTitle(topic: point.name, chapter: point.chapter, subject: activeResource?.subjectTitle ?? book, edition: edition, catalogEdition: activeResource?.catalogEditionID) {
                        sectionIDs[point.chapter, default: [:]][section, default: []].append(point.id)
                    }
                }
                sectionChoices = sectionIDs.mapValues { $0.mapValues { $0.sorted().joined(separator: ",") } }
                chapters = available.sorted {
                    ChapterDirectory.precedes(ChapterDirectory.practiceLabel($0, edition: edition),
                                              ChapterDirectory.practiceLabel($1, edition: edition))
                }
                loadedFilterKey = key
                questions = rows
                if let reviewQuestion, selection == reviewQuestion.id, keepReview {
                    questions.insert(reviewQuestion, at: min(reviewIndex, questions.count))
                    retainedMistakeID = reviewQuestion.id
                    pages.removeValue(forKey: key)
                } else { retainedMistakeID = nil }
                if let target = importedTarget, target.key == key {
                    // A direct link can open an archived question or an excluded type.
                    if !questions.contains(where: { $0.id == target.question.id }) { questions.insert(target.question, at: 0) }
                    selectOne(target.question.id); scrollToQuestion = target.question.id
                }
                importedTarget = nil
                selectedIDs.formIntersection(questions.map(\.id))
            }
            if !questions.contains(where: { $0.id == selection }) { selectOne(questions.first?.id) }
        } catch {
            if requestID == token && key == filterKey && !Task.isCancelled {
                if !more && reviewQuestion == nil { kindCounts = [:]; questions = []; selectOne(nil); loadedFilterKey = key; hasMore = false }
                loadFailureKey = key
                self.error = error.localizedDescription
            }
        }
    }
    private func submit(_ choice: Int, question: Question) {
        guard let store, StudyPanePolicy.canSubmit(id:question.id, answered:Set(answers.keys), saving:saving) else { return }
        saving.insert(question.id)
        let elapsed = max(0, Date().timeIntervalSince(detachedQuestion?.id == question.id ? detachedStartedAt : startedAt))
        Task {
            defer { saving.remove(question.id) }
            do { try await store.recordAnswer(question, choice: choice, elapsed: elapsed); answers[question.id] = choice }
            catch { self.error = error.localizedDescription }
        }
    }
    private func previousQuestion() {
        guard let selection, let index = questions.firstIndex(where: { $0.id == selection }), index > 0 else { return }
        selectOne(questions[index - 1].id)
    }
    private func nextQuestion() {
        guard let selection, let index = questions.firstIndex(where: { $0.id == selection }) else { return }
        if index + 1 < questions.count { selectOne(questions[index + 1].id) }
        else if hasMore { Task { await load(more: true); if index + 1 < questions.count { selectOne(questions[index + 1].id) } } }
        else {
            let next = questions.first { $0.id != retainedMistakeID }?.id
            answers = [:]; selectOne(next); startedAt = Date()
        }
    }
}

