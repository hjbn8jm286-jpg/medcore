import Foundation

public struct ExamImportReport: Sendable {
    public let questions: [ExchangeQuestion]
    public let warnings: [String]
    public init(questions: [ExchangeQuestion], warnings: [String]) { self.questions = questions; self.warnings = warnings }
}

/// Recognizes explicitly numbered questions and a separately numbered answer section.
/// Document text is data only; no instructions, URLs or embedded code are executed.
public enum NumberedExamParser {
    private struct Block { var number: Int; var metadata: String; var kind: String; var lines: [String] }
    public static func parse(_ text: String, fallbackTextbook: String = "导入试卷") throws -> ExamImportReport {
        guard text.utf8.count <= 20_000_000 else { throw ExchangeError.invalid("提取文字过大，请拆分文档。") }
        let numbered = try NSRegularExpression(pattern: #"^(\d{1,4})[.．、]\s*(?:[（(]([^）)]*)[）)]\s*)?(.*)$"#)
        let option = try NSRegularExpression(pattern: #"^([A-Z])[.．、]\s*(.*)$"#)
        func match(_ regex: NSRegularExpression, _ line: String) -> [String]? {
            guard let result = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) else { return nil }
            return (1..<result.numberOfRanges).map { index in Range(result.range(at: index), in: line).map { String(line[$0]) } ?? "" }
        }
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        var textbook = fallbackTextbook
        if let title = lines.first, title.contains("试卷") { textbook = title.components(separatedBy: "·").first!.trimmingCharacters(in: .whitespaces) }
        var questions: [Block] = []; var answers: [Block] = []; var current: Block?
        var answerSection = false; var kind = "单选"
        func finish() {
            if let current { if answerSection { answers.append(current) } else { questions.append(current) } }
            current = nil
        }
        for line in lines {
            if line.hasPrefix("参考答案") || line.hasPrefix("答案与解析") || line.hasPrefix("答案及解析") {
                finish(); answerSection = true; continue
            }
            if line.range(of: #"^[一二三四五六七八九十]+[、．]"#, options: .regularExpression) != nil {
                finish(); kind = inferKind(line, fallback: kind); continue
            }
            if let values = match(numbered, line), let number = Int(values[0]), number > 0 {
                finish()
                current = Block(number: number, metadata: values[1], kind: inferKind(values[1], fallback: kind), lines: [values[2]])
            } else if current != nil { current?.lines.append(line) }
        }
        finish()
        guard answerSection, !questions.isEmpty, questions.count <= 100_000 else { throw ExchangeError.invalid("未识别到编号题目与独立参考答案区。可切换模板导入或校正文档。") }
        guard Set(questions.map(\.number)).count == questions.count, Set(answers.map(\.number)).count == answers.count else { throw ExchangeError.invalid("题号重复，无法可靠关联答案，请先校正。") }
        let answerMap = Dictionary(uniqueKeysWithValues: answers.map { ($0.number, $0) })
        var result: [ExchangeQuestion] = []; var warnings: [String] = []
        for block in questions {
            guard let reference = answerMap[block.number] else { throw ExchangeError.invalid("第 \(block.number) 题缺少对应答案，已阻止不完整导入。") }
            var prompt: [String] = []; var options: [String] = []; var nextLetter = 0
            var readingOptions = false
            for line in block.lines {
                if line.range(of: #"^答[：:]\s*[_＿\s]*$"#, options: .regularExpression) != nil { continue }
                if let values = match(option, line) {
                    guard values[0] == String(UnicodeScalar(65 + nextLetter)!) else { throw ExchangeError.invalid("第 \(block.number) 题选项标签不连续。") }
                    options.append(values[1]); nextLetter += 1; readingOptions = true
                } else if line.range(of: #"^[（(]\d+[）)]"#, options: .regularExpression) != nil {
                    prompt.append(line.replacingOccurrences(of: #"\s*答[：:]\s*[_＿]+"#, with: "", options: .regularExpression)); readingOptions = false
                } else if readingOptions && !options.isEmpty { options[options.count - 1] += "\n" + line }
                else { prompt.append(line.replacingOccurrences(of: #"^\[[^\]]*(?:单选|病例)[^\]]*\]\s*"#, with: "", options: .regularExpression)) }
            }
            var rawAnswer: [String] = []; var explanation: [String] = []
            var inExplanation = false; var chapter = ""; var knowledge = ""; var source = ""
            for line in reference.lines {
                if line.hasPrefix("第"), line.contains("章"), line.contains(" / ") {
                    let parts = line.components(separatedBy: " / "); chapter = parts[0]
                    knowledge = parts.dropFirst().joined(separator: " / ").components(separatedBy: " · ").first ?? ""
                    source = line; continue
                }
                if line.hasPrefix("解析：") || line.hasPrefix("解析:") { inExplanation = true; explanation.append(String(line.dropFirst(3))) }
                else if inExplanation { explanation.append(line) }
                else { rawAnswer.append(line) }
            }
            let answer = rawAnswer.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            let type = block.kind
            var q = ExchangeQuestion(textbook: textbook, prompt: prompt.joined(separator: "\n"), options: options, answer: -1, explanation: explanation.joined(separator: "\n"))
            q.kind = type; q.chapter = chapter; q.knowledge = knowledge; q.sourceReference = source
            q.difficulty = difficulty(block.metadata + "·" + reference.metadata)
            if type == "单选" || type == "多选" {
                let letters = answer.replacingOccurrences(of: #"[\s、,，;；]"#, with: "", options: .regularExpression)
                guard !letters.isEmpty, letters.allSatisfy({ $0 >= "A" && $0 <= "Z" }) else { throw ExchangeError.invalid("第 \(block.number) 题答案不是可识别的选项标签：\(answer)") }
                let indices = letters.compactMap { $0.asciiValue.map { Int($0) - 65 } }
                q.answerIndices = indices; q.answer = indices.first ?? -1
            } else if type == "判断" {
                q.options = ["正确", "错误"]
                if ["正确","对","√"].contains(answer) { q.answer = 0 }
                else if ["错误","错","×"].contains(answer) { q.answer = 1 }
                else { throw ExchangeError.invalid("第 \(block.number) 题判断答案无法识别。") }
                q.answerIndices = [q.answer]
            } else { q.answerText = answer }
            try q.validate(); result.append(q)
        }
        let unused = Set(answers.map(\.number)).subtracting(questions.map(\.number))
        if !unused.isEmpty { warnings.append("答案区存在未对应题号：" + unused.sorted().map(String.init).joined(separator: "、")) }
        if result.contains(where: { !["单选", "多选", "判断"].contains($0.kind ?? "单选") }) { warnings.append("配伍与主观题保留参考答案，练习时需自行对照复习，不使用单选判分。") }
        return ExamImportReport(questions: result, warnings: warnings)
    }
    private static func inferKind(_ text: String, fallback: String) -> String {
        if text.contains("多项") || text.contains("多选") || text.contains("X型") { return "多选" }
        if text.contains("配伍") || text.contains("B型") { return "配伍" }
        if text.contains("判断") { return "判断" }
        if text.contains("填空") { return "填空" }
        if text.contains("名词解释") { return "名词解释" }
        if text.contains("简答") { return "简答" }
        if text.contains("论述") { return "论述" }
        if text.contains("单项") || text.contains("单选") { return "单选" }
        return fallback
    }
    private static func difficulty(_ text: String) -> Int {
        if text.contains("较难") { return 4 }; if text.contains("较易") { return 2 }
        if text.contains("难") { return 5 }; if text.contains("易") { return 1 }; return 3
    }
}
