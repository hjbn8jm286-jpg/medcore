import Foundation
import MedCoreCore

/// Read-only offline audit payload; never loads Store or prints knowledge content.
func checkLocalKnowledgeCoverage(data: Data) throws {
    struct Fixture: Decodable { let questions: [Question]; let points: [KnowledgePoint] }
    let fixture = try JSONDecoder().decode(Fixture.self, from: data)
    func report(_ questions: [Question], label: String) {
        var manual = 0, before = 0, after = 0, publicHits = 0, privateHits = 0, both = 0
        for q in questions {
            let matches = LocalKnowledgeMatcher.matches(question: q, points: fixture.points, subject: "人体解剖学", editionID: "9787524700302")
            if fixture.points.contains(where: { $0.questionReferences.contains(q.id) }) { before += 1 }
            if fixture.points.contains(where: { !$0.isPublic && $0.questionReferences.contains(q.id) }) { manual += 1 }
            if !matches.isEmpty { after += 1 }
            let pub = matches.contains { $0.point.isPublic }, pri = matches.contains { !$0.point.isPublic }
            if pub { publicHits += 1 }; if pri { privateHits += 1 }; if pub && pri { both += 1 }
        }
        print("\(label): questions=\(questions.count) rawStoredRefs=\(before) manualExplicit=\(manual) matchedAfter=\(after) public=\(publicHits) private=\(privateHits) both=\(both)")
    }
    func contentKey(_ q:Question)->String {
        let correct=q.kind == "单选" ? [q.answer] : (q.answerIndices ?? [q.answer]).sorted()
        return VerifiedTextbookLinks.hash(([q.prompt]+q.options+[q.kind,correct.map(String.init).joined(separator:","),q.answerText ?? ""]).map(LocalKnowledgeMatcher.normalize).joined(separator:"\u{1e}"))
    }
    let groups=Dictionary(grouping:fixture.questions,by:contentKey)
    var covered=0,privateGroups=0,publicGroups=0
    for questions in groups.values {
        let hits=questions.flatMap{LocalKnowledgeMatcher.matches(question:$0,points:fixture.points,subject:"人体解剖学",editionID:"9787524700302")}
        if !hits.isEmpty {covered+=1};if hits.contains(where:{$0.point.isPublic}){publicGroups+=1};if hits.contains(where:{!$0.point.isPublic}){privateGroups+=1}
    }
    print("Unique normalized content+key: total=\(groups.count) matched=\(covered) public=\(publicGroups) private=\(privateGroups)")
    print("Coverage pools: public=\(fixture.points.filter(\.isPublic).count) private=\(fixture.points.filter { !$0.isPublic }.count)")
    report(fixture.questions.filter { $0.packageNamespace == "E1CB0021-0000-4000-8000-000000000001" }, label: "approvedUrinary10")
    report(fixture.questions, label: "allAnatomy")
    for q in fixture.questions where q.packageNamespace == "E1CB0021-0000-4000-8000-000000000001" {
        let hits=LocalKnowledgeMatcher.matches(question:q,points:fixture.points,subject:"人体解剖学",editionID:"9787524700302")
        print("Urinary audit ID",q.localID,"public point IDs",hits.filter{$0.point.isPublic}.map{$0.point.id})
    }

}
