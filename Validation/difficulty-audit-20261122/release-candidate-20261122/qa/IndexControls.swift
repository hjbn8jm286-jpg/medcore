import Foundation
@testable import MedCoreCore

@main enum IndexControls {
    static func main() throws {
        let r=CommandLine.arguments
        let overlay=try Data(contentsOf:URL(fileURLWithPath:r[1]))
        let baseline=try JSONDecoder().decode([Question].self,from:Data(contentsOf:URL(fileURLWithPath:r[2])))
        let ix=try ReviewedDifficultyOverlay.Index(bytes:overlay,expectedSHA256:ReviewedDifficultyOverlay.SHA256Pin,exactCount:1795)
        let candidates=baseline.filter { q in
            q.kind=="单选" && q.options.count>2 && Set(q.options).count==q.options.count && q.packageNamespace != nil && q.answer>=0 &&
            ix.rows[q.packageNamespace!]?[q.localID]?.orderedContentHash==ReviewedDifficultyOverlay.orderedHash(q)
        }
        precondition(!candidates.isEmpty)
        var checked=0
        for q in candidates.prefix(12) {
            let ns=q.packageNamespace!
            let row=ix.rows[ns]![q.localID]!
            let hash=ReviewedDifficultyOverlay.orderedHash(q)
            func match(_ n:String,_ id:Int64,_ h:String)->Int? {
                guard let item=ix.rows[n]?[id], item.orderedContentHash==h else {return nil}
                return item.level
            }
            precondition(match(ns,q.localID,hash)==row.level)
            let absent=Int64.max-1
            precondition(match(ns,absent,hash)==nil)
            precondition(match("11111111-AAAA-BBBB-CCCC-000000000789",q.localID,hash)==nil)
            for other in ix.rows.keys where other != ns {
                precondition(match(other,q.localID,hash)==nil)
            }
            let original=try JSONSerialization.jsonObject(with:JSONEncoder().encode(q)) as! [String:Any]
            func modified(_ k:String,_ v:Any) throws ->Question {
                var d=original; d[k]=v
                return try JSONDecoder().decode(Question.self,from:JSONSerialization.data(withJSONObject:d))
            }
            var options=q.options
            options.swapAt(0,1)
            let swap=try modified("options",options)
            precondition(ExchangeQuestion(question:swap).contentHash==ExchangeQuestion(question:q).contentHash)
            precondition(match(ns,q.localID,ReviewedDifficultyOverlay.orderedHash(swap))==nil)
            let wrong=try modified("answer",(q.answer+1)%q.options.count)
            precondition(match(ns,q.localID,ReviewedDifficultyOverlay.orderedHash(wrong))==nil)
            let explanation=try modified("explanation",q.explanation+" QA")
            precondition(match(ns,q.localID,ReviewedDifficultyOverlay.orderedHash(explanation))==nil)
            checked+=1
        }
        print("{\"verifiedCandidateFixtures\":\(checked),\"wrongIdNamespaceOrderKeyExplanationRejectedInResolverUnit\":true}")
    }
}
