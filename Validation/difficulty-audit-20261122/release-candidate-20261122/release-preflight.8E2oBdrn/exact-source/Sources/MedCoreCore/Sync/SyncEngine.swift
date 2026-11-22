import Foundation

public actor SyncEngine {
    private let userID:String
    private let deviceID:String
    private let ledger:SyncLedger
    private let transport:any PrivateSyncTransport
    private let adapter:any PrivateSyncAdapter
    private var running=false
    public init(userID:String,deviceID:String,ledger:SyncLedger,transport:any PrivateSyncTransport,adapter:any PrivateSyncAdapter){self.userID=userID;self.deviceID=deviceID;self.ledger=ledger;self.transport=transport;self.adapter=adapter}
    public func synchronize()async throws{
        guard !running else{throw SyncFailure.alreadyRunning};running=true;defer{running=false}
        do{
            try Task.checkCancellation()
            try await adapter.captureLocalChanges()
            try Task.checkCancellation()
            // Bound each turn so downloads still make progress under continuous writes.
            for _ in 0..<10 {
                try Task.checkCancellation()
                let queued = try await ledger.pending()
                let batch = try SyncUploadBatch.prefix(userID: userID, deviceID: deviceID, records: queued)
                guard !batch.isEmpty else { break }
                let reply = try await transport.push(userID: userID, deviceID: deviceID, records: batch)
                try Task.checkCancellation()
                var remaining = Dictionary(uniqueKeysWithValues: batch.map { ($0.key, $0) })
                for ack in reply.acknowledgments {
                    guard let sent = remaining.removeValue(forKey: ack.entity.rawValue + ":" + ack.id),
                          sent.revision == ack.revision, ack.serverVersion > 0,
                          ack.serverVersion >= sent.syncVersion else { throw SyncFailure.invalidRecord }
                }
                for remote in reply.competingRecords {
                    guard let sent = remaining.removeValue(forKey: remote.key), remote.userID == userID,
                          remote.syncVersion > sent.syncVersion else { throw SyncFailure.invalidRecord }
                }
                guard remaining.isEmpty else { throw SyncFailure.invalidRecord }
                for ack in reply.acknowledgments { try await ledger.acknowledge(ack) }
                for remote in reply.competingRecords { try await merge(remote) }
            }
            var cursor=try await ledger.cursor()
            for _ in 0..<1000{
                try Task.checkCancellation()
                let page=try await transport.pull(userID:userID,deviceID:deviceID,cursor:cursor,limit:100)
                guard page.records.count<=100 else{throw SyncFailure.invalidRecord}
                if page.hasMore && page.cursor==cursor{throw SyncFailure.invalidCursor}
                try Task.checkCancellation()
                for remote in page.records{try Task.checkCancellation();try await merge(remote)}
                try await ledger.commitCursor(page.cursor);cursor=page.cursor
                if !page.hasMore{try await ledger.success();return}
            }
            throw SyncFailure.invalidCursor
        }catch{
            // No tokens, payload, URLs or arbitrary server response bodies in the stored error.
            try? await ledger.failure(error is CancellationError ? "同步已取消":"同步失败，请重试；本地修改仍保留。")
            throw error
        }
    }
    private func merge(_ remote:SyncRecord)async throws{
        try Task.checkCancellation()
        guard remote.userID==userID else{throw SyncFailure.invalidAccount}
        guard try await ledger.needsRemote(remote) else{return}
        let expected=try await ledger.record(entity:remote.entity,id:remote.id)?.revision
        try await adapter.applyRemote(remote,expectedLocalRevision:expected)
        try Task.checkCancellation()
        try await ledger.acceptRemote(remote,expectedLocalRevision:expected)
    }
    public enum Resolution:Sendable{case cloud,local,both}
    public func resolve(_ conflict:SyncConflict,choice:Resolution)async throws{
        guard !running else{throw SyncFailure.alreadyRunning};running=true;defer{running=false}
        guard conflict.local.userID==userID,conflict.remote.userID==userID else{throw SyncFailure.invalidAccount}
        guard try await ledger.conflicts().contains(where:{$0==conflict}) else{throw SyncFailure.conflictNotFound}
        switch choice{
        case .cloud:try await adapter.applyRemote(conflict.remote,expectedLocalRevision:conflict.local.revision);try await ledger.acceptRemote(conflict.remote,expectedLocalRevision:conflict.local.revision)
        case .local:
            var local=conflict.local;local.syncVersion=conflict.remote.syncVersion;local.modifiedAt=Date();local.revision=UUID()
            try await ledger.localChange(local);try await ledger.clearConflict(conflict.id)
        case .both:
            let copy=try await adapter.copyForConflict(conflict.local)
            guard copy.userID==userID,copy.id != conflict.local.id,copy.syncVersion==0 else{throw SyncFailure.invalidRecord}
            try await ledger.queueCopyIfAbsent(copy)
            try await adapter.applyRemote(conflict.remote,expectedLocalRevision:conflict.local.revision);try await ledger.acceptRemote(conflict.remote,expectedLocalRevision:conflict.local.revision)
        }
    }
}

/// No application startup wires this runner until an authenticated adapter and service are configured.
public actor SyncRunner {
    private let engine:SyncEngine
    private var task:Task<Void,Never>?
    public init(engine:SyncEngine){self.engine=engine}
    public func start(){guard task==nil else{return};task=Task{var failures=0;while !Task.isCancelled{do{try await engine.synchronize();failures=0}catch is CancellationError{return}catch{failures=min(failures+1,8)};let delay=failures==0 ? 30.0:min(3600,pow(2,Double(failures))*5);do{try await Task.sleep(for:.seconds(delay))}catch{return}}}}
    public func stop() async { let current=task; current?.cancel(); await current?.value; task=nil }
}
