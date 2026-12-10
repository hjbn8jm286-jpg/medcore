import Foundation

public enum QuestionTextTemplate {
    public static func template(_ questions: [ExchangeQuestion], teacher: Bool) -> String {
        questions.map { q in
            let answer = ["单选","多选","判断"].contains(q.kind ?? "单选") ? (q.answerIndices ?? [q.answer]).map { String($0 + 1) }.joined(separator: ",") : q.answerText ?? ""
            return "教材：\(q.textbook)\n题型：\(q.kind ?? "单选")\n章节：\(q.chapter ?? "")\n知识点：\(q.knowledge ?? "")\n难度：\(q.difficulty ?? 1)\n题干：\(q.prompt)\n" + q.options.map { "选项：\($0)" }.joined(separator: "\n") + (teacher ? "\n答案：\(answer)\n解析：\(q.explanation)" : "") + "\n---"
        }.joined(separator: "\n")
    }
    /// Explicit labels avoid silently guessing answers from arbitrary prose.
    public static func parseTemplate(_ text: String) throws -> [ExchangeQuestion] {
        var result: [ExchangeQuestion] = []
        for block in text.components(separatedBy: "\n---") where !block.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            var book = ""; var prompt = ""; var options: [String] = []; var rawAnswer = ""; var explanation = ""
            var kind = "单选"; var chapter = ""; var knowledge = ""; var difficulty = 1
            var field = ""
            for raw in block.components(separatedBy: .newlines) {
                let line = raw.trimmingCharacters(in: .whitespaces)
                if line.hasPrefix("教材：") { book = String(line.dropFirst(3)).trimmingCharacters(in:.whitespaces); field = "book" }
                else if line.hasPrefix("题型：") { kind = String(line.dropFirst(3)).trimmingCharacters(in:.whitespaces); field = "kind" }
                else if line.hasPrefix("章节：") { chapter = String(line.dropFirst(3)).trimmingCharacters(in:.whitespaces); field = "chapter" }
                else if line.hasPrefix("知识点：") { knowledge = String(line.dropFirst(4)).trimmingCharacters(in:.whitespaces); field = "knowledge" }
                else if line.hasPrefix("难度：") { difficulty = Int(line.dropFirst(3)) ?? 1; field = "difficulty" }
                else if line.hasPrefix("题干：") { prompt = String(line.dropFirst(3)).trimmingCharacters(in:.whitespaces); field = "prompt" }
                else if line.hasPrefix("选项：") { options.append(String(line.dropFirst(3)).trimmingCharacters(in:.whitespaces)); field = "option" }
                else if line.hasPrefix("答案：") { rawAnswer = String(line.dropFirst(3)).trimmingCharacters(in:.whitespaces).trimmingCharacters(in: .whitespaces); field = "answer" }
                else if line.hasPrefix("解析：") { explanation = String(line.dropFirst(3)).trimmingCharacters(in:.whitespaces); field = "explanation" }
                else if !line.isEmpty {
                    if field == "prompt" { prompt += "\n" + raw }
                    else if field == "option", !options.isEmpty { options[options.count - 1] += "\n" + raw }
                    else if field == "explanation" { explanation += "\n" + raw }
                    else if field == "answer" { rawAnswer += "\n" + raw }
                    else { throw ExchangeError.invalid("文档需按模板整理：教材：、题干：、选项：、答案：、解析：，题间使用独立一行 ---。") }
                }
            }
            var q = ExchangeQuestion(textbook: book, prompt: prompt, options: options, answer: -1, explanation: explanation)
            q.kind = kind; q.chapter = chapter; q.knowledge = knowledge; q.difficulty = difficulty
            if ["单选","多选","判断"].contains(kind) {
                let parts = rawAnswer.components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespaces) }
                let indices = parts.compactMap { Int($0).map { $0 - 1 } }
                guard indices.count == parts.count else { throw ExchangeError.invalid("答案应为从 1 开始的序号，多选用逗号分隔。") }
                q.answerIndices = indices; q.answer = indices.first ?? -1
            } else { q.answerText = rawAnswer }
            try q.validate(); result.append(q)
        }
        guard !result.isEmpty, result.count <= 100_000 else { throw ExchangeError.invalid("文档需要包含 1–100000 道有效题目。") }
        return result
    }
}
