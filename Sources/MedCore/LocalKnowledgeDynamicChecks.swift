#if DEBUG
import Foundation
import MedCoreCore

/// Synthetic lifecycle regression. Never opens the user's Store.
func checkLocalKnowledgeDynamic() async throws {
    func require(_ ok: Bool, _ label: String) throws {
        if !ok { throw OriginalTextError.invalid("Dynamic knowledge: " + label) }
    }
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("MedCore-DynamicKnowledge-" + UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = try Store(directory: root)
    try await BundledUrinaryQuestions.installIfNeeded(store: store)
    let question = try BundledUrinaryQuestions.all()[0]
    // Deliberately retain stale resources: lookup must refresh installation state.
    let oldResources = try await store.installedResources()
    func lookup() async throws -> [LocalKnowledgeMatcher.Match] {
        try await LocalKnowledgeLookup.matches(question: question, store: store, resources: oldResources)
    }
    try require(try await lookup().isEmpty, "empty initial pools")
    let package = UUID(), chapter = UUID()
    var publicPoint = KnowledgePoint(id: "dynamic-public", title: "肾的结构", body: "Synthetic fixture: 肾实质", textbook: "人体解剖学", chapter: "第四章 泌尿系统", isPublic: true, editionID: "9787524700302")
    _ = try await store.installAnatomyDevelopmentChapter([], knowledge: [publicPoint], chapterTitle: "动态知识测试", packageID: package, chapterID: chapter)
    var privatePoint = KnowledgePoint(id: "dynamic-private", title: "肾的结构", body: "Synthetic fixture: 肾实质", textbook: "人体解剖学", chapter: "第四章 泌尿系统", editionID: "9787524700302")
    try await store.saveKnowledge(privatePoint)
    let both = try await lookup()
    try require(both.contains { $0.point.id == publicPoint.id && $0.point.isPublic } && both.contains { $0.point.id == privatePoint.id && !$0.point.isPublic }, "new public and private appear without binary update")
    privatePoint.title = "喉软骨的结构"; privatePoint.body = "Synthetic unrelated fixture"
    try await store.saveKnowledge(privatePoint)
    try require(!(try await lookup()).contains { $0.point.id == privatePoint.id && !$0.point.isPublic }, "rename/body edit removes stale private hit")
    privatePoint.title = "肾的结构"; privatePoint.body = "Synthetic fixture: 肾实质"
    try await store.saveKnowledge(privatePoint)
    try require((try await lookup()).contains { $0.point.id == privatePoint.id && !$0.point.isPublic }, "private restore appears")
    try await store.deleteKnowledge(privatePoint)
    try require(!(try await lookup()).contains { $0.point.id == privatePoint.id && !$0.point.isPublic }, "private delete removes stale hit")
    publicPoint.title = "喉软骨的结构"; publicPoint.body = "Synthetic unrelated fixture"
    _ = try await store.installAnatomyDevelopmentChapter([], knowledge: [publicPoint], chapterTitle: "动态知识测试", packageID: package, chapterID: chapter)
    try require(try await lookup().isEmpty, "public package update and unrelated content remove stale hits")
    try await store.removePackage(package)
    try require(try await lookup().isEmpty, "removed resource stays absent")
    print("Dynamic knowledge: empty/add both/rename/restore/delete/public update/remove passed; synthetic temporary Store only")
}
#endif
