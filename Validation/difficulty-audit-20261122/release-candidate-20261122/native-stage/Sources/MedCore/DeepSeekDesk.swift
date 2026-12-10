import SwiftUI
import MedCoreCore

struct DeepSeekDesk: View {
    @State var material: String
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    var personal = PersonalAIChoice()
    @AppStorage(RubricReview.modelPreference) private var model = RubricReview.flash
    @AppStorage("account.apple.userID") private var userID = ""
    @AppStorage("account.apple.origin") private var origin = ""
    @State var prompt = ""
    @State var attach = false
    @State private var turns: [Turn] = []
    @State private var error = ""
    @State private var task: Task<Void,Never>?
    private struct Turn: Identifiable {
        let id = UUID()
        let question, reply: String
    }
    let guidance: String
    let openingQuestion: String
    init(material: String, prompt: String = "", attach: Bool = false, openingQuestion: String = "", guidance: String = "") {
        self.guidance = guidance
        self.openingQuestion = openingQuestion
        _material = State(initialValue: material); _prompt = State(initialValue: prompt); _attach = State(initialValue: attach)
    }
    var body: some View {
        VStack(alignment:.leading,spacing:10) {
            HStack { Text(verbatim: personal.active?.model ?? "DeepSeek").font(.title2.bold()); Spacer(); Text("\(turns.count) / 6").monospacedDigit() }
            DeepSeekModelPicker().disabled(task != nil)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment:.leading,spacing:12) {
                        if !openingQuestion.isEmpty { Text(verbatim: openingQuestion).font(.headline) }
                        ForEach(turns) { turn in
                            Text(verbatim:turn.question).font(.headline)
                            Text(verbatim:turn.reply).textSelection(.enabled).id(turn.id)
                        }
                    }.frame(maxWidth:.infinity,alignment:.leading)
                }.onChange(of:turns.count) { if let id=turns.last?.id { proxy.scrollTo(id,anchor:.bottom) } }
            }
            if turns.count < 6 {
                Toggle("附上参考材料",isOn:$attach).disabled(task != nil || !turns.isEmpty)
                if attach && turns.isEmpty { StudyTextEditor(text:$material).frame(height:65).disabled(task != nil) }
                StudyTextEditor(text:$prompt).frame(height:70).disabled(task != nil)
            }
            if !error.isEmpty { Text(error).foregroundStyle(.secondary) }
            HStack {
                Button("关闭") { dismiss() }; Spacer()
                if task != nil { ProgressView().controlSize(.small) }
                if turns.count == 6 { Button("开始新对话") { turns = []; prompt = ""; error = "" } }
                else { Button(personal.active == nil ? "发送给 DeepSeek" : "发送给个人模型",action:send).disabled(task != nil || prompt.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty) }
            }
        }.padding(20).frame(minWidth:520,minHeight:470)
        .onChange(of: personal.active) {
            task?.cancel()
            turns.removeAll()
            error = ""
        }
        .onDisappear { task?.cancel() }
    }
    private func send() {
        guard task == nil, turns.count < 6 else { return }
        let input = prompt
        let history = turns.map { "学生：" + $0.question + "\n导师：" + $0.reply }.joined(separator:"\n")
        let context = (attach ? material + "\n" : "") + history
        error = ""
        task = Task { [model, selectedProfile = personal.active] in
            defer { task = nil }
            do {
                let instruction = (guidance.isEmpty ? "" : guidance + "\n") + "回答这轮问题。分析错因时先引用学生实际选择和题干线索，区分观察与假设；有多个解释时主动问一个能区分原因的简短问题，不要替学生回答。结合前文解释。\n" + input
                let reply = try await RubricReview.assist(prompt:instruction,context:context,model:model,language:locale.identifier,userID:userID,origin:origin, personal: selectedProfile)
                try Task.checkCancellation()
                turns.append(Turn(question:input,reply:reply)); prompt = ""
            } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
        }
    }
}
