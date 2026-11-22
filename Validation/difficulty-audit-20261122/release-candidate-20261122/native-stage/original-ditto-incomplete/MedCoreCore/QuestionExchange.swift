import Foundation
import CryptoKit

public struct ExchangeQuestion: Codable, Sendable {
    /// Explicit edition binding supplied at intake; never inferred from a title.
    public var catalogEditionID: String? = nil
    public var kind: String? = nil
    public var answerIndices: [Int]? = nil
    public var translations: [String:LocalizedQuestion]? = nil
    public var scoringPoints: [String]? = nil
    public var answerText: String? = nil
    public var chapter: String? = nil
    public var knowledge: String? = nil
    public var difficulty: Int? = nil
    public var sourceReference: String? = nil
    public var textbook: String
    public var prompt: String
    public var options: [String]
    public var answer: Int
    public var explanation: String
    public init(textbook: String, prompt: String, options: [String], answer: Int, explanation: String) {
        self.textbook = textbook; self.prompt = prompt; self.options = options; self.answer = answer; self.explanation = explanation
    }
    public func validate(allowPendingAnswer: Bool = false) throws {
        if let edition = catalogEditionID {
            guard !edition.isEmpty, edition.count <= 128,
                  edition == edition.trimmingCharacters(in: .whitespacesAndNewlines),
                  !edition.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else {
                throw ExchangeError.invalid("教材版本标识无效，请重新选择版本。")
            }
        }
        guard !textbook.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              difficulty.map({ (1...5).contains($0) }) ?? true else { throw ExchangeError.invalid("教材、题干或难度无效。") }
        let type = kind ?? "单选"
        if ["单选", "判断", "多选"].contains(type) {
            let indices = answerIndices ?? [answer]
            guard (2...26).contains(options.count), options.allSatisfy({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }),
                  (!indices.isEmpty || (allowPendingAnswer && answer == -1 && answerIndices == [])), indices.allSatisfy({ options.indices.contains($0) }), Set(indices).count == indices.count,
                  type == "多选" || indices.count <= 1 else { throw ExchangeError.invalid("选择题的选项或答案序号无效。") }
            // Single-choice practice, printed keys and exam scoring must agree.
            // Keep the explicit pending-key representation, but never guess which
            // of two contradictory answer fields should replace the other.
            if type == "单选", !(allowPendingAnswer && answer == -1 && answerIndices == []) {
                guard indices == [answer] else {
                    throw ExchangeError.invalid("单选题答案字段不一致，请核对答案后再导入或答题。题目及历史记录未修改。")
                }
            }
        } else {
            guard ["配伍", "填空", "名词解释", "简答", "论述"].contains(type), let answerText, !answerText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw ExchangeError.invalid("题型不受支持或缺少参考答案。") }
        }
    }
    /// A single validated interpretation shared by persisted-question scoring paths.
    /// Unlike intake validation, scoring never accepts an unfinished answer key.
    public func validatedObjectiveAnswerIndices() throws -> [Int] {
        try validate()
        guard ["单选", "多选", "判断"].contains(kind ?? "单选") else {
            throw ExchangeError.invalid("此题不是客观题，请使用明确的自评方式。")
        }
        return answerIndices ?? [answer]
    }
    public init(question: Question) {
        self.init(textbook: question.textbook, prompt: question.prompt, options: question.options, answer: question.answer, explanation: question.explanation)
        translations = question.translations; scoringPoints = question.scoringPoints; kind = question.kind; answerIndices = question.answerIndices; answerText = question.answerText
        chapter = question.chapter; knowledge = question.knowledge; difficulty = question.difficulty; sourceReference = question.sourceReference
        catalogEditionID = question.catalogEditionID
    }
    public var hash: String {
        // Preserve punctuation: medically meaningful symbols must not collapse (e.g. + vs -).
        let text = prompt.precomposedStringWithCompatibilityMapping.trimmingCharacters(in: .whitespacesAndNewlines)
        return CryptoService.sha256(Data(text.utf8))
    }
}
public enum ExchangeError: LocalizedError {
    case invalid(String)
    public var errorDescription: String? { if case .invalid(let message) = self { return message }; return nil }
}
public enum QuestionExchange {
    public enum Format: String, CaseIterable, Sendable { case json, csv, tsv, txt, gift, jsonl, parquet, pb, tex, md }
    public static let header = ["textbook", "prompt", "options", "answer", "explanation"]
    public static func decode(_ data: Data, format: Format) throws -> [ExchangeQuestion] {
        guard data.count <= 64_000_000 else { throw ExchangeError.invalid("单次导入上限 64 MB，请拆分文件。") }
        let questions: [ExchangeQuestion]
        if format == .json { questions = try JSONDecoder().decode([ExchangeQuestion].self, from: data) }
        else if ![.csv,.tsv,.txt].contains(format) { questions = try AdditionalFormats.decode(data,format:format) }
        else {
            guard format != .txt, var text = String(data: data, encoding: .utf8) else { throw ExchangeError.invalid("导入支持 UTF-8 JSON、CSV、TSV；TXT 为阅读导出格式。") }
            if text.first == "\u{feff}" { text.removeFirst() }
            let rows = try parse(text, delimiter: format == .csv ? "," : "\t")
            guard rows.first == header else { throw ExchangeError.invalid("表头必须为：" + header.joined(separator: ",")) }
            questions = try rows.dropFirst().enumerated().map { index, row in
                guard row.count == 5, let answer = Int(row[3]), let optionsData = row[2].data(using: .utf8) else { throw ExchangeError.invalid("第 \(index + 2) 行字段或答案格式错误。") }
                return ExchangeQuestion(textbook: row[0], prompt: row[1], options: try JSONDecoder().decode([String].self, from: optionsData), answer: answer, explanation: row[4])
            }
        }
        guard !questions.isEmpty, questions.count <= 100_000 else { throw ExchangeError.invalid("每批需有 1–100000 道题。") }
        for (i,q) in questions.enumerated() { do { try q.validate(allowPendingAnswer: true) } catch { throw ExchangeError.invalid("第 \(i+1) 题：\(error.localizedDescription)") } }
        return questions
    }
    public static func encode(_ questions: [ExchangeQuestion], format: Format, teacher: Bool) throws -> Data {
        if ![.json,.csv,.tsv,.txt].contains(format) { return try AdditionalFormats.encode(questions,format:format,teacher:teacher) }
        if format == .json {
            if !teacher {
                let lines=try AdditionalFormats.encode(questions,format:.jsonl,teacher:false)
                let objects=try lines.split(separator:10).map {try JSONSerialization.jsonObject(with:Data($0))}
                return try JSONSerialization.data(withJSONObject:objects,options:[.prettyPrinted,.sortedKeys])
            }
            let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]; return try encoder.encode(questions)
        }
        if format == .csv || format == .tsv {
            guard questions.allSatisfy({ ($0.kind ?? "单选") == "单选" }) else { throw ExchangeError.invalid("混合题型请导出 JSON 或 Word/PDF；当前 CSV/TSV 模板只支持单选，已阻止丢失题型与答案。") }
        }
        if format == .txt {
            return Data(questions.enumerated().map { i, q in
                "\(i + 1). \(q.prompt)\n" + q.options.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n") + (teacher ? "\n答案：\(q.displayAnswer)\n解析：\(q.explanation)" : "")
            }.joined(separator: "\n\n").utf8)
        }
        let delimiter = format == .csv ? "," : "\t"
        func quote(_ value: String) -> String { "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }
        let rows = try questions.map { q -> [String] in
            [q.textbook, q.prompt, String(decoding: try JSONEncoder().encode(q.options), as: UTF8.self), teacher ? String(q.answer) : "", teacher ? q.explanation : ""]
        }
        return Data(([header] + rows).map { $0.map(quote).joined(separator: delimiter) }.joined(separator: "\r\n").utf8)
    }
    static func parse(_ text: String, delimiter: Character) throws -> [[String]] {
        let chars = Array(text); var i = 0; var quoted = false; var closed = false
        var field = ""; var row: [String] = []; var rows: [[String]] = []
        while i < chars.count {
            let c = chars[i]
            if quoted {
                if c == "\"" {
                    if i + 1 < chars.count && chars[i + 1] == "\"" { field.append("\""); i += 1 }
                    else { quoted = false; closed = true }
                } else { field.append(c) }
            } else if c == delimiter { row.append(field); field = ""; closed = false }
            else if c == "\n" || c == "\r" || c == "\r\n" {
                row.append(field); rows.append(row); row = []; field = ""; closed = false
                if c == "\r", i + 1 < chars.count, chars[i + 1] == "\n" { i += 1 }
            } else if c == "\"", field.isEmpty, !closed { quoted = true }
            else {
                guard !closed && c != "\"" else { throw ExchangeError.invalid("引号格式错误。") }
                field.append(c)
            }
            i += 1
        }
        guard !quoted else { throw ExchangeError.invalid("存在未闭合的引号。") }
        if !row.isEmpty || !field.isEmpty || closed { row.append(field); rows.append(row) }
        return rows
    }
}

extension ExchangeQuestion {
    public var displayAnswer: String {
        if answer == -1 && answerIndices == [] { return "答案待补" }
        if let answerText, !answerText.isEmpty { return answerText }
        return (answerIndices ?? [answer]).map { String(UnicodeScalar(65 + max(0, min(25, $0)))!) }.joined(separator: "、")
    }
}

extension ExchangeQuestion {
    /// Generic stems such as “which statement is wrong” are distinguished by their option sets.
    /// Sorting options also identifies duplicates whose option order was shuffled.
    public var contentHash: String {
        func normalize(_ s: String) -> String { s.precomposedStringWithCompatibilityMapping.trimmingCharacters(in: .whitespacesAndNewlines) }
        let parts = [kind ?? "单选",normalize(prompt)] + options.map(normalize).sorted()
        return CryptoService.sha256(Data(parts.map { "\($0.utf8.count):\($0)" }.joined().utf8))
    }
}
