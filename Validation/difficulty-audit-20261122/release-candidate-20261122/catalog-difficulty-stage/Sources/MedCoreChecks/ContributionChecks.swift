import Foundation
import MedCoreCore
import CSQLite

func contributionChecks() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let store = try Store(directory: root)
    let q = ExchangeQuestion(textbook: "投稿测试", prompt: "仅用于投稿测试", options: ["a","b"], answer: 0, explanation: "原创测试解析")
    _ = try await store.importQuestions([q])
    let rows = try await store.page(textbook: "私人 · 投稿测试")
    try await store.saveAnnotation(rows[0].id, value: .init(note: "不应包含的私人备注"))
    var rejected = false
    do { _ = try await store.prepareContribution(rows[0], source: "原创", rightsConfirmed: false) } catch { rejected = true }
    try verify(rejected)
    let id = try await store.prepareContribution(rows[0], source: "本人原创，允许公开", rightsConfirmed: true)
    let drafts = try await store.contributionDrafts()
    try verify(drafts.count == 1 && drafts[0].id == id)
    let preview = try await store.contributionQuestion(draftID: id)
    try verify(preview.textbook == "投稿测试" && preview.prompt == q.prompt && preview.sourceReference == nil && preview.translations == nil)
    rejected = false
    do { _ = try await store.prepareContribution(rows[0], source: "原创", rightsConfirmed: true) } catch { rejected = true }
    try verify(rejected)
    let publicRows = try await store.page(textbook: "人体解剖学 · 演示")
    rejected = false
    do { _ = try await store.prepareContribution(publicRows[0], source: "原创", rightsConfirmed: true) } catch { rejected = true }
    try verify(rejected)
    var db: OpaquePointer?
    guard sqlite3_open_v2(root.appendingPathComponent("private-v2.sqlite").path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { throw StoreError.invalidInput }
    defer { sqlite3_close(db) }
    var s: OpaquePointer?; defer { sqlite3_finalize(s) }
    guard sqlite3_prepare_v2(db, "SELECT snapshot,state,(SELECT count(*) FROM contribution_audit) FROM contribution_drafts", -1, &s, nil) == SQLITE_OK, sqlite3_step(s) == SQLITE_ROW else { throw StoreError.invalidInput }
    let snapshot = String(cString: sqlite3_column_text(s, 0))
    try verify(!snapshot.contains("不应包含的私人备注") && snapshot.contains("原创测试解析"))
    try verify(String(cString: sqlite3_column_text(s, 1)) == "local_draft" && sqlite3_column_int(s, 2) == 1)
    print("PASS: private-only contribution drafts, consent gate, duplicate rejection, snapshot privacy, atomic audit")
}
