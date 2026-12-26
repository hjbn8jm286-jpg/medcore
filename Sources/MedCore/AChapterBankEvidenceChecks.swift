#if DEBUG
import Foundation
import MedCoreCore

func checkAChapterBankEvidence(questionsData: Data, textbookRoot: URL) throws {
    func require(_ result: Bool, _ note: String) throws {
        if !result { throw OriginalTextError.invalid("A独立题教材定位回归：" + note) }
    }
    let rows = try JSONDecoder().decode([Question].self, from: questionsData)
    let book = try LocalIllustratedTextbook.load(root: textbookRoot)
    try require(rows.map(\.localID) == [33,40,269,270,271,272,273,274,275,276,277,278], "确切12题身份及顺序")
    var count=0
    for q in rows {
        let links=TextbookEvidenceRegistry.links(for:q)
        try require(!links.isEmpty && links.allSatisfy{$0.questionID == q.id && $0.questionHash == VerifiedTextbookLinks.fingerprint(q)}, "真实题库条目和完整指纹")
        try TextbookEvidenceSet(links:links).validate(document: book.document)
        try require(links.allSatisfy{$0.supportNote?.contains("电子正文") == true}, "电子正文明示")
        if q.localID==278 {try require(links.allSatisfy{$0.supportNote?.contains("理论应用") == true},"论述题不视为诊疗结论")}
        count += links.count
        var stale=q;stale.answerText=(q.answerText ?? "")+" changed"
        try require(TextbookEvidenceRegistry.links(for:stale).isEmpty,"改答案不给旧链接")
        var wrong=q;wrong.catalogEditionID=LocalTextbookOriginal.edition
        try require(TextbookEvidenceRegistry.links(for:wrong).isEmpty,"跨版次不给链接")
        wrong=q;wrong.chapter="不相干测试章节"
        try require(TextbookEvidenceRegistry.links(for:wrong).isEmpty,"跨章节不给链接")
        let data=try JSONEncoder().encode(q)
        var raw=try JSONSerialization.jsonObject(with:data) as? [String:Any] ?? [:]
        raw["packageNamespace"]="D3B8DE69-274B-4216-8EDE-91510AE200CA"
        let copied=try JSONDecoder().decode(Question.self,from:JSONSerialization.data(withJSONObject:raw))
        try require(TextbookEvidenceRegistry.links(for:copied).isEmpty,"复制来源说明不继承原题身份")
    }
    try require(count==24,"完整24处段落")
    print("A chapter-bank native evidence: 12 exact questions / 24 exact paragraphs / 2 legacy question identities / 10 new; changed key, edition, chapter, or package fail closed; no Store")
}
#endif
