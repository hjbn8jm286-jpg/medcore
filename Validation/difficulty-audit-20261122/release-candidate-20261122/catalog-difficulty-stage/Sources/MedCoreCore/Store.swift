import Foundation
import CSQLite
import CryptoKit

public struct Question: Identifiable, Codable, Sendable {
    public var catalogEditionID: String? = nil
    public var developmentOnly: Bool = false
    public var medicallyReviewed: Bool = false
    public var answerIndices: [Int]? = nil
    public var translations: [String:LocalizedQuestion]? = nil
    public var scoringPoints: [String]? = nil
    public var answerText: String? = nil
    public var sourceReference: String? = nil
    public let packageNamespace: String?
    public let localID: Int64
    public let textbook: String
    public let prompt: String
    public let options: [String]
    public let answer: Int
    public let explanation: String
    public var chapter: String = ""
    public var knowledge: String = ""
    public var kind: String = "单选"
    public var difficulty: Int = 1
    public var needsAnswerKey: Bool { answer == -1 && answerIndices == [] && ["单选","多选","判断"].contains(kind) }
    // Stable namespace + publisher id; unaffected by the currently attached package.
    public var id: String { packageNamespace.map { $0 + ":" + String(localID) } ?? QuestionIdentity.reference(package: textbook, localID: localID) }
}

public enum QuestionIdentity {
    public static func reference(package: String, localID: Int64) -> String {
        let namespace = SHA256.hash(data: Data(package.utf8)).map { String(format: "%02x", $0) }.joined()
        return namespace + ":" + String(localID)
    }
}

// All database work is serialized away from the UI executor.
public actor Store {
    let connection: SQLiteConnection
    var db: OpaquePointer? { connection.handle }
    public nonisolated let folder: URL
    var topicFile: String?
    var reviewMilestoneCount: Int?
    var reviewBlock: (end: String, report: PracticeReport)?
    var activeBook: String?
    var activeNamespace: String?
    var activePackageSchema = 1
    private var activeDifficulty: ReviewedDifficultyOverlay.VerifiedPackage?
    private var difficultyCache: [String:ReviewedDifficultyOverlay.VerifiedPackage] = [:]
    private var difficultyTableReady = false
    var activeDevelopmentOnly = false
    var activeMedicallyReviewed = false
    public init(directory: URL? = nil) throws {
        let folder = try directory ?? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true).appendingPathComponent(MedCoreRuntimeProfile.applicationSupportName)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        self.folder = folder
        var opened: OpaquePointer?
        let status = sqlite3_open_v2(folder.appendingPathComponent("private-v2.sqlite").path, &opened, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_URI, nil)
        self.connection = SQLiteConnection(opened)
        let db = opened
        guard status == SQLITE_OK else { throw CocoaError(.fileReadUnknown) }
        sqlite3_busy_timeout(db,10000)
        for visibility in ["personal","published"] { SemanticIndex.register(db: db, directory: folder, visibility: visibility) }
        AnatomyTopics.register(db)
        ReviewedQuestions.register(db)
        try DatabaseMigrations.validateVersion(db)
        try PersonalExamArchive.coordinated { try PersonalExamArchive.recover(root: folder, db: db) }
        try Self.execute(db,"CREATE TABLE IF NOT EXISTS question_archive(reference TEXT PRIMARY KEY,prompt TEXT NOT NULL); CREATE TABLE IF NOT EXISTS search_open_counts(reference TEXT PRIMARY KEY, opens INTEGER NOT NULL)")
        try Self.execute(db, """
        PRAGMA journal_mode=WAL;
        PRAGMA foreign_keys=ON;
        CREATE TABLE IF NOT EXISTS questions(id INTEGER PRIMARY KEY, textbook TEXT NOT NULL, prompt TEXT NOT NULL, options TEXT NOT NULL, answer INTEGER NOT NULL, explanation TEXT NOT NULL, visibility TEXT NOT NULL DEFAULT 'private');
        CREATE INDEX IF NOT EXISTS question_package_page ON questions(textbook, id);
        CREATE TABLE IF NOT EXISTS attempts(id TEXT PRIMARY KEY, question_id INTEGER NOT NULL, choice INTEGER NOT NULL, correct INTEGER NOT NULL, created REAL NOT NULL);
        CREATE INDEX IF NOT EXISTS attempt_question ON attempts(question_id, created);
        CREATE TABLE IF NOT EXISTS mistakes(question_id INTEGER PRIMARY KEY, updated REAL NOT NULL);
        CREATE TABLE IF NOT EXISTS outbox(id TEXT PRIMARY KEY, payload TEXT NOT NULL, created REAL NOT NULL);
        """)
        try Self.execute(db, """
        CREATE TABLE IF NOT EXISTS annotations(question_id INTEGER PRIMARY KEY, note TEXT NOT NULL DEFAULT '', favorite INTEGER NOT NULL DEFAULT 0, mastered INTEGER NOT NULL DEFAULT 0);
        CREATE TABLE IF NOT EXISTS packages(name TEXT PRIMARY KEY, filename TEXT NOT NULL UNIQUE);
        CREATE TABLE IF NOT EXISTS migration_log(name TEXT PRIMARY KEY);
        """)
        // Preserve prior prototype records; the original database remains an untouched backup.
        let legacy = folder.appendingPathComponent("medcore.sqlite")
        if FileManager.default.fileExists(atPath: legacy.path) {
            try Self.execute(db, "ATTACH DATABASE '\(legacy.path.replacingOccurrences(of: "'", with: "''"))' AS legacy")
            try Self.execute(db, """
            BEGIN IMMEDIATE;
            INSERT OR IGNORE INTO attempts(id,question_id,choice,correct,created) SELECT id,question_id,choice,correct,created FROM legacy.attempts WHERE NOT EXISTS(SELECT 1 FROM migration_log WHERE name='v1');
            INSERT OR IGNORE INTO mistakes SELECT * FROM legacy.mistakes WHERE NOT EXISTS(SELECT 1 FROM migration_log WHERE name='v1');
            INSERT OR IGNORE INTO outbox SELECT * FROM legacy.outbox WHERE NOT EXISTS(SELECT 1 FROM migration_log WHERE name='v1');
            INSERT OR IGNORE INTO migration_log VALUES('v1');
            COMMIT;
            """)
            try Self.execute(db, "DETACH DATABASE legacy")
        }
        try DatabaseMigrations.upgrade(db)
        try Self.execute(db, """
            BEGIN IMMEDIATE;
            DELETE FROM mistakes WHERE NOT EXISTS(SELECT 1 FROM migration_log WHERE name='three-correct-v1')
              AND \(Self.thirdCorrect);
            INSERT OR IGNORE INTO migration_log VALUES('three-correct-v1');
            COMMIT;
            """)
        try Self.topicSchema(db,temporary:false)
        var marker: OpaquePointer?
        guard sqlite3_prepare_v2(db,"SELECT 1 FROM migration_log WHERE name='topic-links-v2'",-1,&marker,nil)==SQLITE_OK else { throw StoreError.invalidInput }
        let needsTopics = sqlite3_step(marker) == SQLITE_DONE
        sqlite3_finalize(marker)
        if needsTopics {
            try Self.execute(db,"BEGIN IMMEDIATE")
            do {
                try Self.indexTopics(db,book:nil)
                try Self.execute(db,"UPDATE private_questions SET payload=json_remove(payload,'$.knowledge') WHERE json_type(payload,'$.knowledge') IS NOT NULL")
                try Self.execute(db,"INSERT OR IGNORE INTO migration_log VALUES('topic-links-v2'); COMMIT")
            } catch { try? Self.execute(db,"ROLLBACK"); throw error }
        }
        // A library can explicitly promote the two starter items into public packages.
        var promotion: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT 1 FROM migration_log WHERE name='starter-items-promoted-v1'", -1, &promotion, nil) == SQLITE_OK else { throw StoreError.invalidInput }
        let promotionStatus = sqlite3_step(promotion)
        sqlite3_finalize(promotion)
        if promotionStatus == SQLITE_ROW { return }
        guard promotionStatus == SQLITE_DONE else { throw StoreError.invalidInput }
        for (id, name, prompt, options, answer, explanation) in Self.starterQuestions {
            let filename = SHA256.hash(data: Data(name.utf8)).map { String(format: "%02x", $0) }.joined() + ".sqlite"
            var package: OpaquePointer?
            guard sqlite3_open(folder.appendingPathComponent(filename).path, &package) == SQLITE_OK else { throw CocoaError(.fileWriteUnknown) }
            defer { sqlite3_close(package) }
            try Self.execute(package, """
            CREATE TABLE IF NOT EXISTS questions(id INTEGER PRIMARY KEY, textbook TEXT NOT NULL, prompt TEXT NOT NULL, options TEXT NOT NULL, answer INTEGER NOT NULL, explanation TEXT NOT NULL, chapter TEXT NOT NULL DEFAULT '基础', knowledge TEXT NOT NULL DEFAULT '基础概念', kind TEXT NOT NULL DEFAULT '单选', difficulty INTEGER NOT NULL DEFAULT 1, stem_hash TEXT NOT NULL UNIQUE);
            CREATE INDEX IF NOT EXISTS scope_page ON questions(chapter,kind,difficulty,id);
            """)
            func quote(_ text: String) -> String { "'" + text.replacingOccurrences(of: "'", with: "''") + "'" }
            let normalized = prompt.precomposedStringWithCompatibilityMapping.lowercased().filter { !$0.isWhitespace && !$0.isPunctuation }
            let hash = SHA256.hash(data: Data(normalized.utf8)).map { String(format: "%02x", $0) }.joined()
            try Self.execute(package, "INSERT OR IGNORE INTO questions(id,textbook,prompt,options,answer,explanation,stem_hash) VALUES(\(id),\(quote(name)),\(quote(prompt)),\(quote(options)),\(answer),\(quote(explanation)),\(quote(hash)))")
            try Self.execute(db, "INSERT OR IGNORE INTO packages VALUES(\(quote(name)),\(quote(filename)))")
        }
    }
    static let starterQuestions: [(Int64, String, String, String, Int, String)] = [
            (1, "人体解剖学 · 演示", "解剖学姿势中，手掌朝向何方？", "[\"前方\",\"后方\",\"内侧\",\"外侧\"]", 0, "标准解剖学姿势中，掌心向前。"),
            (2, "中医基础理论 · 演示", "中医理论中，阴阳的基本属性是？", "[\"寒与热\",\"对立统一\",\"气与血\",\"表与里\"]", 1, "演示题，正式内容须经教材来源核验与审核。")
        ]

    func activate(_ textbook: String) throws {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT filename,package_id,json_extract(CAST(manifest AS TEXT),'$.schemaVersion'),coalesce(json_extract(CAST(manifest AS TEXT),'$.originDevelopmentOnly'),json_extract(CAST(manifest AS TEXT),'$.developmentOnly'),0),coalesce(json_extract(CAST(manifest AS TEXT),'$.medicallyReviewed'),0),version,json_extract(CAST(manifest AS TEXT),'$.sha256') FROM installed_packages WHERE title=? UNION ALL SELECT filename,NULL,1,0,0,NULL,NULL FROM packages WHERE name=?", -1, &statement, nil) == SQLITE_OK else { throw CocoaError(.fileReadCorruptFile) }
        defer { sqlite3_finalize(statement) }
        _ = textbook.withCString { sqlite3_bind_text(statement, 1, $0, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self)) }
        _ = textbook.withCString { sqlite3_bind_text(statement, 2, $0, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self)) }
        guard sqlite3_step(statement) == SQLITE_ROW else { throw CocoaError(.fileNoSuchFile) }
        let filename = String(cString: sqlite3_column_text(statement, 0))
        let namespace = sqlite3_column_text(statement, 1).map { String(cString: $0) }
        let schema = Int(sqlite3_column_int(statement, 2))
        let development = sqlite3_column_int(statement, 3) != 0
        let medical = sqlite3_column_int(statement, 4) != 0
        let version = Int(sqlite3_column_int64(statement, 5))
        let declaredSHA = sqlite3_column_text(statement, 6).map { String(cString: $0).lowercased() }
        let url = folder.appendingPathComponent(filename)
        // Another process can install a new version under the same textbook title.
        let same = activeBook == textbook && sqlite3_db_filename(db, "publicbank").map {
            URL(fileURLWithPath: String(cString: $0)).lastPathComponent == filename
        } == true
        let sameMetadata = activeNamespace == namespace && activePackageSchema == schema
            && activeDevelopmentOnly == development && activeMedicallyReviewed == medical
        sqlite3_finalize(statement); statement = nil
        if !same || !sameMetadata {
            // Installation may invalidate the logical cache while an old SQLite attachment survives.
            activeDifficulty = nil
            if sqlite3_db_filename(db, "publicbank") != nil { try Self.execute(db, "DETACH DATABASE publicbank") }
            activeBook = nil
            let path = (url.absoluteString + "?mode=ro").replacingOccurrences(of: "'", with: "''")
            try Self.execute(db, "ATTACH DATABASE '\(path)' AS publicbank")
            activeNamespace = namespace
            activePackageSchema = schema
            activeDevelopmentOnly = development
            activeMedicallyReviewed = medical
            activeBook = textbook
        }
        try activateReviewedDifficulty(textbook: textbook, url: url, namespace: namespace, schema: schema,
            version: version, sha: declaredSHA)
    }

    private func activateReviewedDifficulty(textbook: String, url: URL, namespace: String?, schema: Int, version: Int, sha: String?) throws {
        guard let index = ReviewedDifficultyOverlay.shipped, let namespace, schema >= 2,
              let pin = index.packages[namespace], version == pin.version, sha == pin.sha256,
              let candidates = index.rows[namespace], !candidates.isEmpty,
              let stamp = ReviewedDifficultyOverlay.Stamp.plainSQLite(url) else {
            activeDifficulty = nil
            return
        }
        if let activeDifficulty, activeDifficulty.url == url, activeDifficulty.stamp == stamp,
           activeDifficulty.version == version, activeDifficulty.sha256 == pin.sha256 { return }
        activeDifficulty = nil // stale TEMP rows must never be joined during validation.
        do {
            let verified: ReviewedDifficultyOverlay.VerifiedPackage
            if let cached = difficultyCache[namespace], cached.url == url, cached.stamp == stamp,
               cached.version == version, cached.sha256 == pin.sha256 {
                verified = cached
            } else {
                guard try ReviewedDifficultyOverlay.exactSHA(url, stamp: stamp, expected: pin.sha256) else { return }
                let levels = try verifiedDifficultyRows(textbook: textbook, candidates: candidates)
                guard ReviewedDifficultyOverlay.Stamp.plainSQLite(url) == stamp else { return }
                verified = .init(url: url, version: version, sha256: pin.sha256, stamp: stamp, levels: levels)
                difficultyCache[namespace] = verified
            }
            guard !verified.levels.isEmpty else { return }
            // Connection-local projection, no writes to persistent registry, package, or study database.
            if !difficultyTableReady {
                try Self.execute(db, "CREATE TEMP TABLE IF NOT EXISTS reviewed_difficulty_v1(id INTEGER PRIMARY KEY, level INTEGER NOT NULL CHECK(level BETWEEN 1 AND 5))")
                difficultyTableReady = true
            }
            try Self.execute(db, "DELETE FROM temp.reviewed_difficulty_v1")
            var insert: OpaquePointer?
            defer { sqlite3_finalize(insert) }
            guard sqlite3_prepare_v2(db, "INSERT INTO temp.reviewed_difficulty_v1 VALUES(?1,?2)", -1, &insert, nil) == SQLITE_OK else { return }
            for (id, level) in verified.levels {
                try Task.checkCancellation()
                sqlite3_bind_int64(insert, 1, id)
                sqlite3_bind_int(insert, 2, Int32(level))
                guard sqlite3_step(insert) == SQLITE_DONE, sqlite3_reset(insert) == SQLITE_OK else { return }
            }
            activeDifficulty = verified
        } catch is CancellationError { throw CancellationError() }
        catch { /* Unreadable/stale approved asset must not replace the existing difficulty. */ }
    }

    private func verifiedDifficultyRows(textbook: String, candidates: [Int64:ReviewedDifficultyOverlay.Row]) throws -> [Int64:Int] {
        let sql = """
            SELECT q.id,q.textbook,q.prompt,q.options,q.answer,q.explanation,
                   review_value(q.stem_hash,2,q.chapter),\(Self.publicTopicExpression(textbook)),q.kind,q.difficulty,q.payload
              FROM publicbank.questions q
            """
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { throw StoreError.invalidInput }
        var levels: [Int64:Int] = [:]
        var status = sqlite3_step(statement)
        while status == SQLITE_ROW {
            try Task.checkCancellation()
            if let item = candidates[sqlite3_column_int64(statement, 0)],
               let q = try? hydrateQuestion(statement, textbook: textbook, installed: true),
               ReviewedDifficultyOverlay.orderedHash(q) == item.orderedContentHash {
                levels[q.localID] = item.level
            }
            status = sqlite3_step(statement)
        }
        guard status == SQLITE_DONE else { throw StoreError.invalidInput }
        return levels
    }

    private static func execute(_ db: OpaquePointer?, _ sql: String) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw NSError(domain: "MedCore.SQLite", code: Int(sqlite3_errcode(db)), userInfo: [NSLocalizedDescriptionKey: String(cString: sqlite3_errmsg(db))]) }
    }
    public func textbooks() throws -> [String] {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT name FROM packages UNION SELECT title FROM installed_packages UNION SELECT DISTINCT textbook FROM private_questions UNION SELECT title FROM private_textbooks ORDER BY 1", -1, &statement, nil) == SQLITE_OK else { throw CocoaError(.fileReadCorruptFile) }
        defer { sqlite3_finalize(statement) }
        var result: [String] = []
        while sqlite3_step(statement) == SQLITE_ROW { result.append(String(cString: sqlite3_column_text(statement, 0))) }
        return result
    }
    public func page(textbook: String, after: Int64 = 0, mistakes: Bool = false) throws -> [Question] {
        try browse(textbook: textbook, after: after, mistakes: mistakes)
    }
    public func recordSearchOpen(_ reference: String) throws {
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(db,"INSERT INTO search_open_counts VALUES(?,1) ON CONFLICT(reference) DO UPDATE SET opens=opens+1",-1,&statement,nil)==SQLITE_OK else { throw StoreError.invalidInput }
        sqlite3_bind_text(statement,1,reference,-1,unsafeBitCast(-1,to:sqlite3_destructor_type.self))
        guard sqlite3_step(statement)==SQLITE_DONE else { throw StoreError.invalidInput }
    }
    private static func publicTopicExpression(_ textbook: String) -> String {
        textbook.hasPrefix("人体解剖学 · ") ? "review_value(q.stem_hash,1,anatomy_topic(q.knowledge,q.prompt))" : "q.knowledge"
    }
    private enum BrowseProjection { case questions, counts, catalogIdentities }
    private func browseStatement(textbook: String, after: Int64 = 0, mistakes: Bool = false, favorites: Bool = false, pendingOnly: Bool = false, search: String = "", chapter: String = "", difficulty: Int = 0, topicID: String = "", excludedKinds: Set<String> = [], hideArchived: Bool = false, kind: String = "", projection: BrowseProjection) throws -> (OpaquePointer?, Bool) {
        guard (0...5).contains(difficulty), search.count <= 4000 else { throw StoreError.invalidInput }
        let isPrivate = textbook.hasPrefix("私人 · ")
        if !isPrivate { try activate(textbook) }
        let installed = !isPrivate && activeNamespace != nil
        let joined = installed && activeDifficulty != nil
        let from = isPrivate ? "main.private_questions q" : "publicbank.questions q" +
            (joined ? " LEFT JOIN temp.reviewed_difficulty_v1 rd ON rd.id=q.id" : "")
        let tag = Self.publicTopicExpression(textbook)
        let priorDifficulty = "review_value(q.stem_hash,0,q.difficulty)"
        let difficultyColumn = isPrivate ? "coalesce(json_extract(q.payload,'$.difficulty'),1)" : (
            joined ? "coalesce(rd.level,\(priorDifficulty))" : priorDifficulty)
        let metadata = isPrivate ? "coalesce(json_extract(q.payload,'$.chapter'),''),\(Self.privateTopicNames),coalesce(json_extract(q.payload,'$.kind'),'单选'),\(difficultyColumn)" : "review_value(q.stem_hash,2,q.chapter),\(tag),q.kind,\(difficultyColumn)"
        let namespace = installed ? activeNamespace! : String(QuestionIdentity.reference(package: textbook, localID: 0).dropLast(2))
        let reference = "(?3 || ':' || q.id)"
        var conditions = "(q.textbook=?1 OR \(installed ? 1 : 0)=1)"
        if hideArchived { conditions += " AND NOT EXISTS(SELECT 1 FROM question_archive a WHERE a.reference=\(reference))" }
        let kindColumn = isPrivate ? "coalesce(json_extract(q.payload,'$.kind'),'单选')" : "q.kind"
        if !kind.isEmpty { conditions += " AND " + kindColumn + "=?4" }
        let excluded = ["单选","多选","判断","配伍","填空","名词解释","简答","论述"].filter(excludedKinds.contains)
        if !excluded.isEmpty { conditions += " AND " + kindColumn + " NOT IN (" + excluded.map { "'" + $0 + "'" }.joined(separator:",") + ")" }
        if !topicID.isEmpty {
            let tokens = topicID.split(separator: ",", omittingEmptySubsequences: false)
            let ids = tokens.compactMap { UUID(uuidString: String($0)) }
            guard !ids.isEmpty, ids.count == tokens.count else { throw StoreError.invalidInput }
            let literals = ids.map { "'" + $0.uuidString.lowercased() + "'" }.joined(separator: ",")
            let catalog = try topicTables(textbook)
            conditions += " AND q.id IN (SELECT questionID FROM \(catalog).question_topic WHERE topicID IN (\(literals)))"
        }
        if mistakes { conditions += " AND EXISTS(SELECT 1 FROM mistakes m WHERE m.question_id=\(reference))" }
        if favorites { conditions += " AND EXISTS(SELECT 1 FROM annotations a WHERE a.question_id=\(reference) AND a.favorite=1)" }
        if pendingOnly { conditions += " AND NOT EXISTS(SELECT 1 FROM annotations a WHERE a.question_id=\(reference) AND a.mastered=1)" }
        let facets = isPrivate ? "coalesce(json_extract(q.payload,'$.chapter'),'')||' '||\(Self.privateTopicNames)||' '||coalesce(json_extract(q.payload,'$.kind'),'')" : "q.chapter||' '||\(tag)||' '||q.kind"
        let searchPlan = MedicalSearch.predicate(search, context: textbook, field: "lower(q.prompt||' '||q.explanation||' '||" + facets + ")", first: 7, visibility: isPrivate ? "personal" : "published")
        conditions += " AND " + searchPlan.0
        let chapterColumn = isPrivate ? "coalesce(json_extract(q.payload,'$.chapter'),'')" : "review_value(q.stem_hash,2,q.chapter)"
        conditions += " AND (?5='' OR \(chapterColumn)=?5) AND (?6=0 OR \(difficultyColumn)=?6)"
        let payloadColumn = isPrivate || (installed && activePackageSchema >= 2) ? "q.payload" : "NULL"
        let base = "SELECT q.id,q.textbook,q.prompt,q.options,q.answer,q.explanation,\(metadata),\(payloadColumn) /*rank*/ FROM \(from) WHERE \(conditions)"
        let keywords = isPrivate ? "\(Self.privateTopicNames)" : tag
        let bonus = "EXISTS(SELECT 1 FROM annotations WHERE question_id=\(reference) AND favorite=1) + min(0.9,0.1*coalesce((SELECT opens FROM search_open_counts WHERE reference=\(reference)),0))"
        let sql: String
        switch projection {
        case .counts: sql = "SELECT \(kindColumn), count(*) FROM \(from) WHERE \(conditions) GROUP BY 1"
        case .catalogIdentities:
            let exactRawDigest = isPrivate || (installed && activePackageSchema >= 2)
            let correctionIDs = ReviewedPublicCorrections.potentialLocalIDs(in: installed ? activeNamespace : nil)
            let mayCorrect = correctionIDs.isEmpty ? "0" : "q.id IN (" + correctionIDs.map(String.init).joined(separator:",") + ")"
            // Keep normal rows digest-only. Only possible signed corrections
            // and old-schema rows need the actual prompt/option payload.
            func gated(_ expression:String, by guardSQL:String) ->String { "CASE WHEN \(guardSQL) THEN \(expression) END" }
            let needsText = exactRawDigest ? mayCorrect : "1"
            let columns = [
                "q.id", gated("q.textbook",by:mayCorrect), gated("q.prompt",by:needsText), gated("q.options",by:needsText),
                gated("q.answer",by:mayCorrect), gated("q.explanation",by:mayCorrect), gated(chapterColumn,by:mayCorrect),
                gated(keywords,by:mayCorrect), kindColumn, gated(difficultyColumn,by:mayCorrect), gated(payloadColumn,by:mayCorrect),
                exactRawDigest ? "q.stem_hash" : "NULL", mayCorrect
            ]
            sql = "SELECT " + columns.joined(separator:",") + " FROM \(from) WHERE \(conditions)"
        case .questions: sql = MedicalSearch.ordered(base,cursor:"?2",emptyCursor:"0",id:"q.id",terms:searchPlan.1,first:7,fields:[(chapterColumn,10),(keywords,7),("q.prompt",5),("q.explanation",2)],bonus:bonus)
        }
        var s: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &s, nil) == SQLITE_OK else { throw CocoaError(.fileReadCorruptFile) }

        _ = textbook.withCString { sqlite3_bind_text(s, 1, $0, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self)) }
        sqlite3_bind_int64(s, 2, after)
        for (index, value) in [(3, namespace),  (4,kind), (5,chapter)] {
            _ = value.withCString { sqlite3_bind_text(s, Int32(index), $0, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self)) }
        }
        for (i,value) in searchPlan.1.enumerated() { _ = value.withCString { sqlite3_bind_text(s, Int32(7+i), $0,-1,unsafeBitCast(-1,to:sqlite3_destructor_type.self)) } }
        sqlite3_bind_int(s, 6, Int32(difficulty))
        return (s, installed)
    }
    public func questionKindCounts(textbook: String, pendingOnly: Bool, search: String, chapter: String, difficulty: Int, topicID: String, excludedKinds: Set<String>, hideArchived: Bool) throws -> [String:Int] {
        let (statement, _) = try browseStatement(textbook: textbook, pendingOnly: pendingOnly, search: search, chapter: chapter, difficulty: difficulty, topicID: topicID, excludedKinds: excludedKinds, hideArchived: hideArchived, projection: .counts)
        defer { sqlite3_finalize(statement) }
        var result: [String:Int] = [:]
        var status = sqlite3_step(statement)
        while status == SQLITE_ROW {
            result[String(cString: sqlite3_column_text(statement, 0))] = Int(sqlite3_column_int64(statement, 1))
            status = sqlite3_step(statement)
        }
        guard status == SQLITE_DONE else { throw StoreError.invalidInput }
        return result
    }
    public func questionKindCounts(in sources: [QuestionBrowseScope], excluded: Set<String>, hideArchived: Bool, difficulty: Int = 0) throws -> [String: Int] {
        guard (0...5).contains(difficulty) else { throw StoreError.invalidInput }
        var seen = Set<String>(), totals = [String: Int]()
        for source in sources {
            try Task.checkCancellation()
            let (s, installed) = try browseStatement(textbook: source.book, chapter: source.chapter, difficulty: difficulty, topicID: source.topics, excludedKinds: excluded, hideArchived: hideArchived, projection: .catalogIdentities)
            defer { sqlite3_finalize(s) }
            var status = sqlite3_step(s)
            while status == SQLITE_ROW {
                try Task.checkCancellation()
                let kind = String(cString: sqlite3_column_text(s, 8))
                let hash: String
                if sqlite3_column_int(s, 12) != 0 {
                    hash = try ExchangeQuestion(question: hydrateQuestion(s,textbook:source.book,installed:installed)).contentHash
                } else if let raw = sqlite3_column_text(s, 11) {
                    hash = String(cString: raw)
                } else {
                    let options = try JSONDecoder().decode([String].self, from: Data(String(cString: sqlite3_column_text(s, 3)).utf8))
                    var row = ExchangeQuestion(textbook: source.book, prompt: String(cString: sqlite3_column_text(s, 2)), options: options, answer: 0, explanation: "")
                    row.kind = kind
                    hash = row.contentHash
                }
                if seen.insert(hash).inserted { totals[kind, default: 0] += 1 }
                status = sqlite3_step(s)
            }
            guard status == SQLITE_DONE else { throw StoreError.invalidInput }
        }
        return totals
    }
    public func browse(textbook: String, after: Int64 = 0, mistakes: Bool = false, favorites: Bool = false, pendingOnly: Bool = false, search: String = "", chapter: String = "", difficulty: Int = 0, topicID: String = "", excludedKinds: Set<String> = [], hideArchived: Bool = false, kind: String = "") throws -> [Question] {
        let (s, installed) = try browseStatement(textbook: textbook, after: after, mistakes: mistakes, favorites: favorites, pendingOnly: pendingOnly, search: search, chapter: chapter, difficulty: difficulty, topicID: topicID, excludedKinds: excludedKinds, hideArchived: hideArchived, kind: kind, projection: .questions)
        defer { sqlite3_finalize(s) }
        var rows: [Question] = []
        var status = sqlite3_step(s)
        while status == SQLITE_ROW {
            rows.append(try hydrateQuestion(s, textbook: textbook, installed: installed))
            status = sqlite3_step(s)
        }
        guard status == SQLITE_DONE else { throw StoreError.invalidInput }
        return rows
    }
    private func hydrateQuestion(_ s: OpaquePointer?, textbook: String, installed: Bool) throws -> Question {
        func string(_ i: Int32) -> String { String(cString: sqlite3_column_text(s, i)) }
        let options = try JSONDecoder().decode([String].self, from: Data(string(3).utf8))
        var question = Question(packageNamespace: installed ? activeNamespace : nil, localID: sqlite3_column_int64(s, 0), textbook: installed ? textbook : string(1), prompt: string(2), options: options, answer: Int(sqlite3_column_int(s, 4)), explanation: string(5), chapter: string(6), knowledge: string(7), kind: string(8), difficulty: Int(sqlite3_column_int(s, 9)))
        if sqlite3_column_type(s, 10) != SQLITE_NULL {
            let payload = try JSONDecoder().decode(ExchangeQuestion.self, from: Data(string(10).utf8))
            question.translations = payload.translations; question.scoringPoints = payload.scoringPoints; question.answerIndices = payload.answerIndices; question.answerText = payload.answerText; question.sourceReference = payload.sourceReference
            question.catalogEditionID = payload.catalogEditionID
        }
        question.developmentOnly = installed && activeDevelopmentOnly
        question.medicallyReviewed = installed && activeMedicallyReviewed
        return installed ? ReviewedPublicCorrections.apply(question) : question
    }
    // Reservoir sampling bounds memory to requested paper size across paged input.
    public func paper(textbook: String, count: Int, mistakes: Bool) throws -> [Question] {
        try paper(textbook: textbook, count: count, mistakes: mistakes, chapter: "", topicID: "")
    }
    public func paper(textbook: String, count: Int, mistakes: Bool, chapter: String, topicID: String) throws -> [Question] {
        guard (1...200).contains(count) else { throw StoreError.invalidInput }
        var result: [Question] = []
        let candidateLimit = mistakes ? 4 * count : count
        var seen = 0
        var cursor: Int64 = 0
        while true {
            let rows = try browse(textbook: textbook, after: cursor, mistakes: mistakes, chapter: chapter, topicID: topicID, hideArchived: true, kind: "单选")
            if rows.isEmpty { break }
            for q in rows where q.kind == "单选" && !q.needsAnswerKey {
                seen += 1
                if result.count < candidateLimit { result.append(q) }
                else { let index = Int.random(in: 0..<seen); if index < candidateLimit { result[index] = q } }
            }
            cursor = rows.last!.localID
        }
        guard mistakes else { return result.shuffled() }
        // Sample across the full range first, then balance within the bounded candidate set.
        var groups = Dictionary(grouping: result.shuffled()) { question in
            let topic = question.knowledge.trimmingCharacters(in: .whitespacesAndNewlines)
            return topic.isEmpty ? question.chapter : topic
        }
        var selected: [String: [Question]] = [:]
        var remaining = count
        while remaining > 0 && !groups.isEmpty {
            for topic in groups.keys.shuffled().prefix(remaining) {
                if let next = groups[topic]?.popLast() {
                    selected[topic, default: []].append(next)
                    remaining -= 1
                }
                if groups[topic]?.isEmpty == true { groups.removeValue(forKey: topic) }
            }
        }
        var paper: [Question] = []
        var previous: String?
        while !selected.isEmpty {
            let alternatives = selected.keys.filter { $0 != previous }
            let topic = alternatives.max { selected[$0]!.count < selected[$1]!.count } ?? selected.keys.first!
            paper.append(selected[topic]!.removeLast())
            if selected[topic]!.isEmpty { selected.removeValue(forKey: topic) }
            previous = topic
        }
        return paper
    }
    public struct Annotation: Sendable {
        public var note: String
        public var favorite: Bool
        public var mastered: Bool
        public init(note: String = "", favorite: Bool = false, mastered: Bool = false) {
            self.note = note; self.favorite = favorite; self.mastered = mastered
        }
    }
    public func annotation(_ id: String) throws -> Annotation {
        var s: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT note,favorite,mastered FROM annotations WHERE question_id=?", -1, &s, nil) == SQLITE_OK else { throw CocoaError(.fileReadCorruptFile) }
        defer { sqlite3_finalize(s) }
        _ = id.withCString { sqlite3_bind_text(s, 1, $0, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self)) }
        guard sqlite3_step(s) == SQLITE_ROW else { return Annotation() }
        return Annotation(note: String(cString: sqlite3_column_text(s, 0)), favorite: sqlite3_column_int(s, 1) != 0, mastered: sqlite3_column_int(s, 2) != 0)
    }
    public func saveAnnotation(_ id: String, value: Annotation) throws {
        var s: OpaquePointer?
        guard sqlite3_prepare_v2(db, "INSERT INTO annotations VALUES(?,?,?,?) ON CONFLICT(question_id) DO UPDATE SET note=excluded.note,favorite=excluded.favorite,mastered=excluded.mastered", -1, &s, nil) == SQLITE_OK else { throw CocoaError(.fileWriteUnknown) }
        defer { sqlite3_finalize(s) }
        _ = id.withCString { sqlite3_bind_text(s, 1, $0, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self)) }
        _ = value.note.withCString { sqlite3_bind_text(s, 2, $0, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self)) }
        sqlite3_bind_int(s, 3, value.favorite ? 1 : 0)
        sqlite3_bind_int(s, 4, value.mastered ? 1 : 0)
        guard sqlite3_step(s) == SQLITE_DONE else { throw CocoaError(.fileWriteUnknown) }
    }
    public func addMistake(_ id: String) throws {
        try Self.execute(db, "INSERT INTO mistakes VALUES('\(id.replacingOccurrences(of: "'", with: "''"))',\(Date().timeIntervalSince1970)) ON CONFLICT(question_id) DO NOTHING")
        notifyMistake(id)
    }
    public func answer(_ q: Question, choice: Int) throws {
        try recordAnswer(q, choice: choice, elapsed: 0)
    }
    public func recordAnswer(_ q: Question, choice: Int, elapsed: TimeInterval, submissionID: UUID? = nil) throws {
        guard !q.needsAnswerKey else { throw ExchangeError.invalid("答案待补") }
        guard q.kind == "单选" else { throw ExchangeError.invalid("此题不是单选，请使用对应题型的答题方式。") }
        // Revalidate legacy on-disk/snapshot data before any transaction or event.
        let expected = try ExchangeQuestion(question: q).validatedObjectiveAnswerIndices()
        let id = (submissionID ?? UUID()).uuidString
        let now = Date().timeIntervalSince1970
        let correct = expected == [choice]
        guard elapsed.isFinite, elapsed >= 0, choice == -1 || q.options.indices.contains(choice) else { throw StoreError.invalidInput }
        try Self.execute(db, "BEGIN IMMEDIATE")
        do {
            if let submissionID, try hasSubmission(submissionID, question: q.id) {
                try Self.execute(db, "COMMIT"); return
            }
            try Self.execute(db, "INSERT INTO attempts(id,question_id,choice,correct,created,elapsed) VALUES('\(id)','\(q.id)',\(choice),\(correct ? 1 : 0),\(now),\(elapsed))")
            let changed = try updateObjectiveMistake(q.id, correct:correct, now:now)
            // Immutable event id is shared with outbox for future idempotent delivery.
            try Self.execute(db, "INSERT INTO outbox VALUES('\(id)','{\"attemptID\":\"\(id)\",\"questionID\":\"\(q.id)\",\"choice\":\(choice),\"created\":\(now),\"elapsed\":\(elapsed)}',\(now))")
            try Self.execute(db, "COMMIT")
            schedulePracticeReport()
            if changed { notifyMistake(q.id) }
        } catch { try? Self.execute(db, "ROLLBACK"); throw error }
    }
}

public struct QuestionBrowseScope: Sendable {
    public let book, chapter, topics: String
    public init(book: String, chapter: String, topics: String) {
        self.book = book; self.chapter = chapter; self.topics = topics
    }
}
