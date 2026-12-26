#if DEBUG
import Foundation
import MedCoreCore

/// Independent tests; no Store, original files, or UI are opened.
func checkMultiAnchorRegression() throws {
    func require(_ ok: Bool, _ name: String) throws {
        if !ok { throw OriginalTextError.invalid("Independent multi-anchor: " + name) }
    }
    let a = "Fixture alpha independently supports the first component."
    let b = "Fixture beta independently supports the second component."
    let doc = try TextbookOriginalPages(text: "第7页\nHeading A\n\n" + a + "\n第42页\nHeading B\n\n" + b)
    func link(_ page: Int, _ heading: String, _ body: String, question: String = "fixture:999", fingerprint: String = "fingerprint") -> VerifiedTextbookLink {
        VerifiedTextbookLink(questionID: question, questionHash: fingerprint, edition: LocalTextbookOriginal.edition, page: page, heading: heading, anchor: body, paragraphHash: VerifiedTextbookLinks.hash(body))
    }
    let first = link(7, "Heading A", a), second = link(42, "Heading B", b)
    // Author-specified support order is retained; never implicitly sort by page.
    let set = TextbookEvidenceSet(links: [second, first])
    try set.validate(document: doc)
    try require(set.links.map(\.page) == [42, 7], "explicit evidence ordering")
    try require(try set.links.map { try VerifiedTextbookLinks.paragraph($0, document: doc) } == [b, a], "all paragraphs independently resolve")
    for staleText in ["第7页\nHeading A\n\n" + a + " edited\n第42页\nHeading B\n\n" + b,
                      "第7页\nHeading A\n\n" + a + "\n第42页\nHeading B\n\n" + b + " edited"] {
        let stale = try TextbookOriginalPages(text: staleText)
        try require((try? set.validate(document: stale)) == nil, "either changed paragraph fails entire set")
    }
    let missing = try TextbookOriginalPages(text: "第7页\nHeading A\n\n" + a)
    try require((try? set.validate(document: missing)) == nil, "missing second page cannot fall back")
    let mixedQuestion = link(42, "Heading B", b, question: "other:999")
    try require((try? TextbookEvidenceSet(links: [first, mixedQuestion]).validate(document: doc)) == nil, "cross-question isolation")
    let changedAnswer = link(42, "Heading B", b, fingerprint: "different-answer")
    try require((try? TextbookEvidenceSet(links: [first, changedAnswer]).validate(document: doc)) == nil, "mixed answer fingerprints rejected")
    var candidate = second; candidate.automaticCandidate = true
    try require((try? TextbookEvidenceSet(links: [first, candidate]).validate(document: doc)) == nil, "candidate cannot masquerade as audited evidence")
    var duplicateAlias = first; duplicateAlias.pageNumberInferred = true
    try require((try? TextbookEvidenceSet(links: [first, duplicateAlias]).validate(document: doc)) == nil, "same paragraph provenance alias does not count twice")
    let duplicateParagraph = try TextbookOriginalPages(text: "第7页\nHeading A\n\n" + a + "\n\n" + a + "\n第42页\nHeading B\n\n" + b)
    try require((try? set.validate(document: duplicateParagraph)) == nil, "ambiguous paragraph in page rejected")
    let payload: [String: Any] = ["developmentOnly":true,"medicallyReviewed":false,"chapter":"","knowledge":"","difficulty":1,"localID":999,"textbook":"人体解剖学","packageNamespace":"fixture","prompt":"Synthetic changed question","options":["A","B"],"answer":0,"answerIndices":[0],"explanation":"","kind":"单选"]
    let unknown = try JSONDecoder().decode(Question.self, from: JSONSerialization.data(withJSONObject: payload))
    try require(TextbookEvidenceRegistry.links(for: unknown).isEmpty, "unknown identity not reassigned")
    // Use only a registered ID, never its real question content: the synthetic
    // fingerprint must be rejected even when an identifier is known.
    if let registered = MultiAnchorTextbookLinks.audited.first,
       let split = registered.questionID.lastIndex(of: ":"),
       let localID = Int(registered.questionID[registered.questionID.index(after: split)...]) {
        var changed = payload
        changed["packageNamespace"] = String(registered.questionID[..<split]); changed["localID"] = localID
        let stale = try JSONDecoder().decode(Question.self, from: JSONSerialization.data(withJSONObject: changed))
        try require(TextbookEvidenceRegistry.links(for: stale).isEmpty, "registered ID changed fingerprint fails closed")
    } else { throw OriginalTextError.invalid("Independent multi-anchor regression requires registered evidence fixture") }
    print("Independent multi-anchor: order/all segments/either stale/missing/cross-ID/cross-fingerprint/candidate/duplicate/registry rejection passed; synthetic only")
}
#endif
