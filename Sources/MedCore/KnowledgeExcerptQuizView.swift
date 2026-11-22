import SwiftUI
import MedCoreCore

/// All work is transient. No question bank, attempt, note, or history writes.
struct KnowledgeExcerptQuizView: View {
    let source: String
    @Environment(\.dismiss) private var dismiss
    @State private var model = RubricReview.selectedModel
    @State private var count = 3
    @State private var items: [KnowledgeExcerptQuiz.Item] = []
    @State private var responses: [Int:Int] = [:]
    @State private var completed = false
    @State private var error = ""
    @State private var task: Task<Void,Never>?
    private var valid: Bool { (try? KnowledgeExcerptQuiz.request(source:source,count:count,model:model,key:"validation-only")) != nil }
    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            Text("AI 出题 · 仅限选中知识点").font(.title2.bold())
            Text("DeepSeek · api.deepseek.com · 可能产生 API 费用。仅在点击下方发送后传送这里显示的选文和出题要求；不带其他知识点、私人备注、记录或身份。关闭即丢弃本次题目；服务商可能留存请求。取消不能撤回已发送内容。").font(.caption).foregroundStyle(.secondary)
            HStack {
                Picker("模型",selection:$model) { ForEach(TextbookSelectionAI.models,id:\.self) { Text($0).tag($0) } }
                Picker("最多题数",selection:$count) { ForEach(1...5,id:\.self) { Text("\($0)题").tag($0) } }.frame(width:150)
            }.disabled(task != nil)
            Text("将发送的完整选文（\(source.count)/4000字）").font(.headline)
            ScrollView { Text(verbatim:source).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading) }.frame(height:110)
            DisclosureGroup("将发送的完整出题要求（可展开核对）") {
                ScrollView { Text(verbatim:KnowledgeExcerptQuiz.instruction(count:count)).textSelection(.enabled) }.frame(height:120)
            }
            Text("仅预览练习，不自动入库。选项和引用须逐字来自选文；题干允许改写。自动检查不能证明题干语义或答案唯一性，答后请核对原文。材料不足可少出或不出。").font(.caption).foregroundStyle(.secondary)
            if !valid { Text("请选择支持的模型及1–4000字选文。").foregroundStyle(.red) }
            if !error.isEmpty { Text(verbatim:error).foregroundStyle(.red).textSelection(.enabled) }
            ScrollView {
                VStack(alignment:.leading,spacing:18) {
                    if completed && items.isEmpty { Text("这段只有范围或依据不足，补充老师给的要点再试。本次没有生成题目，也不会自动搜索或扩展范围。") }
                    ForEach(items.indices,id:\.self) { index in
                        let item=items[index]
                        VStack(alignment:.leading,spacing:8) {
                            Text(verbatim:"\(index+1). " + item.stem).font(.headline)
                            ForEach(item.options.indices,id:\.self) { option in
                                Button { responses[index]=option } label: {
                                    HStack(alignment:.top) {
                                        Text(String(UnicodeScalar(65+option)!)+".")
                                        Text(verbatim:item.options[option]).multilineTextAlignment(.leading)
                                        Spacer()
                                        if responses[index]==option { Image(systemName:"checkmark.circle") }
                                    }.frame(maxWidth:.infinity,alignment:.leading)
                                }.disabled(responses[index] != nil || task != nil)
                            }
                            if let selected=responses[index] {
                                Text(selected==item.answer ? "与参考答案一致" : "与参考答案不一致").font(.headline)
                                Text(verbatim:"参考答案："+String(UnicodeScalar(65+item.answer)!)+" · "+item.options[item.answer])
                                Text("解析依据（选文原句）：").font(.subheadline.bold())
                                Text(verbatim:item.quote).textSelection(.enabled)
                                Text("仅验证精确引文及答案片段，不代表人工语义审核。题干有歧义时请不要采用。").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        Divider()
                    }
                }.frame(maxWidth:.infinity,alignment:.leading)
            }.frame(minHeight:140)
            HStack {
                Button("关闭，不保存") { task?.cancel(); dismiss() }
                Spacer()
                if task != nil { ProgressView().controlSize(.small); Button("取消请求") { task?.cancel() } }
                Button(completed ? "重新发送出题（可能计费）" : "发送选文与出题要求给 DeepSeek") { send() }.disabled(!valid || task != nil)
            }
        }.padding(20).frame(minWidth:640,minHeight:640).onDisappear { task?.cancel() }
    }
    private func send() {
        guard task == nil,valid else{return}
        error=""
        task=Task { [source,count,model] in
            defer { task=nil }
            do {
                let result=try await KnowledgeExcerptQuiz.send(source:source,count:count,model:model)
                try Task.checkCancellation()
                items=result;responses=[:];completed=true
            } catch {
                self.error=Task.isCancelled ? "请求已取消，不会自动重试；原练习保留。" : TextbookSelectionAI.errorMessage(error)
            }
        }
    }
}
