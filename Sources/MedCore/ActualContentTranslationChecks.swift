#if DEBUG
import Foundation
import Translation
import NaturalLanguage

@MainActor func checkActualContentTranslation() async throws {
 func require(_ value:Bool,_ label:String)throws {if !value {throw OriginalTextError.invalid(label)}}
 let loaded=try LocalIllustratedTextbook.load()
 guard let page=loaded.document.pages[95],let short=page.components(separatedBy:"\n\n").first(where:{$0.count>80}) else {throw OriginalTextError.invalid("Actual TCM page unavailable")}
 let bookHash=VerifiedTextbookLinks.hash(page)
 let hant=try await ReaderContentSegments.translate(page,target:"zh-Hant")
 try require(hant != page && hant.contains("經"),"Actual traditional page conversion missing")
 try require(page.filter{$0=="|"}.count==hant.filter{$0=="|"}.count,"Actual table separators changed")
 let q=try BundledUrinaryQuestions.all()[4]
 let identity=q.id, fingerprint=VerifiedTextbookLinks.fingerprint(q), answer=q.answer
 let reference=BundledUrinaryQuestions.evidence(for:q)
 let fields=[q.prompt]+q.options
 let translated=try await OnDeviceContentTranslation.translate(texts:fields,target:"zh-Hant")
 try require(translated.count==fields.count && translated != fields,"Actual question traditional translation missing")
 try require(q.id==identity && q.answer==answer && VerifiedTextbookLinks.fingerprint(q)==fingerprint && BundledUrinaryQuestions.evidence(for:q)?.paragraphHash==reference?.paragraphHash,"Question identity/key/evidence changed")
 print("Actual content: TCM p95 traditional display and urinary Q5 ordered fields passed; original page/question hash, answer key and evidence unchanged")
 if #available(macOS 26.0,*) {
  let status=await LanguageAvailability().status(from:.init(identifier:"zh-Hans"),to:.init(identifier:"en"))
  if status == .installed {
   let english=try await OnDeviceContentTranslation.translate(texts:[String(short.prefix(160)),q.prompt]+q.options,target:"en")
   try require(english.count==q.options.count+2,"English field order mismatch")
   let recognizer=NLLanguageRecognizer();recognizer.processString(english[0])
   try require(recognizer.dominantLanguage == .english && english[0] != String(short.prefix(160)),"Actual English output absent")
   try require(english.dropFirst().contains(where:{$0.range(of:"[A-Za-z]{3,}",options:.regularExpression) != nil}),"Question English output absent")
   print("Actual installed English model: short TCM p95 passage + urinary Q5 stem and five ordered choices translated locally; output checked as English, not medical review")
  } else {print("Actual English model unavailable; original displayed; no download requested")}
  let unavailable=await LanguageAvailability().status(from:.init(identifier:"zh-Hans"),to:.init(identifier:"de"))
  if unavailable != .installed {
   do { _=try await OnDeviceContentTranslation.translate(texts:["合成测试"],target:"de");throw OriginalTextError.invalid("Missing model was not blocked") }
   catch OnDeviceContentTranslation.Failure.modelUnavailable {print("Unavailable German model: failed closed before session translation; no download path")}
  }
 }
 try require(VerifiedTextbookLinks.hash(loaded.document.pages[95]!)==bookHash,"Source page changed")
}
#endif
