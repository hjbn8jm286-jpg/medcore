import Foundation
import MedCoreCore

enum LocalKnowledgeLookup {
    static func matches(question:Question, store:Store, resources:[InstalledResource]) async throws -> [LocalKnowledgeMatcher.Match] {
        let resources = try await store.installedResources()
        let resource=resources.first { $0.displayTitle == question.textbook }
        let resolvedEdition=QuestionEditionContext.resolve(question,resources:resources)
        let subject=resolvedEdition?.subject ?? resource?.subjectTitle ?? question.textbook.replacingOccurrences(of:"私人 · ",with:"").components(separatedBy:" · ").first ?? ""
        let edition=resolvedEdition?.editionID
        var points=[KnowledgePoint]()
        var explicitPublic=[LocalKnowledgeMatcher.Match]()
        for pack in resources where pack.fileAvailable && pack.knowledgeCount > 0 {
            try Task.checkCancellation()
            var cursor=""
            while true {
                var batch=try await store.publicKnowledge(textbook:pack.displayTitle,after:cursor)
                let last=batch.last?.id
                let id=ApprovedTextbook.books[pack.subjectTitle]?.first { editionMatches(pack,$0) }?.editionID
                for index in batch.indices { batch[index].editionID=id }
                for point in batch where ExactPublicKnowledgeLinks.accepts(point:point,question:question,
                    sourcePackageID:pack.id,sourceEditionID:pack.catalogEditionID,resolvedEditionID:edition) {
                    explicitPublic.append(.init(point:point,reason:"本机公共题库已明确关联",explicit:true))
                }
                points += batch
                guard batch.count >= 50,let last,last != cursor else { break };cursor=last
            }
        }
        var cursor=""
        while true {
            let batch=try await store.privateKnowledge(after:cursor)
            points += batch
            guard batch.count >= 50,let last=batch.last?.id,last != cursor else { break };cursor=last
        }
        // Preserve portable explicit private associations using the existing Store resolver.
        let explicit=try await store.privateKnowledge(question:question.id)
        let explicitIDs=Set(explicit.map(\.id))
        for index in points.indices where !points[index].isPublic && explicitIDs.contains(points[index].id) {
            if !points[index].questionReferences.contains(question.id) { points[index].questionReferences.append(question.id) }
        }
        let automatic=LocalKnowledgeMatcher.matches(question:question,points:points,subject:subject,editionID:edition)
        let reviewed=ReviewedKnowledgeLinks.matches(question:question,points:points,resources:resources,subject:subject,editionID:edition)
        return combine(automatic:explicitPublic+automatic,reviewed:reviewed)
    }
    static func combine(automatic:[LocalKnowledgeMatcher.Match],reviewed:[LocalKnowledgeMatcher.Match])->[LocalKnowledgeMatcher.Match] {
        var result=[LocalKnowledgeMatcher.Match]();var seen=Set<String>()
        // Manual relationships stay first. Reviewed source claims supersede only
        // automatic suggestions for the same point; no relation is persisted.
        for match in automatic.filter(\.explicit)+reviewed+automatic.filter({!$0.explicit}) {
            if seen.insert(match.id).inserted {result.append(match)}
        }
        return result
    }
}
