#if DEBUG
import Foundation
import MedCoreCore
func checkReviewedPublicCorrections(fixture:String,anatomy:String,tcm:String)throws {
    func bytes(_ p:String)throws->Data {try Data(contentsOf:URL(fileURLWithPath:p))}
    let anatomyData=try bytes(anatomy),tcmData=try bytes(tcm)
    guard LocalIllustratedTextbook.digest(tcmData)==LocalIllustratedTextbook.textSHA256, LocalIllustratedTextbook.digest(anatomyData)==LocalTextbookOriginal.cleanReadingSHA else {throw PackageError.checksum}
    let a=try LocalTextbookOriginal.parse(anatomyData),t=try LocalTextbookOriginal.parse(tcmData)
    let qs=try JSONDecoder().decode([Question].self,from:bytes(fixture))
    guard qs.count==ReviewedPublicCorrections.count else {throw PackageError.invalidManifest}
    var refs=0, changed=0
    for q in qs {
        let n=ReviewedPublicCorrections.apply(q)
        guard q.id==n.id, q.kind==n.kind, q.chapter==n.chapter, q.knowledge==n.knowledge, q.catalogEditionID==n.catalogEditionID,
              let loc=ReviewedPublicCorrections.locators(n), !loc.isEmpty else {throw NSError(domain:"correction identity "+q.id,code:1)}
        if q.prompt != n.prompt || q.options != n.options || q.answer != n.answer || q.answerIndices != n.answerIndices || q.answerText != n.answerText || q.explanation != n.explanation || q.scoringPoints != n.scoringPoints || q.sourceReference != n.sourceReference {changed += 1}
        let links=TextbookEvidenceRegistry.links(for:n)
        try TextbookEvidenceSet(links:links).validate(document:links.first?.edition==LocalTextbookOriginal.edition ? a:t)
        refs += links.count
    }
    print("Reviewed public correction fixture: \(qs.count) same identities, \(changed) content edits, \(refs) exact anchors")
}
#endif
