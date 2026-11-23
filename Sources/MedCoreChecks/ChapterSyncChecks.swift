import CryptoKit
import CSQLite
import Foundation
import MedCoreCore

/// 章节目录比对与下载安装检查（F1）。
///
/// 传输层用注入的 fetcher（按 URL 从字典取数据），因此不依赖网络；
/// 但签名、清单哈希、包身份、版本降级等校验全部走真实安装路径。
func chapterSyncChecks() async throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent("medcore-chapter-\(UUID().uuidString)")
    try fm.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }

    // 1. 造一个合法的章节包。
    let databaseURL = root.appendingPathComponent("chapter.sqlite")
    var db: OpaquePointer?
    guard sqlite3_open(databaseURL.path, &db) == SQLITE_OK else { throw StoreError.invalidInput }
    let hash = CryptoService.sha256(Data("章节题干".utf8))
    let sql = """
    PRAGMA user_version=1;
    CREATE TABLE questions(id INTEGER PRIMARY KEY,textbook TEXT NOT NULL,prompt TEXT NOT NULL,options TEXT NOT NULL,answer INTEGER NOT NULL,explanation TEXT NOT NULL,chapter TEXT NOT NULL,knowledge TEXT NOT NULL,kind TEXT NOT NULL,difficulty INTEGER NOT NULL,stem_hash TEXT NOT NULL UNIQUE);
    INSERT INTO questions VALUES(1,'章节包','章节题干','["甲","乙"]',0,'解析','第一章','知识点','单选',2,'\(hash)');
    """
    guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw StoreError.invalidInput }
    sqlite3_close(db)

    let key = Curve25519.Signing.PrivateKey()
    let packageID = UUID(), textbookID = UUID(), chapterID = UUID()
    let checksum = CryptoService.sha256(try Data(contentsOf: databaseURL))
    let manifest = try JSONEncoder().encode(PackageManifest(
        packageID: packageID, textbookID: textbookID, title: "章节包", contentVersion: 2,
        chapterID: chapterID, chapterTitle: "第一章", questionCount: 1, sha256: checksum))
    let signature = try key.signature(for: manifest)

    let base = URL(string: "https://catalog.example.com")!
    func chapter(package: UUID = packageID, chapter: UUID? = nil, version: Int? = 2) -> ChapterResource {
        ChapterResource(chapterID: chapter ?? chapterID, packageID: package, title: "第一章", version: version,
                        questionCount: 1, downloadBytes: 1024, installedBytes: 1024,
                        manifestURL: base.appendingPathComponent("manifest.json"),
                        signatureURL: base.appendingPathComponent("manifest.sig"),
                        databaseURL: base.appendingPathComponent("chapter.sqlite"))
    }

    // 2. 安装：fetcher 从内存字典取数据，走真实 installPackage 校验。
    let store = try Store(directory: root.appendingPathComponent("user"))
    let fetch: ChapterInstaller.Fetcher = { url in
        if url.lastPathComponent == "manifest.json" { return manifest }
        if url.lastPathComponent == "manifest.sig" { return signature }
        return try Data(contentsOf: databaseURL)
    }
    let installer = ChapterInstaller(fetch: fetch)
    let installedManifest = try await installer.install(chapter(), into: store, trustedPublisherKey: key.publicKey.rawRepresentation)
    try verify(installedManifest.packageID == packageID && installedManifest.contentVersion == 2)
    let resources = try await store.installedResources()
    try verify(resources.contains { $0.id == packageID && $0.version == 2 })
    // 章节包的展示名是「教材 · 章节」，与安装器一致。
    let pages = try await store.page(textbook: "章节包 · 第一章")
    try verify(pages.count == 1 && pages[0].prompt == "章节题干")

    // 3. 规划：已装 v2 的章节在目录里是 v3 → upgrade；全新章节 → install；同版 → current。
    let catalog = TextbookCatalog(textbookID: textbookID, title: "教材", catalogVersion: 1,
                                  chapters: [chapter(version: 3), chapter(package: UUID(), chapter: UUID(), version: 1)])
    try catalog.validate()
    let planned = ChapterPlanner.plan(catalog: catalog, installed: resources)
    try verify(planned.count == 2)
    try verify(planned[0].action == .upgrade && planned[0].installedVersion == 2)
    try verify(planned[1].action == .install && planned[1].installedVersion == 0)

    let currentCatalog = TextbookCatalog(textbookID: textbookID, title: "教材", catalogVersion: 2,
                                         chapters: [chapter(version: 2)])
    try currentCatalog.validate()
    let currentPlan = ChapterPlanner.plan(catalog: currentCatalog, installed: resources)
    try verify(currentPlan.count == 1 && currentPlan[0].action == .current)

    // 4. 目录把别的包塞进来：必须拒绝，且不落库。
    let impostor = ChapterInstaller(fetch: { url in
        if url.lastPathComponent == "manifest.json" { return manifest }
        if url.lastPathComponent == "manifest.sig" { return signature }
        return try Data(contentsOf: databaseURL)
    })
    var rejectedIdentity = false
    do { _ = try await impostor.install(chapter(package: UUID()), into: store,
                                        trustedPublisherKey: key.publicKey.rawRepresentation) }
    catch ChapterInstaller.InstallError.packageMismatch { rejectedIdentity = true }
    try verify(rejectedIdentity)

    // 5. 数据库被篡改：哈希校验失败，原包保持不变。
    let tampered = try Data(contentsOf: databaseURL) + Data([0x00])
    let tamperedInstaller = ChapterInstaller(fetch: { url in
        if url.lastPathComponent == "manifest.json" { return manifest }
        if url.lastPathComponent == "manifest.sig" { return signature }
        return tampered
    })
    var rejectedHash = false
    do { _ = try await tamperedInstaller.install(chapter(), into: store, trustedPublisherKey: key.publicKey.rawRepresentation) }
    catch { rejectedHash = true }
    try verify(rejectedHash)
    let stillThere = try await store.installedResources()
    try verify(stillThere.contains { $0.id == packageID && $0.version == 2 })

    print("PASS: chapter sync (plan install/upgrade/current, signed install, package mismatch and tampered database rejected)")
}
