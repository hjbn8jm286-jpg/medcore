import Foundation

public enum InlineChoiceParser {
    public static func parse(_ text: String, source: String, textbook: String = "人体解剖学") throws -> ExamImportReport {
        let lines = text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        let number = try NSRegularExpression(pattern: #"^(\d+)[、.．]\s*(.+)$"#)
        let option = try NSRegularExpression(pattern: #"^([A-Z])[、.．]\s*(.*)$"#)
        func match(_ regex: NSRegularExpression, _ s: String) -> [String]? { guard let m = regex.firstMatch(in: s, range: NSRange(s.startIndex..., in:s)) else { return nil }; return (1..<m.numberOfRanges).map { Range(m.range(at:$0),in:s).map { String(s[$0]) } ?? "" } }
        var result: [ExchangeQuestion] = []; var prompt = ""; var options: [String] = []; var answer = ""; var kind = "单选"; var readingAnswer = false; var explanation: String?; var section = ""; var original = ""
        func finish() throws {
            guard !prompt.isEmpty else { return }
            let letters = answer.replacingOccurrences(of: #"[\s、,，;；]"#, with: "", options: .regularExpression)
            guard !letters.isEmpty, letters.allSatisfy({ $0 >= "A" && $0 <= "Z" }) else { throw ExchangeError.invalid("\(source) 第 \(original) 题缺少有效答案。") }
            let indices = letters.compactMap { $0.asciiValue.map { Int($0)-65 } }
            var q = ExchangeQuestion(textbook: textbook, prompt: prompt, options: options, answer: indices.first ?? -1, explanation: explanation ?? "原文件未提供解析。")
            q.kind = indices.count > 1 ? "多选" : kind; q.answerIndices = indices; q.chapter = source.replacingOccurrences(of: "（选择题）", with: ""); q.knowledge = "外部复习题"; q.sourceReference = source + " / " + section + " / 原题号 " + original
            try q.validate(); result.append(q)
        }
        for line in lines {
            if line.range(of: #"^[一二三四五六七八九十]+[、．]"#, options: .regularExpression) != nil { try finish(); prompt="";options=[];answer="";readingAnswer=false;section=line;kind = line.contains("多选") || line.contains("多项") ? "多选" : "单选";continue }
            if let parts = match(number,line) { try finish(); explanation=nil; prompt=parts[1];original=parts[0];options=[];answer="";readingAnswer=false }
            else if line.hasPrefix("正确答案：") || line.hasPrefix("正确答案:") { readingAnswer=true;answer=String(line.dropFirst(5)) }
            else if line.hasPrefix("解析：") || line.hasPrefix("解析:") { explanation = String(line.dropFirst(3)) }
            else if explanation != nil { explanation! += "\n" + line }
            else if readingAnswer { answer += line }
            else if let parts = match(option,line) { guard parts[0] == String(UnicodeScalar(65+options.count)!) else { throw ExchangeError.invalid("选项编号不连续：" + original) }; options.append(parts[1]) }
            else if !options.isEmpty { options[options.count-1] += (options.last!.isEmpty ? "" : "\n") + line }
            else if !prompt.isEmpty { prompt += "\n" + line }
        }
        try finish()
        guard !result.isEmpty else { throw ExchangeError.invalid("未识别到带正确答案的选择题。") }
        return ExamImportReport(questions: result, warnings: [])
    }
}
