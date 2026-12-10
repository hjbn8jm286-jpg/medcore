import Foundation
import MedCoreCore

/// Synthetic disposable stores only. No network, real library, or keychain access.
func accountIntegrationChecks() async throws {
    let root=FileManager.default.temporaryDirectory.appendingPathComponent("medcore-integration-"+UUID().uuidString)
    defer { try? FileManager.default.removeItem(at:root) }
    let library = try Store(directory: root.appendingPathComponent("library"))
    let first = CryptoService.sha256(Data("fixture-a".utf8))
    let second = CryptoService.sha256(Data("fixture-b".utf8))
    let accountA = try await library.library(forAccount: first)
    let accountB = try await library.library(forAccount: second)
    let guest = try await library.library(forAccount: nil)
    try verify(accountA.folder != accountB.folder && guest.folder != accountA.folder)
    let question = ExchangeQuestion(textbook: "隔离", prompt: "账号 A 的练习题", options: ["甲","乙"], answer: 0, explanation: "")
    try verify(try await accountA.importQuestions([question]) == 1)
    let title = "私人 · 隔离"
    guard let row = try await accountA.page(textbook: title).first else { throw StoreError.invalidInput }
    try await accountA.recordAnswer(row, choice: 1, elapsed: 4)
    try await accountA.saveAnnotation(row.id, value: .init(note: "A fixture", favorite: true))
    let point = KnowledgePoint(title:"知识点 A", body:"QA", textbook:title, chapter:"一")
    try await accountA.saveKnowledge(point)
    try await accountA.addMistake(row.id)
    try verify(try await accountA.privateSyncOwnership(scope:first, claim:true))
    let metadataTitle = "私人 · 独立教材"
    try await accountA.savePrivateTextbook(.init(title:metadataTitle, summary:"QA"),scope:first)
    for other in [accountB, guest] {
        try verify(try await other.page(textbook: title).isEmpty)
        try verify(try await other.recentAttempts().isEmpty)
        try verify(try await other.annotation(row.id).note != "A fixture")
        try verify(try await !other.annotation(row.id).favorite)
        try verify(try await !other.isMistake(row.id))
        try verify(try await other.privateKnowledge().isEmpty)
        try verify(try await !other.textbooks().contains(metadataTitle))
        try await other.removeMistake(row.id)
        try await other.deletePrivateKnowledge(ids:[point.id])
        try await other.saveAnnotation(row.id, value: .init(note: "other fixture"))
    }
    let reopened = try await library.library(forAccount: first)
    try verify(try await reopened.annotation(row.id).note == "A fixture")
    try verify(try await reopened.recentAttempts().count == 1)
    try verify(try await reopened.isMistake(row.id))
    try verify(try await reopened.annotation(row.id).favorite)
    try verify(try await reopened.privateKnowledge().contains { $0.id == point.id })
    try verify(try await reopened.textbooks().contains(metadataTitle))
    print("PASS integration: account A/B/guest switch, reopen, same-resource annotation writes, question, knowledge, mistake, note, favorite, textbook metadata and progress isolation")
    let records = (0..<10000).map { ExchangeQuestion(textbook:"查询基准", prompt:"query fixture "+String($0), options:["A","B"], answer:0, explanation:"") }
    try verify(try await accountA.importQuestions(records) == records.count)
    var cursor: Int64 = 0
    var fetched = 0
    let started = Date()
    repeat {
        let page = try await accountA.page(textbook:"私人 · 查询基准", after:cursor)
        guard let last = page.last else { break }
        cursor = last.localID
        fetched += page.count
    } while true
    try verify(fetched == records.count)
    print("PASS integration: paged 10000/10000 native questions in", -started.timeIntervalSinceNow, "s")
    let a=try Store(directory:root.appendingPathComponent("a"))
    let b=try Store(directory:root.appendingPathComponent("b"))
    let scope="dedicated-disposable-native-qa"
    try verify(try await a.privateSyncOwnership(scope:scope,claim:true))
    try verify(try await b.privateSyncOwnership(scope:scope,claim:true))
    try verify(try await a.privateSyncOwnership(scope:"other-account",claim:true)==false)
    let ref=UUID().uuidString+":7"
    try await a.saveAnnotation(ref,value:.init(note:"private QA note",favorite:true,mastered:true))
    let l1=try SyncLedger(directory:root.appendingPathComponent("v1"),userID:"qa")
    let legacy=BusinessSyncAdapter(store:a,ledger:l1,userID:"qa",deviceID:"mac",scope:scope,syncProtocol:1)
    try await legacy.captureLocalChanges()
    guard let original=try await l1.record(entity:.annotation,id:ref) else { throw SyncFailure.invalidRecord }
    let object=try JSONSerialization.jsonObject(with:original.payload) as! [String:Any]
    let values=object["values"] as! [String:Any]
    try verify(values["favorite"] as? String=="1")
    try verify(try await l1.records(entity:.favorite).isEmpty)
    try verify(try await l1.records(entity:.privateTextbook).isEmpty)
    print("PASS integration: protocol 1 preserves legacy favorite in annotations; no v2 entities")
    let lb=try SyncLedger(directory:root.appendingPathComponent("b-v1"),userID:"qa")
    let legacyB=BusinessSyncAdapter(store:b,ledger:lb,userID:"qa",deviceID:"b",scope:scope,syncProtocol:1)
    try await legacyB.applyRemote(original,expectedLocalRevision:nil)
    try await lb.acceptRemote(original,expectedLocalRevision:nil)
    let restored=try await b.annotation(ref)
    try verify(restored.favorite && restored.note=="private QA note" && restored.mastered)
    var deleted=original;deleted.isDeleted=true;deleted.revision=UUID()
    try await legacyB.applyRemote(deleted,expectedLocalRevision:original.revision)
    try verify(try await b.annotation(ref).favorite==false)
    print("PASS integration: legacy annotation restore and full-row tombstone")
    let l2=try SyncLedger(directory:root.appendingPathComponent("v2"),userID:"qa")
    let modern=BusinessSyncAdapter(store:a,ledger:l2,userID:"qa",deviceID:"mac",scope:scope,syncProtocol:2)
    try await a.savePrivateTextbook(.init(title:"私人 · QA教材",summary:"only synthetic metadata"),scope:scope)
    try await modern.captureLocalChanges()
    guard let favorite=try await l2.record(entity:.favorite,id:ref), let note=try await l2.record(entity:.annotation,id:ref) else {throw SyncFailure.invalidRecord}
    let modernObject=try JSONSerialization.jsonObject(with:note.payload) as! [String:Any]
    let modernValues=modernObject["values"] as! [String:Any]
    try verify(modernValues["favorite"]==nil)
    try verify(try await l2.records(entity:.privateTextbook).count==1)
    let lb2=try SyncLedger(directory:root.appendingPathComponent("b-v2"),userID:"qa")
    let modernB=BusinessSyncAdapter(store:b,ledger:lb2,userID:"qa",deviceID:"b",scope:scope,syncProtocol:2)
    try await modernB.applyRemote(favorite,expectedLocalRevision:nil)
    try await lb2.acceptRemote(favorite,expectedLocalRevision:nil)
    try await modernB.applyRemote(note,expectedLocalRevision:nil)
    try await lb2.acceptRemote(note,expectedLocalRevision:nil)
    try verify(try await b.annotation(ref).favorite)
    var removeFavorite=favorite;removeFavorite.isDeleted=true;removeFavorite.revision=UUID()
    try await modernB.applyRemote(removeFavorite,expectedLocalRevision:favorite.revision)
    let after=try await b.annotation(ref)
    try verify(!after.favorite && after.note=="private QA note" && after.mastered)
    print("PASS integration: v2 independent favorites/notes, noncascading tombstone, textbook metadata capture")
    var denied=false
    let foreign=BusinessSyncAdapter(store:a,ledger:l2,userID:"other",deviceID:"b",scope:"other-account",syncProtocol:2)
    do { try await foreign.captureLocalChanges() } catch SyncFailure.invalidAccount { denied=true }
    try verify(denied)
    print("PASS integration: wrong-account business-store ownership rejected")
    let backup=root.appendingPathComponent("snapshot.sqlite")
    try await a.writePersonalBackup(to:backup)
    let c=try Store(directory:root.appendingPathComponent("restore"))
    try await c.restorePersonalBackup(from:backup)
    try verify(try await c.textbooks().contains("私人 · QA教材"))
    try verify(try await c.annotation(ref).favorite)
    print("PASS integration: private textbook metadata and favorite survive isolated backup/restore")
    try verify(MedCoreRuntimeProfile.defaultEndpoint=="https://api.getmedcore.com")
    try verify(MedCoreRuntimeProfile.qaBundleIdentifier != "app.medcore.mac")
    try verify(MedCoreRuntimeProfile.qaKeychainService != MedCoreRuntimeProfile.productionKeychainService)
    try verify(MedCoreRuntimeProfile.qaStoreFolderName != MedCoreRuntimeProfile.productionStoreFolderName)
    print("PASS integration: default endpoint and QA namespace constants are separate")
}
