import SwiftUI
import AppKit
import Security
import CryptoKit
import MedCoreCore

@MainActor struct GoogleAccountView: View {
    @AppStorage(StudyLanguage.preference) private var language = "zh-Hans"
    private func t(_ key: String) -> String { InterfaceLanguage.text(key, language) }
    @AppStorage("sync.endpoint") private var endpoint = MedCoreRuntimeProfile.defaultEndpoint
    // Historical names shared by email/Apple and private sync; these hold MedCore IDs, NOT provider subjects.
    @AppStorage("account.apple.userID") private var userID = ""
    @AppStorage("account.apple.origin") private var origin = ""
    @AppStorage("account.method") private var method = ""
    @State private var busy = false
    @State private var status = ""
    @State private var task: Task<Void, Never>?
    private static let signInMark = Bundle.main.url(forResource: "GoogleSignInMark", withExtension: "png")
        .flatMap(NSImage.init(contentsOf:))
    private let keys = KeychainStore()
    private var clientID: String { Bundle.main.object(forInfoDictionaryKey: "MedCoreGoogleClientID") as? String ?? "" }
    private var configured: Bool { clientID.range(of: #"^[0-9]+-[A-Za-z0-9_-]+\.apps\.googleusercontent\.com$"#, options: .regularExpression) != nil }
    private var linking: Bool { !userID.isEmpty && origin == endpoint }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !linking || method != "google" {
                Button {
                    task = Task { await signIn(linking: linking) }
                } label: {
                    HStack(spacing: 7) {
                        if let mark = Self.signInMark {
                            Image(nsImage: mark).renderingMode(.original)
                                .resizable().scaledToFit().frame(width: 20, height: 20)
                                .accessibilityHidden(true)
                        }
                        Text(t(linking ? "绑定 Google 账号" : "使用 Google 登录"))
                    }
                }.controlSize(.large)
                    .disabled(busy || !configured || URL(string: endpoint).map(HTTPSyncTransport.accepts(endpoint:)) != true)
                if linking { Text(t("仅绑定到当前学习账户，不会按同名邮箱合并其他账户。")).font(.caption) }
            }
            if !configured { Text(t("此安装版尚未配置 Google OAuth Desktop 客户端。")).font(.caption) }
            if busy { Button(t("取消 Google 登录")) { task?.cancel() } }
            if !status.isEmpty { Text(t(status)).font(.caption) }
        }
        .onDisappear { task?.cancel() }
        .onChange(of: endpoint) { _, _ in task?.cancel() }
        .onChange(of: userID) { _, _ in task?.cancel() }
        .onChange(of: method) { _, _ in task?.cancel() }
    }

    private func randomVerifier() throws -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else { throw GoogleOAuthProtocol.Failure.invalidResponse }
        return Data(bytes).base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    private func signIn(linking: Bool) async {
        guard !busy, configured, let url = URL(string: endpoint), HTTPSyncTransport.accepts(endpoint: url) else { return }
        let server = endpoint, account = userID, accountOrigin = origin, initialMethod = method
        let client = clientID
        func unchanged() -> Bool {
            !Task.isCancelled && endpoint == server && userID == account && origin == accountOrigin && method == initialMethod
        }
        busy = true; status = "正在打开系统浏览器，请在五分钟内完成 Google 授权。"
        let receiver = GoogleLoopbackReceiver()
        defer { receiver.stop(); busy = false }
        do {
            let verifier = try randomVerifier()
            let challenge = Data(SHA256.hash(data: Data(verifier.utf8))).base64EncodedString()
                .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
                .replacingOccurrences(of: "=", with: "")
            let redirect = try await receiver.start()
            var bearer: String?
            if linking {
                guard let data = try await keys.read("sync-token:" + account), !data.isEmpty else { throw SyncFailure.invalidAccount }
                bearer = "Bearer " + String(decoding: data, as: UTF8.self)
            }
            func request(_ suffix: String, fields: [String: String]) throws -> URLRequest {
                var request = URLRequest(url: url.appendingPathComponent("v1/auth/google/" + (linking ? "link/" : "") + suffix))
                request.httpMethod = "POST"; request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                if let bearer { request.setValue(bearer, forHTTPHeaderField: "Authorization") }
                request.httpBody = try JSONEncoder().encode(fields)
                return request
            }
            struct Start: Decodable, Sendable { let flowID, state, authorizationURL: String }
            let start = try await NetworkClient().decode(Start.self, request: request("start", fields: [
                "redirectURI": redirect.absoluteString, "codeChallenge": challenge]), maximumBytes: 16384)
            guard unchanged(), let authorizationURL = URL(string: start.authorizationURL), !start.flowID.isEmpty else { throw SyncFailure.invalidAccount }
            try GoogleOAuthProtocol.validateAuthorization(authorizationURL, clientID: client, redirect: redirect, state: start.state, challenge: challenge)
            // Desktop loopback flow uses the external system browser, not an embedded web view.
            let code = try await receiver.code(state: start.state) { NSWorkspace.shared.open(authorizationURL) }
            guard unchanged() else { throw CancellationError() }
            struct Session: Decodable, Sendable { let userID, accessToken: String }
            let session = try await NetworkClient().decode(Session.self, request: request("complete", fields: [
                "flowID": start.flowID, "state": start.state, "code": code, "codeVerifier": verifier]), maximumBytes: 16384)
            guard unchanged(), !session.userID.isEmpty, !session.accessToken.isEmpty,
                  !linking || session.userID == account else { throw SyncFailure.invalidAccount }
            try await keys.write(Data(session.accessToken.utf8), name: "sync-token:" + session.userID)
            guard unchanged() else { throw CancellationError() }
            if !linking { method = "google" }
            origin = server; userID = session.userID
            status = linking ? "Google 账号已绑定到当前学习账户。" : "Google 登录成功。"
        } catch is CancellationError { status = "Google 登录已取消。" }
        catch GoogleOAuthProtocol.Failure.denied { status = "Google 授权已取消。" }
        catch NetworkError.status(let code) {
            switch code {
            case 409: status = "此 Google 账号已绑定其他学习账户，或当前账户已绑定另一 Google 账号。未合并数据。"
            case 503: status = "Google 登录未配置或服务暂不可用。"
            case 429: status = "尝试过于频繁，请稍后重试。"
            default: status = "Google 登录验证失败，请重新开始。"
            }
        } catch { status = "Google 登录未完成，请检查网络与客户端配置后重试。" }
    }
}
