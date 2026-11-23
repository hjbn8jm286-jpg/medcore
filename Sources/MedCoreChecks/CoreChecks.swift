import MedCoreCore
import CSQLite
import Foundation

@main enum CoreChecks {
    @MainActor static func main() async throws {
        if CommandLine.arguments.contains("--account-integration-only") {
            try await accountIntegrationChecks(); return
        }
        if CommandLine.arguments.contains("--answer-validation-only") {
            try await answerValidationChecks()
            return
        }
        if CommandLine.arguments.dropFirst().first == "--live-medical-review" {
            let args = CommandLine.arguments
            guard args.count == 4, let provider = ReviewProvider(rawValue: args[2]) else {
                throw ExchangeError.invalid("Usage: MedCoreChecks --live-medical-review <provider> <model>")
            }
            try await MedicalReviewCase.evaluate(provider: provider, model: args[3])
            return
        }
        if CommandLine.arguments.contains("--personal-backup-only") {
            try await personalBackupChecks()
            try await examSnapshotBackupChecks()
            return
        }
        if CommandLine.arguments.contains("--google-oauth-only") {
            try googleOAuthChecks()
            return
        }
        // 运维入口：对指定缓存目录执行一次巡检（搬迁 + 清理），返回真实耗时。
        if let index = CommandLine.arguments.firstIndex(of: "--cache-audit"), index + 1 < CommandLine.arguments.count {
            let root = URL(fileURLWithPath: CommandLine.arguments[index + 1], isDirectory: true)
            let limits = CacheCapacityPolicy.Limits(maximumEntries: 100_000, maximumBytes: 268_435_456)
            let started = Date()
            let result = TranslationCacheStorage(root: root).audit(limits: limits)
            let elapsed = String(format: "%.2f", Date().timeIntervalSince(started))
            print("audit entries=\(result.entries) bytes=\(result.bytes) migrated=\(result.migrated) elapsed=\(elapsed)s")
            return
        }
        if CommandLine.arguments.contains("--chapter-sync-only") {
            try await chapterSyncChecks()
            return
        }
        if CommandLine.arguments.contains("--paper-bench-only") {
            try await paperBenchmarkChecks()
            return
        }
        if CommandLine.arguments.contains("--pdf-only") {
            try questionPDFChecks()
            return
        }
        if CommandLine.arguments.contains("--diagnostics-only") {
            try await diagnosticsChecks()
            return
        }
        if CommandLine.arguments.contains("--app-update-only") {
            try appUpdateChecks()
            return
        }
        if CommandLine.arguments.contains("--e2e-sync-only") {
            try await e2eSyncChecks()
            return
        }
        if CommandLine.arguments.contains("--similar-only") {
            try await similarQuestionChecks()
        try intelliLevelChecks()
        try await questionLevelChecks()
            return
        }
        if CommandLine.arguments.contains("--fts-scale-only") {
            try await searchIndexScaleChecks()
            return
        }
        if CommandLine.arguments.contains("--fts-only") {
            try await searchIndexIntegrationChecks()
            return
        }
        if CommandLine.arguments.contains("--prewarm-only") {
            try await vectorPrewarmChecks()
            return
        }
        if CommandLine.arguments.contains("--vector-only") {
            try questionVectorStoreChecks()
            return
        }
        if CommandLine.arguments.contains("--search-bench-only") {
            try await searchBenchmarkChecks()
            return
        }
        if CommandLine.arguments.contains("--search-index-only") {
            try searchIndexChecks()
            return
        }
        if CommandLine.arguments.contains("--resource-only") {
            try await resourceStabilityChecks()
            return
        }
        if CommandLine.arguments.contains("--package-diagnose") {
            try await packageDiagnose()
            return
        }
        if CommandLine.arguments.contains("--cache-policy-only") {
            try cacheCapacityPolicyChecks()
            try translationCacheLayoutChecks()
            try translationCacheStorageChecks()
            return
        }
        try cacheCapacityPolicyChecks()
        try translationCacheLayoutChecks()
        try translationCacheStorageChecks()
        try await resourceStabilityChecks()
        try searchIndexChecks()
        try questionVectorStoreChecks()
        try await vectorPrewarmChecks()
        try await searchIndexIntegrationChecks()
        try await similarQuestionChecks()
        try intelliLevelChecks()
        try await questionLevelChecks()
        try appUpdateChecks()
        try questionPDFChecks()
        try await chapterSyncChecks()
        try await diagnosticsChecks()
        try googleOAuthChecks()
        try await answerValidationChecks()
        try await materialQuizChecks()
        try await syncChecks()
        try await knowledgeSyncAdapterChecks()
        try await knowledgeChecks()
        try await examParserChecks()
        try await mistakeStreakChecks()
        try await browseChecks()
        try await reviewImportChecks(includeCredentials: !CommandLine.arguments.contains("--offline-regression"))
        try await resourcePlanningChecks()
        try await physicalIsolationAndPersonalPersistence()
        try await migrationChecks()
        try await exchangeChecks()
        try await serviceChecks()
        try await packageChecks()
        try await contributionChecks()
        try await personalBackupChecks()
        try await examSnapshotBackupChecks()
        print("PASS: physical isolation, namespace collisions, migrations, future-version rejection, personal persistence")
    }
}
func verify(_ condition: Bool, file: StaticString = #fileID, line: UInt = #line) throws {
    if !condition { throw NSError(domain: "MedCore.Check at \(file):\(line)", code: 1) }
}
func physicalIsolationAndPersonalPersistence() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let store = try Store(directory: root)
    let books = try await store.textbooks()
    try verify(books.count == 2)
    let first = try await store.page(textbook: books[0])
    let other = try await store.page(textbook: books[1])
    try verify(first.count == 1 && other.count == 1)
    try verify(first[0].id != other[0].id)
    let q = first[0]
    try await store.answer(q, choice: -1)
    let wrong = try await store.page(textbook: books[0], mistakes: true)
    try verify(wrong.map(\.id) == [q.id])
    try await store.saveAnnotation(q.id, value: .init(note: "含引号 ' 的个人备注", favorite: true, mastered: true))
    let reopened = try Store(directory: root)
    let note = try await reopened.annotation(q.id)
    try verify(note.favorite && note.mastered)
    try verify(note.note == "含引号 ' 的个人备注")
    let files = try FileManager.default.contentsOfDirectory(atPath: root.path)
    try verify(files.filter { $0.hasSuffix(".sqlite") && !["search-personal.sqlite","search-published.sqlite"].contains($0) }.count == 3)
    let paper = try await reopened.paper(textbook: books[0], count: 20, mistakes: true)
    try verify(paper.count == 1)
}

func migrationChecks() async throws {
    try verify(QuestionIdentity.reference(package: "A", localID: 1) != QuestionIdentity.reference(package: "B", localID: 1))
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    var db: OpaquePointer?
    guard sqlite3_open(root.appendingPathComponent("private-v2.sqlite").path, &db) == SQLITE_OK else { throw CocoaError(.fileWriteUnknown) }
    func sql(_ text: String) throws {
        guard sqlite3_exec(db, text, nil, nil, nil) == SQLITE_OK else { throw CocoaError(.fileWriteUnknown) }
    }
    try sql("""
    CREATE TABLE annotations(question_id INTEGER PRIMARY KEY,note TEXT NOT NULL,favorite INTEGER NOT NULL,mastered INTEGER NOT NULL);
    INSERT INTO annotations VALUES(1,'migration preserved',1,0);
    """)
    sqlite3_close(db)
    let store = try Store(directory: root)
    let ref = QuestionIdentity.reference(package: "人体解剖学 · 演示", localID: 1)
    let annotation = try await store.annotation(ref)
    try verify(annotation.note == "migration preserved")
    let again = try Store(directory: root)
    let repeated = try await again.annotation(ref)
    try verify(repeated.favorite)
    let future = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: future, withIntermediateDirectories: true)
    guard sqlite3_open(future.appendingPathComponent("private-v2.sqlite").path, &db) == SQLITE_OK else { throw CocoaError(.fileWriteUnknown) }
    try sql("PRAGMA user_version=999")
    sqlite3_close(db)
    var rejected = false
    do { _ = try Store(directory: future) } catch { rejected = true }
    try verify(rejected)
}

func exchangeChecks() async throws {
    let q = ExchangeQuestion(textbook: "测试教材", prompt: "含逗号,制表符\t和换行\n以及引号\"", options: ["A,选项", "B\n选项"], answer: 1, explanation: "解析\"\n第二行")
    for format in [QuestionExchange.Format.json, .csv, .tsv] {
        let data = try QuestionExchange.encode([q], format: format, teacher: true)
        let decoded = try QuestionExchange.decode(data, format: format)
        try verify(decoded.count == 1 && decoded[0].prompt == q.prompt && decoded[0].options == q.options && decoded[0].explanation == q.explanation)
    }
    for ext in StructuredExport.extensions {
        let teacher = try StructuredExport.encode([q], extension:ext, teacher:true)
        let student = try StructuredExport.encode([q], extension:ext, teacher:false)
        try verify(!String(decoding:student,as:UTF8.self).contains("解析"))
        if ext == "xml" {
            let xml = try XMLDocument(data:teacher)
            try verify(try xml.nodes(forXPath:"/questions/question/prompt").first?.stringValue == q.prompt)
            let clean = try XMLDocument(data:student)
            try verify(try clean.nodes(forXPath:"//answer|//explanation").isEmpty)
        } else {
            let line = String(decoding:teacher,as:UTF8.self).components(separatedBy:"  - ")[1]
            let row = try JSONDecoder().decode(ExchangeQuestion.self,from:Data(line.utf8))
            try verify(row.options == q.options && row.prompt == q.prompt)
        }
    }
    let student = try QuestionExchange.encode([q], format: .txt, teacher: false)
    try verify(!String(decoding: student, as: UTF8.self).contains("解析"))
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let store = try Store(directory: root)
    let count = try await store.importQuestions([q,q])
    try verify(count == 1)
    let again = try await store.importQuestions([q])
    try verify(again == 0)
    let page = try await store.page(textbook: "私人 · 测试教材")
    try verify(page.count == 1 && page[0].prompt == q.prompt)
    try await store.answer(page[0], choice: 0)
    let wrong = try await store.page(textbook: "私人 · 测试教材", mistakes: true)
    try verify(wrong.count == 1)
    var invalid = q; invalid.answer = 99
    var rejected = false
    do { _ = try await store.importQuestions([ExchangeQuestion(textbook: "测试教材", prompt: "应回滚的新题", options: ["a","b"], answer: 0, explanation: ""), invalid]) } catch { rejected = true }
    try verify(rejected)
    let after = try await store.page(textbook: "私人 · 测试教材")
    try verify(after.count == 1)
    print("PASS: JSON/CSV/TSV round trips, student redaction, duplicate imports, private mistakes, invalid batch rejection")
}

func resourcePlanningChecks() async throws {
    let plans = SubjectResourcePlan.builtIn
    try verify(plans.count == 47 && Set(plans.map(\.title)).count == plans.count && plans.allSatisfy { $0.minimumQuestionsPerEdition >= 100_000 } && Set(plans.map(\.id)).count == plans.count)
    try verify(Set(SubjectResourcePlan.categories.map(\.id)).count == SubjectResourcePlan.categories.count)
    let specialties = Set(plans.filter { $0.clinicalGroup == "针灸分科" || $0.clinicalGroup == "推拿分科" }.map(\.title))
    try verify(specialties == Set(["经络腧穴学", "刺法灸法学", "针灸治疗学", "实验针灸学", "各家针灸学说", "针灸推拿医籍选读", "推拿手法学", "推拿功法学", "推拿治疗学", "小儿推拿学"]))
    for title in ["医学影像学", "中医诊断学", "方剂学", "中药学", "生理学"] { try verify(plans.contains { $0.title == title && $0.minimumQuestionsPerEdition >= 100_000 }) }
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let store = try Store(directory: root)
    let before = try FileManager.default.contentsOfDirectory(atPath: root.path).sorted()
    let inventory = try await store.installedResources()
    try verify(inventory.isEmpty)
    let after = try FileManager.default.contentsOfDirectory(atPath: root.path).sorted()
    try verify(before == after)
    print("PASS: \(plans.count) textbook plans, >=100k target per edition, no placeholder resource allocation")
}
