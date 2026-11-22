import Foundation
import CSQLite

/// Separate account-scoped metadata database. No changes to the business SQLite schema.
public actor SyncLedger {
    private let connection:SQLiteConnection
    private let userID:String
    public init(directory:URL,userID:String,endpoint:String="")throws{
        guard !userID.isEmpty else{throw SyncFailure.invalidAccount};self.userID=userID
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        let identity = try JSONEncoder().encode([endpoint,userID])
        let name=CryptoService.sha256(identity)+".sqlite"
        var db:OpaquePointer?;let result=sqlite3_open(directory.appendingPathComponent(name).path,&db);connection=SQLiteConnection(db)
        guard result==SQLITE_OK else{throw StoreError.invalidInput}
        sqlite3_busy_timeout(db,10000)
        try DatabaseMigrations.execute(db,"""
        PRAGMA journal_mode=WAL;
        CREATE TABLE IF NOT EXISTS records(k TEXT PRIMARY KEY,body BLOB NOT NULL,pending INTEGER NOT NULL);
        CREATE INDEX IF NOT EXISTS pending_records ON records(pending,k);
        CREATE TABLE IF NOT EXISTS conflicts(k TEXT PRIMARY KEY,body BLOB NOT NULL);
        CREATE TABLE IF NOT EXISTS state(k TEXT PRIMARY KEY,v BLOB NOT NULL);
        CREATE TABLE IF NOT EXISTS id_map(entity TEXT NOT NULL,local_id TEXT NOT NULL,canonical_id TEXT NOT NULL,PRIMARY KEY(entity,local_id),UNIQUE(entity,canonical_id));
        """)
    }
    private var db:OpaquePointer?{connection.handle}
    private func put<T:Encodable>(_ value:T,table:String,key:String,pending:Bool=false)throws{
        let bytes=try JSONEncoder().encode(value);var s:OpaquePointer?;defer{sqlite3_finalize(s)}
        let sql=table=="records" ? "INSERT INTO records VALUES(?,?,?) ON CONFLICT(k) DO UPDATE SET body=excluded.body,pending=excluded.pending":"INSERT INTO \(table) VALUES(?,?) ON CONFLICT(k) DO UPDATE SET \(table=="state" ? "v":"body")=excluded.\(table=="state" ? "v":"body")"
        guard sqlite3_prepare_v2(db,sql,-1,&s,nil)==SQLITE_OK else{throw StoreError.invalidInput}
        _ = key.withCString{sqlite3_bind_text(s,1,$0,-1,unsafeBitCast(-1,to:sqlite3_destructor_type.self))};_ = bytes.withUnsafeBytes{sqlite3_bind_blob(s,2,$0.baseAddress,Int32(bytes.count),unsafeBitCast(-1,to:sqlite3_destructor_type.self))};if table=="records"{sqlite3_bind_int(s,3,pending ? 1:0)}
        guard sqlite3_step(s)==SQLITE_DONE else{throw StoreError.invalidInput}
    }
    private func get<T:Decodable>(_ type:T.Type,table:String,key:String)throws->T?{
        var s:OpaquePointer?;defer{sqlite3_finalize(s)}
        guard sqlite3_prepare_v2(db,"SELECT \(table=="state" ? "v":"body") FROM \(table) WHERE k=?",-1,&s,nil)==SQLITE_OK else{throw StoreError.invalidInput}
        _ = key.withCString{sqlite3_bind_text(s,1,$0,-1,unsafeBitCast(-1,to:sqlite3_destructor_type.self))}
        guard sqlite3_step(s)==SQLITE_ROW,let b=sqlite3_column_blob(s,0)else{return nil};return try JSONDecoder().decode(type,from:Data(bytes:b,count:Int(sqlite3_column_bytes(s,0))))
    }
    private func remove(table:String,key:String)throws{var s:OpaquePointer?;defer{sqlite3_finalize(s)};guard sqlite3_prepare_v2(db,"DELETE FROM \(table) WHERE k=?",-1,&s,nil)==SQLITE_OK else{throw StoreError.invalidInput};_ = key.withCString{sqlite3_bind_text(s,1,$0,-1,unsafeBitCast(-1,to:sqlite3_destructor_type.self))};guard sqlite3_step(s)==SQLITE_DONE else{throw StoreError.invalidInput}}
    /// Persist once per private local row. Never derive cloud identity from a local integer.
    public func canonicalID(entity:PrivateEntity,localID:String)throws->String {
        try validateMappingID(localID)
        if let existing=try mapping(entity:entity,value:localID,reverse:false){return existing}
        let canonical=UUID().uuidString.lowercased()
        try bindIdentity(entity:entity,localID:localID,canonicalID:canonical)
        return canonical
    }
    public func localID(entity:PrivateEntity,canonicalID:String)throws->String? {
        try validateMappingID(canonicalID)
        return try mapping(entity:entity,value:canonicalID,reverse:true)
    }
    /// Used after allocating a local row for a downloaded entity. Existing bindings are immutable.
    public func bindIdentity(entity:PrivateEntity,localID:String,canonicalID:String)throws {
        try validateMappingID(localID);try validateMappingID(canonicalID)
        var statement:OpaquePointer?;defer{sqlite3_finalize(statement)}
        guard sqlite3_prepare_v2(db,"INSERT INTO id_map(entity,local_id,canonical_id) VALUES(?,?,?) ON CONFLICT DO NOTHING",-1,&statement,nil)==SQLITE_OK else{throw StoreError.invalidInput}
        for (index,value) in [entity.rawValue,localID,canonicalID].enumerated(){
            _ = value.withCString{sqlite3_bind_text(statement,Int32(index+1),$0,-1,unsafeBitCast(-1,to:sqlite3_destructor_type.self))}
        }
        guard sqlite3_step(statement)==SQLITE_DONE else{throw StoreError.invalidInput}
        guard try mapping(entity:entity,value:localID,reverse:false)==canonicalID else{throw SyncFailure.invalidRecord}
    }
    private func validateMappingID(_ value:String)throws {
        guard !value.isEmpty,value.utf8.count<=512,!value.contains("\u{0000}") else{throw SyncFailure.invalidRecord}
    }
    private func mapping(entity:PrivateEntity,value:String,reverse:Bool)throws->String? {
        var statement:OpaquePointer?;defer{sqlite3_finalize(statement)}
        let sql=reverse ? "SELECT local_id FROM id_map WHERE entity=? AND canonical_id=?":"SELECT canonical_id FROM id_map WHERE entity=? AND local_id=?"
        guard sqlite3_prepare_v2(db,sql,-1,&statement,nil)==SQLITE_OK else{throw StoreError.invalidInput}
        for (index,text) in [entity.rawValue,value].enumerated(){
            _ = text.withCString{sqlite3_bind_text(statement,Int32(index+1),$0,-1,unsafeBitCast(-1,to:sqlite3_destructor_type.self))}
        }
        let result=sqlite3_step(statement)
        if result==SQLITE_DONE{return nil}
        guard result==SQLITE_ROW,let text=sqlite3_column_text(statement,0) else{throw StoreError.invalidInput}
        return String(cString:text)
    }
    public func localChange(_ record:SyncRecord)throws{
        guard record.userID==userID,!record.id.isEmpty,record.payload.count<=1_000_000,record.modifiedAt.timeIntervalSince1970.isFinite else{throw SyncFailure.invalidRecord}
        try DatabaseMigrations.execute(db,"BEGIN IMMEDIATE")
        do {
            try put(record,table:"records",key:record.key,pending:true)
            if let conflict=try get(SyncConflict.self,table:"conflicts",key:record.key) {
                try put(SyncConflict(local:record,remote:conflict.remote),table:"conflicts",key:record.key)
            }
            try DatabaseMigrations.execute(db,"COMMIT")
        }catch{try? DatabaseMigrations.execute(db,"ROLLBACK");throw error}
    }
    /// Preserve a previously queued, edited or acknowledged conflict copy on replay.
    public func queueCopyIfAbsent(_ record:SyncRecord)throws {
        guard try self.record(entity:record.entity,id:record.id)==nil else{return}
        try localChange(record)
    }
    public func record(entity:PrivateEntity,id:String)throws->SyncRecord?{try get(SyncRecord.self,table:"records",key:entity.rawValue+":"+id)}
    public func records(entity:PrivateEntity,after:String="")throws->[SyncRecord] {
        var s:OpaquePointer?;defer{sqlite3_finalize(s)}
        let prefix=entity.rawValue+":"
        guard sqlite3_prepare_v2(db,"SELECT body FROM records WHERE k>? AND k<? ORDER BY k LIMIT 50",-1,&s,nil)==SQLITE_OK else{throw StoreError.invalidInput}
        for (i,value) in [prefix+after,entity.rawValue+";"].enumerated(){_ = value.withCString{sqlite3_bind_text(s,Int32(i+1),$0,-1,unsafeBitCast(-1,to:sqlite3_destructor_type.self))}}
        var result:[SyncRecord]=[];var status=sqlite3_step(s)
        while status==SQLITE_ROW{guard let b=sqlite3_column_blob(s,0)else{throw StoreError.invalidInput};result.append(try JSONDecoder().decode(SyncRecord.self,from:Data(bytes:b,count:Int(sqlite3_column_bytes(s,0)))));status=sqlite3_step(s)}
        guard status==SQLITE_DONE else{throw StoreError.invalidInput};return result
    }
    public func pending(limit:Int=100)throws->[SyncRecord]{
        var s:OpaquePointer?;defer{sqlite3_finalize(s)};guard sqlite3_prepare_v2(db,"SELECT body FROM records WHERE pending=1 AND k NOT IN (SELECT k FROM conflicts) ORDER BY k LIMIT ?",-1,&s,nil)==SQLITE_OK else{throw StoreError.invalidInput};sqlite3_bind_int(s,1,Int32(max(1,min(limit,100))))
        var result:[SyncRecord]=[];while sqlite3_step(s)==SQLITE_ROW{guard let b=sqlite3_column_blob(s,0)else{throw StoreError.invalidInput};result.append(try JSONDecoder().decode(SyncRecord.self,from:Data(bytes:b,count:Int(sqlite3_column_bytes(s,0)))))};return result
    }
    public func acknowledge(_ ack:SyncAcknowledgment)throws{
        let key=ack.entity.rawValue+":"+ack.id
        guard var current=try get(SyncRecord.self,table:"records",key:key) else{return}
        guard ack.serverVersion>0 else{throw SyncFailure.invalidRecord}
        if current.revision != ack.revision {
            // A new edit may have been captured while the previous revision was in flight.
            // Advance its baseline without replacing or acknowledging the new edit.
            if ack.serverVersion>current.syncVersion {
                current.syncVersion=ack.serverVersion
                try put(current,table:"records",key:key,pending:true)
            }
            return
        }
        guard ack.serverVersion>=current.syncVersion else{throw SyncFailure.invalidRecord}
        current.syncVersion=ack.serverVersion;try put(current,table:"records",key:key,pending:false)
    }
    public func needsRemote(_ remote:SyncRecord)throws->Bool{
        guard remote.userID==userID,!remote.id.isEmpty,remote.syncVersion>0,remote.payload.count<=1_000_000 else{throw SyncFailure.invalidRecord}
        guard var local=try get(SyncRecord.self,table:"records",key:remote.key)else{return true}
        if remote.syncVersion<=local.syncVersion{return false}
        let isPending=try pendingKey(remote.key)
        if !isPending{return true}
        if remote.payload==local.payload && remote.isDeleted==local.isDeleted{return true}
        if local.clockTrusted && remote.clockTrusted && local.modifiedAt != remote.modifiedAt{if local.modifiedAt>remote.modifiedAt{local.syncVersion=remote.syncVersion;try put(local,table:"records",key:local.key,pending:true);return false};return true}
        try put(SyncConflict(local:local,remote:remote),table:"conflicts",key:remote.key);return false
    }
    private func pendingKey(_ key:String)throws->Bool{var s:OpaquePointer?;defer{sqlite3_finalize(s)};guard sqlite3_prepare_v2(db,"SELECT pending FROM records WHERE k=?",-1,&s,nil)==SQLITE_OK else{throw StoreError.invalidInput};_ = key.withCString{sqlite3_bind_text(s,1,$0,-1,unsafeBitCast(-1,to:sqlite3_destructor_type.self))};return sqlite3_step(s)==SQLITE_ROW && sqlite3_column_int(s,0)==1}
    public func acceptRemote(_ remote:SyncRecord,expectedLocalRevision:UUID?)throws{
        guard remote.userID==userID else{throw SyncFailure.invalidAccount}
        try DatabaseMigrations.execute(db,"BEGIN IMMEDIATE")
        do {
            let current=try get(SyncRecord.self,table:"records",key:remote.key)
            guard current?.revision==expectedLocalRevision else{throw SyncFailure.concurrentChange}
            try put(remote,table:"records",key:remote.key);try remove(table:"conflicts",key:remote.key)
            try DatabaseMigrations.execute(db,"COMMIT")
        }catch{try? DatabaseMigrations.execute(db,"ROLLBACK");throw error}
    }
    public func conflicts()throws->[SyncConflict]{var s:OpaquePointer?;defer{sqlite3_finalize(s)};guard sqlite3_prepare_v2(db,"SELECT body FROM conflicts ORDER BY k LIMIT 100",-1,&s,nil)==SQLITE_OK else{throw StoreError.invalidInput};var result:[SyncConflict]=[];while sqlite3_step(s)==SQLITE_ROW{guard let b=sqlite3_column_blob(s,0)else{throw StoreError.invalidInput};result.append(try JSONDecoder().decode(SyncConflict.self,from:Data(bytes:b,count:Int(sqlite3_column_bytes(s,0)))))};return result}
    public func clearConflict(_ key:String)throws{try remove(table:"conflicts",key:key)}
    public func cursor()throws->String{try get(String.self,table:"state",key:"cursor") ?? ""}
    public func commitCursor(_ value:String)throws{try put(value,table:"state",key:"cursor")}
    public func success()throws{try put(Date(),table:"state",key:"lastSuccess");try put(0,table:"state",key:"failures");try remove(table:"state",key:"lastError")}
    public func failure(_ message:String)throws{let n=try get(Int.self,table:"state",key:"failures") ?? 0;try put(n+1,table:"state",key:"failures");try put(message,table:"state",key:"lastError")}
    public func status()throws->SyncStatus{
        func count(_ sql:String)throws->Int{var s:OpaquePointer?;defer{sqlite3_finalize(s)};guard sqlite3_prepare_v2(db,sql,-1,&s,nil)==SQLITE_OK,sqlite3_step(s)==SQLITE_ROW else{throw StoreError.invalidInput};return Int(sqlite3_column_int64(s,0))}
        return try SyncStatus(pending:count("SELECT count(*) FROM records WHERE pending=1"),conflicts:count("SELECT count(*) FROM conflicts"),lastSuccess:get(Date.self,table:"state",key:"lastSuccess"),lastError:get(String.self,table:"state",key:"lastError"),failures:get(Int.self,table:"state",key:"failures") ?? 0)
    }
}
