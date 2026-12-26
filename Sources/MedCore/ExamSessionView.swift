import Combine
import SwiftUI
import MedCoreCore

@MainActor
struct ExamSessionView: View {
    @State private var showContentTranslation = false
    @AppStorage(StudyLanguage.preference) private var interfaceLanguage = "zh-Hans"
    private func ui(_ key: String) -> String { InterfaceLanguage.text(key, interfaceLanguage) }
    private func fmt(_ key: String, _ args: CVarArg...) -> String { String(format: InterfaceLanguage.text(key, interfaceLanguage), locale: Locale(identifier: interfaceLanguage), arguments: args) }
    let store: Store
    let paper: FixedExam
    let shelf: ExamShelf
    let onExit: () -> Void
    let isInteractive: Bool
    @State private var session: ExamAttempt
    @State private var busy = false
    @State private var confirmingSubmission = false
    @State private var away = false
    @State private var error = ""
    @State private var proposedMark = 0
    @AppStorage(RubricReview.enabledKey) private var smart = true
    @AppStorage("review.provider") private var reviewProvider = ReviewProvider.gemini
    private var personal = PersonalAIChoice()
    private let clock = Timer.publish(every: 1, on: .main, in: .common).autoconnect()
    private let questionValidationError: String?
    init(store: Store, paper: FixedExam, initial: ExamAttempt, shelf: ExamShelf, isInteractive: Bool = true, onExit: @escaping () -> Void) {
        self.store = store; self.paper = paper; self.shelf = shelf; self.onExit = onExit; self.isInteractive = isInteractive
        _session = State(initialValue: initial)
        do { try paper.validateQuestionsForScoring(); questionValidationError = nil }
        catch { questionValidationError = error.localizedDescription }
    }
    private var item: FixedExam.Item { paper.items[paper.items.indices.contains(session.cursor) ? session.cursor : 0] }
    private var response: ExamAttempt.Response { session.responses[item.id] ?? .init() }
    private var paperIsValid: Bool { questionValidationError == nil && !paper.items.isEmpty && session.events.count == paper.items.count }
    private func isAnswered(_ row: FixedExam.Item) -> Bool {
        guard let value = session.responses[row.id] else { return false }
        return row.objective ? !value.selected.isEmpty : !value.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
    private var unanswered: [Int] { paper.items.indices.filter { !isAnswered(paper.items[$0]) } }
    private var answerSummary: String { fmt("共 %lld 题 · 已答 %lld 题 · 未答 %lld 题", paper.items.count, paper.items.count - unanswered.count, unanswered.count) }
    private var canAnswer: Bool { isInteractive && !session.submitted && !busy && Date() < session.deadline && (!paper.rules.strict || session.departures < 2) }
    private func persist(_ action: (inout ExamAttempt) -> Void) {
        do {
            var updated = session; action(&updated); try shelf.save(&updated)
            session = updated; error = ""
        } catch { self.error = error.localizedDescription }
    }
    var body: some View {
        if !paperIsValid {
            VStack(alignment: .leading, spacing: 10) {
                Text(ui("试卷资料无效，已暂停评分。已保存的作答与历史记录未修改。"))
                if let questionValidationError { Text(verbatim: questionValidationError).foregroundStyle(.orange) }
                if !error.isEmpty { Text(verbatim: error).foregroundStyle(.orange) }
                Button(ui("返回")) { onExit() }
            }
        } else {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label { Text(verbatim: paper.rules.name).multilineTextAlignment(.leading) } icon: { Image(systemName: "doc.text") }.font(.title3.weight(.semibold)).layoutPriority(1)
                Spacer()
                if isInteractive && session.submitted && smart && (item.objective || reviewProvider == .deepSeek || personal.profile != nil) {
                    DeepSeekModelPicker.answerMenu
                }
                if !session.submitted {
                    Text(timerInterval: session.started...session.deadline, countsDown: true)
                        .font(.callout.monospacedDigit().weight(.semibold))
                        .padding(.horizontal, 9).padding(.vertical, 5)
                        .background(.quaternary, in: Capsule())
                }
            }
            if paper.rules.strict && !session.submitted {
                Text(fmt("严格模考 · 已切出 %lld 次，第二次切出即交卷。", session.departures)).font(.caption)
            }
            if session.submitted { result }
            if !session.submitted {
                VStack(alignment: .leading, spacing: 7) {
                    ViewThatFits(in: .horizontal) {
                        HStack { answerProgressActions }
                        VStack(alignment: .leading, spacing: 6) { answerProgressActions }
                    }
                    ProgressView(value: Double(paper.items.count - unanswered.count), total: Double(max(1, paper.items.count)))
                        .accessibilityLabel(Text(verbatim: answerSummary))
                }
            }
            DisclosureGroup(ui("答题卡")) {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 45))]) {
                        ForEach(paper.items.indices, id: \.self) { i in
                            Button { move(i) } label: {
                                Label(String(i + 1), systemImage: isAnswered(paper.items[i]) ? "checkmark.circle" : "circle")
                                    .bold(i == session.cursor)
                            }.accessibilityLabel(fmt("第 %lld 题，%@", i+1, ui(isAnswered(paper.items[i]) ? "已答" : "未答")))
                        }
                    }
                }.frame(maxHeight: 100)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    HStack { Text("\(session.cursor+1) / \(paper.items.count)"); CatalogLabel(item.question.kind); Text(fmt("%lld 分", item.points)) }.font(.caption)
                    QuestionContentTranslationControls(showTranslation: $showContentTranslation).disabled(!isInteractive)
                    QuestionTranslation(question: item.question, source: item.question.prompt) { Text(verbatim: $0) }.font(.headline)
                    if session.submitted {
                        TextbookEvidenceEntry(question: item.question, store: store).id(item.question.id)
                        QuestionKnowledgeEntry(question: item.question, store: store).id("knowledge-" + item.question.id)
                        PostAnswerEvidenceAIEntry(question: item.question, store: store).id("sourcedAI-" + item.question.id)
                    }
                    if !item.question.options.isEmpty {
                        ForEach(Array(item.question.options.enumerated()), id: \.offset) { i, opt in
                            Button { choose(i) } label: {
                                QuestionTranslation(question: item.question, source: opt) { translatedOption in
                                    let optionLabel = String(UnicodeScalar(65+i)!) + ". " + translatedOption
                                    HStack(alignment: .top, spacing: 10) {
                                        Image(systemName: response.selected.contains(i) ? "checkmark.square.fill" : "square")
                                            .foregroundStyle(response.selected.contains(i) ? Color.accentColor : .secondary)
                                            .accessibilityHidden(true)
                                        Text(verbatim: optionLabel)
                                            .multilineTextAlignment(.leading).lineSpacing(3)
                                        Spacer(minLength: 0)
                                    }.padding(10).frame(maxWidth: .infinity, alignment: .leading)
                                        .background(response.selected.contains(i) ? Color.accentColor.opacity(0.1) : Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                                        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(response.selected.contains(i) ? Color.accentColor.opacity(0.45) : Color.primary.opacity(0.11)))
                                        .contentShape(RoundedRectangle(cornerRadius: 8))
                                }
                            }.buttonStyle(HoverButtonStyle())
                            .accessibilityAddTraits(response.selected.contains(i) ? .isSelected : [])
                            .disabled(!canAnswer || !item.objective)
                        }
                    }
                    if !item.objective {
                        if session.submitted { Text(verbatim: response.text).textSelection(.enabled) }
                        else {
                            StudyTextEditor(text: Binding(get: { response.text }, set: { value in
                                guard canAnswer else { return }
                                let ref = item.id; persist { $0.responses[ref, default: .init()].text = value }
                            })).frame(minHeight: 100).disabled(!canAnswer)
                        }
                    }
                    if session.submitted {
                        Divider()
                        Text(ui("参考答案")).bold()
                        Text(verbatim: ExchangeQuestion(question: item.question).displayAnswer)
                        if let original = ObjectiveFeedback.originalExplanation(for: item.question) {
                            QuestionTranslation(question: item.question, source: original) { Text(verbatim: $0) }
                        }
                        if item.objective {
                            if smart && isInteractive { ObjectiveExplanation(question: item.question, selected: response.selected.sorted()) }
                        } else {
                            ForEach(Array((item.question.scoringPoints ?? []).enumerated()), id: \.offset) { _, point in QuestionTranslation(question:item.question,source:point) { Text(verbatim:"• " + $0) } }
                            if smart && isInteractive { WrittenReview(question: item.question, answer: response.text) }
                            if response.mark == nil {
                                HStack {
                                    Stepper(fmt("本题得分 %lld", proposedMark), value: $proposedMark, in: 0...item.points)
                                    Button(ui("确认评分")) { Task { await confirmMark() } }.disabled(busy || !session.recorded)
                                }
                            } else { Text(fmt("本题得分 %lld / %lld", response.mark!, item.points)) }
                        }
                    }
                }.padding(12).frame(maxWidth: 820, alignment: .leading).frame(maxWidth: .infinity).id(item.id)
            }
            .focusEffectDisabled()
            .background(ExamOptionKeys(count: item.objective && canAnswer ? item.question.options.count : 0, select: choose))
            Divider()
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { examNavigation; Spacer(minLength: 4); examCompletion }
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) { examNavigation }
                    HStack(spacing: 8) { examCompletion }
                }
            }
            if session.recorded { PaperOutput(paper: paper) }
            if !error.isEmpty { Text(verbatim: error).foregroundStyle(.orange) }
        }
        .environment(\.questionContentTranslationEnabled, showContentTranslation && isInteractive)
        .alert(ui("确认交卷？"), isPresented: $confirmingSubmission) {
            Button(ui("继续答题"), role: .cancel) {}
            if let first = unanswered.first { Button(ui("检查首道未答题")) { move(first) } }
            Button(ui("确认交卷")) { Task { await finish() } }
        } message: { Text(answerSummary + "\n" + ui("交卷后不能修改答案。")) }
        .onAppear { checkDeadline() }
        .onReceive(clock) { _ in checkDeadline() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in away = false }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            guard paper.rules.strict, !session.submitted, !away else { return }
            away = true; persist { $0.departures += 1 }; checkDeadline()
        }
        }
    }
    @ViewBuilder private var answerProgressActions: some View {
        Text(answerSummary).font(.caption.weight(.medium)).monospacedDigit()
        if let first = unanswered.first {
            Button(ui("定位首道未答题")) { move(first) }.controlSize(.small).disabled(busy)
        }
    }

    @ViewBuilder private var examNavigation: some View {
        Button(ui("上一题")) { move(session.cursor - 1) }.disabled(session.cursor == 0 || busy)
        Button(ui("下一题")) { move(session.cursor + 1) }.disabled(session.cursor + 1 == paper.items.count || busy)
    }

    @ViewBuilder private var examCompletion: some View {
        if !session.recorded {
            Button(ui(session.submitted ? "重试保存成绩" : "交卷并判分")) {
                if session.submitted { Task { await finish() } }
                else { confirmingSubmission = true }
            }.buttonStyle(PointerButtonStyle(.borderedProminent)).disabled(busy)
        }
        if session.recorded || !paper.rules.strict { Button(ui("返回")) { onExit() }.disabled(busy) }
    }

    private var result: some View {
        let objectives = paper.items.filter(\.objective), written = paper.items.filter { !$0.objective }
        let pending = written.filter { session.score($0) == nil }.reduce(0) { $0 + $1.points }
        let earned = paper.items.compactMap(session.score).reduce(0,+)
        return VStack(alignment: .leading, spacing: 4) {
            if pending == 0 { Text(fmt("总分 %lld / %lld", earned, paper.total)).font(.title2.bold()) }
            else {
                Text(fmt("客观题 %lld / %lld · 主观题 %lld 分待评", objectives.compactMap(session.score).reduce(0,+), objectives.reduce(0) { $0 + $1.points }, pending))
            }
            DisclosureGroup(ui("按章节和考点查看失分")) {
                ScrollView {
                    let graded = paper.items.filter { session.score($0) != nil && session.score($0) != $0.points }
                    ForEach(graded) { row in
                        Button { if let i = paper.items.firstIndex(where: { $0.id == row.id }) { move(i) } } label: {
                            Text([row.question.chapter, row.question.knowledge, "−\(row.points - (session.score(row) ?? 0))"].filter { !$0.isEmpty }.joined(separator: " · "))
                        }
                    }
                }.frame(maxHeight: 90)
            }
        }
    }
    private func choose(_ i: Int) {
        guard canAnswer, item.objective, item.question.options.indices.contains(i) else { return }
        let q = item.question
        persist { state in
            if q.kind == "多选" {
                if !state.responses[q.id, default: .init()].selected.insert(i).inserted { state.responses[q.id]?.selected.remove(i) }
            } else { state.responses[q.id, default: .init()].selected = [i] }
        }
    }
    private func move(_ i: Int) {
        guard !busy, paper.items.indices.contains(i) else { return }
        persist { $0.cursor = i }; proposedMark = 0
    }
    private func checkDeadline() {
        guard paperIsValid, !session.recorded, !busy, error.isEmpty, session.submitted || Date() >= session.deadline || (paper.rules.strict && session.departures >= 2) else { return }
        Task { await finish() }
    }
    private func finish() async {
        guard !busy, !session.recorded else { return }
        confirmingSubmission = false
        busy = true; defer { busy = false }
        guard paperIsValid else { self.error = questionValidationError ?? "试卷题目与作答事件不完整，未写入成绩。"; return }
        if !session.submitted { persist { $0.submitted = true }; guard session.submitted else { return } }
        do {
            for (i, row) in paper.items.enumerated() where row.objective {
                let choices = session.responses[row.id]?.selected.sorted() ?? []
                if row.question.kind == "单选" {
                    try await store.recordAnswer(row.question, choice: choices.first ?? -1, elapsed: 0, submissionID: session.events[i])
                } else {
                    _ = try await store.recordStructuredAnswer(row.question, selected: choices, text: "", selfReviewed: nil, elapsed: 0, submissionID: session.events[i])
                }
            }
            persist { $0.recorded = true }
        } catch { self.error = error.localizedDescription }
    }
    private func confirmMark() async {
        guard !busy, session.recorded, paperIsValid, session.events.indices.contains(session.cursor), !item.objective, response.mark == nil else { return }
        busy = true; defer { busy = false }
        let ref = item.id, mark = proposedMark
        do {
            _ = try await store.recordStructuredAnswer(item.question, selected: [], text: response.text, selfReviewed: mark == item.points, elapsed: 0, submissionID: session.events[session.cursor])
            persist { $0.responses[ref, default: .init()].mark = mark }
        } catch { self.error = error.localizedDescription }
    }
}
