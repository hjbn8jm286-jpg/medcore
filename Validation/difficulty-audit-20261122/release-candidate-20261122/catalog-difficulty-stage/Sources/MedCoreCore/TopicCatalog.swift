import Foundation
import CSQLite

public struct StudyTopic: Identifiable, Sendable {
    public let id: String
    public let name: String
    public let chapter: String
    public let count: Int

    public static func names(_ text: String) -> [String] {
        var seen = Set<String>()
        return text.precomposedStringWithCompatibilityMapping.components(separatedBy: CharacterSet(charactersIn: "#、,;；|\n")).compactMap {
            let raw = $0.trimmingCharacters(in: .whitespacesAndNewlines)
            let name = raw == "女性生殖系统" ? "女性生殖器" : raw
            return !name.isEmpty && seen.insert(name).inserted ? name : nil
        }
    }
}

extension Store {
    static let privateTopicNames = "coalesce((SELECT group_concat(name,'、') FROM (SELECT t.name FROM main.question_topic l JOIN main.study_topic t ON t.id=l.topicID WHERE l.questionID=q.id ORDER BY t.sortNumber,t.name)), '')"
    static func topicSchema(_ db: OpaquePointer?, temporary: Bool) throws {
        let schema = temporary ? "temp" : "main"
        try DatabaseMigrations.execute(db, """
        CREATE TABLE IF NOT EXISTS \(schema).study_topic(id TEXT PRIMARY KEY,book TEXT NOT NULL,chapter TEXT NOT NULL,name TEXT NOT NULL,description TEXT NOT NULL DEFAULT '',sortNumber INTEGER NOT NULL DEFAULT 0,UNIQUE(book,chapter,name));
        CREATE TABLE IF NOT EXISTS \(schema).question_topic(questionID INTEGER NOT NULL,topicID TEXT NOT NULL REFERENCES study_topic(id),PRIMARY KEY(questionID,topicID));
        CREATE INDEX IF NOT EXISTS \(schema).topic_questions ON question_topic(topicID,questionID);
        """)
    }

    static func linkTopics(_ db: OpaquePointer?, schema: String, book: String, chapter: String, names: String, question: Int64) throws {
        func literal(_ s: String) -> String { "'" + s.replacingOccurrences(of:"'",with:"''") + "'" }
        for name in StudyTopic.names(names) {
            let identity = try JSONEncoder().encode([book,chapter,name])
            var bytes = Array(CryptoService.sha256(identity).prefix(32))
            bytes[12] = "8"; bytes[16] = "a"
            let id = [0..<8,8..<12,12..<16,16..<20,20..<32].map { String(bytes[$0]) }.joined(separator:"-")
            try DatabaseMigrations.execute(db,"INSERT OR IGNORE INTO \(schema).study_topic(id,book,chapter,name) VALUES('\(id)',\(literal(book)),\(literal(chapter)),\(literal(name))); INSERT OR IGNORE INTO \(schema).question_topic VALUES(\(question),'\(id)')")
        }
    }

    static func indexTopics(_ db: OpaquePointer?, book: String?) throws {
        let schema = book == nil ? "main" : "temp"
        try topicSchema(db, temporary: book != nil)
        if book != nil { try DatabaseMigrations.execute(db,"DELETE FROM temp.question_topic; DELETE FROM temp.study_topic") }
        let sql = book == nil ? "SELECT id,textbook,coalesce(json_extract(payload,'$.chapter'),''),coalesce(json_extract(payload,'$.knowledge'),'') FROM private_questions" : "SELECT id,textbook,review_value(stem_hash,2,chapter)," + (book?.hasPrefix("人体解剖学 · ") == true ? "review_value(stem_hash,1,anatomy_topic(knowledge,prompt))" : "knowledge") + " FROM publicbank.questions"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db,sql,-1,&stmt,nil)==SQLITE_OK else { throw StoreError.invalidInput }
        defer { sqlite3_finalize(stmt) }
        var status = sqlite3_step(stmt)
        while status == SQLITE_ROW {
            func text(_ i: Int32) -> String { String(cString:sqlite3_column_text(stmt,i)) }
            try linkTopics(db,schema:schema,book:book ?? text(1),chapter:text(2),names:text(3),question:sqlite3_column_int64(stmt,0))
            status = sqlite3_step(stmt)
        }
        guard status == SQLITE_DONE else { throw StoreError.invalidInput }
    }

    func topicTables(_ book: String) throws -> String {
        if book.hasPrefix("私人 · ") { return "main" }
        try activate(book)
        let file = String(cString:sqlite3_db_filename(db,"publicbank"))
        if topicFile != file {
            try DatabaseMigrations.execute(db,"SAVEPOINT rebuild_topics")
            do {
                try Self.indexTopics(db,book:book)
                try DatabaseMigrations.execute(db,"RELEASE rebuild_topics")
                topicFile = file
            } catch { try? DatabaseMigrations.execute(db,"ROLLBACK TO rebuild_topics; RELEASE rebuild_topics"); throw error }
        }
        return "temp"
    }
    public func topics(textbook: String) throws -> [StudyTopic] {
        let schema = try topicTables(textbook)
        let sql = "SELECT t.id,t.name,t.chapter,count(*) FROM \(schema).study_topic t JOIN \(schema).question_topic l ON l.topicID=t.id WHERE t.book=? GROUP BY t.id ORDER BY t.sortNumber,t.chapter,t.name"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db,sql,-1,&stmt,nil)==SQLITE_OK else { throw StoreError.invalidInput }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_text(stmt,1,textbook,-1,unsafeBitCast(-1,to:sqlite3_destructor_type.self))
        var rows:[StudyTopic]=[]
        while sqlite3_step(stmt)==SQLITE_ROW {
            func text(_ i:Int32)->String { String(cString:sqlite3_column_text(stmt,i)) }
            rows.append(StudyTopic(id:text(0),name:text(1),chapter:text(2),count:Int(sqlite3_column_int(stmt,3))))
        }
        return rows
    }
}
