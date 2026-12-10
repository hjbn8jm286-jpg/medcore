import SwiftUI
import MedCoreCore

struct QuizPractice: View {
    @State private var showContentTranslation = false
    @AppStorage(RubricReview.enabledKey) private var smartEnabled = true
    let questions: [Question]
    let store: Store
    @State private var round: [Question]
    @State private var index = 0
    @State private var results: [String: Bool] = [:]
    @State private var missed = Set<String>()
    @State private var selected = Set<Int>()
    @State private var written = ""
    @State private var busy = false
    @State private var error = ""
    @State private var began = Date()
    @FocusState private var focused: Bool

    private let onFirstCompletion: (([String: Bool]) async throws -> Void)?
    @State private var firstAnswers: [String: Bool]?
    @State private var saveFailed = false

    init(questions: [Question], store: Store, onFirstCompletion: (([String: Bool]) async throws -> Void)? = nil) {
        self.onFirstCompletion = onFirstCompletion
        self.questions = questions
        self.store = store
        _round = State(initialValue: questions)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if index < round.count {
                let q = round[index]
                HStack {
                    Label("随堂测验", systemImage: "checklist").font(.headline)
                    Spacer()
                    if smartEnabled { DeepSeekModelPicker.answerMenu }
                    Text("\(index + 1) / \(round.count)").monospacedDigit()
                }
                ProgressView(value: Double(index + (results[q.id] == nil ? 0 : 1)), total: Double(round.count))
                    .accessibilityLabel(Text("测验进度"))
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        QuestionContentTranslationControls(showTranslation: $showContentTranslation)
                        QuestionTranslation(question: q, source: q.prompt) { Text(verbatim: $0) }.font(.title3)
                        if q.kind == "单选" {
                            if results[q.id] == nil { Text("单选题：点击即提交，提交后显示解析。").font(.caption).foregroundStyle(.secondary) }
                            ForEach(q.options.indices, id: \.self) { i in
                                Button { choose(i, for: q) } label: {
                                    HStack(alignment: .top, spacing: 10) {
                                        Text(verbatim: String(UnicodeScalar(65 + i)!)).font(.callout.bold().monospaced())
                                        QuestionTranslation(question: q, source: q.options[i]) { Text(verbatim: $0).multilineTextAlignment(.leading).lineSpacing(3) }
                                        Spacer(minLength: 0)
                                        if results[q.id] != nil, i == q.answer { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).accessibilityHidden(true) }
                                        else if selected.contains(i) { Image(systemName: "circle.inset.filled").foregroundStyle(Color.accentColor).accessibilityHidden(true) }
                                    }.padding(10).frame(maxWidth: .infinity, alignment: .leading)
                                        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                                        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.10)))
                                        .contentShape(RoundedRectangle(cornerRadius: 8))
                                }.buttonStyle(HoverButtonStyle())
                                    .accessibilityAddTraits(selected.contains(i) ? .isSelected : [])
                                    .disabled(busy || results[q.id] != nil)
                            }
                            if let correct = results[q.id] {
                                Label(correct ? "回答正确" : "已归入错题本", systemImage: correct ? "checkmark.circle.fill" : "arrow.counterclockwise.circle.fill").font(.headline).foregroundStyle(correct ? .green : .orange)
                                QuestionTranslation(question: q, source: q.explanation) { Text(verbatim: $0) }
                                if smartEnabled { ObjectiveExplanation(question: q, selected: selected.sorted()).id(q.id) }
                            }
                        } else {
                            MixedQuestionPractice(glossary: [:], question: q, store: store, result: results[q.id],
                                                  completed: { record($0, for: q) }, selected: $selected, busy: $busy, written: $written).id(q.id)
                        }
                        if results[q.id] != nil { TextbookEvidenceEntry(question: q, store: store).id(q.id);QuestionKnowledgeEntry(question:q,store:store).id("knowledge-"+q.id);PostAnswerEvidenceAIEntry(question:q,store:store).id("sourcedAI-"+q.id) }
                        if results[q.id] != nil, let source = q.sourceReference {
                            DisclosureGroup("查看本题依据") { Text(verbatim: source).textSelection(.enabled) }
                        }
                    }.padding(8).frame(maxWidth: 820, alignment: .leading).frame(maxWidth: .infinity)
                }
                .environment(\.questionContentTranslationEnabled, showContentTranslation)
                .focusable()
                .focusEffectDisabled()
                .focused($focused)
                .answerOptionKeys(count: q.options.count, enabled: !busy && results[q.id] == nil && q.kind != "简答") { choose($0, for: q) }
                .task(id: q.id) { focused = true }
                if results[q.id] != nil {
                    Button(index + 1 == round.count ? "查看结果" : "下一题") {
                        index += 1; selected = []; written = ""; began = Date()
                    }.buttonStyle(PointerButtonStyle(.borderedProminent))
                }
            } else {
                Text("测验结果").font(.title2.bold())
                Text("\(results.values.filter { $0 }.count) / \(round.count)").font(.largeTitle.monospacedDigit())
                HStack {
                    Button("只重练错题") { restart(round.filter { missed.contains($0.id) }) }.disabled(missed.isEmpty)
                    Button("重做整组") { restart(questions) }
                }
                Spacer()
            }
            if saveFailed { Button("重试保存专项成绩") { saveFirstScore() } }
            if !error.isEmpty { Text(verbatim: error).foregroundStyle(.secondary) }
        }
    }
    private func choose(_ option: Int, for q: Question) {
        guard !busy, results[q.id] == nil, q.options.indices.contains(option) else { return }
        if q.kind == "多选" { MixedQuestionPractice.choose(option, kind: q.kind, selected: &selected); return }
        guard q.kind == "单选" else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                try await store.recordAnswer(q, choice: option, elapsed: max(0, Date().timeIntervalSince(began)))
                selected = [option]; record(option == q.answer, for: q)
            } catch { self.error = error.localizedDescription }
        }
    }
    private func record(_ correct: Bool, for q: Question) {
        results[q.id] = correct
        if !correct { missed.insert(q.id) }
        if onFirstCompletion != nil, firstAnswers == nil, results.count == questions.count {
            firstAnswers = results
            saveFirstScore()
        }
    }
    private func saveFirstScore() {
        guard let firstAnswers, let onFirstCompletion else { return }
        saveFailed = false
        Task {
            do { try await onFirstCompletion(firstAnswers); error = "" }
            catch { self.error = error.localizedDescription; saveFailed = true }
        }
    }
    private func restart(_ next: [Question]) {
        round = next; index = 0; selected = []; written = ""; results = [:]; missed = []; error = ""; began = Date()
    }
}
