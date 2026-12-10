import Foundation
import MedCoreCore

/// Validated metadata for paperGeneration and backupMetadata. Payloads stay small;
/// exam bodies and backup blobs are not carried in these records.
struct ProtocolMetadataPayload: Codable {
    var schemaVersion = 1
    let id: UUID
    let createdAt: Double
    var templateID: UUID? = nil
    var rulesHash: String = ""
    var paperIDs: [UUID] = []
    var note: String = ""
    var byteSize: Int64 = 0
    var sha256: String = ""
    var filename: String = ""
    var kind: String = ""
    var key: String { id.uuidString.lowercased() }
    func bytes() throws -> Data { let e=JSONEncoder();e.outputFormatting=[.sortedKeys];return try e.encode(self) }
    func validate(entity:PrivateEntity) throws {
        guard schemaVersion==1,createdAt.isFinite,abs(createdAt)<=1e12,note.utf8.count<=10000,paperIDs.count<=100 else { throw SyncFailure.invalidRecord }
        var seen=Set<UUID>()
        for paper in paperIDs { guard seen.insert(paper).inserted else { throw SyncFailure.invalidRecord } }
        if !rulesHash.isEmpty {
            guard rulesHash.utf8.count==64,rulesHash.allSatisfy(\.isHexDigit) else { throw SyncFailure.invalidRecord }
        }
        if entity == .paperGeneration {
            guard filename.isEmpty,kind.isEmpty,byteSize==0,sha256.isEmpty else { throw SyncFailure.invalidRecord }
        } else if entity == .backupMetadata {
            guard paperIDs.isEmpty,templateID==nil,rulesHash.isEmpty else { throw SyncFailure.invalidRecord }
            guard (0...1_000_000_000_000).contains(byteSize) else { throw SyncFailure.invalidRecord }
            guard sha256.utf8.count==64,sha256.allSatisfy(\.isHexDigit) else { throw SyncFailure.invalidRecord }
            guard (1...255).contains(filename.utf8.count),!filename.contains("/"),!filename.contains("\\"),!filename.contains("\0"),filename != "." && filename != ".." else { throw SyncFailure.invalidRecord }
            guard ["sqlite","archive"].contains(kind) else { throw SyncFailure.invalidRecord }
        } else { throw SyncFailure.unsupportedEntity }
    }
}

/// File-backed first-class adapters for protocol entities that previously had no client handler.
@MainActor final class ProtocolMetadataSyncAdapter {
    private let store:Store, ledger:SyncLedger
    private let scope:String,userID:String,deviceID:String,entity:PrivateEntity
    private(set) var unsupportedRows=0
    init(store:Store,ledger:SyncLedger,scope:String,userID:String,deviceID:String,entity:PrivateEntity) {
        self.store=store;self.ledger=ledger;self.scope=scope;self.userID=userID;self.deviceID=deviceID;self.entity=entity
    }
    private var folderName:String { entity == .paperGeneration ? "PrivateSyncPaperGenerations":"PrivateSyncBackupMetadata" }
    private func directory() throws -> URL {
        let fm=FileManager.default
        let path=store.folder.appendingPathComponent(folderName,isDirectory:true)
        if fm.fileExists(atPath:path.path) {
            let v=try path.resourceValues(forKeys:[.isSymbolicLinkKey,.isDirectoryKey])
            guard v.isSymbolicLink != true,v.isDirectory == true else { throw SyncFailure.invalidRecord }
        } else { try fm.createDirectory(at:path,withIntermediateDirectories:false) }
        return path
    }
    private func file(_ id:String) throws -> URL {
        try directory().appendingPathComponent(id+".json")
    }
    private func read(_ url:URL,limit:Int=2_000_000) throws -> Data? {
        guard FileManager.default.fileExists(atPath:url.path) else { return nil }
        let v=try url.resourceValues(forKeys:[.isSymbolicLinkKey,.isRegularFileKey,.fileSizeKey])
        guard v.isSymbolicLink != true,v.isRegularFile == true,(v.fileSize ?? limit+1)<=limit else { throw SyncFailure.invalidRecord }
        return try Data(contentsOf:url)
    }
    func capture() async throws {
        unsupportedRows=0
        guard try await store.privateSyncOwnership(scope:scope) else { throw SyncFailure.invalidAccount }
        let files=try FileManager.default.contentsOfDirectory(at:directory(),includingPropertiesForKeys:nil)
        for (index,path) in files.enumerated() where path.pathExtension=="json" {
            try Task.checkCancellation(); if index%50==0 { await Task.yield() }
            do {
                guard let raw=try read(path) else { continue }
                let payload=try JSONDecoder().decode(ProtocolMetadataPayload.self,from:raw)
                try payload.validate(entity:entity)
                guard payload.key+".json"==path.lastPathComponent else { throw SyncFailure.invalidRecord }
                let bytes=try payload.bytes()
                let old=try await ledger.record(entity:entity,id:payload.key)
                if old?.payload==bytes,old?.isDeleted==false { continue }
                try await ledger.localChange(SyncRecord(userID:userID,deviceID:deviceID,entity:entity,id:payload.key,syncVersion:old?.syncVersion ?? 0,payload:bytes))
            } catch SyncFailure.invalidRecord { unsupportedRows+=1 }
        }
        var after=""
        while true {
            let oldRows=try await ledger.records(entity:entity,after:after)
            for old in oldRows where !old.isDeleted {
                let payload=try JSONDecoder().decode(ProtocolMetadataPayload.self,from:old.payload)
                try payload.validate(entity:entity)
                if try read(file(payload.key)) != nil { continue }
                var deleted=old;deleted.isDeleted=true;deleted.revision=UUID();deleted.modifiedAt=Date();deleted.deviceID=deviceID
                try await ledger.localChange(deleted)
            }
            guard oldRows.count==50,let last=oldRows.last else { break }; after=last.id
        }
    }
    func apply(_ record:SyncRecord,expectedRevision:UUID?) async throws {
        guard record.userID==userID,record.entity==entity,try await store.privateSyncOwnership(scope:scope) else { throw SyncFailure.invalidAccount }
        let payload=try JSONDecoder().decode(ProtocolMetadataPayload.self,from:record.payload)
        try payload.validate(entity:entity)
        guard payload.key==record.id else { throw SyncFailure.invalidRecord }
        let old=try await ledger.record(entity:entity,id:record.id)
        guard old?.revision==expectedRevision else { throw SyncFailure.concurrentChange }
        let path=try file(payload.key)
        let current=try read(path)
        if current==record.payload,!record.isDeleted { return }
        if current==nil,record.isDeleted { return }
        let previous=old?.isDeleted==true ? nil:old?.payload
        guard current==previous || current==nil && previous==nil else { throw SyncFailure.concurrentChange }
        try Task.checkCancellation()
        guard try await store.privateSyncOwnership(scope:scope) else { throw SyncFailure.invalidAccount }
        if record.isDeleted {
            if FileManager.default.fileExists(atPath:path.path) { try FileManager.default.removeItem(at:path) }
        } else {
            try record.payload.write(to:path,options:.atomic)
        }
    }
    func copyForConflict(_ record:SyncRecord) async throws -> SyncRecord {
        guard record.entity==entity else { throw SyncFailure.unsupportedEntity }
        let payload=try JSONDecoder().decode(ProtocolMetadataPayload.self,from:record.payload)
        try payload.validate(entity:entity)
        let copy=ProtocolMetadataPayload(
            id:UUID(),createdAt:Date().timeIntervalSince1970,templateID:payload.templateID,rulesHash:payload.rulesHash,
            paperIDs:payload.paperIDs,note:payload.note,byteSize:payload.byteSize,sha256:payload.sha256,
            filename: payload.filename.isEmpty ? payload.filename : "copy-"+UUID().uuidString.lowercased()+"-"+payload.filename,
            kind:payload.kind
        )
        try copy.validate(entity:entity)
        return SyncRecord(userID:userID,deviceID:deviceID,entity:entity,id:copy.key,payload:try copy.bytes())
    }
}
