import FoundationNetworking
public enum NetworkError:Error{case insecureURL}
public actor KeychainStore {
    var value:Data?
    public init(){}
    public func set(_ data:Data){value=data}
    public func read(_ name:String)throws->Data?{value}
}
actor RequestRecorder {
    var requests:[URLRequest]=[]
    func append(_ request:URLRequest){requests.append(request)}
    func last()->URLRequest?{requests.last}
}
public struct NetworkClient:Sendable {
    static let recorder=RequestRecorder()
    public init(){}
    public func data(for request:URLRequest,maximumBytes:Int)async throws->Data {
        await Self.recorder.append(request)
        return Data("{\"acknowledgments\":[],\"competingRecords\":[]}".utf8)
    }
}
func transportHarness()async throws {
    let keys=KeychainStore();await keys.set(Data("new-server-token".utf8))
    let transport=try HTTPSyncTransport(endpoint:URL(string:"https://old.invalid")!,keys:keys,bearerToken:Data("old-server-token".utf8))
    _ = try await transport.push(userID:"same-user-id",deviceID:"device-a",records:[])
    let request=await NetworkClient.recorder.last()!
    try expect(request.value(forHTTPHeaderField:"Authorization")=="Bearer old-server-token","account/endpoint changes may not substitute a new server's token into an old transport")
    try expect(request.url!.host=="old.invalid","transport endpoint immutable")
    try expect(!HTTPSyncTransport.accepts(endpoint:URL(string:"http://insecure.invalid")!),"HTTPS required")
    print("PASS: transport retains immutable endpoint/token across account-server changes")
}
