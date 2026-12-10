import SwiftUI
import MedCoreCore

struct StudyGenerator: View {
    enum Mode: String { case questions = "生成同类题", quiz = "随堂测验", cards = "生成闪卡" }
    let mode: Mode
    let material: String
    let textbook: String
    let store: Store
    var chapter = ""
    var source = ""
    let edition: String
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    var personal = PersonalAIChoice()
    @AppStorage("review.model.DeepSeek") private var model = ""
    @AppStorage("account.apple.userID") private var userID = ""
    @AppStorage("account.apple.origin") private var origin = ""
    @AppStorage(RubricReview.enabledKey) private var enabled = true
    @State private var questions: [ExchangeQuestion] = []
    @State private var practice: [Question] = []
    @State private var cards: [Card] = []
    @State private var back = false
    @State private var index = 0
    @State private var task: Task<Void, Never>?
    @State private var saving = false
    @State private var status = ""
    @State private var saved = false
    @State private var count = 5
    @State private var format = "混合"
    init(mode: Mode, material: String, textbook: String, store: Store, chapter: String = "", source: String = "", edition: String = "", initialCount: Int = 5) {
        self.mode = mode
        self.material = material
        self.textbook = textbook
        self.store = store
        self.chapter = chapter
        self.source = source
        self.edition = edition
        _count = State(initialValue: initialCount)
    }
    private struct Card: Codable { let front, back: String }
    private var availableKinds: [String] { format == "混合" ? ["单选","多选","简答"] : [format] }
    private var busy: Bool { task != nil || saving }
    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            if !practice.isEmpty { QuizPractice(questions: practice, store: store) }
            else {
                Text(LocalizedStringKey(mode.rawValue)).font(.headline)
                DeepSeekModelPicker().disabled(busy)
                Group {
                    DisclosureGroup(personal.active == nil ? "发送给 DeepSeek 的材料" : "发送给个人模型的材料") {
                        ScrollView { Text(verbatim:material).textSelection(.enabled) }.frame(maxHeight:100)
                    }
                    HStack {
                        Stepper("数量：\(count)",value:$count,in:1...12)
                        if mode != .cards {
                            Picker("题型",selection:$format) {
                                ForEach(["混合","单选","多选","简答"],id:\.self) { CatalogLabel($0).tag($0) }
                            }.fixedSize()
                        }
                    }
                }.disabled(busy)
                Button(personal.active == nil ? "用 DeepSeek 生成" : "用个人模型生成") { generate() }
                    .disabled(busy || !enabled || material.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                if task != nil { ProgressView().controlSize(.small) }
                if !cards.isEmpty {
                    Button { back.toggle() } label: { Text(back ? cards[index].back : cards[index].front).frame(maxWidth:.infinity,minHeight:100) }
                    HStack {
                        Button("上一张") { index -= 1; back=false }.disabled(index==0)
                        Text("\(index+1) / \(cards.count)")
                        Button("下一张") { index += 1; back=false }.disabled(index+1 == cards.count)
                    }
                }
                if !questions.isEmpty {
                    Text("已生成 \(questions.count) 题").font(.headline)
                    DisclosureGroup("预览试题与参考答案") {
                        ScrollView {
                            VStack(alignment:.leading,spacing:10) {
                                ForEach(Array(questions.enumerated()),id:\.offset) { _,q in
                                    Text(verbatim:q.prompt).bold()
                                    Text(verbatim:(q.options + [q.displayAnswer, q.explanation, q.sourceReference ?? ""]).joined(separator:"\n"))
                                }
                            }.frame(maxWidth:.infinity,alignment:.leading)
                        }
                    }
                }
                Spacer(minLength: 4)
            }
            if !status.isEmpty { Text(verbatim:status).font(.caption).textSelection(.enabled) }
            HStack {
                Button("关闭") { task?.cancel(); dismiss() }.disabled(saving)
                Spacer()
                if practice.isEmpty && (!questions.isEmpty || !cards.isEmpty) {
                    Button(mode == .cards ? "保存到私人知识点" : "确认加入私人题库") { save(start: false) }.disabled(busy || saved)
                    if !questions.isEmpty {
                        Button(saved ? "开始测验" : "存入私人库并开始测验") { save(start: true) }.buttonStyle(PointerButtonStyle(.borderedProminent)).disabled(busy)
                    }
                }
            }
        }.padding(18).frame(minWidth:540,minHeight:410).interactiveDismissDisabled(saving)
        .onChange(of:model) { reset() }.onChange(of:count) { reset() }.onChange(of:format) { reset() }
        .onChange(of:enabled) { if !enabled { task?.cancel(); task = nil } }
        .onDisappear { task?.cancel() }
    }
    private func reset() { questions = []; cards = []; saved = false; status = "" }
    private func generate() {
        guard !busy, enabled else { return }
        reset()
        let selectedProfile = personal.active
        let selectedModel = model
        task = Task {
            defer { task = nil }
            do {
                let text = material
                guard text.count <= 25_000 else { throw ExchangeError.invalid("材料过长，请分段。") }
                let prompt = mode == .cards
                    ? "依据材料生成最多\(count)张闪卡，材料不足可少出，只返回 JSON 数组，每条含 front 问题、back 答案。"
                    : MaterialQuiz.instruction(count:count,kinds:availableKinds)
                let output = try await RubricReview.assist(prompt:prompt,context:text,model:selectedModel,language:locale.identifier,userID:userID,origin:origin, personal: selectedProfile)
                try Task.checkCancellation()
                if mode == .cards {
                    let data=Data(output.replacingOccurrences(of:"```json",with:"").replacingOccurrences(of:"```",with:"").utf8)
                    let result=try JSONDecoder().decode([Card].self,from:data)
                    guard (1...count).contains(result.count),result.allSatisfy({!$0.front.isEmpty && !$0.back.isEmpty}) else {throw StoreError.invalidInput}
                    cards=result; index=0; back=false
                } else {
                    let generated = try MaterialQuiz.decode(output,material:text,textbook:textbook.isEmpty ? "随堂测验" : textbook,
                                                        chapter:chapter,source:source,count:count,kinds:availableKinds)
                    questions = generated.map { item in
                        var row = item
                        if !edition.isEmpty { row.catalogEditionID = edition }
                        return row
                    }
                }
            } catch { if !Task.isCancelled { status=error.localizedDescription } }
        }
    }
    private func save(start: Bool) {
        guard !busy else { return }
        saving = true
        Task {
            defer { saving = false }
            do {
                if start { practice = try await store.savePracticeQuiz(questions); status = "" }
                else if mode == .cards {
                    let n = try await store.importKnowledge(cards.map { KnowledgePoint(title:$0.front,body:$0.back,textbook:textbook,chapter:"闪卡",origin:"imported") })
                    status = "已保存 \(n) 条"
                } else {
                    let receipt = try await store.importQuestionsWithReceipt(questions)
                    status = "新增 \(receipt.inserted) 题，已有 \(receipt.duplicates) 题"
                }
                saved = true
            } catch { status = error.localizedDescription }
        }
    }
}
