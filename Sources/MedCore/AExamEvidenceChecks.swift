#if DEBUG
import Foundation
import MedCoreCore

func checkAExamEvidence(paperData: Data, textbookRoot: URL) throws {
    func require(_ result: Bool, _ message: String) throws {
        if !result { throw OriginalTextError.invalid("A卷教材定位回归：" + message) }
    }
    try require(VerifiedTextbookLinks.hash(String(decoding: paperData, as: UTF8.self)) == "9a57c9b69b2d06758e0cc7b6ee0acace044356215867f436a0e056b99251c3c9", "试卷源校验")
    let paper = try JSONDecoder().decode(FixedExam.self, from: paperData)
    let book = try LocalIllustratedTextbook.load(root: textbookRoot)
    try require(paper.id.uuidString == "F445D333-CA0C-5BB3-99EA-04B49310C5DE", "试卷ID")
    try require(paper.items.map(\.question.localID) == [43,44,45,46,47,48,49,50,51,52,53,55], "仅保留的12题")
    var count = 0
    for item in paper.items {
        let q = item.question
        let links = TextbookEvidenceRegistry.links(for: q)
        try require(!links.isEmpty, "缺少受审教材段落")
        try TextbookEvidenceSet(links: links).validate(document: book.document)
        count += links.count
        try require(links.allSatisfy { $0.automaticCandidate != true && $0.supportNote?.contains("电子正文") == true }, "依据状态和电子页标注")
        if q.localID == 55 {
            try require(links.allSatisfy { $0.supportNote?.contains("理论应用") == true }, "55题教材适用边界")
        }
        var changedKey = q; changedKey.answerText = (q.answerText ?? "") + "fixture"
        try require(TextbookEvidenceRegistry.links(for: changedKey).isEmpty, "更改参考答案后拒绝")
        var wrongEdition = q; wrongEdition.catalogEditionID = LocalTextbookOriginal.edition
        try require(TextbookEvidenceRegistry.links(for: wrongEdition).isEmpty, "拒绝错误版次")
        var missingEdition = q; missingEdition.catalogEditionID = nil
        try require(TextbookEvidenceRegistry.links(for: missingEdition).isEmpty, "拒绝缺失版次")
        let data = try JSONEncoder().encode(q)
        var object = try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
        object["packageNamespace"] = "9AAAAAAA-2222-4444-8888-121212121212"
        let wrongID = try JSONDecoder().decode(Question.self, from: JSONSerialization.data(withJSONObject: object))
        try require(TextbookEvidenceRegistry.links(for: wrongID).isEmpty, "相同来源、题干和答案不能替代试卷身份")
        object["packageNamespace"] = AExamTextbookEvidence.namespace
        object["localID"] = 54
        let held = try JSONDecoder().decode(Question.self, from: JSONSerialization.data(withJSONObject: object))
        try require(TextbookEvidenceRegistry.links(for: held).isEmpty, "未纳入54题仍不提供跳转")
    }
    try require(count == 19, "完整19处原文段落")
    print("A evidence: native FixedExam12 / registry19 exact paragraphs / book manifest+text+28 figures / stale key, wrong or missing ISBN, source-only identity and held Q54 fail closed; no Store")
}
#endif
