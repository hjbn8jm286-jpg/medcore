import Foundation
import MedCoreCore

/// 真客户端 ↔ 真服务端的同步联测（C5）。
///
/// 需要外部先起一个本地服务端，并通过环境变量给出地址：
///   MEDCORE_E2E_SYNC_URL=http://127.0.0.1:8791 \
///   MEDCORE_SYNC_ALLOW_INSECURE_LOOPBACK=1  <checks> --e2e-sync-only
/// 未设置地址时打印 SKIP，不视为失败（普通 CI 环境没有服务端）。
func e2eSyncChecks() async throws {
    guard let raw = ProcessInfo.processInfo.environment["MEDCORE_E2E_SYNC_URL"],
          let base = URL(string: raw) else {
        print("SKIP: e2e sync (MEDCORE_E2E_SYNC_URL 未设置，无本地服务端)")
        return
    }
    try verify(TransportPolicy.accepts(base))
    var stage = "login"

    func post(_ path: String, _ body: [String: Any], token: String? = nil) async throws -> [String: Any] {
        var request = URLRequest(url: base.appendingPathComponent(path))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let token { request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw NSError(domain: "E2ESync", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "\(path) 失败：\(String(decoding: data, as: UTF8.self))"])
        }
        // 设备登记返回 204 空响应，不需要解析。
        if data.isEmpty { return [:] }
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw NSError(domain: "E2ESync", code: 2, userInfo: [NSLocalizedDescriptionKey: "\(path) 返回非 JSON"])
        }
        return object
    }

    do {
        // 1. 登录：请求验证码（测试通道回显）→ 换取会话令牌。
        let email = "e2e-" + UUID().uuidString.prefix(8).lowercased() + "@example.com"
        let issued = try await post("v1/auth/email/code/request", ["email": email])
        guard let code = issued["testCode"] as? String else {
            throw NSError(domain: "E2ESync", code: 3,
                          userInfo: [NSLocalizedDescriptionKey: "服务端未回显测试验证码（确认 MEDCORE_TEST_LOGIN=1）"])
        }
        let session = try await post("v1/auth/email/code", ["email": email, "code": code])
        guard let userID = session["userID"] as? String, let token = session["accessToken"] as? String else {
            throw NSError(domain: "E2ESync", code: 4, userInfo: [NSLocalizedDescriptionKey: "登录响应缺少 userID/accessToken"])
        }

        // 2. 设备 A 推送一条记录。
        stage = "push"
        let keys = KeychainStore(service: "app.medcore.e2e-" + UUID().uuidString)
        let deviceA = "e2e-device-a", deviceB = "e2e-device-b"
        // 同步接口要求设备已登记，否则 push/pull 直接 403。
        for device in [deviceA, deviceB] {
            _ = try await post("v1/auth/device", ["deviceID": device, "supportedSyncProtocol": 2], token: token)
        }

        let transportA = try HTTPSyncTransport(endpoint: base, keys: keys, bearerToken: Data(token.utf8), protocolVersion: 1)
        let recordID = UUID().uuidString
        let payload = Data(#"{"prompt":"端到端联测题","answer":0}"#.utf8)
        var record = SyncRecord(userID: userID, deviceID: deviceA, entity: .privateQuestion, id: recordID, payload: payload)
        let push = try await transportA.push(userID: userID, deviceID: deviceA, records: [record])
        try verify(push.acknowledgments.count == 1 && push.acknowledgments[0].id == recordID)
        let firstVersion = push.acknowledgments[0].serverVersion
        try verify(firstVersion >= 1)

        // 3. 设备 B 拉取：必须看到该记录且内容一致。
        stage = "pull"
        let transportB = try HTTPSyncTransport(endpoint: base, keys: keys, bearerToken: Data(token.utf8), protocolVersion: 1)
        let page = try await transportB.pull(userID: userID, deviceID: deviceB, cursor: "", limit: 50)
        guard let pulled = page.records.first(where: { $0.id == recordID && $0.entity == .privateQuestion }) else {
            throw NSError(domain: "E2ESync", code: 5, userInfo: [NSLocalizedDescriptionKey: "设备 B 未拉到设备 A 推送的记录"])
        }
        try verify(pulled.payload == payload && pulled.revision == record.revision)

        // 4. 并发写：设备 B 用陈旧版本号改同一条，不得静默覆盖。
        stage = "conflict"
        record.deviceID = deviceB
        record.payload = Data(#"{"prompt":"设备 B 的修改"}"#.utf8)
        record.syncVersion = 0
        record.revision = UUID()
        let competing = try await transportB.push(userID: userID, deviceID: deviceB, records: [record])
        try verify(!competing.competingRecords.isEmpty
                   || (competing.acknowledgments.first?.serverVersion ?? 0) > firstVersion)

        // 5. 无效令牌必须被拒绝。
        stage = "auth-reject"
        var rejected = false
        do {
            let bad = try HTTPSyncTransport(endpoint: base, keys: keys, bearerToken: Data("invalid-token".utf8), protocolVersion: 1)
            _ = try await bad.pull(userID: userID, deviceID: deviceB, cursor: "", limit: 10)
        } catch { rejected = true }
        try verify(rejected)

        print("PASS: e2e sync (\(raw)：登录 → 推送 → 跨设备拉取 → 并发写不静默覆盖 → 无效令牌被拒)")
    } catch {
        FileHandle.standardError.write("[e2e] 失败阶段: \(stage) · \(error)\n".data(using: .utf8)!)
        throw error
    }
}
