import Foundation
import CryptoKit
import MedCoreCore

struct TextbookEvidenceSet: Identifiable {
    let links:[VerifiedTextbookLink]
    var id:String { links.map { $0.questionID+$0.questionHash+$0.edition+String($0.page)+$0.paragraphHash }.joined(separator:"|") }
    func validate(document:TextbookOriginalPages) throws {
        guard let first=links.first, !links.isEmpty, Set(links.map { "\($0.page):\($0.paragraphHash)" }).count == links.count,
              links.allSatisfy({$0.questionID==first.questionID && $0.questionHash==first.questionHash && $0.edition==first.edition && [LocalTextbookOriginal.edition,LocalIllustratedTextbook.edition].contains($0.edition) && $0.automaticCandidate != true}) else {
            throw OriginalTextError.invalid("依据集合身份或版本不一致，未打开。")
        }
        for link in links {_ = try VerifiedTextbookLinks.paragraph(link,document:document)}
    }
    func validateLocal() throws {
        if links.first?.edition == LocalIllustratedTextbook.edition { try validate(document: LocalIllustratedTextbook.load().document); return }
        let file=LocalTextbookOriginal.file(in:try LocalTextbookOriginal.root())
        let data=try Data(contentsOf:file)
        guard SHA256.hash(data:data).map({String(format:"%02x",$0)}).joined()==LocalTextbookOriginal.cleanReadingSHA else {throw OriginalTextError.invalid("本机原文版本不同，未打开依据。")}
        try validate(document:LocalTextbookOriginal.parse(data))
    }
}
enum TextbookEvidenceRegistry {
    static func links(for question:Question)->[VerifiedTextbookLink] {
        if question.packageNamespace == AExamTextbookEvidence.namespace { return AExamTextbookEvidence.links(for: question) ?? [] }
        if let correction = ReviewedPublicCorrections.locators(question) {
            return correction.map { ref in
                VerifiedTextbookLink(questionID:question.id,questionHash:VerifiedTextbookLinks.fingerprint(question),
                    edition:ref.edition,page:ref.page,heading:ref.anchor,anchor:ref.anchor,paragraphHash:ref.paragraphHash)
            }
        }
        if let links = ReviewedAnatomyIntakeEvidence.links(for:question) { return links }

        if let links = ApprovedTCMEvidence.links(for:question) { return links }
        if let links = AChapterBankTextbookEvidence.links(for: question) { return links }
        if let links = ReviewedTCMBankEvidence.links(for: question) { return links }
        if let link = TCMTextbookLinks.match(question) { return [link] }
        let multi=(MultiAnchorTextbookLinks.audited + AliasTextbookLinks.audited + Batch28TextbookLinks.audited + Batch29TextbookLinks.audited + Batch30TextbookLinks.audited).filter{$0.questionID==question.id}
        if !multi.isEmpty {
            guard multi.allSatisfy({$0.questionHash==VerifiedTextbookLinks.fingerprint(question) && $0.edition==LocalTextbookOriginal.edition}) else{return []}
            return multi
        }
        if let single=VerifiedTextbookLinks.match(question) ?? BundledUrinaryQuestions.evidence(for:question) {return [single]}
        // A newly imported private identity may reuse audited evidence only when
        // the owner explicitly bound this exact edition AND every content/key byte matches.
        guard question.textbook.hasPrefix("私人 · "),question.catalogEditionID==LocalTextbookOriginal.edition else{return []}
        let all=VerifiedTextbookLinks.audited + AdditionalTextbookLinks.audited + DigestiveTextbookLinks.audited + ExpandedTextbookLinks.audited + CardioRespTextbookLinks.audited + MultiAnchorTextbookLinks.audited + Batch28TextbookLinks.audited + Batch29TextbookLinks.audited + Batch30TextbookLinks.audited + AliasTextbookLinks.audited
        let bundled=((try? BundledUrinaryQuestions.all()) ?? []).compactMap{BundledUrinaryQuestions.evidence(for:$0)}
        let groups=Dictionary(grouping:(all+bundled).filter{$0.questionHash==VerifiedTextbookLinks.fingerprint(question) && $0.edition==LocalTextbookOriginal.edition},by:{$0.questionID})
        func signature(_ links:[VerifiedTextbookLink])->[String] {links.map {String($0.page)+$0.paragraphHash+($0.supportNote ?? "")+String($0.pageNumberInferred ?? false)}.sorted()}
        guard let first=groups.values.first,groups.values.allSatisfy({signature($0)==signature(first)}) else{return []}
        return first.map {VerifiedTextbookLink(questionID:question.id,questionHash:VerifiedTextbookLinks.fingerprint(question),edition:$0.edition,page:$0.page,heading:$0.heading,anchor:$0.anchor,paragraphHash:$0.paragraphHash,pageNumberInferred:$0.pageNumberInferred,supportNote:$0.supportNote)}
    }
}
func checkTextbookEvidenceSets() throws {
    func require(_ condition:Bool)throws {if !condition{throw OriginalTextError.invalid("Multi-anchor regression")}}
    let a="Synthetic heading A\n\nSynthetic complete support paragraph A."
    let b="Synthetic heading B\n\nSynthetic complete support paragraph B."
    let doc=try TextbookOriginalPages(text:"第24页\n"+a+"\n第25页\n"+b)
    func link(_ page:Int,_ heading:String,_ paragraph:String)->VerifiedTextbookLink {
        .init(questionID:"synthetic:1",questionHash:"key",edition:LocalTextbookOriginal.edition,page:page,heading:heading,anchor:paragraph,paragraphHash:VerifiedTextbookLinks.hash(paragraph),pageNumberInferred:page==24)
    }
    let l1=link(24,"Synthetic heading A","Synthetic complete support paragraph A.")
    let l2=link(25,"Synthetic heading B","Synthetic complete support paragraph B.")
    let set=TextbookEvidenceSet(links:[l1,l2]);try set.validate(document:doc)
    try require(set.links.map(\.page)==[24,25] && set.links.first?.pageNumberInferred==true)
    let stale=try TextbookOriginalPages(text:"第24页\n"+a+"\n第25页\n"+b+" changed")
    try require((try? set.validate(document:stale))==nil)
    try require((try? TextbookEvidenceSet(links:[]).validate(document:doc))==nil)
    try require((try? TextbookEvidenceSet(links:[l1,l1]).validate(document:doc))==nil)
    let wrong=VerifiedTextbookLink(questionID:l1.questionID,questionHash:l1.questionHash,edition:"wrong",page:25,heading:l2.heading,anchor:l2.anchor,paragraphHash:l2.paragraphHash)
    try require((try? TextbookEvidenceSet(links:[l1,wrong]).validate(document:doc))==nil)
    print("Multi-anchor: complete-set / ordered destinations / inferred provenance / one changed / wrong edition / empty / duplicate fail-closed checks passed")
}
func checkActualEvidenceSets(questionsData:Data,bookData:Data) throws {
    guard SHA256.hash(data:bookData).map({String(format:"%02x",$0)}).joined()==LocalTextbookOriginal.cleanReadingSHA else {throw OriginalTextError.invalid("Actual fixture book mismatch")}
    let questions=try JSONDecoder().decode([Question].self,from:questionsData)
    let document=try LocalTextbookOriginal.parse(bookData)
    var anchors=0
    for question in questions {
        let links=TextbookEvidenceRegistry.links(for:question)
        guard !links.isEmpty else {throw OriginalTextError.invalid("Actual evidence missing: "+question.id)}
        try TextbookEvidenceSet(links:links).validate(document:document);anchors += links.count
        var changed=question;changed.answerText=(question.answerText ?? "")+" synthetic-stale-key"
        guard TextbookEvidenceRegistry.links(for:changed).isEmpty else {throw OriginalTextError.invalid("Changed question key retained evidence")}

    }
    print("Actual evidence fixture: \(questions.count) question fingerprints / \(anchors) exact paragraph anchors passed; no Store")
}
