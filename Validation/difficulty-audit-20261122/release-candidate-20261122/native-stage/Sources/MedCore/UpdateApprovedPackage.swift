import Foundation
import MedCoreCore

enum UpdateApprovedPackage {
    static let packageID = UUID(uuidString: "E1CB0039-0000-4000-8000-000000000001")!
    static let textbookID = UUID(uuidString: "E1CB0039-0000-4000-8000-000000000002")!
    static let subject = "中医基础理论"
    static let editionID = "9787524703235"
    static let chapter = "第三章 藏象"
    static let sections: Set<String> = [
        "第一节 概述", "第二节 五脏", "第三节 六腑", "第四节 奇恒之腑", "第五节 脏腑之间的关系"
    ]

    static func run(questionsURL: URL, storeDirectory: URL) async throws {
        let incoming = try JSONDecoder().decode([ExchangeQuestion].self, from: Data(contentsOf: questionsURL))
        guard !incoming.isEmpty else { throw PackageError.invalidManifest }
        for q in incoming {
            try q.validate()
            guard q.textbook == subject, q.catalogEditionID == editionID, q.chapter == chapter,
                  let section = q.knowledge, sections.contains(section) else {
                throw PackageError.invalidDatabase
            }
        }

        let store = try Store(directory: storeDirectory)
        let existing = try await store.approvedPackageQuestions(packageID: packageID)
        func token(_ text: String) -> String {
            text.precomposedStringWithCompatibilityMapping
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .components(separatedBy: .whitespacesAndNewlines)
                .filter { !$0.isEmpty }
                .joined(separator: " ")
        }
        var seenHashes = Set(existing.map(\.contentHash))
        var seenStems = Set(existing.map { token($0.kind ?? "单选") + "\u{1e}" + token($0.prompt) })
        var kept: [ExchangeQuestion] = []
        var skipped: [String] = []
        for q in incoming {
            let stem = token(q.kind ?? "单选") + "\u{1e}" + token(q.prompt)
            let term = token(q.prompt)
            let nearDuplicate = existing.contains { existingQuestion in
                let existingTerm = token(existingQuestion.prompt)
                guard existingQuestion.chapter == q.chapter else { return false }
                if existingTerm == term { return true }
                // A noun-explain term reused as a short-answer heading is the same item.
                if ["名词解释", "简答"].contains(existingQuestion.kind ?? "") && ["名词解释", "简答"].contains(q.kind ?? ""),
                   existingTerm == term || token(existingQuestion.prompt).hasPrefix(term) || term.hasPrefix(existingTerm) {
                    return existingTerm.count >= 2 && term.count >= 2
                }
                return false
            }
            if seenHashes.contains(q.contentHash) || seenStems.contains(stem) || nearDuplicate {
                skipped.append("\((q.kind ?? "单选")) \(sectionLabel(q)) \(q.prompt)")
                continue
            }
            seenHashes.insert(q.contentHash)
            seenStems.insert(stem)
            kept.append(q)
        }
        guard !kept.isEmpty else { throw PackageError.identityConflict }
        let combined = existing + kept
        let manifest = try await store.updateApprovedLocalQuestions(combined, subject: subject, editionID: editionID,
                                                              packageID: packageID, textbookID: textbookID,
                                                              contentVersion: 3)
        print("contentVersion", manifest.contentVersion)
        print("questionCount", manifest.questionCount)
        print("added", kept.count)
        print("skipped", skipped.count)
        for item in skipped { print("SKIP", item) }
        for q in kept { print("ADD", q.kind ?? "单选", "|", q.knowledge ?? "", "|", q.prompt) }
    }

    private static func sectionLabel(_ q: ExchangeQuestion) -> String {
        q.knowledge ?? ""
    }
}
