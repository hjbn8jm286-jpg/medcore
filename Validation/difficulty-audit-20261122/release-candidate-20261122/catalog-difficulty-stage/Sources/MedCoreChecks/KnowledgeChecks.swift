import Foundation
import MedCoreCore

func knowledgeChecks()async throws{
    let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let store=try Store(directory:root.appendingPathComponent("one"))
    let books=try await store.textbooks();let q=try await store.page(textbook:books[0])[0]
    var point=KnowledgePoint(title:"私人总结",body:"用户自己的理解",textbook:q.textbook,chapter:q.chapter,questionReferences:[q.id], editionID:"校验版次")
    try await store.saveKnowledge(point)
    let linked=try await store.privateKnowledge(question:q.id)
    try verify(linked.count==1 && !linked[0].isPublic)
    point.chapter="重新分类";try await store.saveKnowledge(point)
    let csv=Data("title,body,textbook,chapter,questionReferences\r\n导入标题,正文,教材,第一章,[]\r\n".utf8)
    let decoded=try KnowledgeExchange.decode(csv,format:"csv")
    let first=try await store.importKnowledge(decoded);let repeated=try await store.importKnowledge(decoded)
    try verify(first==1 && repeated==0)
    let backup=root.appendingPathComponent("backup.sqlite");try await store.writePersonalBackup(to:backup)
    let recovered=try Store(directory:root.appendingPathComponent("two"));try await recovered.restorePersonalBackup(from:backup)
    let rows=try await recovered.privateKnowledge();try verify(rows.count==2 && rows.contains{$0.editionID=="校验版次" && $0.chapter=="重新分类" && $0.questionReferences==[q.id]})
    try await recovered.deleteKnowledge(point)
    let after=try await recovered.privateKnowledge(question:q.id);try verify(after.isEmpty)
    var publicPoint=point;publicPoint.isPublic=true
    var rejected=false;do{try await store.saveKnowledge(publicPoint)}catch{rejected=true};try verify(rejected)
    rejected=false;do{try await store.deleteKnowledge(publicPoint)}catch{rejected=true};try verify(rejected)
    let fixture=KnowledgePoint(id:"read-only-test",title:"公共测试",body:"测试正文",textbook:"人体解剖学",chapter:"测试",isPublic:true)
    let before=try await store.privateKnowledge()
    let manifest=try await store.installAnatomyDevelopmentChapter([],knowledge:[fixture],chapterTitle:"独立公共知识测试",packageID:UUID(),chapterID:UUID(),medicallyReviewed:true)
    let publicRows=try await store.publicKnowledge(textbook:"人体解剖学 · 独立公共知识测试")
    let privateRows=try await store.privateKnowledge()
    try verify(publicRows.count==1 && publicRows[0].isPublic && publicRows[0].medicallyReviewed==true && before.count==privateRows.count && manifest.questionCount==0)
    try await store.removePackage(manifest.packageID)
    let retainedPrivate=try await store.privateKnowledge();try verify(retainedPrivate.count==privateRows.count)
    let batch = (0..<111).map { index in
        KnowledgePoint(title: "复习 \(index)", body: "课程摘要", textbook: index < 110 ? "教材甲" : "教材乙", questionReferences: [q.id])
    }
    for note in batch { try await store.saveKnowledge(note) }
    let choices = try await store.privateKnowledgeTitles(search: "复习", textbook: "教材甲", question: q.id)
    let ids = Set(choices.map(\.id))
    try verify(ids == Set(batch.prefix(110).map(\.id)))
    try await store.deletePrivateKnowledge(ids: ids)
    try await store.deletePrivateKnowledge(ids: ids)
    let remaining = try await store.privateKnowledgeTitles(search: "复习", textbook: "", question: q.id)
    try verify(remaining.map(\.id) == [batch[110].id])
    var cursor = "", deleted = Set<String>()
    while true {
        let page = try await store.knowledgeSyncRows(after: cursor)
        deleted.formUnion(page.filter(\.deleted).map { $0.point.id })
        guard page.count == 50, let last = page.last else { break }
        cursor = last.point.id
    }
    try verify(ids.isSubset(of: deleted))
    print("PASS: private knowledge CRUD, links, CSV import/dedup, backup restore, tombstone, public write/delete rejection")
}
