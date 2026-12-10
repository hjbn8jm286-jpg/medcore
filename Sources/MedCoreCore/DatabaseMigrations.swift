import Foundation
import CSQLite

/// Version 0 is the shipped prototype. Every upgrade runs in one transaction.
enum DatabaseMigrations {
    static let currentVersion = 12
    static func execute(_ db: OpaquePointer?, _ sql: String) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else {
            throw NSError(domain: "MedCore.Migration", code: Int(sqlite3_errcode(db)), userInfo: [NSLocalizedDescriptionKey: String(cString: sqlite3_errmsg(db))])
        }
    }
    static func version(_ db: OpaquePointer?) throws -> Int {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, "PRAGMA user_version", -1, &statement, nil) == SQLITE_OK else { throw CocoaError(.fileReadCorruptFile) }
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_ROW else { throw CocoaError(.fileReadCorruptFile) }
        return Int(sqlite3_column_int(statement, 0))
    }
    static func validateVersion(_ db: OpaquePointer?) throws {
        guard try version(db) <= currentVersion else {
            throw NSError(domain: "MedCore.Migration", code: 1, userInfo: [NSLocalizedDescriptionKey: "数据库来自更新版本，请更新 MedCore；未执行降级或覆盖。"])
        }
    }
    static func upgrade(_ db: OpaquePointer?) throws {
        try upgradeLegacy(db)
        if try version(db) == 2 {
            try execute(db, "BEGIN IMMEDIATE")
            do {
                try execute(db, """
                CREATE TABLE installed_packages(package_id TEXT PRIMARY KEY, textbook_id TEXT NOT NULL UNIQUE, title TEXT NOT NULL UNIQUE, version INTEGER NOT NULL, filename TEXT NOT NULL UNIQUE, manifest BLOB NOT NULL);
                INSERT INTO schema_history VALUES(3,unixepoch());
                PRAGMA user_version=3;
                COMMIT;
                """)
            } catch { try? execute(db, "ROLLBACK"); throw error }
        }
        if try version(db) == 3 {
            try execute(db, "BEGIN IMMEDIATE")
            do {
                try execute(db, """
                ALTER TABLE installed_packages RENAME TO installed_packages_v3;
                CREATE TABLE installed_packages(package_id TEXT PRIMARY KEY, textbook_id TEXT NOT NULL, title TEXT NOT NULL UNIQUE, version INTEGER NOT NULL, filename TEXT NOT NULL UNIQUE, manifest BLOB NOT NULL, chapter_id TEXT);
                INSERT INTO installed_packages SELECT *,NULL FROM installed_packages_v3;
                DROP TABLE installed_packages_v3;
                CREATE UNIQUE INDEX package_scope ON installed_packages(textbook_id,coalesce(chapter_id,''));
                INSERT INTO schema_history VALUES(4,unixepoch());
                PRAGMA user_version=4;
                COMMIT;
                """)
            } catch { try? execute(db, "ROLLBACK"); throw error }
        }
        if try version(db) == 4 {
            try execute(db, "BEGIN IMMEDIATE")
            do {
                try execute(db, """
                CREATE TABLE contribution_drafts(id TEXT PRIMARY KEY, question_ref TEXT NOT NULL UNIQUE, snapshot BLOB NOT NULL, stem_hash TEXT NOT NULL, source TEXT NOT NULL, rights_confirmed INTEGER NOT NULL CHECK(rights_confirmed=1), state TEXT NOT NULL CHECK(state='local_draft'), created REAL NOT NULL);
                CREATE INDEX contribution_hash ON contribution_drafts(stem_hash);
                CREATE TABLE contribution_audit(id TEXT PRIMARY KEY, draft_id TEXT NOT NULL REFERENCES contribution_drafts(id), event TEXT NOT NULL, created REAL NOT NULL);
                INSERT INTO schema_history VALUES(5,unixepoch());
                PRAGMA user_version=5;
                COMMIT;
                """)
            } catch { try? execute(db, "ROLLBACK"); throw error }
        }
        if try version(db) == 5 {
            try execute(db, "BEGIN IMMEDIATE")
            do {
                try execute(db, """
                ALTER TABLE attempts ADD COLUMN elapsed REAL NOT NULL DEFAULT 0 CHECK(elapsed>=0);
                INSERT INTO schema_history VALUES(6,unixepoch());
                PRAGMA user_version=6;
                COMMIT;
                """)
            } catch { try? execute(db, "ROLLBACK"); throw error }
        }
        if try version(db) == 6 {
            try execute(db, "BEGIN IMMEDIATE")
            do {
                try execute(db, """
                ALTER TABLE private_questions ADD COLUMN payload TEXT CHECK(payload IS NULL OR json_valid(payload));
                INSERT INTO schema_history VALUES(7,unixepoch());
                PRAGMA user_version=7;
                COMMIT;
                """)
            } catch { try? execute(db, "ROLLBACK"); throw error }
        }
        if try version(db) == 7 {
            try execute(db, "BEGIN IMMEDIATE")
            do {
                try execute(db, """
                ALTER TABLE attempts ADD COLUMN response TEXT CHECK(response IS NULL OR json_valid(response));
                INSERT INTO schema_history VALUES(8,unixepoch());
                PRAGMA user_version=8;
                COMMIT;
                """)
            } catch { try? execute(db, "ROLLBACK"); throw error }
        }
        if try version(db) == 8 { try upgradeContentHashes(db) }
        if try version(db) == 9 {
            try execute(db, "BEGIN IMMEDIATE")
            do { try execute(db, """
                CREATE TABLE private_knowledge(id TEXT PRIMARY KEY,title TEXT NOT NULL,body TEXT NOT NULL,textbook TEXT NOT NULL,chapter TEXT NOT NULL,question_refs TEXT NOT NULL CHECK(json_valid(question_refs)),origin TEXT NOT NULL CHECK(origin IN ('manual','imported')),updated REAL NOT NULL,deleted INTEGER NOT NULL DEFAULT 0 CHECK(deleted IN (0,1)),revision INTEGER NOT NULL);
                CREATE INDEX knowledge_scope ON private_knowledge(deleted,textbook,chapter,id);
                INSERT INTO schema_history VALUES(10,unixepoch()); PRAGMA user_version=10; COMMIT;
                """) } catch { try? execute(db,"ROLLBACK"); throw error }
        }
        if try version(db) == 10 {
            try execute(db, "BEGIN IMMEDIATE")
            do {
                try execute(db, """
                ALTER TABLE private_knowledge ADD COLUMN edition_id TEXT;
                INSERT INTO schema_history VALUES(11,unixepoch()); PRAGMA user_version=11;
                COMMIT;
                """)
            } catch { try? execute(db, "ROLLBACK"); throw error }
        }
        if try version(db) == 11 {
            try execute(db, "BEGIN IMMEDIATE")
            do { try execute(db, """
                CREATE TABLE private_textbooks(id TEXT PRIMARY KEY, title TEXT NOT NULL UNIQUE, summary TEXT NOT NULL DEFAULT '', CHECK(id=title AND substr(title,1,5)='私人 · '));
                INSERT INTO private_textbooks SELECT DISTINCT textbook,textbook,'' FROM private_questions WHERE substr(textbook,1,5)='私人 · ';
                INSERT INTO schema_history VALUES(12,unixepoch()); PRAGMA user_version=12; COMMIT;
                """) } catch { try? execute(db,"ROLLBACK"); throw error }
        }
    }
    static func upgradeLegacy(_ db: OpaquePointer?) throws {
        try validateVersion(db)
        if try version(db) == 1 { try upgradePrivateQuestions(db); return }
        guard try version(db) == 0 else { return }
        let anatomy = QuestionIdentity.reference(package: "人体解剖学 · 演示", localID: 1)
        let theory = QuestionIdentity.reference(package: "中医基础理论 · 演示", localID: 2)
        // Unknown legacy ids are retained in an explicit orphan namespace rather than silently dropped.
        let key = "CASE question_id WHEN 1 THEN '\(anatomy)' WHEN 2 THEN '\(theory)' ELSE 'legacy-unresolved:' || question_id END"
        try execute(db, "BEGIN IMMEDIATE")
        do {
            try execute(db, """
            ALTER TABLE attempts RENAME TO attempts_v0;
            ALTER TABLE mistakes RENAME TO mistakes_v0;
            ALTER TABLE annotations RENAME TO annotations_v0;
            CREATE TABLE attempts(id TEXT PRIMARY KEY, question_id TEXT NOT NULL, choice INTEGER NOT NULL, correct INTEGER NOT NULL CHECK(correct IN (0,1)), created REAL NOT NULL);
            CREATE TABLE mistakes(question_id TEXT PRIMARY KEY, updated REAL NOT NULL);
            CREATE TABLE annotations(question_id TEXT PRIMARY KEY, note TEXT NOT NULL DEFAULT '', favorite INTEGER NOT NULL DEFAULT 0 CHECK(favorite IN (0,1)), mastered INTEGER NOT NULL DEFAULT 0 CHECK(mastered IN (0,1)));
            INSERT INTO attempts SELECT id,\(key),choice,correct,created FROM attempts_v0;
            INSERT INTO mistakes SELECT \(key),updated FROM mistakes_v0;
            INSERT INTO annotations SELECT \(key),note,favorite,mastered FROM annotations_v0;
            DROP TABLE attempts_v0;
            DROP TABLE mistakes_v0;
            DROP TABLE annotations_v0;
            CREATE INDEX attempt_question ON attempts(question_id,created);
            CREATE INDEX attempt_timeline ON attempts(created,id);
            CREATE INDEX outbox_delivery ON outbox(created,id);
            CREATE TABLE schema_history(version INTEGER PRIMARY KEY, applied REAL NOT NULL);
            INSERT INTO schema_history VALUES(1, unixepoch());
            PRAGMA user_version=1;
            COMMIT;
            """)
        } catch { try? execute(db, "ROLLBACK"); throw error }
        try upgradePrivateQuestions(db)
    }

    static func upgradePrivateQuestions(_ db: OpaquePointer?) throws {
        try execute(db, "BEGIN IMMEDIATE")
        do {
            try execute(db, """
            CREATE TABLE private_questions(id INTEGER PRIMARY KEY AUTOINCREMENT, textbook TEXT NOT NULL, prompt TEXT NOT NULL, options TEXT NOT NULL, answer INTEGER NOT NULL, explanation TEXT NOT NULL, stem_hash TEXT NOT NULL, UNIQUE(textbook,stem_hash));
            CREATE INDEX private_scope ON private_questions(textbook,id);
            INSERT INTO schema_history VALUES(2,unixepoch());
            PRAGMA user_version=2;
            COMMIT;
            """)
        } catch { try? execute(db, "ROLLBACK"); throw error }
    }
}

extension DatabaseMigrations {
    static func upgradeContentHashes(_ db: OpaquePointer?) throws {
        try execute(db, "BEGIN IMMEDIATE")
        do {
            var read: OpaquePointer?; var write: OpaquePointer?
            defer { sqlite3_finalize(read); sqlite3_finalize(write) }
            guard sqlite3_prepare_v2(db, "SELECT id,textbook,prompt,options,answer,explanation,payload FROM private_questions ORDER BY id", -1, &read, nil) == SQLITE_OK,
                  sqlite3_prepare_v2(db, "UPDATE private_questions SET stem_hash=? WHERE id=?", -1, &write, nil) == SQLITE_OK else { throw StoreError.invalidInput }
            while sqlite3_step(read) == SQLITE_ROW {
                func text(_ i: Int32) -> String { String(cString: sqlite3_column_text(read,i)) }
                var q = ExchangeQuestion(textbook: text(1), prompt: text(2), options: try JSONDecoder().decode([String].self,from:Data(text(3).utf8)), answer:Int(sqlite3_column_int(read,4)), explanation:text(5))
                if sqlite3_column_type(read,6) != SQLITE_NULL { q = try JSONDecoder().decode(ExchangeQuestion.self,from:Data(text(6).utf8)) }
                let hash = q.contentHash
                _ = hash.withCString { sqlite3_bind_text(write,1,$0,-1,unsafeBitCast(-1,to:sqlite3_destructor_type.self)) }
                sqlite3_bind_int64(write,2,sqlite3_column_int64(read,0))
                guard sqlite3_step(write) == SQLITE_DONE else { throw StoreError.invalidInput }
                sqlite3_reset(write)
            }
            try execute(db,"INSERT INTO schema_history VALUES(9,unixepoch()); PRAGMA user_version=9; COMMIT;")
        } catch { try? execute(db,"ROLLBACK"); throw error }
    }
}
