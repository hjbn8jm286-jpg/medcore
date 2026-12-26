#if DEBUG
import Foundation
import MedCoreCore

func checkReviewedAnatomyIntakeEvidence(questions: Data, book: Data) throws {
    func require(_ condition:Bool,_ message:String)throws {
        if !condition{throw OriginalTextError.invalid("Reviewed anatomy intake: "+message)}
    }
    guard let url=Bundle.main.url(forResource:ReviewedAnatomyIntakeEvidence.fileName,withExtension:"json") else{
        throw OriginalTextError.invalid("Missing exact anatomy intake manifest")
    }
    let data=try Data(contentsOf:url)
    let approved=try ReviewedAnatomyIntakeEvidence.decode(data,manifestSHA256:ReviewedAnatomyIntakeEvidence.approvedManifestSHA256)
    
    try require((try? ReviewedAnatomyIntakeEvidence.decode(data+Data([0]),manifestSHA256:ReviewedAnatomyIntakeEvidence.approvedManifestSHA256))==nil,"edited manifest refused")
    try require(LocalIllustratedTextbook.digest(book)==LocalTextbookOriginal.cleanReadingSHA,"pinned real anatomy original")
    let parsed=try LocalTextbookOriginal.parse(book)
    let rows=try JSONDecoder().decode([Question].self,from:questions)
    try require((162...1_200).contains(rows.count), "expected legacy rows plus bounded intake")
    let expected = Array(Int64(1)...Int64(rows.count))
    try require(rows.map(\.localID)==expected,"exact append-only readback order")
    try require(Set(approved.keys)==Set(expected).subtracting([9,26,29,50]),"coverage and old held row IDs")
    var total=0
    for row in rows {
        let hit=ReviewedAnatomyIntakeEvidence.links(for:row,indexed:approved) ?? []
        guard let target=approved[row.localID] else{
            try require(hit.isEmpty,"held evidence remains absent");continue
        }
        try require(hit.count==target.locators.count && hit.allSatisfy{$0.questionID==row.id && $0.questionHash==VerifiedTextbookLinks.fingerprint(row)},"exact reviewed identity and all anchors")
        try TextbookEvidenceSet(links:hit).validate(document:parsed)
        if row.localID > 162 {
            let topics = StudyTopic.names(row.knowledge)
            let matches = topics.compactMap { ChapterDirectory.sectionTitle(topic: $0, chapter: row.chapter, subject: row.textbook, edition: UUID(uuidString: "44936F12-8C64-52AF-9A09-8243771544DD"), catalogEdition: row.catalogEditionID) }
            try require(matches.count == 1, "new row maps to one exact section")
        }
        total += hit.count
        if row.localID==129 {try require(hit.contains{$0.page==52},"rectus femoris page 52")}
        var wrong=row;wrong.catalogEditionID=LocalIllustratedTextbook.edition
        try require(TextbookEvidenceRegistry.links(for:wrong).isEmpty,"reject wrong book")
        wrong=row;wrong.answerText=(row.answerText ?? "")+" synthetic edit"
        try require(TextbookEvidenceRegistry.links(for:wrong).isEmpty,"reject changed answer")
        wrong=row;wrong.chapter="合成错误章"
        try require(TextbookEvidenceRegistry.links(for:wrong).isEmpty,"reject wrong chapter")
    }
    print("Reviewed anatomy intake evidence: \(approved.count) exact questions / \(total) original paragraphs; four held; native all-paragraph validation; no Store")
}
#endif
