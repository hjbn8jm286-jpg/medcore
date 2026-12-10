import SwiftUI
import MedCoreCore

struct MixedQuestionPractice: View {
    @AppStorage(RubricReview.enabledKey) private var smartEnabled = true
    let glossary: [String:String]
    let question: Question
    let store: Store
    let result: Bool?
    let completed: (Bool) -> Void
    @Binding var selected: Set<Int>
    @Binding var busy: Bool
    @Binding var written: String
    @State private var revealed = false
    @State private var error: String?
    @State private var began = Date()
    private var objective: Bool { ["多选", "判断"].contains(question.kind) }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if objective {
                ForEach(question.options.indices, id: \.self) { index in
                    Button {
                        Self.choose(index, kind: question.kind, selected: &selected)
                    } label: {
                        HStack { Image(systemName: selected.contains(index) ? "checkmark.square.fill" : "square"); Text(verbatim: String(UnicodeScalar(65 + index)!)).fontWeight(.semibold); QuestionTranslation(question: question, source: question.options[index]) { Text(verbatim: $0) }.multilineTextAlignment(.leading); Spacer() }.padding(13).frame(maxWidth: .infinity).background(Color.accentColor.opacity(selected.contains(index) ? 0.09 : 0.025), in: RoundedRectangle(cornerRadius: 9))
                    }.buttonStyle(HoverButtonStyle()).disabled(busy || result != nil)
                }
                if result == nil { Button("提交答案") { submit(nil) }.buttonStyle(PointerButtonStyle(.borderedProminent)).disabled(selected.isEmpty || busy) }
            } else {
                if !question.options.isEmpty { ForEach(question.options.indices, id: \.self) { index in QuestionTranslation(question: question, source: question.options[index]) { Text("\(String(UnicodeScalar(65 + index)!)). \($0)") } } }
                Text("填写练习答案，或直接查看参考要点后自评。").font(.caption).foregroundStyle(.secondary)
                StudyTextEditor(text: $written).frame(minHeight: 100).padding(8).background(.quaternary, in: RoundedRectangle(cornerRadius: 8)).disabled(result != nil)
                if smartEnabled && ["简答","名词解释","论述"].contains(question.kind) { WrittenReview(question:question,answer:written) }
                Button("查看参考答案") { revealed = true }.disabled(result != nil)
            }
            if revealed || result != nil {
                VStack(alignment: .leading, spacing: 10) {
                    Text(objective ? "正确答案" : "参考答案 · 自评复习").font(.headline)
                    QuestionTranslation(question: question, source: ExchangeQuestion(question: question).displayAnswer) { Text(verbatim: $0) }.textSelection(.enabled)
                    QuestionTranslation(question: question, source: question.explanation) { SelectableQuestionText(source:$0, query:"",context:question.textbook,glossary:glossary,explanation:true) }.frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
                    if smartEnabled && objective && result != nil { ObjectiveExplanation(question: question, selected: selected.sorted()) }
                    if !objective && result == nil { HStack { Button("已掌握") { submit(true) }; Button("仍需复习") { submit(false) } }.disabled(busy) }
                    if let result { Label(result ? (objective ? "回答正确" : "已记录自评：掌握") : (objective ? "已加入错题本" : "已记录自评：仍需复习"), systemImage: result ? "checkmark.circle" : "arrow.counterclockwise").foregroundStyle(result ? .green : .orange) }
                }.padding(16).frame(maxWidth: .infinity, alignment: .leading).background(Color.accentColor.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
            }
            if let error { Text(error).foregroundStyle(.orange) }
        }
    }
    static func choose(_ index: Int, kind: String, selected: inout Set<Int>) {
        if kind == "判断" { selected = [index] }
        else if !selected.insert(index).inserted { selected.remove(index) }
    }
    private func submit(_ reviewed: Bool?) {
        guard !busy, result == nil else { return }; busy = true
        Task { defer { busy = false }; do { let correct = try await store.recordStructuredAnswer(question, selected: selected.sorted(), text: written, selfReviewed: reviewed, elapsed: max(0, Date().timeIntervalSince(began))); completed(correct) } catch { self.error = error.localizedDescription } }
    }
}
