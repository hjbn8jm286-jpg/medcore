import Foundation

/// Parses editable OCR text for private practice. A missing key is represented
/// by answer == -1 and an explicitly empty answerIndices array.
public enum CapturedChoiceParser {
    public static func parse(_ text: String, textbook: String) throws -> [ExchangeQuestion] {
        guard text.utf8.count <= 20_000_000 else { throw ExchangeError.invalid("识别稿过长，请分批导入。") }
        let question = try NSRegularExpression(pattern: #"^(?:第\s*)?(\d{1,6})\s*[题.、)．]\s*(.*)$"#)
        let option = try NSRegularExpression(pattern: #"^(?:\(([A-Za-z])\)|([A-Za-z])[.、:)]|([A-H])(?:\s+|(?=[\p{Han}])|$))\s*(.*)$"#)
        let answer = try NSRegularExpression(pattern: #"^(?:【?(?:正确答案|参考答案|答案|答)】?|(?i:answer))\s*[:：]?\s*(.*)$"#)
        let key = try NSRegularExpression(pattern: #"^(?:第\s*)?(\d+)[题.、):\s]+\s*([A-Za-z]+)\s*$"#)
        func fields(_ regex: NSRegularExpression, _ s: String) -> [String]? {
            guard let m = regex.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) else { return nil }
            return (1..<m.numberOfRanges).map { Range(m.range(at: $0), in: s).map { String(s[$0]) } ?? "" }
        }
        struct Block {
            var number: String?
            var stem = [String]()
            var options = [String]()
            var answers = [String]()
            var explanation = [String]()
        }
        var blocks = [Block](), current = Block()
        var inAnswer = false, inExplanation = false, keySection = false
        var separate = [String: String]()
        let normalized = text.replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: #"(?m)[ \t]+(?=[A-HＡ-Ｈ][.．、）)])"#, with: "\n", options: .regularExpression)
        let lines = normalized.components(separatedBy: .newlines).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        for (lineIndex, raw) in lines.enumerated() {
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }
            let folded = line.folding(options: .widthInsensitive, locale: nil)
            if folded.range(of: #"^(?:参考答案|答案)\s*[:：]\s*\d"#, options: .regularExpression) != nil
                || keySection && folded.range(of: #"^\d"#, options: .regularExpression) != nil {
                let entries = folded.replacingOccurrences(of: #"^(?:参考答案|答案)\s*[:：]\s*"#, with: "", options: .regularExpression)
                    .replacingOccurrences(of: #"[,，;；\s]+(?=\d)"#, with: "\n", options: .regularExpression)
                let pairs = entries.components(separatedBy: "\n").map { fields(key, $0) }
                if pairs.allSatisfy({ $0 != nil }) {
                    for pair in pairs.compactMap({ $0 }) {
                        guard separate.updateValue(pair[1], forKey: pair[0]) == nil else { throw ExchangeError.invalid("答案区题号重复，请核对。") }
                    }
                    keySection = true
                    continue
                }
            }
            let nextOptionLabel = current.options.count < 26 && folded == String(UnicodeScalar(65 + current.options.count)!) &&
                lineIndex + 1 < lines.count && !lines[lineIndex+1].hasPrefix("解析") && !lines[lineIndex+1].hasPrefix("答案") &&
                fields(question, lines[lineIndex+1]) == nil
            if ["参考答案与解析","答案与解析","参考答案","参考答案:","答案:"].contains(folded),
               current.number != nil, !current.options.isEmpty {
                // A single letter on the next line still belongs to the current question.
                inAnswer = true
                keySection = true
                continue
            }
            if keySection, let f = fields(key, folded) {
                guard separate.updateValue(f[1], forKey: f[0]) == nil else { throw ExchangeError.invalid("答案区题号重复，请核对。") }
                continue
            }
            if let f = fields(question, folded) {
                if current.number != nil || !current.options.isEmpty { blocks.append(current) }
                current = Block(number: f[0], stem: f[1].isEmpty ? [] : [f[1]])
                inAnswer = false; inExplanation = false; keySection = false
            } else if let f = fields(answer, folded), !current.options.isEmpty || current.stem.count >= 3 {
                inAnswer = true; inExplanation = false
                if !f[0].isEmpty { current.answers.append(f[0]) }
            } else if folded.hasPrefix("解析:") {
                inAnswer = false; inExplanation = true
                current.explanation.append(String(folded.dropFirst(3)))
            } else if inExplanation { current.explanation.append(line) }
            else if inAnswer { current.answers.append(line) }
            else if let f = fields(option, folded) {
                let letter = f.prefix(3).joined().uppercased()
                guard current.options.count < 26, letter == String(UnicodeScalar(65 + current.options.count)!) else {
                    throw ExchangeError.invalid("选项序号不连续，请校正识别稿或使用 DeepSeek 整理。")
                }
                current.options.append(f[3])
            } else if !nextOptionLabel, (current.options.count >= 2 && current.options.last?.isEmpty == false || current.options.isEmpty && current.stem.count >= 3), folded.range(of: #"(?i)^[A-H](?:[ 、,，]*[A-H])*$"#, options: .regularExpression) != nil {
                current.answers.append(folded); inAnswer = true
            } else if !current.options.isEmpty {
                current.options[current.options.count - 1] += (current.options.last!.isEmpty ? "" : "\n") + line
            } else { current.stem.append(line) }
        }
        if !current.stem.isEmpty { blocks.append(current) }
        guard !blocks.isEmpty, blocks.count <= 100_000 else { throw ExchangeError.invalid("请提供题干和选项。") }
        let numbers = blocks.compactMap(\.number)
        if !separate.isEmpty, Set(numbers).count != numbers.count || !Set(separate.keys).isSubset(of: Set(numbers)) {
            throw ExchangeError.invalid("题号与答案区无法对应，请核对识别稿。")
        }
        return try blocks.map { block in
            var stem = block.stem
            var choices = block.options
            // Plain lines are also accepted for one stem followed by unlabelled options.
            if choices.isEmpty && stem.count >= 3 { choices = Array(stem.dropFirst()); stem = [stem[0]] }
            var prompt = stem.joined(separator: "\n").replacingOccurrences(of: #"^(?:题目|题干)[:：]\s*"#, with: "", options: .regularExpression)
            prompt = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
            var keys = block.answers
            if let number = block.number, let value = separate[number] { keys.append(value) }
            let rawKey = keys.joined(separator: " ").trimmingCharacters(in: .whitespaces)
            var indices = [Int]()
            if let n = Int(rawKey), (1...max(1,choices.count)).contains(n) { indices = [n-1] }
            else if let i = choices.firstIndex(of: rawKey), !rawKey.isEmpty { indices = [i] }
            else {
                let letters = rawKey.uppercased().replacingOccurrences(of: #"[\s、,，;；.。()]"#, with: "", options: .regularExpression)
                let parsed = letters.compactMap { $0.asciiValue.map { Int($0) - 65 } }
                if parsed.count == letters.count && parsed.allSatisfy(choices.indices.contains) && Set(parsed).count == parsed.count { indices = parsed }
            }
            var explanation = block.explanation
            if indices.isEmpty && !rawKey.isEmpty { explanation.append("待核对的原答案：" + rawKey) }
            var row = ExchangeQuestion(textbook: textbook, prompt: prompt, options: choices, answer: indices.first ?? -1, explanation: explanation.joined(separator: "\n"))
            row.kind = indices.count > 1 || prompt.contains("多选") ? "多选" : "单选"
            row.answerIndices = indices
            try row.validate(allowPendingAnswer: true)
            return row
        }
    }
}
