#if DEBUG
import Foundation
import MedCoreCore

func checkTextbookCandidateCoverage(data:Data,bookData:Data) throws {
    struct Fixture:Decodable {let questions:[Question]}
    let fixture=try JSONDecoder().decode(Fixture.self,from:data)
    guard VerifiedTextbookLinks.hash(String(decoding:bookData,as:UTF8.self)) == LocalTextbookOriginal.cleanReadingSHA else {throw OriginalTextError.invalid("Coverage book mismatch")}
    let doc=try LocalTextbookOriginal.parse(bookData)
    func key(_ q:Question)->String {
        let correct=q.kind == "单选" ? [q.answer] : (q.answerIndices ?? [q.answer]).sorted()
        return VerifiedTextbookLinks.hash(([q.prompt]+q.options+[q.kind,correct.map(String.init).joined(separator:","),q.answerText ?? ""]).map(LocalKnowledgeMatcher.normalize).joined(separator:"\u{1e}"))
    }
    let groups=Dictionary(grouping:fixture.questions,by:key)
    var verified=0,candidate=0,none=0
    for rows in groups.values {
        let links=rows.flatMap { q -> [VerifiedTextbookLink] in
            if CommandLine.arguments.contains("--evidence-baseline27") {
                let multi=MultiAnchorTextbookLinks.audited.filter{$0.questionID==q.id && $0.questionHash==VerifiedTextbookLinks.fingerprint(q)}
                if !multi.isEmpty{return multi}
                return (VerifiedTextbookLinks.match(q) ?? BundledUrinaryQuestions.evidence(for:q)).map{[$0]} ?? []
            }
            return TextbookEvidenceRegistry.links(for:q)
        }
        if !links.isEmpty {
            for link in links {_ = try VerifiedTextbookLinks.paragraph(link,document:doc)}
            verified += 1
        } else if let q=rows.first {
            let links=LocalTextbookCandidateMatcher.candidates(question:q,document:doc,editionID:LocalTextbookOriginal.edition,subject:"人体解剖学")
            for link in links {_ = try VerifiedTextbookLinks.paragraph(link,document:doc)}
            if links.isEmpty {none += 1} else {candidate += 1;print("Candidate audit ID",q.id,"page",links[0].page,"paragraphHash",links[0].paragraphHash)}
        }
    }
    print("TEXTBOOK_UNIQUE total=\(groups.count) verified=\(verified) candidate=\(candidate) none=\(none); candidates are not verified evidence")
}
#endif
