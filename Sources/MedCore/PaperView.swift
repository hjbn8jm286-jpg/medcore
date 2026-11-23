import SwiftUI
import MedCoreCore

struct PaperView: View {
    @AppStorage(StudyLanguage.preference) private var interfaceLanguage = "zh-Hans"
    private func ui(_ key: String) -> String { InterfaceLanguage.text(key, interfaceLanguage) }
    private func fmt(_ key: String, _ args: CVarArg...) -> String { String(format: InterfaceLanguage.text(key, interfaceLanguage), locale: Locale(identifier: interfaceLanguage), arguments: args) }
    let store: Store
    let textbook: String
    let mistakes: Bool
    var books: [String] = []
    var resources: [InstalledResource] = []
    var edition: ApprovedTextbook?
    var chapter = ""
    var section = ""
    var embedded = false
    var isInteractive = true
    var onClose: (() -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    @AppStorage("paper.quick.count") private var count = 20
    @AppStorage("paper.quick.minutes") private var minutes = 30
    @State private var rules = ExamRules()
    @AppStorage(RubricReview.enabledKey) private var smartEnabled = true
    @State private var custom = false
    @State private var ready = false
    @State private var pool = ExamPool()
    @State private var loaded: Scope?
    @State private var rawChapters = [String]()
    @State private var draft: FixedExam?
    @State private var attempt: ExamAttempt?
    @State private var locks = Set<String>()
    @State private var papers = [FixedExam]()
    @State private var hiddenSavedPaperIDs = Set<UUID>()
    @State private var templates = [ExamRules]()
    @State private var attempts = [ExamAttempt]()
    @State private var message = ""
    @State private var showSources = false
    @State private var showLosses = false
    private var shelf: ExamShelf { ExamShelf(root: store.folder) }
    private var selectedEdition: ApprovedTextbook? {
        ApprovedTextbook.books.values.lazy.flatMap { $0 }.first { $0.editionID == rules.edition }
    }
    private struct Scope: Hashable {
        let edition, book, section: String
        let chapters: Set<String>
        let sections: [String: Set<String>]
        let empty: Bool
        let mistakes: Bool
        let completeKinds: Set<String>
    }
    private var scope: Scope {
        Scope(edition: rules.edition, book: rules.book, section: rules.section, chapters: rules.chapters,
              sections: rules.sectionsByChapter ?? [:], empty: rules.noChaptersSelected == true, mistakes: rules.mistakes,
              completeKinds: Set(rules.counts.compactMap { $0.value >= ExamPool.sampleSize ? $0.key : nil }))
    }
    private var catalog: ExamCatalog { ExamCatalog(books: books, resources: resources) }
    private func ordered(_ names: [String], editionID: String) -> [String] {
        let version = catalog.resolve(book: "", editionID: editionID)
        let selected = Set(names)
        let printed = (version?.chapters ?? []).map(\.title).filter(selected.contains)
        return printed + selected.subtracting(printed).sorted(by: ChapterDirectory.precedes)
    }
    private var configured: Bool {
        ExamRules.kinds.contains { rules.counts[$0, default: 0] > 0 } &&
        ExamRules.kinds.allSatisfy { rules.counts[$0, default: 0] <= pool.counts[$0, default: 0] }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(ui("组卷模考")).font(.title2.bold()); Spacer()
                Button(ui(embedded ? "返回主窗（保留试卷）" : "关闭")) { if let onClose { onClose() } else { dismiss() } }.disabled(attempt?.submitted == false && draft?.rules.strict == true)
            }
            if let paper = draft, let session = attempt {
                ExamSessionView(store: store, paper: paper, initial: session, shelf: shelf, isInteractive: isInteractive, onExit: home)
                    .id(session.id)
            } else if let paper = draft {
                preview(paper)
            } else if ready {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        sourceControls
                        if custom { editor } else { quick }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
                if loaded != scope { ProgressView().controlSize(.small) }
                HStack {
                    if custom {
                        Button(ui("返回")) { custom = false }
                        Button(ui("保存模板")) { saveTemplate() }
                        Button(ui("生成预览")) { build(start: false) }.buttonStyle(PointerButtonStyle(.borderedProminent)).disabled(!configured || loaded != scope)
                    } else {
                        Button(ui("直接开考")) { build(start: true) }.buttonStyle(PointerButtonStyle(.borderedProminent)).disabled(loaded != scope || pool.counts["单选", default: 0] == 0)
                        Button(ui("先组一张卷")) { rules.minutes = minutes; rules.counts["单选"] = count; custom = true }
                    }
                    Spacer()
                    shelfMenu
                }
            } else { ProgressView() }
            if !message.isEmpty { Text(verbatim: ui(message)).font(.callout).foregroundStyle(.secondary) }
        }.padding(embedded ? 12 : 20).frame(minWidth: embedded ? 300 : 750, idealWidth: 810, minHeight: embedded ? nil : 590, idealHeight: 660)
        .sheet(isPresented: $showLosses) {
            VStack(alignment: .leading) {
                HStack { Text(ui("历次失分")).font(.headline); Spacer(); Button(ui("关闭")) { showLosses = false } }
                List {
                    ForEach(losses, id: \.key) { entry in
                        HStack { Text(verbatim: entry.key); Spacer(); Text(fmt("失分 %lld", entry.value)) }
                    }
                }
            }.padding().frame(minWidth: 520, minHeight: 360)
        }
        .interactiveDismissDisabled(attempt?.submitted == false && draft?.rules.strict == true)
        .onAppear {
            guard !ready else { return }
            rules.book = textbook
            rules.edition = edition?.editionID ?? ""
            rules.chapters = chapter.isEmpty ? [] : [chapter]
            rules.section = section; rules.mistakes = mistakes
            catalog.restore(&rules, incoming: edition, inferChapter: edition == nil)
            rules.name = rules.book + (mistakes ? "错题专项" : "模拟卷")
            rules.minutes = minutes; rules.counts = ["单选": count]
            reloadShelf()
            // 逐条向后找"未完成且试卷仍在"的记录：试卷被删的记录不得挡住后续恢复。
            if let resumed = ExamResume.interrupted(attempts: attempts, papers: papers) {
                draft = resumed.paper; attempt = resumed.attempt
            }
            ready = true
        }
        .onReceive(NotificationCenter.default.publisher(for: ExamShelf.paperSaved)) { event in
            if event.object as? URL == store.folder { reloadShelf() }
        }
        .task(id: ready ? scope : nil) { if ready { await load(scope) } }
    }
    private var sourceControls: some View {
        ExamScopeControls(rules: $rules, catalog: catalog, rawChapters: rawChapters, expanded: $showSources)
    }
    private var quick: some View {
        VStack(alignment: .leading, spacing: 12) {
            Stepper(fmt("题量：%lld", count), value: $count, in: 1...200)
            Stepper(fmt("限时：%lld 分钟", minutes), value: $minutes, in: 1...180)
            Toggle(ui("严格模考"), isOn: $rules.strict)
            if rules.strict { Text(ui("考试期间第二次切出 MedCore 将立即交卷。")).font(.caption) }
            Text(fmt("可用单选题 %lld 道，本次抽取 %lld 道。", pool.counts["单选", default: 0], min(count, pool.counts["单选", default: 0])))
        }
    }
    private var editor: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField(ui("试卷名称"), text: $rules.name)
            Stepper(fmt("限时：%lld 分钟", rules.minutes), value: $rules.minutes, in: 1...300)
            Toggle(ui("严格模考"), isOn: $rules.strict)
            Toggle(ui("尽量覆盖不同考点"), isOn: $rules.diversity)
            Toggle(ui("优先抽近期没做过的题"), isOn: $rules.preferFresh)
            if smartEnabled && isInteractive && loaded == scope {
                ExamBlueprintSuggestion(counts: pool.counts, minutes: rules.minutes, mistakes: rules.mistakes) { proposal in
                    rules.counts = Dictionary(uniqueKeysWithValues: proposal.allocation.map { ($0.kind, $0.count) })
                    rules.points = Dictionary(uniqueKeysWithValues: proposal.allocation.map { ($0.kind, $0.points) })
                }.id(scope).id(rules.minutes)
            }
            Button(ui("全选题目")) {
                rules.counts = pool.counts.filter { ExamRules.kinds.contains($0.key) }
            }.disabled(loaded != scope || pool.counts.isEmpty)
            ForEach(ExamRules.kinds, id: \.self) { kind in
                VStack(alignment: .leading, spacing: 7) {
                    HStack(spacing: 8) {
                        CatalogLabel(kind).font(.callout.weight(.semibold))
                        Spacer(minLength: 3)
                        Text(fmt("可用 %lld", pool.counts[kind, default: 0])).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 16) { countControls(kind) }
                        VStack(alignment: .leading, spacing: 7) { countControls(kind) }
                    }
                    if loaded == scope && rules.counts[kind, default: 0] > pool.counts[kind, default: 0] {
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 8) { rangeActions(kind) }
                            VStack(alignment: .leading, spacing: 7) { rangeActions(kind) }
                        }
                    }
                }.padding(10).frame(maxWidth: .infinity, alignment: .leading)
                    .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 8))
            }
            Text(fmt("合计 %lld 题 · %lld 分", rules.counts.values.reduce(0,+), rules.counts.reduce(0) { $0 + $1.value * rules.pointsFor($1.key) })).bold()
            DisclosureGroup(ui("章节题量")) {
                ForEach(ordered(Array(pool.byChapter.keys), editionID: rules.edition), id: \.self) { chapter in
                    Text(chapter + " · " + ExamRules.kinds.compactMap { kind in pool.byChapter[chapter]?[kind].map { "\(kind) \($0)" } }.joined(separator: "、"))
                }
            }
        }
    }
    @ViewBuilder private func countControls(_ kind: String) -> some View {
        Stepper(fmt("%lld 题", rules.counts[kind, default: 0]), value: Binding(get: { rules.counts[kind, default: 0] }, set: { rules.counts[kind] = $0 }), in: 0...max(200, pool.counts[kind, default: 0], rules.counts[kind, default: 0]))
        Stepper(fmt("每题 %lld 分", rules.pointsFor(kind)), value: Binding(get: { rules.pointsFor(kind) }, set: { rules.points[kind] = $0 }), in: 1...100)
    }
    @ViewBuilder private func rangeActions(_ kind: String) -> some View {
        let available = pool.counts[kind, default: 0]
        Button(fmt("调整为 %lld 道", available)) { rules.counts[kind] = available }
        Button(ui("扩大范围")) { showSources = true }
    }
    private var losses: [(key: String, value: Int)] {
        let fixed = Dictionary(uniqueKeysWithValues: papers.map { ($0.id,$0) })
        var totals = [String: Int]()
        for past in attempts where past.recorded {
            guard let paper = fixed[past.paperID] else { continue }
            for item in paper.items {
                guard let score = past.score(item), score < item.points else { continue }
                let q = item.question
                let label = [paper.rules.edition.isEmpty ? q.textbook : paper.rules.book, item.catalogChapter ?? q.chapter, q.knowledge].filter { !$0.isEmpty }.joined(separator: " · ")
                totals[label, default: 0] += item.points - score
            }
        }
        return totals.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }
    }
    private var shelfMenu: some View {
        let visiblePapers = LocalSavedPaperVisibility.visible(papers, excluding: hiddenSavedPaperIDs)
        return Menu(ui("我的试卷")) {
            ForEach(visiblePapers) { paper in Button(paper.rules.name) { draft = paper; attempt = nil; locks = []; message = "" } }
            if !templates.isEmpty {
                Menu(ui("组卷模板")) { ForEach(templates) { t in Button(t.name) { rules = t; catalog.restore(&rules); custom = true; message = "" } } }
            }
            if !attempts.isEmpty {
                Button(ui("历次失分")) { showLosses = true }
                Menu(ui("考试记录")) {
                    ForEach(attempts) { a in
                        if let p = papers.first(where: { $0.id == a.paperID }) {
                            Button(p.rules.name + " · " + a.started.formatted()) { draft = p; attempt = a; message = "" }
                        }
                    }
                }
            }
        }.disabled(visiblePapers.isEmpty && templates.isEmpty && attempts.isEmpty)
    }
    private func load(_ input: Scope) async {
        loaded = nil
        do {
            var sources = [EditionPracticePages.Source]()
            var chapters = [String]()
            if let version = selectedEdition {
                let packs = resources.filter { $0.fileAvailable && $0.questionCount > 0 && editionMatches($0, version) }
                if input.empty { sources = [] }
                else if input.chapters.isEmpty {
                    sources = packs.map { .init(book: $0.displayTitle, chapter: "", topics: "") }
                } else {
                    for name in input.chapters {
                        let selections = input.sections[name] ?? (input.chapters.count == 1 && !input.section.isEmpty ? [input.section] : [])
                        for part in selections.isEmpty ? [""] : Array(selections) {
                            let pages = try await EditionPracticePages.prepare(store: store, edition: version, chapter: name, section: part, packs: packs)
                            sources += pages.sources
                        }
                    }
                }
            } else if books.contains(input.book) {
                chapters = try await store.chapters(textbook: input.book)
                if !input.empty {
                    sources = (input.chapters.isEmpty ? [""] : Array(input.chapters)).map { .init(book: input.book, chapter: $0, topics: input.section) }
                }
            }
            let labels = Dictionary(resources.map { ($0.displayTitle, $0.textbookID) }, uniquingKeysWith: { first, _ in first })
            let next = try await ExamPool.collect(store: store, sources: sources, labels: labels, mistakes: input.mistakes, edition: selectedEdition, completeKinds: input.completeKinds)
            try Task.checkCancellation()
            guard scope == input else { return }
            pool = next; rawChapters = chapters; loaded = input
        } catch { if !Task.isCancelled { message = error.localizedDescription } }
    }

    private func build(start: Bool) {
        guard loaded == scope else { return }
        var config = rules
        if start { config.minutes = minutes; config.counts = ["单选": min(count, pool.counts["单选", default: 0])]; config.points = [:] }
        if config.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { config.name = "模拟卷" }
        let items = pool.draw(config)
        guard !items.isEmpty, items.count == config.counts.values.reduce(0,+) else { message = "当前范围题量不足。"; return }
        draft = FixedExam(rules: config, items: items); locks = []; message = ""
        if start, let draft { begin(draft) }
    }

    private func preview(_ paper: FixedExam) -> some View {
        let saved = papers.contains { $0.id == paper.id }
        return VStack(alignment: .leading, spacing: 12) {
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    Text(verbatim: paper.rules.name).font(.headline)
                    Text(fmt("%lld 题 · %lld 分 · %lld 分钟", paper.items.count, paper.total, paper.rules.minutes))
                    Text(ExamRules.kinds.compactMap { kind in
                        let items = paper.items.filter { $0.question.kind == kind }
                        return items.isEmpty ? nil : fmt("%@ %lld 道 × %lld 分", CatalogLanguage.title(kind, interfaceLanguage), items.count, items[0].points)
                    }.joined(separator: "　"))
                    let distribution = Dictionary(grouping: paper.items) { $0.catalogChapter ?? $0.question.chapter }
                    Text(ordered(Array(distribution.keys), editionID: paper.rules.edition).map { "\($0) \(distribution[$0]!.count)" }.joined(separator: " · ")).font(.caption)
                    if !saved { Text(fmt("近期做过 %lld 题", paper.items.filter { pool.recent.contains($0.id) }.count)).font(.caption) }
                }.frame(maxWidth: .infinity, alignment: .leading)
                ExamPreviewQuestions(paper: paper, saved: saved, locks: $locks) { replace($0, paper: paper) }
                    .id(paper.id)
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            if !saved {
                HStack {
                    Button(ui("重新抽取")) { redraw(paper) }
                    Button(ui("保存试卷")) { do { try shelf.save(paper); reloadShelf() } catch { message = error.localizedDescription } }
                }
            }
            PaperOutput(paper: paper)
            HStack {
                Button(ui("返回")) { draft = nil; message = "" }; Spacer()
                Button(ui("开始模考")) { begin(paper) }.buttonStyle(PointerButtonStyle(.borderedProminent)).disabled(paper.items.isEmpty)
            }
        }
    }
    private func replace(_ index: Int, paper: FixedExam) {
        let kind = paper.items[index].question.kind
        var config = paper.rules; config.counts = [kind: 1]
        guard let item = pool.draw(config, excluding: Set(paper.items.map(\.id))).first else { message = "当前范围没有同题型可替换的题目。"; return }
        draft?.items[index] = item; message = ""
    }
    private func redraw(_ paper: FixedExam) {
        let fresh = pool.draw(paper.rules, locked: paper.items.filter { locks.contains($0.id) })
        var byKind = Dictionary(grouping: fresh.filter { !locks.contains($0.id) }) { $0.question.kind }
        draft?.items = paper.items.map { item in locks.contains(item.id) ? item : byKind[item.question.kind]?.popLast() ?? item }
    }
    private func begin(_ paper: FixedExam) {
        do {
            var session = ExamAttempt(paper: paper)
            try shelf.save(paper); try shelf.save(&session)
            attempt = session; message = ""
        } catch { message = error.localizedDescription }
    }
    private func saveTemplate() {
        do { var t = rules; t.id = UUID(); try shelf.saveTemplate(t); reloadShelf(); message = "模板已保存" }
        catch { message = error.localizedDescription }
    }
    private func reloadShelf() {
        do {
            papers = try shelf.all(.papers, as: FixedExam.self)
            hiddenSavedPaperIDs = LocalSavedPaperVisibility.hiddenIDs(root: store.folder)
            templates = try shelf.all(.templates, as: ExamRules.self)
            attempts = try shelf.all(.attempts, as: ExamAttempt.self)
        } catch { message = error.localizedDescription }
    }
    private func home() { draft = nil; attempt = nil; message = ""; reloadShelf() }
}

private struct ExamPreviewQuestions: View {
    @AppStorage(StudyLanguage.preference) private var interfaceLanguage = "zh-Hans"
    private func ui(_ key: String) -> String { InterfaceLanguage.text(key, interfaceLanguage) }
    private func fmt(_ key: String, _ args: CVarArg...) -> String { String(format: InterfaceLanguage.text(key, interfaceLanguage), locale: Locale(identifier: interfaceLanguage), arguments: args) }
    let paper: FixedExam
    let saved: Bool
    @Binding var locks: Set<String>
    let replace: (Int) -> Void
    @State private var expandByDefault = false
    @State private var exceptions = Set<Int>()

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            if paper.items.isEmpty {
                Text(ui("这张试卷没有题目")).foregroundStyle(.secondary)
            } else {
                Toggle(ui("逐题审阅"), isOn: Binding(get: {
                    expandByDefault ? exceptions.isEmpty : exceptions.count == paper.items.count
                }, set: { expanded in
                    expandByDefault = expanded
                    exceptions.removeAll()
                })).padding(.vertical, 8)
            }
            ForEach(paper.items.indices, id: \.self) { index in
                let item = paper.items[index]
                Divider()
                DisclosureGroup(isExpanded: Binding(get: { expandByDefault != exceptions.contains(index) }, set: { expanded in
                    if expanded == expandByDefault { exceptions.remove(index) } else { exceptions.insert(index) }
                })) {
                    VStack(alignment: .leading, spacing: 6) {
                        QuestionTranslation(question: item.question, source: item.question.prompt) { Text(verbatim: $0) }
                            .font(.body.weight(.medium))
                        ForEach(item.question.options.indices, id: \.self) { i in
                            QuestionTranslation(question: item.question, source: item.question.options[i]) { option in
                                Text(verbatim: String(UnicodeScalar(65 + i)!) + ". " + option)
                            }
                        }
                        if !saved {
                            HStack {
                                Toggle(isOn: Binding(get: { locks.contains(item.id) }, set: { locked in
                                    if locked { locks.insert(item.id) } else { locks.remove(item.id) }
                                })) { Label(ui("锁定此题"), systemImage: locks.contains(item.id) ? "lock.fill" : "lock.open") }
                                .toggleStyle(.button)
                                Button(ui("换一题")) { replace(index) }.disabled(locks.contains(item.id))
                            }
                        }
                    }.textSelection(.enabled).padding(.vertical, 4)
                } label: {
                    HStack(spacing: 10) {
                        Text(verbatim: "\(index + 1).").monospacedDigit()
                        CatalogLabel(item.question.kind)
                        CatalogLabel(item.catalogChapter ?? item.question.chapter).foregroundStyle(.secondary)
                        Spacer(minLength: 8)
                        if locks.contains(item.id) { Image(systemName: "lock.fill") }
                        Text(fmt("%lld 分", item.points)).monospacedDigit()
                    }
                }.disclosureGroupStyle(FullRowDisclosure()).padding(.vertical, 6)
            }
        }.padding(.trailing, 6)
    }
}
