// Test-only loopback transport for an isolated Flask service. No production endpoint accepted.
import Foundation
import MedCoreCore

struct Loopback: PrivateSyncTransport {
    let port: Int
    let token: String
    func post<T: Encodable>(_ path: String, _ value: T) async throws -> Data {
        var r = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/v1/"+path)!)
        r.httpMethod = "POST"
        r.setValue("Bearer "+token, forHTTPHeaderField: "Authorization")
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try JSONEncoder().encode(value)
        let (data, response) = try await URLSession.shared.data(for: r)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { throw URLError(.badServerResponse) }
        return data
    }
    func push(userID: String, deviceID: String, records: [SyncRecord]) async throws -> SyncPushReply {
        struct Push: Encodable { let userID, deviceID: String; let records: [SyncRecord]; let syncProtocol = 2 }
        return try JSONDecoder().decode(SyncPushReply.self, from: await post("private-sync/push", Push(userID:userID,deviceID:deviceID,records:records)))
    }
    func pull(userID: String, deviceID: String, cursor: String, limit: Int) async throws -> SyncPage {
        struct Pull: Encodable { let userID, deviceID, cursor: String; let limit: Int; let syncProtocol = 2 }
        return try JSONDecoder().decode(SyncPage.self, from: await post("private-sync/pull", Pull(userID:userID,deviceID:deviceID,cursor:cursor,limit:limit)))
    }
}

@main struct DeviceProbe {
    static func main() async throws {
        let args = CommandLine.arguments
        guard args.count == 5, let port = Int(args[1]), let secret = ProcessInfo.processInfo.environment["MEDCORE_TEST_SESSION"] else { throw URLError(.badURL) }
        let user = args[2], device = args[3], role = args[4]
        let transport = Loopback(port:port,token:secret)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("medcore-probe-"+user+"-"+device)
        let store = try Store(directory:root)
        let ledger = try SyncLedger(directory:root.appendingPathComponent("ledger"),userID:user)
        guard try await store.privateSyncOwnership(scope:user,claim:true) else { throw SyncFailure.invalidAccount }
        let adapter = BusinessSyncAdapter(store:store,ledger:ledger,userID:user,deviceID:device,scope:user,syncProtocol:2)
        let engine = SyncEngine(userID:user,deviceID:device,ledger:ledger,transport:transport,adapter:adapter)
        let title = "私人 · 跨端验证"
        if role == "offline" {
            guard let q = try await store.page(textbook:title).first else { throw SyncFailure.invalidRecord }
            try await store.saveAnnotation(q.id,value:.init(note:"离线修改",favorite:true))
            do {
                try await engine.synchronize()
                throw SyncFailure.invalidRecord
            } catch is URLError {
                guard try await ledger.status().pending > 0 else { throw SyncFailure.invalidRecord }
            }
            print("PASS "+device+" offline")
            return
        }
        struct Device: Encodable { let deviceID: String; let supportedSyncProtocol = 2 }
        _ = try await transport.post("auth/device", Device(deviceID:device))
        _ = try await transport.post("private-sync/upgrade", ["deviceID":device,"confirm":"UPGRADE_SYNC_V2"])
        if role == "create" {
            _ = try await store.importQuestions([ExchangeQuestion(textbook:"跨端验证",prompt:"跨端测试题",options:["甲","乙"],answer:0,explanation:"")])
        }
        try await engine.synchronize()
        let questions = try await store.page(textbook:title)
        guard questions.count == 1, let q = questions.first else { throw SyncFailure.invalidRecord }
        if role == "annotate" { try await store.saveAnnotation(q.id,value:.init(note:"平板笔记",favorite:true)) }
        if role == "practice" {
            guard try await store.annotation(q.id).note == "平板笔记" else { throw SyncFailure.invalidRecord }
            try await store.recordAnswer(q,choice:0,elapsed:3)
        }
        try await engine.synchronize()
        if role == "recovered" {
            guard try await store.annotation(q.id).note == "离线修改", try await ledger.status().pending == 0 else { throw SyncFailure.invalidRecord }
        }
        if role == "verify" {
            guard try await store.annotation(q.id).note == "平板笔记", try await store.recentAttempts().count == 1 else { throw SyncFailure.invalidRecord }
        }
        print("PASS "+device+" "+role)
    }
}
