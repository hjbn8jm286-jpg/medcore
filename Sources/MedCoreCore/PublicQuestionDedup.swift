import Foundation
import CSQLite

public enum PublicDuplicate: LocalizedError {
    case repeated(String), conflicting(String)
    public var errorDescription: String? {
        switch self {
        case .repeated(let location): return "公共题库已有相同题干和选项，请复核后重新组包（" + location + "）。"
        case .conflicting(let location): return "相同题干和选项的答案不一致，已拒绝安装（" + location + "）。"
        }
    }
}

extension Store {
    /// The immutable package filename versions the disposable public index.
    func fingerprintIndex(for source: URL, incoming: Bool) throws -> URL {
        let result = source.appendingPathExtension("dedup-v1")
        if !incoming && FileManager.default.fileExists(atPath:result.path) { return result }
        let staging = result.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:staging) }
        var index: OpaquePointer?, reader: OpaquePointer?
        defer { sqlite3_close(reader); sqlite3_close(index) }
        guard sqlite3_open(staging.path,&index)==SQLITE_OK,
              sqlite3_open_v2(source.path,&reader,SQLITE_OPEN_READONLY,nil)==SQLITE_OK else { throw PackageError.invalidDatabase }
        try DatabaseMigrations.execute(reader,"PRAGMA trusted_schema=OFF")
        try DatabaseMigrations.execute(index,"CREATE TABLE fingerprints(stem TEXT PRIMARY KEY, answer TEXT NOT NULL, qid INTEGER NOT NULL) WITHOUT ROWID; BEGIN")
        var scan: OpaquePointer?, insert: OpaquePointer?, version: OpaquePointer?
        defer { sqlite3_finalize(scan);sqlite3_finalize(insert);sqlite3_finalize(version) }
        guard sqlite3_prepare_v2(reader,"PRAGMA user_version",-1,&version,nil)==SQLITE_OK, sqlite3_step(version)==SQLITE_ROW else {throw PackageError.invalidDatabase}
        let payload = sqlite3_column_int(version,0)>=2 ? "payload":"NULL"
        guard sqlite3_prepare_v2(reader,"SELECT id,prompt,options,answer,"+payload+" FROM questions",-1,&scan,nil)==SQLITE_OK,
              sqlite3_prepare_v2(index,"INSERT OR IGNORE INTO fingerprints VALUES(?,?,?)",-1,&insert,nil)==SQLITE_OK else {throw PackageError.invalidDatabase}
        func normalize(_ value:String)->String {
            value.precomposedStringWithCompatibilityMapping.split(whereSeparator:{$0.isWhitespace}).joined(separator:" ")
        }
        var step = sqlite3_step(scan)
        while step==SQLITE_ROW {
            func value(_ column:Int32)throws->String {
                guard let p=sqlite3_column_text(scan,column) else {throw PackageError.invalidDatabase}
                return String(decoding:UnsafeBufferPointer(start:p,count:Int(sqlite3_column_bytes(scan,column))),as:UTF8.self)
            }
            let prompt = normalize(try value(1))
            let options=try JSONDecoder().decode([String].self,from:Data(value(2).utf8))
            let stem = CryptoService.sha256(try JSONEncoder().encode([prompt] + options.map(normalize).sorted()))
            let question = sqlite3_column_type(scan,4)==SQLITE_NULL ? nil : try JSONDecoder().decode(ExchangeQuestion.self,from:Data(value(4).utf8))
            let answers:[String]
            if let subjective=question?.answerText,!subjective.isEmpty {answers=[normalize(subjective)]}
            else {answers=try (question?.answerIndices ?? [Int(sqlite3_column_int(scan,3))]).map { guard options.indices.contains($0) else {throw PackageError.invalidDatabase};return normalize(options[$0]) }.sorted()}
            let key=CryptoService.sha256(try JSONEncoder().encode(answers))
            sqlite3_reset(insert)
            for (i,text) in [stem,key].enumerated(){_ = text.withCString{sqlite3_bind_text(insert,Int32(i+1),$0,-1,unsafeBitCast(-1,to:sqlite3_destructor_type.self))}}
            let id=sqlite3_column_int64(scan,0)
            sqlite3_bind_int64(insert,3,id)
            guard sqlite3_step(insert)==SQLITE_DONE else {throw PackageError.invalidDatabase}
            if incoming && sqlite3_changes(index)==0 {throw PublicDuplicate.repeated("本包题号 "+String(id))}
            step=sqlite3_step(scan)
        }
        guard step==SQLITE_DONE else{throw PackageError.invalidDatabase}
        try DatabaseMigrations.execute(index,"COMMIT")
        try FileManager.default.moveItem(at:staging,to:result)
        return result
    }

    // Factory demos are not previously published content. Keep their files and old
    // study identities intact, but do not let one exact seeded sample reject a whole
    // verified package. Customized legacy banks must still be checked.
    func isUntouchedFactoryDemo(name:String, source:URL) -> Bool {
        guard let seed=Self.starterQuestions.first(where:{$0.1==name}),
              source.lastPathComponent==CryptoService.sha256(Data(name.utf8))+".sqlite" else {return false}
        var db:OpaquePointer?, s:OpaquePointer?
        defer {sqlite3_finalize(s);sqlite3_close(db)}
        guard sqlite3_open_v2(source.absoluteString+"?mode=ro",&db,SQLITE_OPEN_READONLY | SQLITE_OPEN_URI,nil)==SQLITE_OK,
              sqlite3_prepare_v2(db,"SELECT id,textbook,prompt,options,answer,explanation FROM questions LIMIT 2",-1,&s,nil)==SQLITE_OK,
              sqlite3_step(s)==SQLITE_ROW else {return false}
        let col0 = sqlite3_column_int64(s, 0)
        let col1 = sqlite3_column_text(s, 1).map { String(cString: $0) }
        let col2 = sqlite3_column_text(s, 2).map { String(cString: $0) }
        let col3 = sqlite3_column_text(s, 3).map { String(cString: $0) }
        let col4 = sqlite3_column_int(s, 4)
        let col5 = sqlite3_column_text(s, 5).map { String(cString: $0) }
        let finished = sqlite3_step(s) == SQLITE_DONE
        return col0 == seed.0 && col1 == seed.1 && col2 == seed.2 &&
               col3 == seed.3 && col4 == Int32(seed.4) && col5 == seed.5 && finished
    }

    func checkPublicDuplicates(staged: URL, replacing packageID:String, editionID:String?)throws {
        let url=try fingerprintIndex(for:staged,incoming:true)
        var dbIndex:OpaquePointer?, packs:OpaquePointer?
        defer{sqlite3_finalize(packs);sqlite3_close(dbIndex)}
        guard sqlite3_open_v2(url.path,&dbIndex,SQLITE_OPEN_READONLY,nil)==SQLITE_OK,
              sqlite3_prepare_v2(db,"SELECT filename,title,0 FROM installed_packages WHERE package_id<>?1 AND (?2 IS NULL OR json_extract(CAST(manifest AS TEXT),'$.catalogEditionID') IS NULL OR json_extract(CAST(manifest AS TEXT),'$.catalogEditionID')=?2) UNION ALL SELECT filename,name,1 FROM packages",-1,&packs,nil)==SQLITE_OK else{throw PackageError.invalidDatabase}
        _ = packageID.withCString{sqlite3_bind_text(packs,1,$0,-1,unsafeBitCast(-1,to:sqlite3_destructor_type.self))}
        if let editionID {
            _ = editionID.withCString{sqlite3_bind_text(packs,2,$0,-1,unsafeBitCast(-1,to:sqlite3_destructor_type.self))}
        } else {
            _ = sqlite3_bind_null(packs,2)
        }
        var step=sqlite3_step(packs)
        while step==SQLITE_ROW {
            let source=folder.appendingPathComponent(String(cString:sqlite3_column_text(packs,0)))
            let title=String(cString:sqlite3_column_text(packs,1))
            if sqlite3_column_int(packs,2)==1 && isUntouchedFactoryDemo(name:title,source:source) {
                step=sqlite3_step(packs); continue
            }
            let existing=try fingerprintIndex(for:source,incoming:false)
            try DatabaseMigrations.execute(dbIndex,"ATTACH DATABASE '"+existing.path.replacingOccurrences(of:"'",with:"''")+"' AS prior")
            var match:OpaquePointer?
            do {
                defer{sqlite3_finalize(match)}
                guard sqlite3_prepare_v2(dbIndex,"SELECT p.qid,p.answer=n.answer FROM main.fingerprints n CROSS JOIN prior.fingerprints p WHERE p.stem=n.stem LIMIT 1",-1,&match,nil)==SQLITE_OK else{throw PackageError.invalidDatabase}
                let rc=sqlite3_step(match)
                if rc==SQLITE_ROW {
                    let location=title+" · "+String(sqlite3_column_int64(match,0))
                    throw sqlite3_column_int(match,1)==1 ? PublicDuplicate.repeated(location):PublicDuplicate.conflicting(location)
                }
                guard rc==SQLITE_DONE else{throw PackageError.invalidDatabase}
            }
            try DatabaseMigrations.execute(dbIndex,"DETACH DATABASE prior")
            step=sqlite3_step(packs)
        }
        guard step==SQLITE_DONE else{throw PackageError.invalidDatabase}
    }
}
