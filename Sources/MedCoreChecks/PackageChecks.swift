import Foundation
import CryptoKit
import CSQLite
import MedCoreCore

func packageChecks() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let source = root.appendingPathComponent("source.sqlite")
    var db: OpaquePointer?
    guard sqlite3_open(source.path, &db) == SQLITE_OK else { throw StoreError.invalidInput }
    let hash = CryptoService.sha256(Data("测试题干".utf8))
    let sql = """
    PRAGMA user_version=1;
    CREATE TABLE questions(id INTEGER PRIMARY KEY,textbook TEXT NOT NULL,prompt TEXT NOT NULL,options TEXT NOT NULL,answer INTEGER NOT NULL,explanation TEXT NOT NULL,chapter TEXT NOT NULL,knowledge TEXT NOT NULL,kind TEXT NOT NULL,difficulty INTEGER NOT NULL,stem_hash TEXT NOT NULL UNIQUE);
    CREATE INDEX scope_page ON questions(chapter,kind,difficulty,id);
    CREATE TABLE knowledge_points(id TEXT PRIMARY KEY,title TEXT NOT NULL,body TEXT NOT NULL,chapter TEXT NOT NULL,question_ids TEXT NOT NULL);
    INSERT INTO knowledge_points VALUES('point-1','公共知识测试','测试正文，不作医学内容','第一章','[1]');
    INSERT INTO questions VALUES(1,'发布时名称','测试题干','["a","b"]',0,'解析','第一章','知识点','单选',2,'\(hash)');
    """
    guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw StoreError.invalidInput }
    sqlite3_close(db)
    let packageID = UUID(); let textbookID = UUID(); let key = Curve25519.Signing.PrivateKey()
    let checksum = CryptoService.sha256(try Data(contentsOf: source))
    func manifest(_ version: Int, title: String = "正式包测试", checksum override: String? = nil) throws -> Data {
        try JSONEncoder().encode(PackageManifest(packageID: packageID, textbookID: textbookID, title: title, contentVersion: version, questionCount: 1, sha256: override ?? checksum))
    }
    let store = try Store(directory: root.appendingPathComponent("user"))
    let first = try manifest(1)
    _ = try await store.installPackage(database: source, manifest: first, signature: key.signature(for: first), trustedPublisherKey: key.publicKey.rawRepresentation)
    let inventory = try await store.installedResources()
    try verify(inventory.count == 1 && inventory[0].fileAvailable && inventory[0].diskBytes > 0 && inventory[0].questionCount == 1)
    let page = try await store.page(textbook: "正式包测试")
    try verify(page.count == 1 && page[0].id == packageID.uuidString + ":1")
    let publicPoints = try await store.publicKnowledge(textbook: "正式包测试", question: page[0].id)
    try verify(publicPoints.count == 1 && publicPoints[0].isPublic && publicPoints[0].questionReferences == [page[0].id])
    let privateBackup = root.appendingPathComponent("private-backup.sqlite")
    try await store.writePersonalBackup(to: privateBackup)
    var checkDB: OpaquePointer?; var checkStatement: OpaquePointer?
    guard sqlite3_open_v2(privateBackup.absoluteString + "?immutable=1", &checkDB, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil) == SQLITE_OK else { throw StoreError.invalidInput }
    guard sqlite3_prepare_v2(checkDB, "SELECT count(*) FROM sqlite_master WHERE name='knowledge_points'", -1, &checkStatement, nil) == SQLITE_OK, sqlite3_step(checkStatement) == SQLITE_ROW else { throw StoreError.invalidInput }
    try verify(sqlite3_column_int(checkStatement, 0) == 0)
    sqlite3_finalize(checkStatement); sqlite3_close(checkDB)
    try await store.answer(page[0], choice: 1)
    try await store.saveAnnotation(page[0].id, value: .init(note: "更新后保留", favorite: true))
    let second = try manifest(2, title: "教材更名")
    _ = try await store.installPackage(database: source, manifest: second, signature: key.signature(for: second), trustedPublisherKey: key.publicKey.rawRepresentation)
    let updated = try await store.page(textbook: "教材更名", mistakes: true)
    try verify(updated.count == 1 && updated[0].id == page[0].id)
    let annotation = try await store.annotation(updated[0].id)
    try verify(annotation.note == "更新后保留")
    var rejected = false
    do { _ = try await store.installPackage(database: source, manifest: first, signature: key.signature(for: first), trustedPublisherKey: key.publicKey.rawRepresentation) } catch PackageError.downgrade { rejected = true }
    try verify(rejected)
    rejected = false
    let bad = try manifest(3, checksum: String(repeating: "0", count: 64))
    do { _ = try await store.installPackage(database: source, manifest: bad, signature: key.signature(for: bad), trustedPublisherKey: key.publicKey.rawRepresentation) } catch PackageError.checksum { rejected = true }
    try verify(rejected)
    rejected = false
    do { _ = try await store.installPackage(database: source, manifest: second, signature: Data(repeating: 0, count: 64), trustedPublisherKey: key.publicKey.rawRepresentation) } catch PackageError.invalidSignature { rejected = true }
    try verify(rejected)
    let reopened = try Store(directory: root.appendingPathComponent("user"))
    let restored = try await reopened.page(textbook: "教材更名")
    try verify(restored.first?.id == page[0].id)
    let chapterPackage = UUID(); let chapter = UUID()
    let chapterManifest = try JSONEncoder().encode(PackageManifest(packageID: chapterPackage, textbookID: textbookID, title: "教材更名", contentVersion: 1, chapterID: chapter, chapterTitle: "第二章", questionCount: 1, sha256: checksum))
    do {
        _ = try await store.installPackage(database: source, manifest: chapterManifest, signature: key.signature(for: chapterManifest), trustedPublisherKey: key.publicKey.rawRepresentation)
        throw StoreError.invalidInput
    } catch is PublicDuplicate {}
    let titles=try await store.textbooks()
    try verify(!titles.contains("教材更名 · 第二章") && titles.contains("教材更名"))
    let original = ExchangeQuestion(textbook:"人体解剖学",prompt:"测试题干",options:["b","a"],answer:0,explanation:"复核")
    let existing = ExchangeQuestion(textbook:"人体解剖学",prompt:"独立题目",options:["甲","乙"],answer:0,explanation:"解析")
    _ = try await store.installAnatomyDevelopmentChapter([existing],chapterTitle:"独立章",packageID:chapterPackage,chapterID:chapter)
    do {
        _ = try await store.installAnatomyDevelopmentChapter([original],chapterTitle:"独立章",packageID:chapterPackage,chapterID:chapter)
        throw StoreError.invalidInput
    } catch PublicDuplicate.conflicting {}
    let preserved=try await store.page(textbook:"人体解剖学 · 独立章")
    try verify(preserved.count==1 && preserved.first?.prompt==existing.prompt)
    try await store.removePackage(chapterPackage)
    let retained = try await store.annotation(page[0].id)
    try verify(retained.note == "更新后保留")
    print("PASS: signed package install, rename/update identity, private data preservation, downgrade/checksum/signature rejection, reopen, independent chapter install/removal")
}
