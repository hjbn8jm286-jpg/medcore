import Foundation

/// The model proposes content. Answer keys, excerpts and the private destination are checked locally.
public enum MaterialQuiz {
    public static func instruction(count: Int, kinds: [String]) -> String {
        """
        从所附材料提炼最多 \(count) 道自测题，题型限于 \(kinds.joined(separator: "、"))。尽量覆盖不同要点。依据不足可以少出题。不要使用学生错误选择作为事实依据。
        只返回 JSON 数组。每个对象包含 kind、prompt、options、answerIndices、answerText、scoringPoints、explanation、quote。
        kind 字段必须使用指定的中文名称。单选只有一个正确索引，多选至少两个且至少有一个干扰项。索引从 0 开始。简答题的选项和索引为空，提供参考答案和采分点。
        quote 必须逐字摘录材料中支持正确答案的一段有意义的连续文字，不能是省略改写或虚构。
        """
    }

    public static func decodeFollowUp(_ output: String, reference: String, original: Question) throws -> ExchangeQuestion {
        let rows = try decode(output, material: reference, textbook: original.textbook, chapter: original.chapter,
                              source: original.sourceReference ?? "", count: 1, kinds: ["单选"])
        func stem(_ value: String) -> String {
            value.components(separatedBy: CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters)).joined().lowercased()
        }
        guard let row = rows.first, stem(row.prompt) != stem(original.prompt) else {
            throw ExchangeError.invalid("未生成新的同考点题，请重试。")
        }
        return row
    }

    private struct Item: Decodable {
        let kind, prompt, explanation, quote: String
        let options: [String]?
        let answerIndices: [Int]?
        let answerText: String?
        let scoringPoints: [String]?
    }

    public static func decode(_ output: String, material: String, textbook: String, chapter: String,
                              source: String, count: Int, kinds: [String], allowEmpty: Bool = false) throws -> [ExchangeQuestion] {
        var json = output.trimmingCharacters(in: .whitespacesAndNewlines)
        if json.hasPrefix("```"), json.hasSuffix("```"), let newline = json.firstIndex(of: "\n") {
            json = String(json[json.index(after: newline)...].dropLast(3))
        }
        let items = try JSONDecoder().decode([Item].self, from: Data(json.utf8))
        guard (1...12).contains(count), (allowEmpty || !items.isEmpty), items.count <= count else {
            throw ExchangeError.invalid("材料未能生成适量题目，请更换材料或减少题数。")
        }
        var stems = Set<String>()
        return try items.map { item in
            let quote = item.quote.trimmingCharacters(in: .whitespacesAndNewlines)
            guard quote.count >= 4, material.contains(quote), !item.explanation.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  kinds.contains(item.kind), ["单选", "多选", "简答"].contains(item.kind) else {
                throw ExchangeError.invalid("测验依据或题型未通过校验，请核对原文后重试。")
            }
            let options = item.options ?? []
            let answers = item.answerIndices ?? []
            var row = ExchangeQuestion(textbook: textbook, prompt: item.prompt, options: options,
                                       answer: answers.first ?? -1, explanation: item.explanation)
            row.kind = item.kind
            row.chapter = chapter
            row.sourceReference = [source, quote].filter { !$0.isEmpty }.joined(separator: "\n")
            if item.kind == "简答" {
                let points = (item.scoringPoints ?? []).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                guard options.isEmpty, answers.isEmpty, !points.isEmpty, points.allSatisfy({ !$0.isEmpty }) else {
                    throw ExchangeError.invalid("简答题缺少有效采分点。")
                }
                row.answerText = item.answerText
                row.scoringPoints = points
            } else {
                guard Set(options.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }).count == options.count,
                      item.kind == "单选" ? answers.count == 1 : answers.count >= 2 && answers.count < options.count
                else { throw ExchangeError.invalid("选项或参考答案有歧义。") }
                row.answerIndices = answers
            }
            try row.validate()
            guard stems.insert(row.hash).inserted else { throw ExchangeError.invalid("本次测验有重复题干。") }
            return row
        }
    }
}

extension Store {
    public func savePracticeQuiz(_ rows: [ExchangeQuestion]) throws -> [Question] {
        guard !rows.isEmpty, rows.count <= 100_000 else { throw StoreError.invalidInput }
        for row in rows { try row.validate() }
        _ = try importQuestions(rows)
        return try rows.map { row in
            let book = row.textbook.hasPrefix("私人 · ") ? row.textbook : "私人 · " + row.textbook
            let ref = "private:" + CryptoService.sha256(Data(book.utf8)) + ":" + row.contentHash
            guard let q = try resolveQuestion(ref), !q.needsAnswerKey else {
                throw ExchangeError.invalid("本机同题缺少答案，请先在私人题库补全后练习。")
            }
            return q
        }
    }
}
