import SwiftUI
import MedCoreCore

/// A single, unscored follow-up. The reference comes from the original question bank.
struct ExplanationPractice: View {
    let question: Question
    let selected: [Int]
    let model: String
    let personal: PersonalAIProfile?
    let language: String

    @State private var practice: ExchangeQuestion?
    @State private var answer: Int?
    @State private var diagnostic = ""
    @State private var request: Task<Void, Never>?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let practice {
                Divider()
                Text("同考点练习").font(.headline)
                Text(verbatim: practice.prompt)
                ForEach(practice.options.indices, id: \.self) { index in
                    Button {
                        answer = index
                    } label: {
                        HStack {
                            Image(systemName: symbol(for: index, correct: practice.answer))
                            Text(verbatim: practice.options[index])
                            Spacer()
                        }.contentShape(Rectangle())
                    }.buttonStyle(HoverButtonStyle()).disabled(answer != nil)
                }
                if let answer {
                    Label(answer == practice.answer ? "回答正确" : "回答错误",
                          systemImage: answer == practice.answer ? "checkmark.circle" : "xmark.circle")
                    Text(verbatim: practice.options[practice.answer]).font(.headline)
                    Text(verbatim: practice.explanation)
                    DisclosureGroup("查看本题依据") {
                        Text(verbatim: practice.sourceReference ?? "").textSelection(.enabled)
                    }
                }
            } else if request != nil {
                HStack {
                    ProgressView().controlSize(.small)
                    Button("取消") { cancel() }
                }
            } else {
                Button("练一道同考点题") { generate() }
                if !diagnostic.isEmpty { Text(verbatim: diagnostic).font(.caption).textSelection(.enabled) }
            }
        }.onDisappear { cancel() }
    }

    private func symbol(for index: Int, correct: Int) -> String {
        guard let answer else { return "circle" }
        if index == correct { return "checkmark.circle.fill" }
        return index == answer ? "xmark.circle.fill" : "circle"
    }

    private func cancel() {
        request?.cancel()
        request = nil
    }

    private func generate() {
        guard request == nil else { return }
        diagnostic = ""
        request = Task {
            defer { if !Task.isCancelled { request = nil } }
            do {
                let row = try await RubricReview.followUpPractice(question: question, selected: selected,
                    model: model, language: language, personal: personal)
                try Task.checkCancellation()
                practice = row
            } catch { if !Task.isCancelled { diagnostic = error.localizedDescription } }
        }
    }
}
