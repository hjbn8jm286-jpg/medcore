import SwiftUI
import AppKit
import MedCoreCore

extension StudyView {
    @ViewBuilder var questionColumn: some View {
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
                    Picker("教材版本", selection: Binding(get: { current.editionID }, set: { id in if let edition = versions.first(where: { $0.editionID == id }) { StudyEditionPreference.remember(edition) }; selectedKind = ""; directoryEdition = id; directoryQuery = ""; catalogChapter = ""; catalogSection = nil })) {
                        ForEach(versions, id: \.editionID) { version in CatalogLabel(version.editionLabel).tag(version.editionID) }
                    }.labelsHidden()
                    if current.editionID == LocalTextbookOriginal.edition || current.editionID == LocalIllustratedTextbook.edition {
                        Button { openOriginalInline(current.editionID) } label: { Label("教材原文 · 在右侧打开", systemImage: "book.pages") }
                    }
                    if current.editionID == LocalIllustratedTextbook.edition { Text("含1道既有演示题的本版补充核验；不是教材原题，保留原身份与学习记录。").font(.caption).foregroundStyle(.secondary) }
                    Picker("浏览方式", selection: Binding(get: { editionShowsKinds }, set: { editionShowsKinds = $0; selectedKind = "" })) {
                        Text(navText("章节资源")).tag(false); Text(navText("全部题型")).tag(true)
                    }.pickerStyle(.segmented)
                    if editionShowsKinds {
                        editionKindDirectory
                    } else {
                        editionDirectory(current)
                    }
                } else { CatalogLabel("章节目录待接入"); Spacer() }
            }.padding(10)
        } else { practiceColumn }
    }

    @ViewBuilder var editionKindDirectory: some View {
        if !catalogChapter.isEmpty { CatalogLabel(catalogChapter).font(.headline) }
        if let section = catalogSection, !section.isEmpty { CatalogLabel(section).font(.callout) }
        if !selectedKind.isEmpty {
            DirectoryRow(title: navText("全部题型"), back: true) { selectedKind = "" }
            Text(navText(selectedKind)).font(.headline)
        }
        if selectedKind.isEmpty {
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

    @ViewBuilder func editionDirectory(_ edition: ApprovedTextbook, showsQuestionRows: Bool = true) -> some View {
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

    var practiceColumn: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    CatalogLabel(scope == .all ? bankTitle : scope.rawValue).font(.headline).lineLimit(2)
                    Spacer()
                    if scope == .all { subjectMenu }
                    if scope == .mistakes { mistakeMenu }
                }
                if scope == .mistakes, smartEnabled, let store {
                    FocusReviewCard(store: store, book: book, edition: activeResource?.catalogEditionID ?? "", revision: practiceRevision).id(book)
                }
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
                    TextField(navText("搜索当前题库"), text: $query).textFieldStyle(.plain).focused($searchFocused)
                    VoiceSearchButton(query: $query, active: workspace == .study)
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
                    Group {
                        if kindDirectory { Text(InterfaceLanguage.format("%lld 题", locale.identifier, Int64(kindCounts.values.reduce(0, +)))) }
                        else { Text(InterfaceLanguage.format("已载入 %lld 题", locale.identifier, Int64(questions.count))) }
                    }.font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button { expandedFilters.toggle() } label: { Label(navText("筛选"), systemImage: "line.3.horizontal.decrease") }.buttonStyle(PointerButtonStyle(.bordered)).controlSize(.small).tint(expandedFilters ? Color.accentColor : .secondary)
                }
                if expandedFilters {
                    Picker("章节", selection: $chapter) { Text(navText("全部章节")).tag(""); if !chapter.isEmpty && !chapters.contains(chapter) { Text(chapter).tag(chapter) }; ForEach(chapters, id: \.self) { CatalogLabel(ChapterDirectory.practiceLabel($0, edition: activeResource?.textbookID)).tag($0) } }.controlSize(.small)
                    Picker("考点", selection: $topicID) { Text(navText("全部考点")).tag(""); if let title = selectedSectionTitle, !topicChoices.contains(where: { $0.id == topicID }) { CatalogLabel(title).tag(topicID) }; ForEach(topicChoices.filter { chapter.isEmpty || $0.chapter == chapter }) { point in Text("\(point.name)（\(point.count)题）").tag(point.id) } }.controlSize(.small)
                    Menu {
                        ForEach(["单选","多选","判断","配伍","填空","名词解释","简答","论述"], id: \.self) { kind in
                            Toggle(isOn: Binding(get: { !excludedKinds.contains(kind) }, set: { include in
                                var excluded = excludedKinds
                                if include { excluded.remove(kind) } else { excluded.insert(kind) }
                                excludedKindsText = excluded.sorted().joined(separator: "|"); anchor = 0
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
            if (kindDirectory ? kindCounts.isEmpty : questions.isEmpty) && !loading {
                Label(navText(query.isEmpty ? "当前范围暂无题目" : "没有匹配结果，可点选上方联想词或放宽筛选"),
                      systemImage: query.isEmpty ? "tray" : "magnifyingglass")
                    .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity).padding(14)
                    .background(.quaternary.opacity(0.25), in: RoundedRectangle(cornerRadius: 10))
                    .padding(.horizontal, 14).padding(.bottom, 12)
            }
        }.background(Color(nsColor: .controlBackgroundColor))
    }

    @ViewBuilder var questionRows: some View {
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

    func copySelectedQuestions() {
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
}
