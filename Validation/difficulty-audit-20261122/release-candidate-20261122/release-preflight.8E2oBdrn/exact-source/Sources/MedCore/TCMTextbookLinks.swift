import Foundation
import MedCoreCore

/// Supplemental evidence for one unchanged legacy demo, not a claim that the
/// question originated in this printed edition. No bank or history migration.
enum TCMTextbookLinks {
    static let book = "中医基础理论 · 演示"
    static let chapter = "第一章 中医学的哲学基础"
    static let section = "第二节 阴阳学说"
    static let questionHash = "cbc4455ac41f07a38def03981db4d98e5f97a46ea7e15b91d1f9ad0099efea5b"
    static func match(_ q: Question) -> VerifiedTextbookLink? {
        guard q.id == QuestionIdentity.reference(package: book, localID: 2), q.textbook == book,
              q.catalogEditionID == nil || q.catalogEditionID == LocalIllustratedTextbook.edition,
              VerifiedTextbookLinks.fingerprint(q) == questionHash else { return nil }
        return VerifiedTextbookLink(questionID:q.id,questionHash:questionHash,edition:LocalIllustratedTextbook.edition,page:20,heading:"二、阴阳学说的基本内容",anchor:"阴阳学说是以阴阳的对立统一及其相互作用",paragraphHash:"ad13e5c644a8b514815795c2e755fbe984360cbaaabc1bd21f23e3b358ad576c",supportNote:"既有演示题：本版正文补充支持参考答案，不宣称原题出自本教材；原题与历史记录未改动。")
    }
    static func includes(edition:String,chapter:String,section:String) -> Bool {
        edition == LocalIllustratedTextbook.edition && (chapter.isEmpty || chapter == Self.chapter) && (section.isEmpty || section == Self.section)
    }
    static func source(store:Store,edition:String,chapter:String,section:String) async throws -> QuestionBrowseScope? {
        guard includes(edition:edition,chapter:chapter,section:section) else {return nil}
        let rows: [Question]
        do { rows = try await store.browse(textbook:book) }
        catch let error as CocoaError where error.code == .fileNoSuchFile {
            // Starter demos may have been promoted and removed. This
            // optional supplement must not block the real edition.
            return nil
        }
        guard rows.count == 1, let q=rows.first, match(q) != nil else {return nil}
        return QuestionBrowseScope(book:book,chapter:"",topics:"")
    }
}
func checkTCMTextbookLinks(root:URL?) async throws {
    func require(_ yes:Bool) throws {if !yes {throw OriginalTextError.invalid("TCM supplemental regression")}}
    let tmp=FileManager.default.temporaryDirectory.appendingPathComponent("MedCore-TCM-"+UUID().uuidString)
    defer {try? FileManager.default.removeItem(at:tmp)}
    let store=try Store(directory:tmp)
    let rows=try await store.browse(textbook:TCMTextbookLinks.book)
    guard let q=rows.first,let link=TCMTextbookLinks.match(q) else {throw OriginalTextError.invalid("Demo identity changed")}
    try require(rows.count == 1 && link.page == 20)
    var changed=q; changed.answerIndices=[0];try require(TCMTextbookLinks.match(changed)==nil)
    changed=q;changed.catalogEditionID="9787513269056";try require(TCMTextbookLinks.match(changed)==nil)
    guard let edition=QuestionEditionContext.edition(LocalIllustratedTextbook.edition) else{throw OriginalTextError.invalid("TCM edition missing")}
    for (chapter,section,count) in [("","",1),(TCMTextbookLinks.chapter,"",1),(TCMTextbookLinks.chapter,TCMTextbookLinks.section,1),(TCMTextbookLinks.chapter,"第一节 气一元论",0),("第二章 中医学的主要思维方式","",0)] {
        var pages=try await EditionPracticePages.prepare(store:store,edition:edition,chapter:chapter,section:section,packs:[])
        let counts=try await store.questionKindCounts(in:pages.sources,excluded:[],hideArchived:false)
        let actual=try await pages.next(store:store,excluded:[],hideArchived:false,kind:"单选")
        try require(actual.count==count && counts.values.reduce(0,+)==count)
        if count==1 {try require(actual[0].id==q.id)}
    }
    try require(!TCMTextbookLinks.includes(edition:"9787513269056",chapter:"",section:""))
    if let root {let loaded=try LocalIllustratedTextbook.load(root:root);try TextbookEvidenceSet(links:[link]).validate(document:loaded.document);try require(loaded.document.pages.count==194 && loaded.figures.count==28)}
    print("TCM exact edition/supplemental identity/key guards/section and actual kind counts passed; isolated Store, no real history writes")
}
