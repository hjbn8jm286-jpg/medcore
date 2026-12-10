import Foundation

public struct HTTPSyncTransport:PrivateSyncTransport {
    private let endpoint:URL
    private let keys:KeychainStore
    private let client:NetworkClient
    private let bearerToken:Data?
    private let protocolVersion:Int
    public static func accepts(endpoint: URL) -> Bool {
        // 生产只允许 HTTPS；本地联测可在 TransportPolicy 的显式门控下使用回环 http。
        TransportPolicy.accepts(endpoint) && endpoint.host?.isEmpty == false &&
        endpoint.user == nil && endpoint.password == nil && endpoint.query == nil && endpoint.fragment == nil
    }
    public init(endpoint:URL,keys:KeychainStore,client:NetworkClient=NetworkClient(),bearerToken:Data?=nil,protocolVersion:Int=1)throws{
        guard Self.accepts(endpoint:endpoint) else{throw NetworkError.insecureURL}
        guard protocolVersion==1 || protocolVersion==2 else{throw SyncFailure.invalidRecord}
        self.endpoint=endpoint;self.keys=keys;self.client=client;self.bearerToken=bearerToken;self.protocolVersion=protocolVersion
    }
    private func request(userID:String,path:String,body:Data)async throws->Data{
        try Task.checkCancellation()
        let tokenData:Data?
        if let bearerToken { tokenData=bearerToken } else { tokenData=try await keys.read("sync-token:"+userID) }
        guard let tokenData,let token=String(data:tokenData,encoding:.utf8),!token.isEmpty,!token.contains("\r"),!token.contains("\n") else{throw SyncFailure.invalidAccount}
        guard body.count<=4_000_000 else{throw SyncFailure.invalidRecord}
        var request=URLRequest(url:endpoint.appendingPathComponent(path));request.httpMethod="POST";request.httpBody=body
        request.setValue("Bearer "+token,forHTTPHeaderField:"Authorization");request.setValue("application/json",forHTTPHeaderField:"Content-Type")
        return try await client.data(for:request,maximumBytes:12_000_000)
    }
    public func push(userID:String,deviceID:String,records:[SyncRecord])async throws->SyncPushReply{
        guard records.count<=100,records.allSatisfy({$0.userID==userID})else{throw SyncFailure.invalidAccount}
        var body=SyncPushBody(userID:userID,deviceID:deviceID,records:records)
        if protocolVersion==2 { body.syncProtocol=2 }
        return try JSONDecoder().decode(SyncPushReply.self,from:await request(userID:userID,path:"v1/private-sync/push",body:JSONEncoder().encode(body)))
    }
    public func pull(userID:String,deviceID:String,cursor:String,limit:Int)async throws->SyncPage{
        struct Body:Encodable{
            let userID:String;let deviceID:String;let cursor:String;let limit:Int
            var syncProtocol:Int?=nil
            enum CodingKeys:String,CodingKey{case userID,deviceID,cursor,limit,syncProtocol}
            func encode(to encoder:Encoder)throws{
                var c=encoder.container(keyedBy:CodingKeys.self)
                try c.encode(userID,forKey:.userID);try c.encode(deviceID,forKey:.deviceID)
                try c.encode(cursor,forKey:.cursor);try c.encode(limit,forKey:.limit)
                try c.encodeIfPresent(syncProtocol,forKey:.syncProtocol)
            }
        }
        var body=Body(userID:userID,deviceID:deviceID,cursor:cursor,limit:max(1,min(100,limit)))
        if protocolVersion==2 { body.syncProtocol=2 }
        return try JSONDecoder().decode(SyncPage.self,from:await request(userID:userID,path:"v1/private-sync/pull",body:JSONEncoder().encode(body)))
    }
}
