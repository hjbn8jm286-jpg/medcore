import Foundation
import CSQLite

extension Store {
    /// A legacy library with an explicit sync owner is accessible to that owner only.
    /// Unclaimed local work stays in the offline library until its owner chooses to migrate it.
    public func library(forAccount scope: String?) throws -> Store {
        if let scope {
            guard scope.count == 64, scope.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else { throw StoreError.invalidInput }
            if try privateSyncOwnership(scope: scope) { return self }
        } else if try canClaimPrivateSync(scope: "offline") { return self }
        let target = folder.appendingPathComponent("Profiles").appendingPathComponent(scope ?? "offline")
        let profile = try Store(directory: target)
        try profile.seedPublicLibrary(from: folder)
        return profile
    }

    private nonisolated func seedPublicLibrary(from source: URL) throws {
        // Use a separate connection; serialize first-open across processes and transactions.
        var db: OpaquePointer?
        let file = folder.appendingPathComponent("private-v2.sqlite")
        guard sqlite3_open_v2(file.path, &db, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK else { sqlite3_close(db); throw StoreError.invalidInput }
        defer { sqlite3_close(db) }
        sqlite3_busy_timeout(db, 10000)
        let catalog = source.appendingPathComponent("private-v2.sqlite").path.replacingOccurrences(of:"'",with:"''")
        try DatabaseMigrations.execute(db, "ATTACH DATABASE '\(catalog)' AS original; BEGIN IMMEDIATE")
        var done = false
        defer { if !done { try? DatabaseMigrations.execute(db, "ROLLBACK") } }
        var rows: OpaquePointer?
        let sql = "SELECT filename FROM original.installed_packages WHERE NOT EXISTS(SELECT 1 FROM main.migration_log WHERE name='seed-public-v1')"
        guard sqlite3_prepare_v2(db, sql, -1, &rows, nil) == SQLITE_OK else { throw StoreError.invalidInput }
        defer { sqlite3_finalize(rows) }
        var status = sqlite3_step(rows)
        while status == SQLITE_ROW {
            let name = String(cString:sqlite3_column_text(rows,0))
            guard name.range(of: #"^package-[A-Fa-f0-9-]{36}-[A-Fa-f0-9-]{36}\.sqlite$"#, options:.regularExpression) != nil else { throw StoreError.invalidInput }
            let src = try LocalFiles(root: source).url(named: name)
            let dst = try LocalFiles(root: folder).url(named: name)
            if FileManager.default.fileExists(atPath:src.path), !FileManager.default.fileExists(atPath:dst.path) {
                try FileManager.default.linkItem(at:src,to:dst)
            }
            status = sqlite3_step(rows)
        }
        guard status == SQLITE_DONE else { throw StoreError.invalidInput }
        try DatabaseMigrations.execute(db, """
        INSERT OR IGNORE INTO main.installed_packages(package_id,textbook_id,title,version,filename,manifest,chapter_id)
        SELECT package_id,textbook_id,title,version,filename,manifest,chapter_id FROM original.installed_packages
        WHERE NOT EXISTS(SELECT 1 FROM main.migration_log WHERE name='seed-public-v1');
        INSERT OR IGNORE INTO main.migration_log VALUES('seed-public-v1');
        COMMIT;
        """)
        done = true
    }
}
