import Foundation
import MedCoreCore

/// The same cases can be sent through the real grading path after a model or prompt change.
struct MedicalReviewCase {
    let prompt: String
    let criteria: [String]
    let answer: String
    let accepted: [[RubricVerdict.Status]]

    static let examples = [
        Self(prompt: "描述肩关节囊的松紧特点。", criteria: ["关节囊松弛"], answer: "关节囊薄而松弛。", accepted: [[.hit]]),
        Self(prompt: "描述肩关节囊的厚薄与松紧。", criteria: ["关节囊薄", "关节囊松弛"], answer: "关节囊松弛。", accepted: [[.missing], [.hit]]),
        Self(prompt: "描述肩关节囊的松紧特点。", criteria: ["关节囊松弛"], answer: "关节囊并不松弛。", accepted: [[.error, .uncertain]]),
        Self(prompt: "写出连接喙突和肩峰的韧带。", criteria: ["喙肩韧带"], answer: "喙肱韧带。", accepted: [[.error]]),
        Self(prompt: "第一颈椎称为什么？", criteria: ["寰椎"], answer: "枢椎。", accepted: [[.error]]),
        Self(prompt: "描述肩关节囊的松紧特点。", criteria: ["关节囊松弛"], answer: "关节囊可能有点变化，具体不确定。", accepted: [[.missing, .uncertain]])
    ]

    static func evaluate(provider: ReviewProvider, model: String) async throws {
        var failed = [Int]()
        for (index, sample) in examples.enumerated() {
            let rows = try await RubricReview.grade(prompt: sample.prompt, criteria: sample.criteria, answer: sample.answer, provider: provider, model: model)
            let passed = rows.count == sample.accepted.count && zip(rows, sample.accepted).allSatisfy { $1.contains($0.status) }
            if !passed { failed.append(index + 1) }
            print("\(provider.rawValue) \(model) \(RubricReview.promptVersion) case \(index + 1): \(rows.map { $0.status.rawValue })")
        }
        try verify(failed.isEmpty)
    }
}
