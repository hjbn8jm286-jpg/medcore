#if DEBUG
import Foundation
import MedCoreCore

func checkReviewedTCMBankEvidence(questions: Data, textbookRoot: URL) throws {
    func require(_ condition: Bool, _ message: String) throws {
        if !condition {throw OriginalTextError.invalid("独立题教材依据校验：" + message)}
    }
    guard let url=Bundle.main.url(forResource:ReviewedTCMBankEvidence.fileName,withExtension:"json") else {
        throw OriginalTextError.invalid("安装包未包含审定依据清单。")
    }
    let data=try Data(contentsOf:url)
    let parsed=try ReviewedTCMBankEvidence.decode(data,manifestSHA256:ReviewedTCMBankEvidence.approvedManifestSHA256)
    try require(Set(parsed.keys)==Set([32,107,192]+Array(Int64(279)...Int64(566))),"完整 291 题覆盖")
    try require((try? ReviewedTCMBankEvidence.decode(data+Data([0]),manifestSHA256:ReviewedTCMBankEvidence.approvedManifestSHA256)) == nil,"更改一个字节须拒绝")
    let book=try LocalIllustratedTextbook.load(root:textbookRoot)
    let entries=try JSONDecoder().decode([Question].self,from:questions)
    try require(Set(entries.map(\.localID)).count==entries.count && entries.allSatisfy {$0.packageNamespace==ReviewedTCMBankEvidence.namespace},"题库原生回读标识重复或包不符")
    let typed=Dictionary(uniqueKeysWithValues:entries.map{($0.localID,$0)})
    var paragraphs=0
    for id in parsed.keys.sorted() {
        guard let q=typed[id], let item=parsed[id] else {throw OriginalTextError.invalid("主数据缺少清单题号 "+String(id))}
        let links=TextbookEvidenceRegistry.links(for:q)
        try require(!links.isEmpty && links.count==item.locators.count && links.allSatisfy{
            $0.questionID==q.id && $0.questionHash==VerifiedTextbookLinks.fingerprint(q) && $0.edition==LocalIllustratedTextbook.edition &&
            $0.automaticCandidate != true && $0.supportNote?.contains("电子正文") == true
        },"真实题库/完整原文段落/来源标记 "+String(id))
        try TextbookEvidenceSet(links:links).validate(document:book.document)
        var altered=q;altered.answerText=(altered.answerText ?? "")+" synthetic change"
        try require(TextbookEvidenceRegistry.links(for:altered).isEmpty,"变更答案后拒绝")
        altered=q;altered.catalogEditionID=LocalTextbookOriginal.edition
        try require(TextbookEvidenceRegistry.links(for:altered).isEmpty,"拒绝跨版次")
        altered=q;altered.chapter="合成的错误章节"
        try require(TextbookEvidenceRegistry.links(for:altered).isEmpty,"拒绝跨章节")
        paragraphs+=links.count
    }
    for q in entries where (279...566).contains(q.localID) && parsed[q.localID]==nil {
        try require(TextbookEvidenceRegistry.links(for:q).isEmpty,"未审题必须原样保持无精确定位")
    }
    try require(paragraphs==429,"完整 429 处原文段落")
    print("Reviewed TCM bank evidence: \(parsed.count) exact questions / \(paragraphs) original paragraphs; absent IDs and altered key/chapter/edition/digest fail closed; installed local data read only")
}
#endif
