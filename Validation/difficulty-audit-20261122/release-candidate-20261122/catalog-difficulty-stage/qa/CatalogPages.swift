import Foundation
@testable import MedCore
import MedCoreCore

@main enum CatalogPages {
    static func main() async throws {
        let p=CommandLine.arguments[1]
        let store = try Store(directory:URL(fileURLWithPath:p,isDirectory:true))
        let packs=try await store.installedResources()
        var checked=0, multiPage=0, empties=0; var whole=[String:[String:Int]]()
        for subj in ["人体解剖学","中医基础理论"] {
            let edition=ApprovedTextbook.books[subj]!.first { $0.editionID == (subj=="人体解剖学" ? "9787524700302" : "9787524703235") }!
            for chapter in [""] + edition.chapters.map(\.title) {
                for level in 0...5 {
                    var pages=try await EditionPracticePages.prepare(store:store,edition:edition,chapter:chapter,section:"",packs:packs)
                    var found=[Question](), repeats=0
                    let counts=try await store.questionKindCounts(in:pages.sources,excluded:[],hideArchived:true,difficulty:level)
                    while pages.hasMore {
                        let rows=try await pages.next(store:store,excluded:[],hideArchived:true,difficulty:level)
                        precondition(rows.count<=50 && repeats<50)
                        precondition(level==0 || rows.allSatisfy{$0.difficulty==level})
                        found += rows
                        repeats+=1
                    }
                    precondition(Dictionary(grouping:found,by:\.kind).mapValues(\.count)==counts)
                    precondition(Set(found.map{ExchangeQuestion(question:$0).contentHash}).count==found.count)
                    if chapter.isEmpty { whole[subj,default:[:]][String(level)]=found.count }
                    if found.count>50 { multiPage+=1 }
                    if found.isEmpty { empties+=1 }
                    checked+=1
                }
            }
        }
        precondition(checked>10 && multiPage>0 && empties>0)
        try await checkTCMTextbookLinks(root:nil)
        let report:[String:Any]=["actualEditionPrepareNextChecks":checked,"multiPage":multiPage,"emptyCases":empties,"wholeEditionCounts":whole,"stockDemoPresentRegressionPassed":true]
        print(String(decoding:try JSONSerialization.data(withJSONObject:report,options:[.sortedKeys]),as:UTF8.self))
    }
}
