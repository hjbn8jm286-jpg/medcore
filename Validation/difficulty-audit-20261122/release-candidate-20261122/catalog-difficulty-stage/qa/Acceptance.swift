import Foundation
import MedCoreCore

struct Failure: Error, CustomStringConvertible { let description: String }
func require(_ ok: Bool, _ note: String) throws { if !ok { throw Failure(description: note) } }
struct Package: Decodable { let id, title: String; let physicalCount: Int }
struct Decision: Decodable { let id: String; let level: Int? }

@main enum Acceptance {
    static func main() async throws {
        let args=CommandLine.arguments
        if args.count==3 && args[1]=="--initialize" {
            _ = try Store(directory:URL(fileURLWithPath:args[2],isDirectory:true))
            return
        }
        guard args.count==5 else { throw Failure(description:"Usage: Acceptance.app store packages baseline decisions") }
        let store = try Store(directory:URL(fileURLWithPath:args[1],isDirectory:true))
        let enc=JSONEncoder()
        enc.outputFormatting=[.sortedKeys]
        func read<T:Decodable>(_ path:String,_ type:T.Type) throws ->T {try JSONDecoder().decode(type,from:Data(contentsOf:URL(fileURLWithPath:path)))}
        let packs=try read(args[2],[Package].self)
        let baseline=try read(args[3],[Question].self)
        let decisions=try read(args[4],[Decision].self)
        let labels=Dictionary(uniqueKeysWithValues:decisions.map{($0.id,$0.level)})
        let byPack=Dictionary(grouping:baseline,by:{ $0.packageNamespace ?? "" })
        let idSet=Set(baseline.map(\.id))
        try require(baseline.count==1870 && idSet.count==baseline.count && Set(labels.keys)==idSet, "baseline/grading universe mismatch")
        try require(Set(try await store.installedResources().map{ $0.displayTitle })==Set(packs.map(\.title)), "installed metadata coverage")
        try require(ReviewedPublicCorrections.count>0, "signed exact corrections missing")
        try require(try await store.recentAttempts().isEmpty, "do not run with attempts")
        let fallback=ProcessInfo.processInfo.environment["QA_FALLBACK_ALL"]=="1"
        let fallbackNamespace=ProcessInfo.processInfo.environment["QA_FALLBACK_NAMESPACE"] ?? ""
        func difficulty(_ q:Question) ->Int {
            fallback || q.packageNamespace==fallbackNamespace ? q.difficulty : (labels[q.id] ?? nil) ?? q.difficulty
        }
        func pages(_ book:String,d:Int,chapter:String="",topic:String="",kind:String="",excl:Set<String>=[],search:String="") async throws ->[Question] {
            var rows:[Question]=[]; var seen=Set<String>(); var cursor:Int64=0
            for _ in 0...100 {
                let x=try await store.browse(textbook:book,after:cursor,search:search,chapter:chapter,difficulty:d,topicID:topic,excludedKinds:excl,kind:kind)
                try require(x.count<=50,"page size \(book)/\(d)")
                guard let tail=x.last else { return rows }
                if search.isEmpty { try require(x.allSatisfy{$0.localID>cursor} && x.map(\.localID)==x.map(\.localID).sorted(),"non-monotonic unranked cursor") }
                try require(tail.localID != cursor && x.allSatisfy{seen.insert($0.id).inserted}, "repeated cursor/row \(book)/\(d)")
                rows += x; cursor=tail.localID
            }
            throw Failure(description:"unbounded pagination")
        }
        var changed=0, held=0, nativeRows=0, filterRuns=0, chapterRuns=0, topicRuns=0, searchRuns=0, paperRuns=0, ranked=0
        var sparseBeyondFirst=false, staleRows=0, staleWarrantedChanges=0
        var histogram=[Int:Int]()
        for p in packs {
            let old=byPack[p.id,default:[]].sorted{$0.localID<$1.localID}
            let all=try await pages(p.title,d:0)
            try require(all.count==p.physicalCount && all.map(\.id)==old.map(\.id),"package row/cursor identity \(p.title)")
            nativeRows+=all.count
            for (q,b) in zip(all,old) {
                try require(q.difficulty==difficulty(b),"bad effective difficulty for \(q.id)")
                let n=try JSONSerialization.jsonObject(with:enc.encode(q)) as! NSDictionary
                let o=try JSONSerialization.jsonObject(with:enc.encode(b)) as! NSDictionary
                let nx=n.mutableCopy() as! NSMutableDictionary
                let ox=o.mutableCopy() as! NSMutableDictionary
                nx.removeObject(forKey:"difficulty"); ox.removeObject(forKey:"difficulty")
                try require(nx==ox,"nonlevel field changed \(q.id)")
                histogram[q.difficulty,default:0]+=1
                if q.difficulty != b.difficulty { changed+=1 }
                if (labels[q.id] ?? nil)==nil {held+=1}
                if q.packageNamespace==fallbackNamespace {
                    staleRows+=1
                    if let new = labels[q.id] ?? nil, new != b.difficulty {staleWarrantedChanges+=1}
                }
            }
            for d in 0...5 {
                let expected=all.filter{$0.difficulty==d || d==0}
                let found=d==0 ? all : try await pages(p.title,d:d)
                try require(found.map(\.id)==expected.map(\.id),"early/late filtering mismatch \(p.title)/\(d)")
                let counts=try await store.questionKindCounts(textbook:p.title,pendingOnly:false,search:"",chapter:"",difficulty:d,topicID:"",excludedKinds:[],hideArchived:false)
                try require(counts==Dictionary(grouping:expected,by:\.kind).mapValues(\.count),"filtered type counts \(p.title)/\(d)")
                if let first=expected.first, let ix=all.firstIndex(where:{$0.id==first.id}), ix>=50 { sparseBeyondFirst=true }
                filterRuns+=1
            }
            guard !all.isEmpty else {continue}
            let chapters=Dictionary(grouping:all,by:\.chapter).keys.filter{ !$0.isEmpty }.sorted()
            for chapter in chapters {
                let base=all.filter{$0.chapter==chapter && $0.kind != "判断"}
                let d=base.first?.difficulty ?? 1
                let expected=base.filter{$0.difficulty==d}
                let actual=try await pages(p.title,d:d,chapter:chapter,excl:["判断"])
                try require(actual.map(\.id)==expected.map(\.id),"chapter/kind/grade result")
                let counts=try await store.questionKindCounts(textbook:p.title,pendingOnly:false,search:"",chapter:chapter,difficulty:d,topicID:"",excludedKinds:["判断"],hideArchived:false)
                try require(counts==Dictionary(grouping:expected,by:\.kind).mapValues(\.count),"chapter/kind/grade counts")
                chapterRuns+=1
            }
            if let point=try await store.topics(textbook:p.title).first {
                let base=try await pages(p.title,d:0,chapter:point.chapter,topic:point.id)
                if let d=base.first?.difficulty {
                    let actual=try await pages(p.title,d:d,chapter:point.chapter,topic:point.id)
                    try require(actual.map(\.id)==base.filter{$0.difficulty==d}.map(\.id),"topic/grade result")
                    let counts=try await store.questionKindCounts(textbook:p.title,pendingOnly:false,search:"",chapter:point.chapter,difficulty:d,topicID:point.id,excludedKinds:[],hideArchived:false)
                    try require(counts==Dictionary(grouping:actual,by:\.kind).mapValues(\.count),"topic/grade counts")
                    topicRuns+=1
                }
            }
            let search=p.title.hasPrefix("人体解剖学") ? "骨" : "气"
            let hits=try await pages(p.title,d:0,search:search)
            if let d=hits.first?.difficulty {
                if hits.count>50 {ranked+=1}
                let actual=try await pages(p.title,d:d,search:search)
                try require(actual.map(\.id)==hits.filter{$0.difficulty==d}.map(\.id),"ranked search/grade result")
                searchRuns+=1
            }
            let available=all.filter{$0.kind=="单选" && !$0.needsAnswerKey}
            let wanted=min(20,available.count)
            if wanted>0 {
                let paper=try await store.paper(textbook:p.title,count:wanted,mistakes:false)
                let availableByID=Dictionary(uniqueKeysWithValues:available.map{($0.id,$0.difficulty)})
                try require(paper.count==wanted && Set(paper.map(\.id)).count==wanted && paper.allSatisfy{availableByID[$0.id]==$0.difficulty},"native paper ID/key/level")
                paperRuns+=1
            }
        }
        // Use native pages as an independent expected list, and include a
        // repeated source to exercise alias suppression without touching a real bank.
        var exactCatalogCounts=0, nontrivialAliasRows=0, catalogHasEmpty=0
        let anatomy=packs.filter{$0.title.hasPrefix("人体解剖学") && $0.physicalCount>0}
        let tcm=packs.filter{$0.title.hasPrefix("中医基础理论") && $0.physicalCount>0}
        func scope(_ p:Package,_ chap:String="",_ topic:String="")->QuestionBrowseScope {
            QuestionBrowseScope(book:p.title,chapter:chap,topics:topic)
        }
        var scopeGroups = [[], anatomy.map{scope($0)}, tcm.map{scope($0)}, packs.map{scope($0)}]
        for pack in packs {scopeGroups.append([scope(pack)]);scopeGroups.append([scope(pack),scope(pack)])}
        if let first=anatomy.first {
            let topics=try await store.topics(textbook:first.title)
            if let t=topics.first { scopeGroups.append([scope(first,t.chapter,t.id),scope(first,t.chapter,t.id)]) }
        }
        for scopes in scopeGroups {
            for d in 0...5 {
                let exclude:Set<String> = d.isMultiple(of:2) ? ["判断"] : []
                var expected=[String:Int](), seen=Set<String>()
                for source in scopes {
                    let group=try await pages(source.book,d:d,chapter:source.chapter,topic:source.topics,excl:exclude)
                    for q in group {
                        if seen.insert(ExchangeQuestion(question:q).contentHash).inserted {expected[q.kind,default:0]+=1}
                        else {nontrivialAliasRows+=1}
                    }
                }
                let counts=try await store.questionKindCounts(in:scopes,excluded:exclude,hideArchived:false,difficulty:d)
                try require(counts==expected,"edition catalog counters differ from effective paginated IDs (\(scopes.count), \(d))")
                if counts.isEmpty {catalogHasEmpty+=1}
                exactCatalogCounts+=1
            }
        }
        try require(exactCatalogCounts>=30 && nontrivialAliasRows>0 && catalogHasEmpty>0,"insufficient catalog control coverage")
        try require(nativeRows==1870 && held>0 && (fallback ? changed==0 : changed>0),"native total / changed / hold coverage")
        try require(filterRuns==packs.count*6 && sparseBeyondFirst && ranked>0 && paperRuns>0 && chapterRuns>0 && searchRuns>0,"missing pagination/filter/paper controls")
        if !fallbackNamespace.isEmpty { try require(staleRows>0 && staleWarrantedChanges>0,"stale namespace negative was vacuous") }
        let result:[String:Any]=["exactCatalogDifficultyCountChecks":exactCatalogCounts,"catalogAliasRowsSuppressedByExpectedReference":nontrivialAliasRows,"emptyCatalogCountChecks":catalogHasEmpty,"staleNamespace":fallbackNamespace,"staleNamespaceRows":staleRows,"wouldOtherwiseChangeInStaleNamespace":staleWarrantedChanges,"rows":nativeRows,"matchedHolds":held,"visibleGradeChanges":changed,"presetFallbackAll":fallback,"levelHistogram":histogram.map{["level":$0.key,"count":$0.value]}.sorted{$0["level"]!<$1["level"]!},"packageDifficultyRuns":filterRuns,"chapterAndExcludedKindRuns":chapterRuns,"explicitTopicDifficultyRuns":topicRuns,"rankedSearchRuns":searchRuns,"multiPageRankedSearchCases":ranked,"sparseFirstMatchPastFirstPage":sparseBeyondFirst,"nativePaperRuns":paperRuns]
        print(String(decoding:try JSONSerialization.data(withJSONObject:result,options:[.prettyPrinted,.sortedKeys]),as:UTF8.self))
    }
}
