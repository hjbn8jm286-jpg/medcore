import Foundation

public struct ObjectiveFeedback: Sendable {
    public let explanation, source, quote, hypothesis, question: String

    public static func originalExplanation(for item: Question) -> String? {
        let text = item.explanation.trimmingCharacters(in: .whitespacesAndNewlines)
        let marker = text.trimmingCharacters(in: CharacterSet(charactersIn: "。.!！"))
        return ["", "原文件未提供解析", "暂无解析", "无解析", "未提供解析"].contains(marker) ? nil : text
    }

    public static func checked(_ json: String, for item: Question, selected: [Int]) throws -> Self {
        struct Reply: Decodable {
            let explanation: String
            let hypothesis, question: String?
        }
        let clean = json.trimmingCharacters(in: .whitespacesAndNewlines)
        let body = clean.hasPrefix("```") && clean.hasSuffix("```") ? clean.split(separator: "\n", omittingEmptySubsequences: false).dropFirst().dropLast().joined(separator: "\n") : clean
        guard let reply = try? JSONDecoder().decode(Reply.self, from: Data(body.utf8)),
              !reply.explanation.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ExchangeError.invalid("服务商没有返回可用的评阅内容。")
        }
        let correct = Set(item.answerIndices ?? [item.answer])
        let incorrect = !selected.isEmpty && Set(selected) != correct
        let hypothesis = incorrect ? (reply.hypothesis ?? "").trimmingCharacters(in: .whitespacesAndNewlines) : ""
        let question = incorrect ? (reply.question ?? "").trimmingCharacters(in: .whitespacesAndNewlines) : ""
        // Always derive the displayed reference from the bank, in its original language.
        let original = originalExplanation(for: item)
        let answers = item.options.indices.filter(correct.contains).map { index in
            String(UnicodeScalar(65 + index)!) + ". " + item.options[index]
        }
        return Self(explanation: reply.explanation, source: original == nil ? "answerKey" : "explanation",
                    quote: original ?? answers.joined(separator: "\n"), hypothesis: hypothesis, question: question)
    }
}
