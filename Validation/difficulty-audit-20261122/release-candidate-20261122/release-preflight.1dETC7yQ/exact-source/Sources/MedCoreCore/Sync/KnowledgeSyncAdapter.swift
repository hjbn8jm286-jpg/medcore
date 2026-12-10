import Foundation
import CSQLite

/// Only installed public-package references have portable identity today.
public enum PublicQuestionSyncReference {
    public static func validate(_ reference:String)throws {
        let parts=reference.split(separator:":",omittingEmptySubsequences:false)
        guard parts.count==2,UUID(uuidString:String(parts[0])) != nil,
              let id=Int64(parts[1]),id>0,String(id)==parts[1] else{throw SyncFailure.invalidRecord}
    }
}

/// v1 unlinked knowledge; v2 adds public package UUID + publisher question ID references.
public struct KnowledgeSyncPayload:Codable,Sendable {
    public let schemaVersion:Int
    public let point:KnowledgePoint
    public init(point:KnowledgePoint){schemaVersion=point.questionReferences.contains(where: { PrivateQuestionReference($0) != nil }) ? 3 : (point.questionReferences.isEmpty ? 1:2);self.point=point}
    func validate()throws {
        guard !point.isPublic,point.medicallyReviewed==nil,point.reviewSource==nil,
              (schemaVersion==1 && point.questionReferences.isEmpty) || schemaVersion==2 || schemaVersion==3 else{throw SyncFailure.invalidRecord}
        for reference in point.questionReferences {
            if schemaVersion == 3, PrivateQuestionReference(reference) != nil { continue }
            try PublicQuestionSyncReference.validate(reference)
        }
        try point.validate()
    }
    func bytes()throws->Data {try validate();let encoder=JSONEncoder();encoder.outputFormatting=[.sortedKeys];return try encoder.encode(self)}
}

public struct KnowledgeSyncRow:Sendable {
    public let point:KnowledgePoint
    public let deleted:Bool
    public let modifiedAt:Date
}

extension Store {
    /// Includes tombstones; bounded keyset scan, independent of public resources.
    public func knowledgeSyncRows(after:String="")throws->[KnowledgeSyncRow]{
        var s:OpaquePointer?;defer{sqlite3_finalize(s)}
        guard sqlite3_prepare_v2(db,"SELECT id,title,body,textbook,chapter,question_refs,origin,deleted,updated,edition_id FROM private_knowledge WHERE id>? ORDER BY id LIMIT 50",-1,&s,nil)==SQLITE_OK else{throw StoreError.invalidInput}
        _ = after.withCString{sqlite3_bind_text(s,1,$0,-1,unsafeBitCast(-1,to:sqlite3_destructor_type.self))}
        var rows:[KnowledgeSyncRow]=[]
        while sqlite3_step(s)==SQLITE_ROW {
            func text(_ column:Int32)->String{String(cString:sqlite3_column_text(s,column))}
            let point=KnowledgePoint(id:text(0),title:text(1),body:text(2),textbook:text(3),chapter:text(4),questionReferences:try JSONDecoder().decode([String].self,from:Data(text(5).utf8)),origin:text(6),editionID:sqlite3_column_text(s,9).map { String(cString:$0) })
            rows.append(KnowledgeSyncRow(point:point,deleted:sqlite3_column_int(s,7)==1,modifiedAt:Date(timeIntervalSince1970:sqlite3_column_double(s,8))))
        }
        return rows
    }
    func applyKnowledgeSync(_ payload:KnowledgeSyncPayload,deleted:Bool,expected:KnowledgeSyncPayload?,expectedDeleted:Bool?)throws {
        try payload.validate()
        try DatabaseMigrations.execute(db,"BEGIN IMMEDIATE")
        do {
            var s:OpaquePointer?;defer{sqlite3_finalize(s)}
            guard sqlite3_prepare_v2(db,"SELECT title,body,textbook,chapter,question_refs,origin,deleted,edition_id FROM private_knowledge WHERE id=?",-1,&s,nil)==SQLITE_OK else{throw StoreError.invalidInput}
            _ = payload.point.id.withCString{sqlite3_bind_text(s,1,$0,-1,unsafeBitCast(-1,to:sqlite3_destructor_type.self))}
            let result=sqlite3_step(s)
            if result==SQLITE_ROW {
                func text(_ column:Int32)->String{String(cString:sqlite3_column_text(s,column))}
                let current=try portableKnowledge(KnowledgePoint(id:payload.point.id,title:text(0),body:text(1),textbook:text(2),chapter:text(3),questionReferences:try JSONDecoder().decode([String].self,from:Data(text(4).utf8)),origin:text(5),editionID:sqlite3_column_text(s,7).map { String(cString:$0) }))
                let tombstone=sqlite3_column_int(s,6)==1
                if try current.bytes()==payload.bytes(),tombstone==deleted {try DatabaseMigrations.execute(db,"COMMIT");return}
                guard let expected,try current.bytes()==expected.bytes(),tombstone==expectedDeleted else{throw SyncFailure.concurrentChange}
            } else if result != SQLITE_DONE {throw StoreError.invalidInput}
            else if expected != nil {throw SyncFailure.concurrentChange}
            try writeKnowledge(payload.point,deleted:deleted,enqueue:false)
            try DatabaseMigrations.execute(db,"COMMIT")
            NotificationCenter.default.post(name:Notification.Name("MedCore.privateSyncChanged"),object:nil)
        }catch{try? DatabaseMigrations.execute(db,"ROLLBACK");throw error}
    }
}

/// Explicitly constructed for a single account. Not enabled automatically at app startup.
public actor KnowledgeSyncAdapter:PrivateSyncAdapter {
    public private(set) var unsupportedRowCount=0
    private let store:Store
    private let ledger:SyncLedger
    private let userID:String
    private let deviceID:String
    public init(store:Store,ledger:SyncLedger,userID:String,deviceID:String){self.store=store;self.ledger=ledger;self.userID=userID;self.deviceID=deviceID}
    /// Reconciliation scan preserves changes after a crash between business writes and ledger writes.
    /// Private/legacy question references remain rejected until their identity adapter is implemented.
    public func capturePage(after:String="")async throws->String? {
        if after.isEmpty{unsupportedRowCount=0}
        let rows=try await store.knowledgeSyncRows(after:after)
        for row in rows {
            let bytes:Data
            do{bytes=try await store.portableKnowledge(row.point).bytes()}
            catch SyncFailure.invalidRecord{unsupportedRowCount+=1;continue}
            let old=try await ledger.record(entity:.privateKnowledge,id:row.point.id)
            if old?.payload==bytes,old?.isDeleted==row.deleted{continue}
            let record=SyncRecord(userID:userID,deviceID:deviceID,entity:.privateKnowledge,id:row.point.id,modifiedAt:row.modifiedAt,syncVersion:old?.syncVersion ?? 0,isDeleted:row.deleted,payload:bytes)
            try await ledger.localChange(record)
        }
        return rows.count==50 ? rows.last?.point.id:nil
    }
    public func applyRemote(_ record:SyncRecord,expectedLocalRevision:UUID?)async throws {
        guard record.userID==userID,record.entity == .privateKnowledge else{throw SyncFailure.invalidRecord}
        let payload=try JSONDecoder().decode(KnowledgeSyncPayload.self,from:record.payload)
        guard payload.point.id==record.id else{throw SyncFailure.invalidRecord}
        let old=try await ledger.record(entity:.privateKnowledge,id:record.id)
        guard old?.revision==expectedLocalRevision else{throw SyncFailure.concurrentChange}
        let expected=try old.map{try JSONDecoder().decode(KnowledgeSyncPayload.self,from:$0.payload)}
        try Task.checkCancellation()
        try await store.applyKnowledgeSync(payload,deleted:record.isDeleted,expected:expected,expectedDeleted:old?.isDeleted)
    }
    public func copyForConflict(_ record:SyncRecord)async throws->SyncRecord {
        guard record.userID==userID,record.entity == .privateKnowledge else{throw SyncFailure.invalidRecord}
        let payload=try JSONDecoder().decode(KnowledgeSyncPayload.self,from:record.payload)
        try payload.validate()
        guard payload.point.id==record.id else{throw SyncFailure.invalidRecord}
        // A stable operation identity survives process death and repeated resolution attempts.
        let identity=try JSONEncoder().encode([userID,record.entity.rawValue,record.id,record.revision.uuidString])
        let copyID="conflict-"+CryptoService.sha256(identity)
        var point=payload.point;point.id=copyID
        let copyPayload=KnowledgeSyncPayload(point:point)
        let copy=SyncRecord(userID:userID,deviceID:deviceID,entity:.privateKnowledge,id:copyID,modifiedAt:record.modifiedAt,payload:try copyPayload.bytes(),revision:record.revision)
        // An already queued/edited/uploaded copy must never be reset by resolution replay.
        if try await ledger.record(entity:.privateKnowledge,id:copyID) != nil{return copy}
        try await store.applyKnowledgeSync(copyPayload,deleted:false,expected:nil,expectedDeleted:nil)
        return copy
    }
}
