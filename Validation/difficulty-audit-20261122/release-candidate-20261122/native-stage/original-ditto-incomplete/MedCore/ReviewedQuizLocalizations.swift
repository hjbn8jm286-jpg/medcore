import Foundation
import MedCoreCore

/// Signed-bundle presentation overlay. Never modifies question keys, source or cache.
enum ReviewedQuizLocalizations {
    struct Item: Codable {
        let editionID, language, questionID, questionFingerprint: String
        let value: LocalizedQuestion
        var contentDigest: String? = nil
        var scoringPoints: [String]? = nil
    }
    struct Pack: Codable { let version: Int; let items: [Item] }
    static let approvedSHA256 = "704987ec097392d7eeec9b994114268c0dd15dfc8be52c7fdd9f1f9b56121847"
    static let shipped: Pack? = {
        guard let url=Bundle.main.url(forResource:"ReviewedQuizLocalizations",withExtension:"json"),
              let data=try? Data(contentsOf:url),data.count <= 8_000_000,
              LocalIllustratedTextbook.digest(data)==approvedSHA256 else{return nil}
        return try? JSONDecoder().decode(Pack.self,from:data)
    }()
    static func display(_ source:String,question:Question,language:String)->String? {
        guard let shipped else{return nil}
        return resolve(source,question:question,language:language,pack:shipped)
    }
    static func resolve(_ source:String,question q:Question,language:String,pack:Pack)->String? {
        guard pack.version==1,language != "zh-Hans" else{return nil}
        let rows=pack.items.filter{$0.questionID==q.id && $0.language==language}
        guard rows.count==1,let row=rows.first,[LocalTextbookOriginal.edition,LocalIllustratedTextbook.edition].contains(row.editionID),
              row.questionFingerprint==VerifiedTextbookLinks.fingerprint(q) else{return nil}
        if let edition=q.catalogEditionID {guard edition==row.editionID else{return nil}}
        else {
            let links=TextbookEvidenceRegistry.links(for:q)
            guard !links.isEmpty,links.allSatisfy({$0.edition==row.editionID && $0.automaticCandidate != true && $0.questionHash==row.questionFingerprint}) else{return nil}
        }
        let v=row.value
        guard v.sourceDigest==LocalizedQuestion.digest(prompt:q.prompt,options:q.options,explanation:q.explanation,answerText:q.answerText),
              v.options.count==q.options.count,!v.prompt.isEmpty,
              q.explanation.isEmpty || !v.explanation.isEmpty,
              (q.answerText ?? "").isEmpty || !(v.answerText ?? "").isEmpty,
              !v.references.isEmpty,v.references.allSatisfy({$0.scheme=="https"}) else{return nil}
        let points=q.scoringPoints ?? []
        if !points.isEmpty {
            guard row.contentDigest==CuratedTCMTranslation.contentDigest(q),row.scoringPoints?.count==points.count else{return nil}
        } else if let digest=row.contentDigest {guard digest==CuratedTCMTranslation.contentDigest(q) else{return nil}}
        let original=[q.prompt]+q.options+[q.explanation,q.answerText ?? ""]+points
        let translated=[v.prompt]+v.options+[v.explanation,v.answerText ?? ""]+(row.scoringPoints ?? [])
        guard original.count==translated.count else{return nil}
        let matches=zip(original,translated).filter{$0.0==source}.map(\.1)
        guard !matches.isEmpty,Set(matches).count==1,let result=matches.first,
              !result.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,result.utf8.count<=40_000 else{return nil}
        return result
    }
}
