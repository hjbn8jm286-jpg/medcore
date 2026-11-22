import SwiftUI
import MedCoreCore

struct PDFQuizImport: View {
    let book: PDFQuizBook
    let title: String
    let store: Store
    let onImport: () -> Void
    @Environment(\.locale) private var locale
    @Environment(\.dismiss) private var dismiss
    var personal = PersonalAIChoice()
    @AppStorage(RubricReview.modelPreference) private var model = RubricReview.flash
    @AppStorage(RubricReview.enabledKey) private var enabled = true
    @AppStorage("account.apple.userID") private var userID = ""
    @AppStorage("account.apple.origin") private var origin = ""
    private enum Scope { case page, range, book }
    @State private var scope = Scope.page
    @State private var first = 1
    @State private var last = 1
    @State private var count = 5
    @State private var format = "混合"
    @State private var batches = [PDFQuizBook.Batch]()
    @State private var cursor = 0
    @State private var rows = [ExchangeQuestion]()
    @State private var omitted = Set<Int>()
    @State private var expanded = Set<String>()
    @State private var task: Task<Void, Never>?
    @State private var importEdition = ""
    @State private var importChapter = ""
    @State private var saving = false
    @State private var saved = false
    @State private var status = ""
    @State private var diagnostic: String?
    @State private var practice = [Question]()
    private var busy: Bool { task != nil || saving }
    private var range: ClosedRange<Int> {
        switch scope {
        case .book: return 1...book.pageCount
        case .page: return first...first
        case .range: return first...max(first, last)
        }
    }
    private var kinds: [String] { format == "混合" ? ["单选","多选","简答"] : [format] }
    private var accepted: [ExchangeQuestion] { rows.indices.filter { !omitted.contains($0) }.map { rows[$0] } }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !practice.isEmpty { QuizPractice(questions: practice, store: store) }
            else {
                Text(verbatim: title).font(.headline)
                ImportEditionPicker(selection:$importEdition,chapter:$importChapter).disabled(busy)
                DeepSeekModelPicker().disabled(busy)
                Group {
                    Picker("出题范围", selection: $scope) {
                        Text("单页").tag(Scope.page); Text("连续多页出题").tag(Scope.range); Text("整本教材").tag(Scope.book)
                    }.pickerStyle(.segmented)
                    if scope != .book {
                        HStack {
                            Stepper("第 \(first) / \(book.pageCount) 页", value: $first, in: 1...book.pageCount)
                            if scope == .range { Stepper("至第 \(max(first, last)) 页", value: Binding(get: { max(first, last) }, set: { last = $0 }), in: first...book.pageCount) }
                        }
                    }
                    HStack {
                        Stepper("每批最多 \(count) 题", value: $count, in: 1...12)
                        Picker("题型", selection: $format) { ForEach(["混合","单选","多选","简答"], id: \.self) { CatalogLabel($0).tag($0) } }.fixedSize()
                    }
                }.disabled(busy || !rows.isEmpty || cursor > 0)
                if book.unreadablePages > 0 { Text("全书有 \(book.unreadablePages) 页无可提取文字。").font(.caption) }
                DisclosureGroup(personal.active == nil ? "发送给 DeepSeek 的材料" : "发送给个人模型的材料") {
                    List(batches.indices, id: \.self) { i in
                        DisclosureGroup {
                            Text(verbatim: batches[i].text).textSelection(.enabled)
                        } label: { batchLabel(batches[i]) }
                    }.frame(minHeight: 75, maxHeight: 145)
                }
                HStack {
                    Text("\(cursor) / \(batches.count)").monospacedDigit()
                    if cursor > 0 && !busy {
                        Button("重新选择范围") {
                            rows = []; cursor = 0; omitted = []; expanded = []; saved = false; status = ""
                        }
                    }
                    if task != nil {
                        ProgressView().controlSize(.small)
                        Button("暂停") { task?.cancel() }
                    } else {
                        Button(cursor == 0 ? (personal.active == nil ? "用 DeepSeek 生成" : "用个人模型生成") : "继续生成") { generate() }
                            .disabled(busy || !enabled || cursor >= batches.count)
                    }
                }
                if !rows.isEmpty { review }
                Spacer(minLength: 0)
            }
            if let diagnostic {Text(verbatim:ImportDiagnosticPresentation.message(diagnostic,language:locale.identifier)).font(.callout).textSelection(.enabled)}
            if !status.isEmpty { Text(verbatim: status).font(.callout).textSelection(.enabled) }
            HStack {
                Button("关闭") { task?.cancel(); dismiss() }.disabled(saving)
                Spacer()
                if !rows.isEmpty && practice.isEmpty {
                    Button("确认加入私人题库") { save(start: false) }.disabled(busy || saved || omitted.count == rows.count)
                    Button(saved ? "开始测验" : "存入私人库并开始测验") { save(start: true) }.disabled(busy || omitted.count == rows.count)
                }
            }
        }.padding(18).frame(minWidth: 580, minHeight: 490)
        .interactiveDismissDisabled(busy)
        .onChange(of: range, initial: true) { batches = book.batches(in: range) }
        .onChange(of: enabled) { if !enabled { task?.cancel() } }
        .onDisappear { task?.cancel() }
    }
    private func batchLabel(_ batch: PDFQuizBook.Batch) -> some View {
        HStack {
            if batch.chapter.isEmpty { Text("章节待确认") } else { Text(verbatim: batch.chapter) }
            Text(verbatim: batch.pageLabel).foregroundStyle(.secondary)
        }
    }
    private var review: some View {
        let groups = Dictionary(grouping: rows.indices, by: { rows[$0].chapter ?? "" })
        return VStack(alignment: .leading) {
            Text("预览试题与参考答案").font(.headline)
            Text("\(rows.count - omitted.count) / \(rows.count)").monospacedDigit()
            List(groups.keys.sorted { groups[$0]!.first! < groups[$1]!.first! }, id: \.self) { chapter in
                let indices = groups[chapter, default: []]
                DisclosureGroup(isExpanded: Binding(get: { expanded.contains(chapter) }, set: { open in
                    if open { expanded.insert(chapter) } else { expanded.remove(chapter) }
                })) {
                    ForEach(indices, id: \.self) { i in
                        let q = rows[i]
                        Toggle(isOn: Binding(get: { !omitted.contains(i) }, set: { include in
                            if include { omitted.remove(i) } else { omitted.insert(i) }
                        })) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(verbatim: q.prompt).bold()
                                Text(verbatim: (q.options.enumerated().map { "\(String(UnicodeScalar(65 + $0.offset)!)). " + $0.element } + [q.displayAnswer, q.explanation, q.sourceReference ?? ""]).joined(separator: "\n")).font(.callout)
                            }.textSelection(.enabled)
                        }.disabled(saved || busy)
                    }
                } label: {
                    HStack {
                        if chapter.isEmpty { Text("章节待确认") } else { Text(verbatim: chapter) }
                        Spacer(); Text("\(indices.count) 题").foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
    private func generate() {
        guard !busy, enabled, cursor < batches.count else { return }
        let selectedProfile = personal.active
        let selectedModel = model, language = locale.identifier
        status = ""; diagnostic=nil; saved = false
        task = Task {
            defer { task = nil }
            do {
                var seen = Set(rows.map(\.contentHash))
                while cursor < batches.count {
                    try Task.checkCancellation()
                    let batch = batches[cursor], text = batch.text
                    let instruction = MaterialQuiz.instruction(count: count, kinds: kinds) + "\n没有足够依据时返回空数组。引文须来自同一页。"
                    let output = try await RubricReview.assist(prompt: instruction, context: text, model: selectedModel, language: language, userID: userID, origin: origin, personal: selectedProfile)
                    try Task.checkCancellation()
                    let located = try batch.questions(from: output, title: title, count: count, kinds: kinds)
                    rows += located.filter { seen.insert($0.contentHash).inserted }
                    cursor += 1
                }
                if rows.isEmpty { status = String(localized: "所选页面没有可用于出题的文字。") }
            } catch { if !Task.isCancelled { diagnostic = error.localizedDescription } }
        }
    }
    private func save(start: Bool) {
        guard !busy else { return }
        let items = accepted
        guard !items.isEmpty else { return }
        saving = true
        Task {
            defer { saving = false }
            do {
                let prepared=try QuestionEditionContext.prepare(items,selection:importEdition,chapter:importChapter)
                if start { practice = try await store.savePracticeQuiz(prepared) }
                else {
                    let receipt = try await store.importQuestionsWithReceipt(prepared)
                    status = String(localized: "新增 \(receipt.inserted) 题，已有 \(receipt.duplicates) 题")
                }
                saved = true
                onImport()
            } catch { diagnostic = error.localizedDescription }
        }
    }
}
