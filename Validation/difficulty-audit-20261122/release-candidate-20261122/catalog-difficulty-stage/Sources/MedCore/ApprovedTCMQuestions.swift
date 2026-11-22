import Foundation
import MedCoreCore

@MainActor enum ApprovedTCMQuestions {
 static let sourceHash="814cc2d17bc410207081e2f1e20d6ea73854ef717fa3b931aa59d668c46aaeb7"
 static let edition="9787524703235"
 static let packageID=UUID(uuidString:"E1CB0039-0000-4000-8000-000000000001")!
 static let textbookID=UUID(uuidString:"E1CB0039-0000-4000-8000-000000000002")!
 static let subject="中医基础理论"
 struct Source:Decodable {let editionID:String;let textbook:String;let textbookSHA256:String;let questions:[Item]}
 struct Additional:Decodable {let page:Int;let anchor:String;init(from decoder:Decoder)throws{var values=try decoder.unkeyedContainer();page=try values.decode(Int.self);anchor=try values.decode(String.self)}}
 struct Item:Decodable {
  let group:String;let number:Int;let title:String;let prompt:String;let options:[String];let letter:String?;let answerText:String;let explanation:String;let chapter:String;let section:String?;let printedPage:Int;let anchor:String;let additionalPages:[Additional];let points:[String]
 }
 static func rows(_ data:Data)throws->[ExchangeQuestion] {
  guard LocalIllustratedTextbook.digest(data)==sourceHash else {throw OriginalTextError.invalid("Approved TCM source hash mismatch")}
  let source=try JSONDecoder().decode(Source.self,from:data)
  guard source.editionID==edition,source.textbook==subject,source.textbookSHA256==LocalIllustratedTextbook.textSHA256,source.questions.count==25,
        let catalog=ApprovedTextbook.books[subject]?.first(where:{$0.editionID==edition}) else {throw OriginalTextError.invalid("TCM source edition/count mismatch")}
  var letters=""
  let rows=try source.questions.enumerated().map { index,item in
   guard catalog.chapter(matching:item.chapter)?.title==item.chapter else {throw OriginalTextError.invalid("TCM chapter mismatch")}
   let choice = !item.options.isEmpty
   guard choice == (index<10),item.number==(index<10 ? index+1:index-9),!item.prompt.isEmpty,!item.answerText.isEmpty,!item.explanation.isEmpty else {throw OriginalTextError.invalid("TCM source sequence mismatch")}
   let answer:Int
   if choice {guard let letter=item.letter,let scalar=letter.unicodeScalars.first,letter.count==1 else {throw OriginalTextError.invalid("Choice key missing")}; answer=Int(scalar.value)-65;guard item.options.indices.contains(answer),item.options[answer]==item.answerText else {throw OriginalTextError.invalid("Choice reference mismatch")};letters+=letter}
   else {answer = -1;guard item.letter==nil else {throw OriginalTextError.invalid("Term key mismatch")}}
   var q=ExchangeQuestion(textbook:subject,prompt:item.prompt,options:item.options,answer:answer,explanation:item.explanation)
   q.catalogEditionID=edition;q.kind=choice ? "单选":"名词解释";q.answerIndices=choice ? [answer]:[];q.answerText=item.answerText;q.scoringPoints=item.points
   q.chapter=item.chapter;q.knowledge=item.section ?? item.chapter;q.difficulty=3
   q.sourceReference="用户提供，经本版正文核对；\(item.group) 第\(item.number)题 · \(item.title)；ISBN \(edition) 第\(item.printedPage)页；\(item.anchor)"
   if !item.additionalPages.isEmpty {q.sourceReference! += "；补充依据：" + item.additionalPages.map{"第\($0.page)页 \($0.anchor)"}.joined(separator:"；")}
   try q.validate();return q
  }
  guard letters=="DBEACADEBC",Set(rows.map(\.contentHash)).count==25 else {throw OriginalTextError.invalid("TCM key/duplicate mismatch")}
  let book=try LocalIllustratedTextbook.load()
  for item in source.questions {guard book.document.pages[item.printedPage]?.contains(item.anchor)==true else {throw OriginalTextError.invalid("TCM printed source anchor missing")}}
  return rows
 }
 static func install(rows:[ExchangeQuestion],store:Store) async throws {
  let resources=try await store.installedResources()
  if resources.contains(where:{$0.id==packageID}) {try await verify(rows:rows,store:store);return}
  guard !resources.contains(where:{$0.displayTitle==subject}) else {throw OriginalTextError.invalid("Existing shared subject title requires explicit merge; no overwrite")}
  _ = try await store.installApprovedLocalQuestions(rows,subject:subject,editionID:edition,packageID:packageID,textbookID:textbookID)
  try await verify(rows:rows,store:store)
 }
 static func verify(rows:[ExchangeQuestion],store:Store) async throws {
  let actual=try await store.browse(textbook:subject)
  guard actual.count==25 else {throw OriginalTextError.invalid("TCM count mismatch")}
  try checkApprovedTCMEvidence(questions:actual)
  for (index,pair) in zip(actual,rows).enumerated() {
   let (q,e)=pair
   guard q.packageNamespace==packageID.uuidString,q.localID==Int64(index+1),q.prompt==e.prompt,q.options==e.options,q.answer==e.answer,q.answerIndices==e.answerIndices,q.answerText==e.answerText,q.explanation==e.explanation,q.scoringPoints==e.scoringPoints,q.chapter==e.chapter,q.knowledge==e.knowledge,q.catalogEditionID==edition else {throw OriginalTextError.invalid("TCM lossless field readback failed")}
  }
  let counts=try await store.questionKindCounts(textbook:subject,pendingOnly:false,search:"",chapter:"",difficulty:0,topicID:"",excludedKinds:[],hideArchived:false)
  guard counts["单选"]==10,counts["名词解释"]==15,counts.values.reduce(0,+)==25 else {throw OriginalTextError.invalid("TCM actual type counts failed")}
  guard let catalog=ApprovedTextbook.books[subject]?.first(where:{$0.editionID==edition}) else {throw OriginalTextError.invalid("Edition missing")}
  let packs=try await store.installedResources()
  for chapter in Set(rows.compactMap(\.chapter)) {
   var page=try await EditionPracticePages.prepare(store:store,edition:catalog,chapter:chapter,section:"",packs:packs)
   var found=[Question]();while page.hasMore {found += try await page.next(store:store,excluded:[],hideArchived:false,kind:"")}
   let expected=rows.filter{$0.chapter==chapter}.count
   guard found.filter({$0.packageNamespace==packageID.uuidString}).count==expected else {throw OriginalTextError.invalid("TCM chapter retrieval failed")}
   for section in Set(rows.filter{$0.chapter==chapter}.compactMap(\.knowledge)).filter({!$0.isEmpty && $0 != chapter}) {
    var sub=try await EditionPracticePages.prepare(store:store,edition:catalog,chapter:chapter,section:section,packs:packs)
    var got=[Question]();while sub.hasMore {got += try await sub.next(store:store,excluded:[],hideArchived:false,kind:"")}
    guard got.filter({$0.packageNamespace==packageID.uuidString}).count==rows.filter({$0.chapter==chapter && $0.knowledge==section}).count else {throw OriginalTextError.invalid("TCM section retrieval failed")}
   }
  }
  for other in ApprovedTextbook.books[subject] ?? [] where other.editionID != edition {
   let page=try await EditionPracticePages.prepare(store:store,edition:other,chapter:"",section:"",packs:packs)
   guard !page.sources.contains(where:{$0.book==subject}) else {throw OriginalTextError.invalid("TCM wrong edition exposure")}
  }
  print("Approved TCM: 25 lossless records, 10 choice/15 definitions; exact edition and native chapter/section counts verified")
 }
}

@MainActor func checkApprovedTCMQuestions(data:Data) async throws {
 let rows=try ApprovedTCMQuestions.rows(data)
 let directory=FileManager.default.temporaryDirectory.appendingPathComponent("TCM25-check-"+UUID().uuidString)
 defer {try? FileManager.default.removeItem(at:directory)}
 let store=try Store(directory:directory)
 let old=try await store.resolveQuestion(QuestionIdentity.reference(package:TCMTextbookLinks.book,localID:2))
 try await ApprovedTCMQuestions.install(rows:rows,store:store)
 try await ApprovedTCMQuestions.install(rows:rows,store:store)
 let reopened=try Store(directory:directory);try await ApprovedTCMQuestions.verify(rows:rows,store:reopened)
 let retained=try await reopened.resolveQuestion(QuestionIdentity.reference(package:TCMTextbookLinks.book,localID:2))
 guard old?.id==retained?.id,old.map(VerifiedTextbookLinks.fingerprint)==retained.map(VerifiedTextbookLinks.fingerprint) else {throw OriginalTextError.invalid("Existing TCM demo changed")}
 let q=try await reopened.browse(textbook:ApprovedTCMQuestions.subject).first!
 try await reopened.recordAnswer(q,choice:(q.answer+1)%q.options.count,elapsed:1)
 guard try await reopened.browse(textbook:ApprovedTCMQuestions.subject,mistakes:true).first?.id==q.id else {throw OriginalTextError.invalid("TCM wrong-question roundtrip failed")}
 print("TCM package isolated idempotence/reopen/old demo/normal wrong-answer lookup passed; temporary Store only")
}
