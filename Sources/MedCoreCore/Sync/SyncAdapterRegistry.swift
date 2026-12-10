import Foundation

/// Network-independent, per-entity application adapters. Unregistered types fail closed.
public actor SyncAdapterRegistry:PrivateSyncAdapter {
    public struct Handler:Sendable{
        public let apply:@Sendable(SyncRecord,UUID?)async throws->Void
        public let copy:@Sendable(SyncRecord)async throws->SyncRecord
        public init(apply:@escaping @Sendable(SyncRecord,UUID?)async throws->Void,copy:@escaping @Sendable(SyncRecord)async throws->SyncRecord){self.apply=apply;self.copy=copy}
    }
    private var handlers:[PrivateEntity:Handler]=[:]
    public init(){}
    public func register(_ entity:PrivateEntity,handler:Handler){handlers[entity]=handler}
    public func applyRemote(_ record:SyncRecord,expectedLocalRevision:UUID?)async throws{
        guard let handler=handlers[record.entity]else{throw SyncFailure.unsupportedEntity}
        try await handler.apply(record,expectedLocalRevision)
    }
    public func copyForConflict(_ record:SyncRecord)async throws->SyncRecord{
        guard let handler=handlers[record.entity]else{throw SyncFailure.unsupportedEntity}
        return try await handler.copy(record)
    }
}

/// Account/device registration and session refresh have a separate boundary from data transport.
public struct SyncAccount:Codable,Sendable{
    public let userID:String;public let registeredAt:Date;public let deviceIDs:[String]
}
public protocol SyncAuthenticationProvider:Sendable{
    func currentAccount()async throws->SyncAccount?
    func refreshSession()async throws
    func signOut()async throws
}
public protocol CloudSnapshotProvider:Sendable{
    func listSnapshots(userID:String)async throws->[CloudSnapshot]
    func requestRestore(userID:String,snapshotID:String)async throws
}
public struct CloudSnapshot:Codable,Sendable{public let id:String;public let createdAt:Date;public let expiresAt:Date}
public protocol PublicPackageUpdateSource:Sendable{
    func availableUpdates(textbookID:UUID)async throws->TextbookCatalog
}
