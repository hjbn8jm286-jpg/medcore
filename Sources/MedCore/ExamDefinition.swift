import Foundation
import MedCoreCore

extension Notification.Name { static let medCorePaperSaved = Notification.Name("MedCore.paperSaved") }

struct ExamRules: Codable, Identifiable {
    var id = UUID()
    var name = ""
    var minutes = 30
    var strict = true
    var edition = ""
    var book = ""
    var chapters: Set<String> = []
    var section = ""
    var noChaptersSelected: Bool?
    var sectionsByChapter: [String: Set<String>]?
    var mistakes = false
    var diversity = true
    var preferFresh = true
    var counts = ["单选": 20]
    var points = [String: Int]()
    static let kinds = ["单选", "多选", "判断", "名词解释", "简答", "论述", "填空", "配伍"]
    func pointsFor(_ kind: String) -> Int { points[kind] ?? 1 }
}

struct FixedExam: Codable, Identifiable {
    struct Item: Codable, Identifiable {
        let question: Question
        let points: Int
        var catalogChapter: String? = nil
        var id: String { question.id }
        var objective: Bool { ["单选", "多选", "判断"].contains(question.kind) }
    }
    var id = UUID()
    let rules: ExamRules
    var items: [Item]
    var total: Int { items.reduce(0) { $0 + $1.points } }
    /// Validate the whole immutable snapshot before any exam submission is written.
    /// Legacy malformed papers remain on disk for explicit correction/recovery.
    func validateQuestionsForScoring() throws {
        for (index, item) in items.enumerated() {
            do { try ExchangeQuestion(question: item.question).validate() }
            catch { throw ExchangeError.invalid("第 \(index + 1) 题资料无效：\(error.localizedDescription)") }
        }
    }
    func document(teacher: Bool) -> String {
        let lines = items.enumerated().map { offset, item in
            let q = item.question
            let options = q.options.enumerated().map { String(UnicodeScalar(65 + $0.offset)!) + ". " + $0.element }
            var lines = ["\(offset + 1). [\(q.kind) · \(item.points) 分] \(q.prompt)"] + options
            if teacher {
                lines += ["答案：" + ExchangeQuestion(question: q).displayAnswer, "解析：" + q.explanation]
                lines += (q.scoringPoints ?? []).map { "• " + $0 }
            }
            return lines.joined(separator: "\n")
        }
        return ([rules.name, "\(items.count) 题 · \(total) 分 · \(rules.minutes) 分钟"] + lines).joined(separator: "\n\n")
    }
}

