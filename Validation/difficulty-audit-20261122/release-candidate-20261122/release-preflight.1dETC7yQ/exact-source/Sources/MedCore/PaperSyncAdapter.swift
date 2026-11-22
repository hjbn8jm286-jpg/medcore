import Foundation
import MedCoreCore

/// Only rules and stable references travel. FixedExam's embedded public Question bodies do not.
struct PaperSyncPayload: Codable {
    struct Item: Codable { let reference: String; let points: Int; let chapter: String? }
    var schemaVersion = 1
    let kind: String
    let id: UUID
    let rules: Data
    let items: [Item]
    var key: String { kind+":"+id.uuidString }
    func bytes() throws -> Data { let e=JSONEncoder();e.outputFormatting=[.sortedKeys];return try e.encode(self) }
    func validate() throws {
        guard schemaVersion==1,["paper","template"].contains(kind),items.count<=10000,(try bytes()).count<=1000000 else { throw SyncFailure.invalidRecord }
        let r=try JSONDecoder().decode(ExamRules.self,from:rules)
        guard (1...1440).contains(r.minutes),r.name.utf8.count<=10000,r.counts.values.allSatisfy({(0...10000).contains($0)}),r.points.values.allSatisfy({(0...10000).contains($0)}),kind != "template" || (r.id==id && items.isEmpty) else { throw SyncFailure.invalidRecord }
        var seen=Set<String>()
        for item in items {
            guard !item.reference.isEmpty,item.reference.utf8.count<=512,!item.reference.contains("\u{0000}"),(0...10000).contains(item.points),seen.insert(item.reference).inserted else { throw SyncFailure.invalidRecord }
        }
    }
}
private struct PaperSyncCache: Codable { let payload: PaperSyncPayload; var materialized: Bool; var previousHash:String?=nil; var deleted=false }

/// This adapter uses the existing ExamRules / FixedExam shelf, not an invented paper table.
/// Missing public/private questions leave a durable reference-only definition pending.
@MainActor final class PaperSyncAdapter {
    private let store:Store, ledger:SyncLedger
    private let scope:String,userID:String,deviceID:String
    private(set) var pendingDependencies=0
    private(set) var unsupportedRows=0
    init(store:Store,ledger:SyncLedger,scope:String,userID:String,deviceID:String) {
        self.store=store;self.ledger=ledger;self.scope=scope;self.userID=userID;self.deviceID=deviceID
    }
    private func paths(_ kind:String) throws -> URL {
        let fm=FileManager.default
        let exams=store.folder.appendingPathComponent("Exams",isDirectory:true)
        let path=exams.appendingPathComponent(kind,isDirectory:true)
        for directory in [exams,path] {
            if fm.fileExists(atPath:directory.path) {
                let v=try directory.resourceValues(forKeys:[.isSymbolicLinkKey,.isDirectoryKey])
                guard v.isSymbolicLink != true,v.isDirectory == true else {throw SyncFailure.invalidRecord}
            }else{try fm.createDirectory(at:directory,withIntermediateDirectories:false)}
        }
        return path
    }
    private func file(_ payload:PaperSyncPayload)throws->URL {
        try paths(payload.kind=="paper" ? "papers":"templates").appendingPathComponent(payload.id.uuidString+".json")
    }
    private func cacheFile(_ payload:PaperSyncPayload)throws->URL {
        let root=store.folder.appendingPathComponent("PrivateSyncPaperDefinitions",isDirectory:true)
        if FileManager.default.fileExists(atPath:root.path) {
            let v=try root.resourceValues(forKeys:[.isSymbolicLinkKey,.isDirectoryKey]);guard v.isSymbolicLink != true,v.isDirectory == true else{throw SyncFailure.invalidRecord}
        }else{try FileManager.default.createDirectory(at:root,withIntermediateDirectories:false)}
        return root.appendingPathComponent(payload.kind+"."+payload.id.uuidString+".json")
    }
    private func read(_ url:URL,limit:Int=64000000)throws->Data? {
        guard FileManager.default.fileExists(atPath:url.path) else{return nil}
        let v=try url.resourceValues(forKeys:[.isSymbolicLinkKey,.isRegularFileKey,.fileSizeKey])
        guard v.isSymbolicLink != true,v.isRegularFile == true,(v.fileSize ?? limit+1)<=limit else{throw SyncFailure.invalidRecord}
        return try Data(contentsOf:url)
    }
    private func rulesBytes(_ rules:ExamRules)throws->Data {
        // JSONEncoder does not give Set a stable order. Canonicalize those arrays.
        var object=try JSONSerialization.jsonObject(with:JSONEncoder().encode(rules)) as! [String:Any]
        object["chapters"]=rules.chapters.sorted()
        if let sections=rules.sectionsByChapter {object["sectionsByChapter"]=sections.mapValues{$0.sorted()}}
        return try JSONSerialization.data(withJSONObject:object,options:[.sortedKeys])
    }
    private func snapshot(kind:String,id:UUID)async throws->(PaperSyncPayload,Data)? {
        let stub=PaperSyncPayload(kind:kind,id:id,rules:Data(),items:[])
        guard let raw=try PersonalExamArchive.coordinated({try read(file(stub))}) else{return nil}
        let payload:PaperSyncPayload
        if kind=="template" {
            let rules=try JSONDecoder().decode(ExamRules.self,from:raw)
            guard rules.id==id else{throw SyncFailure.invalidRecord}
            payload=PaperSyncPayload(kind:kind,id:id,rules:try rulesBytes(rules),items:[])
        }else{
            let paper=try JSONDecoder().decode(FixedExam.self,from:raw)
            guard paper.id==id else{throw SyncFailure.invalidRecord}
            var items:[PaperSyncPayload.Item]=[]
            for item in paper.items {
                try Task.checkCancellation()
                let reference=try await store.canonicalReferenceForSync(item.question.id,scope:scope)
                items.append(.init(reference:reference,points:item.points,chapter:item.catalogChapter))
            }
            payload=PaperSyncPayload(kind:kind,id:id,rules:try rulesBytes(paper.rules),items:items)
        }
        try payload.validate();return (payload,raw)
    }
    private func cache(_ payload:PaperSyncPayload)throws->PaperSyncCache? {
        guard let raw=try read(cacheFile(payload),limit:2000000) else{return nil}
        let value=try JSONDecoder().decode(PaperSyncCache.self,from:raw);try value.payload.validate()
        guard value.payload.key==payload.key else{throw SyncFailure.invalidRecord};return value
    }
    private func requireNoDependentAttempts(_ payload:PaperSyncPayload)throws {
        guard payload.kind=="paper" else{return}
        let attempts=try FileManager.default.contentsOfDirectory(at:paths("attempts"),includingPropertiesForKeys:nil)
        for path in attempts where path.pathExtension=="json" {
            if let data=try read(path),let object=try JSONSerialization.jsonObject(with:data) as? [String:Any],let id=object["paperID"] as? String,UUID(uuidString:id)==payload.id {throw SyncFailure.concurrentChange}
        }
    }
    private func materialize(_ payload:PaperSyncPayload)async throws->Bool {
        try payload.validate();try Task.checkCancellation()
        let rules=try JSONDecoder().decode(ExamRules.self,from:payload.rules)
        let data:Data
        if payload.kind=="template" {data=try JSONEncoder().encode(rules)}
        else {
            var items:[FixedExam.Item]=[]
            for item in payload.items {
                guard let question=try await store.resolveQuestion(item.reference) else{return false}
                items.append(.init(question:question,points:item.points,catalogChapter:item.chapter))
            }
            data=try JSONEncoder().encode(FixedExam(id:payload.id,rules:rules,items:items))
        }
        try Task.checkCancellation()
        guard try await store.privateSyncOwnership(scope:scope) else{throw SyncFailure.invalidAccount}
        return try PersonalExamArchive.coordinated {
            let path=try file(payload)
            let current=try read(path)
            let pending=try cache(payload)
            guard current==nil || (pending?.deleted != true && pending?.previousHash == current.map(CryptoService.sha256)) else{return false}
            try data.write(to:path,options:.atomic)
            try JSONEncoder().encode(PaperSyncCache(payload:payload,materialized:true)).write(to:cacheFile(payload),options:.atomic)
            NotificationCenter.default.post(name:ExamShelf.paperSaved,object:store.folder)
            return true
        }
    }
    func capture()async throws {
        pendingDependencies=0;unsupportedRows=0
        guard try await store.privateSyncOwnership(scope:scope) else{throw SyncFailure.invalidAccount}
        for kind in ["paper","template"] {
            let files=try PersonalExamArchive.coordinated {try FileManager.default.contentsOfDirectory(at:paths(kind=="paper" ? "papers":"templates"),includingPropertiesForKeys:nil)}
            for (index,path) in files.enumerated() where path.pathExtension=="json" {
                try Task.checkCancellation();if index%50==0{await Task.yield()}
                guard let id=UUID(uuidString:path.deletingPathExtension().lastPathComponent) else{throw SyncFailure.invalidRecord}
                do {
                    let stub=PaperSyncPayload(kind:kind,id:id,rules:Data(),items:[])
                    if let cached=try cache(stub),!cached.materialized,let raw=try read(file(stub)),cached.previousHash==CryptoService.sha256(raw) {
                        if cached.deleted {try PersonalExamArchive.coordinated{try requireNoDependentAttempts(stub);try FileManager.default.removeItem(at:file(stub))}}
                        else if !(try await materialize(cached.payload)){pendingDependencies+=1}
                        continue
                    }
                    guard let (payload,_)=try await snapshot(kind:kind,id:id) else{continue}
                    let bytes=try payload.bytes(),old=try await ledger.record(entity:.customPaper,id:payload.key)
                    if old?.payload==bytes,old?.isDeleted==false{continue}
                    try await ledger.localChange(SyncRecord(userID:userID,deviceID:deviceID,entity:.customPaper,id:payload.key,syncVersion:old?.syncVersion ?? 0,payload:bytes))
                }catch SyncFailure.invalidRecord{unsupportedRows+=1}
            }
        }
        var after=""
        while true {
            let oldRows=try await ledger.records(entity:.customPaper,after:after)
            for old in oldRows where !old.isDeleted {
                let payload=try JSONDecoder().decode(PaperSyncPayload.self,from:old.payload);try payload.validate()
                if try read(file(payload)) != nil{continue}
                if let cached=try cache(payload),!cached.materialized,!cached.deleted {
                    if !(try await materialize(cached.payload)){pendingDependencies+=1};continue
                }
                var deleted=old;deleted.isDeleted=true;deleted.revision=UUID();deleted.modifiedAt=Date();deleted.deviceID=deviceID
                try await ledger.localChange(deleted)
            }
            guard oldRows.count==50,let last=oldRows.last else{break};after=last.id
        }
    }
    func apply(_ record:SyncRecord,expectedRevision:UUID?)async throws {
        guard record.userID==userID,record.entity == .customPaper,try await store.privateSyncOwnership(scope:scope) else{throw SyncFailure.invalidAccount}
        let payload=try JSONDecoder().decode(PaperSyncPayload.self,from:record.payload);try payload.validate()
        guard payload.key==record.id else{throw SyncFailure.invalidRecord}
        for item in payload.items {
            let canonical=try await store.canonicalReferenceForSync(item.reference,scope:scope)
            guard canonical==item.reference else{throw SyncFailure.invalidRecord}
        }
        let old=try await ledger.record(entity:.customPaper,id:record.id)
        guard old?.revision==expectedRevision else{throw SyncFailure.concurrentChange}
        let current=try await snapshot(kind:payload.kind,id:payload.id)
        let cached=try cache(payload)
        let recovering=cached?.materialized==false && cached?.previousHash==current.map{CryptoService.sha256($0.1)}
        let bytes=try recovering ? cached?.payload.bytes() : (current?.0.bytes() ?? (cached?.materialized==false && cached?.deleted != true ? cached?.payload.bytes():nil))
        if bytes==record.payload,!record.isDeleted {
            if cached?.materialized==false,!(try await materialize(payload)){pendingDependencies+=1}
            return
        }
        if bytes==nil,record.isDeleted{return}
        guard bytes==(old?.isDeleted==true ? nil:old?.payload) else{throw SyncFailure.concurrentChange}
        try Task.checkCancellation()
        guard try await store.privateSyncOwnership(scope:scope) else{throw SyncFailure.invalidAccount}
        try PersonalExamArchive.coordinated {
            let path=try file(payload)
            guard try read(path)==current?.1 else{throw SyncFailure.concurrentChange}
            if record.isDeleted {
                try requireNoDependentAttempts(payload)
                try JSONEncoder().encode(PaperSyncCache(payload:payload,materialized:false,previousHash:current.map{CryptoService.sha256($0.1)},deleted:true)).write(to:cacheFile(payload),options:.atomic)
                if FileManager.default.fileExists(atPath:path.path){try FileManager.default.removeItem(at:path)}
            }else{
                // Journal first, then atomically replace the shelf only once every reference resolves.
                // Until then the old local file remains recoverable but is not re-uploaded as an edit.
                try JSONEncoder().encode(PaperSyncCache(payload:payload,materialized:false,previousHash:current.map{CryptoService.sha256($0.1)})).write(to:cacheFile(payload),options:.atomic)
            }
        }
        if !record.isDeleted {if !(try await materialize(payload)){pendingDependencies+=1}}
        else{NotificationCenter.default.post(name:ExamShelf.paperSaved,object:store.folder)}
    }
}

@MainActor final class AppPrivateSyncAdapter:PrivateSyncAdapter {
    let business:BusinessSyncAdapter
    let papers:PaperSyncAdapter
    let generations:ProtocolMetadataSyncAdapter
    let backups:ProtocolMetadataSyncAdapter
    let syncProtocol:Int
    init(store:Store,ledger:SyncLedger,scope:String,userID:String,deviceID:String,syncProtocol:Int=1) {
        self.syncProtocol=syncProtocol
        business=BusinessSyncAdapter(store:store,ledger:ledger,userID:userID,deviceID:deviceID,scope:scope,syncProtocol:syncProtocol)
        papers=PaperSyncAdapter(store:store,ledger:ledger,scope:scope,userID:userID,deviceID:deviceID)
        generations=ProtocolMetadataSyncAdapter(store:store,ledger:ledger,scope:scope,userID:userID,deviceID:deviceID,entity:.paperGeneration)
        backups=ProtocolMetadataSyncAdapter(store:store,ledger:ledger,scope:scope,userID:userID,deviceID:deviceID,entity:.backupMetadata)
    }
    func captureLocalChanges()async throws {
        try await business.captureLocalChanges()
        try await papers.capture()
        try await generations.capture()
        try await backups.capture()
    }
    func applyRemote(_ record:SyncRecord,expectedLocalRevision:UUID?)async throws {
        if record.entity == .customPaper {try await papers.apply(record,expectedRevision:expectedLocalRevision)}
        else if record.entity == .paperGeneration {try await generations.apply(record,expectedRevision:expectedLocalRevision)}
        else if record.entity == .backupMetadata {try await backups.apply(record,expectedRevision:expectedLocalRevision)}
        else{try await business.applyRemote(record,expectedLocalRevision:expectedLocalRevision)}
    }
    func copyForConflict(_ record:SyncRecord)async throws->SyncRecord {
        if record.entity == .paperGeneration {return try await generations.copyForConflict(record)}
        if record.entity == .backupMetadata {return try await backups.copyForConflict(record)}
        return try await business.copyForConflict(record)
    }
    func warning()async->String {
        let skipped=await business.unsupportedRowCount + papers.unsupportedRows + generations.unsupportedRows + backups.unsupportedRows
        if skipped>0{return "有 \(skipped) 条旧版标识或不支持的记录已留在本机，未上传。"}
        if papers.pendingDependencies>0{return "有 \(papers.pendingDependencies) 份试卷定义已保存，等待安装所引用的教材或私人题目后恢复。"}
        return ""
    }
}
