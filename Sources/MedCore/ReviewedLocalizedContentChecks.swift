#if DEBUG
import Foundation
import MedCoreCore

@MainActor func checkReviewedLocalizedContent() throws {
    func require(_ ok:Bool)throws {if !ok{throw OriginalTextError.invalid("Reviewed localization isolation check failed")}}
    var q=try JSONDecoder().decode(Question.self,from:Data(#"{"developmentOnly":false,"medicallyReviewed":false,"catalogEditionID":"9787524700302","packageNamespace":"SYNTHETIC-REVIEW","localID":1,"textbook":"合成教材","prompt":"合成问题","options":["甲","乙"],"answer":0,"explanation":"合成解析","chapter":"合成章","knowledge":"合成节","kind":"单选","difficulty":1}"#.utf8))
    let value=try JSONDecoder().decode(LocalizedQuestion.self,from:JSONSerialization.data(withJSONObject:["sourceDigest":LocalizedQuestion.digest(prompt:q.prompt,options:q.options,explanation:q.explanation,answerText:q.answerText),"prompt":"Synthetic question","options":["A","B"],"explanation":"Synthetic explanation","references":["https://example.org/synthetic"]]))
    let item=ReviewedQuizLocalizations.Item(editionID:"9787524700302",language:"en",questionID:q.id,questionFingerprint:VerifiedTextbookLinks.fingerprint(q),value:value)
    let pack=ReviewedQuizLocalizations.Pack(version:1,items:[item])
    try require(ReviewedQuizLocalizations.resolve(q.prompt,question:q,language:"en",pack:pack)=="Synthetic question")
    try require(ReviewedQuizLocalizations.resolve(q.prompt,question:q,language:"zh-Hans",pack:pack)==nil)
    try require(ReviewedQuizLocalizations.resolve(q.prompt,question:q,language:"fr",pack:pack)==nil)
    try require(ReviewedQuizLocalizations.resolve("hidden unrelated",question:q,language:"en",pack:pack)==nil)
    try require(ReviewedQuizLocalizations.resolve(q.prompt,question:q,language:"en",pack:.init(version:1,items:[item,item]))==nil)
    let original=q
    q.catalogEditionID="wrong";try require(ReviewedQuizLocalizations.resolve(q.prompt,question:q,language:"en",pack:pack)==nil)
    q=original;q.catalogEditionID=nil;try require(ReviewedQuizLocalizations.resolve(q.prompt,question:q,language:"en",pack:pack)==nil)
    q=original;q.answerIndices=[1];try require(ReviewedQuizLocalizations.resolve(q.prompt,question:q,language:"en",pack:pack)==nil)
    q=original;q.scoringPoints=["新增评分点"];try require(ReviewedQuizLocalizations.resolve(q.prompt,question:q,language:"en",pack:pack)==nil)
    let sha="43986f773e936f96e1f66b93b7ddef68345c6b8ac585207342e99bed07bd255c"
    let page=ReviewedTextbookTranslationView.Page(editionID:"9787524700302",bookSHA256:sha,page:117,language:"en",segments:[.init(id:"p117-1",text:"Synthetic source-locked paragraph",section:"Section")],figures:[.init(id:"fig",caption:"Figure",labels:["same pointer","same pointer"])],note:"Separate editorial note",printedNumberVisible:false,reviewQuestions:.init(title:"Review",items:[.init(id:"r1",text:"One"),.init(id:"r2",text:"Two"),.init(id:"r3",text:"Three")]))
    let pages=ReviewedTextbookTranslationView.Pack(version:1,pages:[page])
    func lookup(_ edition:String="9787524700302",_ digest:String=sha,_ number:Int=117,_ language:String="en",_ pack:ReviewedTextbookTranslationView.Pack?=nil)->ReviewedTextbookTranslationView.Page? {ReviewedTextbookTranslationView.lookup(edition:edition,bookSHA256:digest,page:number,language:language,pack:pack ?? pages)}
    try require(lookup()?.reviewQuestions?.items.count==3 && lookup()?.figures[0].labels.count==2 && lookup()?.note==page.note)
    try require(lookup("wrong")==nil && lookup("9787524700302","wrong")==nil && lookup("9787524700302",sha,116)==nil && lookup("9787524700302",sha,117,"fr")==nil)
    try require(lookup("9787524700302",sha,117,"en",.init(version:1,pages:[page,page]))==nil)
    let tcmSHA = LocalIllustratedTextbook.textSHA256
    let tcmPage = ReviewedTextbookTranslationView.Page(editionID:LocalIllustratedTextbook.edition,bookSHA256:tcmSHA,page:1,language:"en",segments:[.init(id:"synthetic-tcm",text:"Synthetic fixture only",section:nil)],figures:[],note:nil,printedNumberVisible:true,reviewQuestions:nil)
    let tcmPack = ReviewedTextbookTranslationView.Pack(version:1,pages:[tcmPage])
    try require(lookup(LocalIllustratedTextbook.edition,tcmSHA,1,"en",tcmPack) != nil)
    try require(lookup(LocalIllustratedTextbook.edition,sha,1,"en",tcmPack) == nil)
    try require(lookup(LocalTextbookOriginal.edition,tcmSHA,1,"en",tcmPack) == nil)
    try require(lookup(LocalIllustratedTextbook.edition,String(repeating:"0",count:64),1,"en",tcmPack) == nil)
    try require(lookup(LocalIllustratedTextbook.edition,tcmSHA,1,"fr",tcmPack) == nil)
    print("Reviewed localization: exact identity/key/edition/source digest/language, duplicate rejection, scoring change, original fallback, excerpt page/hash gates and separate note/3 prompts passed; no DB or cache writes")
}

@MainActor func checkReviewedLocalizedResourceFiles(resources:URL,questionsFile:URL) throws {
    let textbookData=try Data(contentsOf:resources.appendingPathComponent("ReviewedTextbookTranslations.json"))
    let quizData=try Data(contentsOf:resources.appendingPathComponent("ReviewedQuizLocalizations.json"))
    guard LocalIllustratedTextbook.digest(textbookData)==ReviewedTextbookTranslationView.approvedSHA256,
          LocalIllustratedTextbook.digest(quizData)==ReviewedQuizLocalizations.approvedSHA256 else {throw OriginalTextError.invalid("Reviewed asset SHA mismatch")}
    let book=try JSONDecoder().decode(ReviewedTextbookTranslationView.Pack.self,from:textbookData)
    let quiz=try JSONDecoder().decode(ReviewedQuizLocalizations.Pack.self,from:quizData)
    struct Fixture:Decodable {let questions:[Question]}
    let fixture=try JSONDecoder().decode(Fixture.self,from:Data(contentsOf:questionsFile))
    let bundled=CommandLine.arguments.contains("--reviewed-bundle-checks")
    if bundled {
        guard ReviewedQuizLocalizations.shipped?.items.count==quiz.items.count,ReviewedTextbookTranslationView.shipped?.pages.count==book.pages.count else {throw OriginalTextError.invalid("Bundle.main reviewed resources absent or hash pin failed")}
    }
    var matched=0,missing=0,declined=0
    for page in book.pages {
        if bundled, ReviewedTextbookTranslationView.lookup(edition:page.editionID,bookSHA256:page.bookSHA256,page:page.page,language:page.language)==nil {throw OriginalTextError.invalid("Bundled page lookup failed")}
        guard ReviewedTextbookTranslationView.lookup(edition:page.editionID,bookSHA256:page.bookSHA256,page:page.page,language:page.language,pack:book) != nil else {throw OriginalTextError.invalid("Reviewed textbook page failed exact gate: \(page.page)/\(page.language)")}
    }
    for row in quiz.items {
        let qs=fixture.questions.filter{$0.id==row.questionID}
        guard let q=qs.first else {missing+=1;continue}
        if bundled, ReviewedQuizLocalizations.display(q.prompt,question:q,language:row.language) != row.value.prompt {throw OriginalTextError.invalid("Bundled quiz lookup failed")}
        if ReviewedQuizLocalizations.resolve(q.prompt,question:q,language:row.language,pack:quiz)==row.value.prompt,
           ReviewedQuizLocalizations.resolve(q.explanation,question:q,language:row.language,pack:quiz)==row.value.explanation,
           zip(q.options,row.value.options).allSatisfy({ReviewedQuizLocalizations.resolve($0.0,question:q,language:row.language,pack:quiz)==$0.1}) {matched+=1}
        else {declined+=1;print("Reviewed quiz safely declined: \(row.questionID)/\(row.language)")}
    }
    if bundled {print("Bundle.main pinned reviewed resources: all native shipped lookups passed")}
    print("Actual reviewed assets: \(book.pages.count) page-language rows verified; \(quiz.items.count) quiz rows: matched \(matched), absent fixture \(missing), declined \(declined). No original/cache/DB changes.")
    guard declined==0,missing==0 else {throw OriginalTextError.invalid("Not all reviewed quiz identities validated against fixture")}
}
#endif
