import SwiftUI
import MedCoreCore

struct PasteQuestionsView: View {
    static let type = NSPasteboard.PasteboardType("app.medcore.questions.json")
    let store: Store
    let initialBook: String
    let imported: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var book = ""
    @State private var rows: [ExchangeQuestion] = []
    @State private var message = ""
    @State private var busy = true
    @State private var completed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("粘贴到私人题库").font(.title2.bold())
            TextField("目标私人题库名称", text: $book).disabled(completed || busy)
            Text("已识别 \(rows.count) 道题").foregroundStyle(.secondary)
            List(rows.indices, id: \.self) { i in
                VStack(alignment: .leading) {
                    Text("\(i+1). " + rows[i].prompt)
                    Text(rows[i].options.joined(separator: "　")).foregroundStyle(.secondary)
                }
            }
            Text(message).textSelection(.enabled)
            HStack {
                if busy { ProgressView().controlSize(.small) }
                Spacer()
                Button(completed ? "完成" : "取消") { dismiss() }.keyboardShortcut(.cancelAction).disabled(busy)
                if !completed {
                    Button("确认导入") { commit() }.keyboardShortcut(.defaultAction)
                        .disabled(busy || rows.isEmpty || book.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                }
            }
        }.padding(20).frame(width: 560,height: 410).interactiveDismissDisabled(busy)
        .task {
            book = initialBook.hasPrefix("私人 · ") ? String(initialBook.dropFirst("私人 · ".count)) : initialBook
            if book.isEmpty { book = "剪贴板导入" }
            defer { busy = false }
            do {
                if let data = NSPasteboard.general.data(forType: Self.type) {
                    rows = try await Task.detached { try QuestionExchange.decode(data,format:.json) }.value
                } else {
                    guard let text = NSPasteboard.general.string(forType:.string), !text.isEmpty,
                          text.utf8.count <= 10_000_000 else { throw ExchangeError.invalid("请复制题目文本，每次最多 10 MB。") }
                    rows = try await Task.detached { try DocumentBridge.parsePrivateDraft(text) }.value
                }
            } catch { message = "无法识别题目。请检查题干、选项和答案。\n" + error.localizedDescription }
        }
    }

    private func commit() {
        guard !busy else { return }
        busy = true
        let target = book.trimmingCharacters(in:.whitespacesAndNewlines)
        Task {
            defer { busy = false }
            do {
                let count = try await store.importQuestions(rows.map { var q = $0; q.textbook = target; return q })
                message = "已导入 \(count) 题，跳过重复 \(rows.count-count) 题。"
                completed = true
                imported(target.hasPrefix("私人 · ") ? target : "私人 · " + target)
            } catch { message = error.localizedDescription }
        }
    }
}
