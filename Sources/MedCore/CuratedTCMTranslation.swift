import Foundation
import MedCoreCore

/// Display-only terminology editing. Never writes bank content, grading, history or machine cache.
enum CuratedTCMTranslation {
    struct Field: Codable { let sourceHash: String; let translation: String }
    struct Item: Codable { let questionID, questionFingerprint, contentDigest: String; let fields: [Field] }
    struct Overlay: Codable { let version: Int; let editionID, language: String; let items: [Item] }
    static let provenance = "Terminology-edited translation; not clinically validated"
    // Filled only after the complete reviewed artifact is approved and verified.
    static let approvedSHA256 = "PENDING_APPROVED_ARTIFACT"
    private static let shipped: Overlay? = {
        guard let url = Bundle.main.url(forResource: "CuratedTCMEnglish", withExtension: "json"),
              let data = try? Data(contentsOf: url), data.count <= 1_000_000,
              LocalIllustratedTextbook.digest(data) == approvedSHA256,
              let value = try? JSONDecoder().decode(Overlay.self, from: data),
              value.items.count == 26, Set(value.items.map(\.questionID)).count == 26 else { return nil }
        return value
    }()
    static func sourceFields(_ q: Question) -> [String] {
        ([q.prompt] + q.options + [q.explanation, q.answerText ?? ""] + (q.scoringPoints ?? [])).filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }
    static func contentDigest(_ q: Question) -> String {
        VerifiedTextbookLinks.hash(VerifiedTextbookLinks.fingerprint(q) + "\u{1e}" + sourceFields(q).map(VerifiedTextbookLinks.hash).joined(separator: "\u{1f}"))
    }
    static func display(_ source: String, question: Question, language: String) -> String? {
        guard let shipped else { return nil }
        return resolve(source, question: question, language: language, overlay: shipped)
    }
    static func resolve(_ source: String, question q: Question, language: String, overlay: Overlay) -> String? {
        guard language == "en", overlay.language == language, overlay.version == 1,
              overlay.editionID == LocalIllustratedTextbook.edition else { return nil }
        let approvedPack = q.packageNamespace == "E1CB0039-0000-4000-8000-000000000001" && (1...25).contains(q.localID) && q.catalogEditionID == overlay.editionID
        guard approvedPack || TCMTextbookLinks.match(q) != nil else { return nil }
        let matches = overlay.items.filter { $0.questionID == q.id }
        guard matches.count == 1, let item = matches.first,
              item.questionFingerprint == VerifiedTextbookLinks.fingerprint(q), item.contentDigest == contentDigest(q) else { return nil }
        let allHashes = Set(sourceFields(q).map(VerifiedTextbookLinks.hash))
        guard Set(item.fields.map(\.sourceHash)) == allHashes,
              item.fields.count == allHashes.count,
              item.fields.allSatisfy({ !$0.translation.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && $0.translation.utf8.count <= 40_000 }),
              sourceFields(q).contains(source) else { return nil }
        return item.fields.first { $0.sourceHash == VerifiedTextbookLinks.hash(source) }?.translation
    }
}

func checkCuratedTCMTranslation(questions: [Question]) throws {
    guard questions.count == 26 else { throw OriginalTextError.invalid("Curated TCM fixture count") }
    for q in questions {
        let fields = Array(Set(CuratedTCMTranslation.sourceFields(q))).sorted().map { CuratedTCMTranslation.Field(sourceHash: VerifiedTextbookLinks.hash($0), translation: "EDITED_" + VerifiedTextbookLinks.hash($0)) }
        let item = CuratedTCMTranslation.Item(questionID: q.id, questionFingerprint: VerifiedTextbookLinks.fingerprint(q), contentDigest: CuratedTCMTranslation.contentDigest(q), fields: fields)
        let overlay = CuratedTCMTranslation.Overlay(version: 1, editionID: LocalIllustratedTextbook.edition, language: "en", items: [item])
        func require(_ yes: Bool) throws { if !yes { throw OriginalTextError.invalid("Curated TCM isolation regression") } }
        try require(CuratedTCMTranslation.resolve(q.prompt, question:q, language:"en", overlay:overlay) != nil)
        try require(CuratedTCMTranslation.resolve("UNSEEN_ANSWER", question:q, language:"en", overlay:overlay) == nil)
        try require(CuratedTCMTranslation.resolve(q.prompt, question:q, language:"fr", overlay:overlay) == nil)
        var payload = try JSONSerialization.jsonObject(with: JSONEncoder().encode(q)) as! [String:Any]; payload["explanation"] = q.explanation + " EDITED"; var changed = try JSONDecoder().decode(Question.self, from: JSONSerialization.data(withJSONObject:payload)); try require(CuratedTCMTranslation.resolve(q.prompt, question:changed, language:"en", overlay:overlay) == nil)
        changed=q; changed.answerIndices=[999]; try require(CuratedTCMTranslation.resolve(q.prompt, question:changed, language:"en", overlay:overlay) == nil)
        changed=q; changed.catalogEditionID="wrong"; try require(CuratedTCMTranslation.resolve(q.prompt, question:changed, language:"en", overlay:overlay) == nil)
        let missing = CuratedTCMTranslation.Item(questionID:item.questionID, questionFingerprint:item.questionFingerprint, contentDigest:item.contentDigest, fields:Array(fields.dropLast()))
        try require(CuratedTCMTranslation.resolve(q.prompt,question:q,language:"en",overlay:.init(version:1,editionID:overlay.editionID,language:"en",items:[missing])) == nil)
    }
    print("Curated TCM: 26 exact identity/full-content/field/edition/language and stale-key gates passed; synthetic output only, no cache or DB writes")
}
