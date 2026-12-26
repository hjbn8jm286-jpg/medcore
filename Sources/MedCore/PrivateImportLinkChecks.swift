#if DEBUG
import Foundation
import MedCoreCore

/// Same native intake, Store hydration, scoring and lookup used by import/PDF UI.
/// Only the supplied read-only pinned textbook bytes are real; Store is disposable.
func checkPrivateImportLinks(bookData:Data) async throws {
    func require(_ ok:Bool,_ label:String)throws {if !ok{throw OriginalTextError.invalid("Private import E2E: "+label)}}
    let root=FileManager.default.temporaryDirectory.appendingPathComponent("MedCore-ImportLinks-"+UUID().uuidString)
    defer{try? FileManager.default.removeItem(at:root)}
    let store=try Store(directory:root)
    var source=ExchangeQuestion(textbook:"Synthetic arbitrary source",prompt:"声门裂开大时，以下哪块肌肉起作用？",options:["环杓后肌","合成干扰项甲","合成干扰项乙"],answer:0,explanation:"Synthetic local test")
    source.kind="单选";source.answerIndices=[0];source.chapter="第三章 呼吸系统"
    let imported=try QuestionExchange.decode(JSONEncoder().encode([source]),format:.json)
    try require((try? QuestionEditionContext.prepare(imported,selection:""))==nil,"missing edition requires decision")
    let prepared=try QuestionEditionContext.prepare(imported,selection:LocalTextbookOriginal.edition)
    let receipt=try await store.importQuestionsWithReceipt(prepared)
    guard let q=try await store.browse(textbook:receipt.textbook).first else {throw OriginalTextError.invalid("Imported question missing")}
    try await store.recordAnswer(q,choice:0,elapsed:1)
    let candidates=try await LocalTextbookCandidateLookup.candidates(question:q,store:store,bookData:bookData)
    try require(candidates.count==1 && candidates[0].page==92 && candidates[0].automaticCandidate==true,"unknown private ID resolves candidate through actual runtime lookup")
    try require(try await LocalKnowledgeLookup.matches(question:q,store:store,resources:[]).isEmpty,"no knowledge means no manufactured links")
    let pub=KnowledgePoint(id:"import-public",title:"声门裂开大",body:"Synthetic public concept",textbook:"人体解剖学",chapter:source.chapter!,isPublic:true,editionID:LocalTextbookOriginal.edition)
    let pri=KnowledgePoint(id:"import-private",title:"声门裂开大",body:"Synthetic private concept",textbook:"人体解剖学",chapter:source.chapter!,editionID:LocalTextbookOriginal.edition)
    _ = try await store.installAnatomyDevelopmentChapter([],knowledge:[pub],chapterTitle:"Synthetic respiratory",packageID:UUID(),chapterID:UUID())
    try await store.saveKnowledge(pri)
    let hits=try await LocalKnowledgeLookup.matches(question:q,store:store,resources:[])
    try require(hits.contains{$0.point.id==pub.id && $0.point.isPublic} && hits.contains{$0.point.id==pri.id && !$0.point.isPublic},"both actual local knowledge pools after import")
    let reopened=try Store(directory:root)
    guard let hydrated=try await reopened.resolveQuestion(q.id) else {throw OriginalTextError.invalid("Reopen missing")}
    try require(try await LocalTextbookCandidateLookup.candidates(question:hydrated,store:reopened,bookData:bookData).count==1,"reopen textbook")
    try require(try await LocalKnowledgeLookup.matches(question:hydrated,store:reopened,resources:[]).count==2,"reopen both pools")
    // PDF direct practice uses this exact production method.
    var direct=source;direct.textbook="Synthetic PDF source"
    let practice=try await store.savePracticeQuiz(QuestionEditionContext.prepare([direct],selection:LocalTextbookOriginal.edition))
    try require(practice.count==1,"direct practice intake")
    try await store.recordAnswer(practice[0],choice:0,elapsed:1)
    try require(try await LocalTextbookCandidateLookup.candidates(question:practice[0],store:store,bookData:bookData).count==1,"PDF practice textbook")
    try require(try await LocalKnowledgeLookup.matches(question:practice[0],store:store,resources:[]).count==2,"PDF practice both knowledge pools")
    var wrong=source;wrong.textbook="Synthetic wrong edition"
    let wrongQs=try await store.savePracticeQuiz(QuestionEditionContext.prepare([wrong],selection:"9787513269025"))
    try require(try await LocalTextbookCandidateLookup.candidates(question:wrongQs[0],store:store,bookData:bookData).isEmpty,"wrong edition no book")
    try require(try await LocalKnowledgeLookup.matches(question:wrongQs[0],store:store,resources:[]).isEmpty,"wrong edition no scoped knowledge")
    var missing=source;missing.textbook="Synthetic unbound"
    let unbound=try await store.savePracticeQuiz(QuestionEditionContext.prepare([missing],selection:"unbound"))
    try require(try await LocalTextbookCandidateLookup.candidates(question:unbound[0],store:store,bookData:bookData).isEmpty,"unbound no guessed textbook")
    try require(try await LocalKnowledgeLookup.matches(question:unbound[0],store:store,resources:[]).isEmpty,"unbound no scoped knowledge")
    var duplicate=ExchangeQuestion(question:try BundledUrinaryQuestions.all()[0]);duplicate.textbook="Synthetic exact duplicate";duplicate.catalogEditionID=LocalTextbookOriginal.edition
    let dup=try await store.savePracticeQuiz([duplicate])[0]
    let exact=TextbookEvidenceRegistry.links(for:dup)
    try require(exact.count==1 && exact[0].page==99,"explicit same-edition exact-content new private ID reuses verified link")
    try TextbookEvidenceSet(links:exact).validate(document:LocalTextbookOriginal.parse(bookData))
    var stale=dup;stale.answerIndices=[(dup.answer+1)%dup.options.count]
    try require(TextbookEvidenceRegistry.links(for:stale).isEmpty,"changed key cannot reuse verified link")
    var wrongDup=duplicate;wrongDup.textbook="Synthetic duplicate wrong edition";wrongDup.catalogEditionID="9787513269025"
    let wrongCopy=try await store.savePracticeQuiz([wrongDup])[0]
    try require(TextbookEvidenceRegistry.links(for:wrongCopy).isEmpty,"wrong edition exact duplicate blocked")
    print("Private import E2E: actual JSON intake/explicit edition/new ID/answer/reopen/PDF direct/public+private dynamic/empty/wrong/missing edition passed; isolated Store, no GUI")
}
#endif
