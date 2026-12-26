import SwiftUI
import AppKit
import MedCoreCore

extension StudyView {
    var displayedDetailQuestion: Question? { detachedQuestion ?? selectedQuestion ?? lastDetailQuestion }

    var detailMode: StudyPanePolicy.Mode {
        StudyPanePolicy.mode(catalog: catalogActive, chapterSelected: !catalogChapter.isEmpty,
            kinds: editionShowsKinds, loading: loading, current: catalogDirectoryReady || loadedFilterKey == filterKey,
            failed: loadFailureKey == filterKey, questionCount: questions.count, hasSelection: selectedQuestion != nil)
    }

    func openPaperInline() {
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

    func returnFromPaper() {
        inlinePaperOpen = false
        workspace = paperReturnWorkspace
    }

    func openOriginalInline(_ edition: String) {
        originalReturnWorkspace = workspace
        originalTextEdition = edition; originalTextPage = nil
        inlinePaperOpen = false; originalTextOpen = true; readerSuppressedKey = nil; workspace = .study
    }

    func returnFromOriginal() {
        originalTextOpen = false; readerSuppressedKey = filterKey
        workspace = originalReturnWorkspace
    }

    var readerWanted: Bool { !inlinePaperOpen && StudyPanePolicy.showsReader(explicit: originalTextOpen, automatic: detailMode, suppressed: readerSuppressedKey == filterKey) }
    var questionWanted: Bool { !inlinePaperOpen && StudyPanePolicy.showsQuestion(explicit: originalTextOpen, automatic: detailMode) }

    var studyDetail: some View {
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
                    QuestionStudyDetail(listOptionKeys: listOptionKeys, noteRequest: noteRequest, query: query, question: question, resource: installedBooks.first { $0.displayTitle == question.textbook }, store: store, answer: answers[question.id], saving: saving.contains(question.id), onAnswer: { submit($0, question: question) }, onKnowledge: { create in knowledgeContext = question; knowledgeQuestion = question.id; knowledgeLinkRequest = UUID(); workspace = .knowledge; if create { knowledgeCreateRequest = UUID() } }, onMixedCompleted: { correct in answers[question.id] = correct ? question.answer : -999 }, expanded: expandedQuestion, onExpand: { expandedQuestion.toggle() }, onArchive: { Task { do { try await store.setArchive(question.id, prompt: question.prompt) } catch { self.error = error.localizedDescription } } }, onNext: { if detachedQuestion == nil { nextQuestion() } }, onPrevious: { if detachedQuestion == nil { previousQuestion() } }, autofocus: questionWanted && workspace == .study && !searchFocused && !listFocused, isActive: detachedQuestion != nil || (questionWanted && workspace == .study && !(scope == .favorites && favoriteTab != .questions)), onPersonalChange: { if scope == .favorites || pendingOnly { Task { await load() } } }, onKeyCompleted: { updated in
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
                    ContentUnavailableView(navText("题目未能载入"), systemImage: "exclamationmark.triangle", description: Text(navText("读取失败，未当作零题打开原文。请重选范围后重试。")))
                } else {
                    ContentUnavailableView(navText(catalogActive ? (editionShowsKinds ? "请选择题型" : "章节目录") : "选择教材或题目"), systemImage: "book")
                }
            }
        }.onChange(of: filterKey) { originalTextOpen = false; inlinePaperOpen = false; readerSuppressedKey = nil }
        .onChange(of: selectedQuestion?.id, initial: true) { _, _ in
            if let selectedQuestion { lastDetailQuestion = selectedQuestion }
        }
    }

    @ViewBuilder func workspaceSheet(_ item: WorkspaceSheet, store: Store) -> some View {
        switch item {
        case .paste:
            PasteQuestionsView(store: store, initialBook: activeResource?.subjectTitle ?? book) { target in
                scope = .all; pendingOnly = false
                chooseBook(target)
                Task { await refreshBooks() }
            }
        }
    }

    func openPersonalQuestion(_ q: Question) {
        workspace = .study; scope = .all; chapterQuestions = false; topicID = ""; query = ""; chapter = ""; difficulty = 0; pendingOnly = false
        browsingTextbookEditions = false; showAllQuestions = true; selectedKind = q.kind; anchor = q.localID - 1; book = q.textbook; questions = [q]; selectOne(q.id); importedTarget = (filterKey, q); scrollToQuestion = q.id
        Task { await load() }
    }

    func chooseBook(_ title: String) {
        inlinePaperOpen = false; originalTextOpen = false
        openHome(.study); browsingTextbookEditions = false; book = title
        chapterQuestions = true
        if let pack = activeResource, let edition = ApprovedTextbook.books[pack.subjectTitle]?.first(where: { editionMatches(pack, $0) }) {
            StudyEditionPreference.remember(edition)
        }
    }

    func refreshBooks() async {
        guard let store else { return }
        pages.removeAll()
        refreshID = UUID()
        do { installedBooks = try await store.installedResources(); books = try await store.textbooks(); if !books.contains(book) { book = books.first ?? "" }; await load() } catch { self.error = error.localizedDescription }
    }

    @MainActor func load(more: Bool = false, preserveReview: Bool = false) async {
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
                var cursor = more ? editionPages : EditionPracticePages()
                var rows = [Question]()
                var counts = [String: Int]()
                if (catalogLeaf || editionShowsKinds), let edition = currentEdition {
                    if !more {
                        cursor = try await EditionPracticePages.prepare(store: store, edition: edition, chapter: catalogChapter, section: catalogSection ?? "", packs: installedBooks)
                    }
                    if editionShowsKinds && selectedKind.isEmpty {
                        counts = try await store.questionKindCounts(in: cursor.sources, excluded: excludedKinds, hideArchived: !showArchived)
                    } else {
                        rows = try await cursor.next(store: store, excluded: excludedKinds, hideArchived: !showArchived, kind: editionShowsKinds ? selectedKind : "")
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
                var sectionIDs: [String: [String: [String]]] = [:]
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

    func submit(_ choice: Int, question: Question) {
        guard let store, StudyPanePolicy.canSubmit(id: question.id, answered: Set(answers.keys), saving: saving) else { return }
        saving.insert(question.id)
        let elapsed = max(0, Date().timeIntervalSince(detachedQuestion?.id == question.id ? detachedStartedAt : startedAt))
        Task {
            defer { saving.remove(question.id) }
            do { try await store.recordAnswer(question, choice: choice, elapsed: elapsed); answers[question.id] = choice }
            catch { self.error = error.localizedDescription }
        }
    }

    func previousQuestion() {
        guard let selection, let index = questions.firstIndex(where: { $0.id == selection }), index > 0 else { return }
        selectOne(questions[index - 1].id)
    }

    func nextQuestion() {
        guard let selection, let index = questions.firstIndex(where: { $0.id == selection }) else { return }
        if index + 1 < questions.count { selectOne(questions[index + 1].id) }
        else if hasMore { Task { await load(more: true); if index + 1 < questions.count { selectOne(questions[index + 1].id) } } }
        else {
            let next = questions.first { $0.id != retainedMistakeID }?.id
            answers = [:]; selectOne(next); startedAt = Date()
        }
    }
}
