import Foundation
import MedCoreCore

/// Approved public content in an additive, independently identified local resource package.
enum BundledUrinaryQuestions {
    static let editionID = "9787524700302"
    static let packageID = UUID(uuidString: "E1CB0021-0000-4000-8000-000000000001")!
    static let chapterID = UUID(uuidString: "E1CB0021-0000-4000-8000-000000000003")!
    static let namespace = packageID.uuidString
    static let packageTitle = "泌尿系统·修订练习"
    static let textbook = "人体解剖学 · " + packageTitle
    static func installIfNeeded(store: Store) async throws {
        let resources = try await store.installedResources()
        if let existing = resources.first(where: { $0.id == packageID }) {
            guard existing.fileAvailable, existing.displayTitle == textbook, existing.questionCount == 10 else {
                throw OriginalTextError.invalid("修订练习资源与预期不符，未覆盖现有资源。")
            }
            try await verifyInstalled(store: store)
            return
        }
        guard !resources.contains(where: { $0.displayTitle == textbook }) else {
            throw OriginalTextError.invalid("同名资源身份不符，未覆盖现有资源。")
        }
        let questions = try all().map { ExchangeQuestion(question: $0) }
        _ = try await store.installAnatomyDevelopmentChapter(questions, knowledge: [], chapterTitle: packageTitle,
                packageID: packageID, chapterID: chapterID, medicallyReviewed: false)
        try await verifyInstalled(store: store)
    }
    static func verifyInstalled(store: Store) async throws {
        let expected = try all()
        let actual = try await store.browse(textbook: textbook)
        guard actual.count == 10, zip(actual, expected).allSatisfy({ q, e in
            q.id == e.id && VerifiedTextbookLinks.fingerprint(q) == VerifiedTextbookLinks.fingerprint(e) &&
                q.explanation == e.explanation && q.chapter == e.chapter && q.knowledge == e.knowledge
        }) else { throw OriginalTextError.invalid("修订练习内容校验失败，未修改已有题目或学习记录。") }
    }
    static func section(for ordinal: Int) -> String {
        switch ordinal {
        case 1...4: return "第二节 肾"
        case 5...7: return "第三节 输尿管"
        case 8...9: return "第四节 膀胱"
        case 10: return "第五节 尿道"
        default: return ""
        }
    }
    static func all() throws -> [Question] {
        try PublicPracticeCatalog.approved().items.map { item in
            let object: [String: Any] = [
                "developmentOnly": false, "medicallyReviewed": false,
                "packageNamespace": namespace, "localID": item.ordinal,
                "textbook": textbook, "prompt": item.prompt, "options": item.options,
                "answer": item.answer, "answerIndices": [item.answer],
                "explanation": item.explanation, "chapter": "第四章 泌尿系统",
                "knowledge": section(for: item.ordinal), "kind": "单选", "difficulty": 1,
                "sourceReference": PublicPracticeSeed.title + " · 第\(item.ordinal)题 · 修订\(item.revision)"
            ]
            return try JSONDecoder().decode(Question.self, from: JSONSerialization.data(withJSONObject: object))
        }
    }
    static func rows(editionID requested: String, chapter: String, section: String = "", kind: String = "",
                     excluded: Set<String> = [], query: String = "", after: Int64 = 0, limit: Int = 50) throws -> [Question] {
        guard requested == editionID, chapter.isEmpty || ChapterDirectory.bare(chapter) == "泌尿系统",
              (kind.isEmpty || kind == "单选"), !excluded.contains("单选") else { return [] }
        let terms = PublicPracticeCatalog.normalize(String(query.prefix(120))).split(whereSeparator: \.isWhitespace).map(String.init)
        return Array(try all().lazy.filter { q in
            q.localID > after && (section.isEmpty || ChapterDirectory.bare(q.knowledge) == ChapterDirectory.bare(section)) &&
                terms.allSatisfy { term in
                    PublicPracticeCatalog.normalize([q.prompt, q.options.joined(separator: " "), q.explanation, q.knowledge].joined(separator: " ")).contains(term)
                }
        }.prefix(max(1, min(limit, 50))))
    }
    static func question(id: String) throws -> Question? { try all().first { $0.id == id } }
    static func evidence(for question: Question) -> VerifiedTextbookLink? {
        guard question.packageNamespace == namespace,
              let expected = try? self.question(id: question.id),
              expected.textbook == question.textbook, expected.chapter == question.chapter, expected.knowledge == question.knowledge,
              VerifiedTextbookLinks.fingerprint(expected) == VerifiedTextbookLinks.fingerprint(question),
              let source = try? PublicPracticeCatalog.approved().items.first(where: { Int64($0.ordinal) == question.localID }),
              let link = PublicPracticeEvidence.link(for: source) else { return nil }
        return VerifiedTextbookLink(questionID: question.id, questionHash: VerifiedTextbookLinks.fingerprint(question),
                                    edition: link.edition, page: link.page, heading: link.heading, anchor: link.anchor,
                                    paragraphHash: link.paragraphHash, pageNumberInferred: link.pageNumberInferred)
    }
}

func checkBundledUrinaryQuestions() async throws {
    func require(_ value: Bool, _ label: String) throws {
        if !value { throw OriginalTextError.invalid("Bundled urinary regression: " + label) }
    }
    let all = try BundledUrinaryQuestions.rows(editionID: "9787524700302", chapter: "第四章 泌尿系统")
    try require(all.count == 10 && Set(all.map(\.id)).count == 10, "ten unique normal questions")
    for (section, count) in [("第一节 概述",0),("第二节 肾",4),("第三节 输尿管",3),("第四节 膀胱",2),("第五节 尿道",1)] {
        let rows = try BundledUrinaryQuestions.rows(editionID: "9787524700302", chapter: "第四章 泌尿系统", section: section)
        try require(rows.count == count, section)
    }
    try require(try BundledUrinaryQuestions.rows(editionID: "9787513269025", chapter: "泌尿系统").isEmpty, "other edition")
    try require(try BundledUrinaryQuestions.rows(editionID: "9787524700302", chapter: "呼吸系统").isEmpty, "other chapter")
    try require(try BundledUrinaryQuestions.rows(editionID: "9787524700302", chapter: "泌尿系统", kind: "多选").isEmpty, "other kind")
    try require(try BundledUrinaryQuestions.rows(editionID: "9787524700302", chapter: "泌尿系统", excluded: ["单选"]).isEmpty, "excluded kind")
    try require(try BundledUrinaryQuestions.rows(editionID: "9787524700302", chapter: "泌尿系统", query: "肾柱").contains { $0.localID == 1 }, "Chinese search")
    let first = try BundledUrinaryQuestions.rows(editionID: "9787524700302", chapter: "泌尿系统", limit: 5)
    let last = try BundledUrinaryQuestions.rows(editionID: "9787524700302", chapter: "泌尿系统", after: first.last!.localID, limit: 5)
    try require(first.count == 5 && last.count == 5 && Set((first + last).map(\.id)).count == 10, "cursor")
    for q in all {
        try require(BundledUrinaryQuestions.evidence(for: q) != nil, "evidence identity")
        var changed = q; changed.answerIndices = [(q.answer + 1) % 5]
        try require(BundledUrinaryQuestions.evidence(for: changed) == nil, "changed question rejected")
    }
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("MedCore-UrinaryChecks-" + UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = try Store(directory: root)
    try await BundledUrinaryQuestions.installIfNeeded(store: store)
    try await BundledUrinaryQuestions.installIfNeeded(store: store)
    try require(try await store.installedResources().filter { $0.id == BundledUrinaryQuestions.packageID }.count == 1, "idempotent package")
    let fetched = try await store.browse(textbook: BundledUrinaryQuestions.textbook, chapter: "第四章 泌尿系统", kind: "单选")
    try require(fetched.count == 10, "normal fetch")
    guard let edition = ApprovedTextbook.books["人体解剖学"]?.first(where: { $0.editionID == "9787524700302" }) else {
        throw OriginalTextError.invalid("Missing edition fixture")
    }
    let packs = try await store.installedResources()
    let editionWide = try await EditionPracticePages.prepare(store: store, edition: edition, chapter: "", section: "", packs: packs)
    let editionCounts = try await store.questionKindCounts(in: editionWide.sources, excluded: [], hideArchived: true)
    try require(editionCounts["单选", default: 0] == 10 && editionCounts.values.reduce(0,+) == 10, "edition-wide all kinds")
    if let other = ApprovedTextbook.books["人体解剖学"]?.first(where: { $0.editionID == "9787513269025" }) {
        let otherPages = try await EditionPracticePages.prepare(store: store, edition: other, chapter: "", section: "", packs: packs)
        try require(otherPages.sources.isEmpty, "installed package excluded from other edition")
    }
    for (section, count) in [("",10),("第一节 概述",0),("第二节 肾",4),("第三节 输尿管",3),("第四节 膀胱",2),("第五节 尿道",1)] {
        var pages = try await EditionPracticePages.prepare(store: store, edition: edition, chapter: "第四章 泌尿系统", section: section, packs: packs)
        let counts = try await store.questionKindCounts(in: pages.sources, excluded: [], hideArchived: true)
        try require(counts["单选", default: 0] == count && counts.values.reduce(0,+) == count, "actual kind counts " + section)
        let rows = try await pages.next(store: store, excluded: [], hideArchived: true, kind: "单选")
        try require(rows.count == count, "actual edition query " + section)
    }
    let topics = try await store.topics(textbook: BundledUrinaryQuestions.textbook)
    for (section, count) in [("第二节 肾",4),("第三节 输尿管",3),("第四节 膀胱",2),("第五节 尿道",1)] {
        let ids = topics.filter { $0.name == section }.map(\.id).joined(separator: ",")
        try require(!ids.isEmpty, "section indexed")
        let rows = try await store.browse(textbook: BundledUrinaryQuestions.textbook, chapter: "第四章 泌尿系统", topicID: ids)
        try require(rows.count == count, "normal section " + section)
    }
    let q = fetched[0]
    try await store.recordAnswer(q, choice: (q.answer + 1) % 5, elapsed: 1)
    let wrong = try await store.browse(textbook: BundledUrinaryQuestions.textbook, mistakes: true)
    try require(wrong.count == 1 && wrong[0].id == q.id, "wrong question retrieval")
    let reopened = try Store(directory: root)
    try await BundledUrinaryQuestions.verifyInstalled(store: reopened)
    try require(try await reopened.resolveQuestion(q.id)?.id == q.id, "stable resolve after reopen")
    print("Bundled urinary: exact edition, section counts0/4/3/2/1, normal indexed section fetch, search, cursor, ten evidence links, additive idempotence, wrong retrieval and reopen passed; temporary Store only")
}
