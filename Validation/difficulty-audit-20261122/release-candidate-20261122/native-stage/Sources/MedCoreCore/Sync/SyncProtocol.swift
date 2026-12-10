import Foundation

public enum PrivateEntity: String,Codable,Sendable,CaseIterable {
    case favorite,privateTextbook,attempt,mistake,annotation,privateQuestion,privateKnowledge,customPaper,paperGeneration,backupMetadata
    public static let protocol1: [PrivateEntity] = [.attempt,.mistake,.annotation,.privateQuestion,.privateKnowledge,.customPaper,.paperGeneration,.backupMetadata]
    public static var protocol2: [PrivateEntity] { [.favorite,.privateTextbook] + protocol1 }
}
public struct SyncRecord:Codable,Sendable,Equatable {
    public var userID:String
    public var deviceID:String
    public var entity:PrivateEntity
    public var id:String
    public var modifiedAt:Date
    public var syncVersion:Int64
    public var isDeleted:Bool
    public var payload:Data
    public var revision:UUID
    public var clockTrusted:Bool
    public init(userID:String,deviceID:String,entity:PrivateEntity,id:String,modifiedAt:Date=Date(),syncVersion:Int64=0,isDeleted:Bool=false,payload:Data,revision:UUID=UUID(),clockTrusted:Bool=false){
        self.userID=userID;self.deviceID=deviceID;self.entity=entity;self.id=id;self.modifiedAt=modifiedAt;self.syncVersion=syncVersion;self.isDeleted=isDeleted;self.payload=payload;self.revision=revision;self.clockTrusted=clockTrusted
    }
    var key:String{entity.rawValue+":"+id}
}
public struct SyncAcknowledgment:Codable,Sendable{
    public let entity:PrivateEntity;public let id:String;public let revision:UUID;public let serverVersion:Int64
    public init(entity:PrivateEntity,id:String,revision:UUID,serverVersion:Int64){self.entity=entity;self.id=id;self.revision=revision;self.serverVersion=serverVersion}
}
public struct SyncPage:Codable,Sendable{
    public let records:[SyncRecord];public let cursor:String;public let hasMore:Bool
    public init(records:[SyncRecord],cursor:String,hasMore:Bool=false){self.records=records;self.cursor=cursor;self.hasMore=hasMore}
}
public struct SyncPushReply:Codable,Sendable{
    public let acknowledgments:[SyncAcknowledgment];public let competingRecords:[SyncRecord]
    public init(acknowledgments:[SyncAcknowledgment],competingRecords:[SyncRecord]=[]){self.acknowledgments=acknowledgments;self.competingRecords=competingRecords}
}
public protocol PrivateSyncTransport:Sendable{
    func push(userID:String,deviceID:String,records:[SyncRecord])async throws->SyncPushReply
    func pull(userID:String,deviceID:String,cursor:String,limit:Int)async throws->SyncPage
}
/// Application adapters must map canonical ids, apply idempotently, and touch only private tables.
public protocol PrivateSyncAdapter:Sendable{
    func captureLocalChanges() async throws
    func applyRemote(_ record:SyncRecord,expectedLocalRevision:UUID?)async throws
    func copyForConflict(_ record:SyncRecord)async throws->SyncRecord
}
public enum SyncFailure:Error{case invalidAccount,invalidRecord,invalidCursor,alreadyRunning,conflictNotFound,concurrentChange,unsupportedEntity,upgradeRequired}
public struct SyncCapabilities:Codable,Sendable{
    public var serverProtocols:[Int]
    public var activeProtocol:Int
    public var entities:[String]
    public var legacyDevices:Int
    public var explicitUpgradeRequired:Bool
}
public struct SyncConflict:Codable,Sendable,Identifiable,Equatable{
    public var id:String{local.key}
    public let local:SyncRecord;public let remote:SyncRecord
}
public struct SyncStatus:Codable,Sendable{
    public let pending:Int;public let conflicts:Int;public let lastSuccess:Date?;public let lastError:String?;public let failures:Int
}

public extension PrivateSyncAdapter {
    func captureLocalChanges() async throws {}
}
