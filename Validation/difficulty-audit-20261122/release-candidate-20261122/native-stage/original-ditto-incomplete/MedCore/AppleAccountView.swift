import SwiftUI
import AuthenticationServices
import CryptoKit
import MedCoreCore

struct AppleAccountView: View {
    @AppStorage(StudyLanguage.preference) private var language = "zh-Hans"
    private func t(_ key: String) -> String { InterfaceLanguage.text(key, language) }
    @AppStorage("sync.endpoint") private var endpoint = MedCoreRuntimeProfile.defaultEndpoint
    @AppStorage("account.apple.userID") private var userID = ""
    @AppStorage("account.apple.origin") private var origin = ""
    @AppStorage("account.apple.subject") private var subject = ""
    @AppStorage("account.method") private var method = ""
    @AppStorage("account.apple.linkedID") private var linkedID = ""
    @Environment(\.authorizationController) private var authorization
    @State private var status: CloudInterfaceMessage = .key("")
    @State private var busy = false
    private let keys = KeychainStore()
    private var configured: Bool {
        guard let task = SecTaskCreateFromSelf(nil),
              let values = SecTaskCopyValueForEntitlement(task,"com.apple.developer.applesignin" as CFString,nil) as? [String] else { return false }
        return values.contains("Default")
    }
    var body: some View {
        VStack(alignment:.leading) {
            if userID.isEmpty || endpoint != origin || (method == "email" && linkedID != userID) {
                let linking = !userID.isEmpty && endpoint == origin && method == "email"
                if linking { Text(t("绑定 Apple ID，下次可用同一学习账户登录。")).font(.caption) }
                Button {
                    Task { await signIn(linking: linking) }
                } label: {
                    Label(t("通过 Apple 登录"), systemImage: "apple.logo").padding(.horizontal, 8)
                }.controlSize(.large).disabled(!configured || busy || URL(string:endpoint).map(HTTPSyncTransport.accepts(endpoint:)) != true)
                if !configured { Text(t("此安装版尚未配置 Apple 登录签名")).font(.caption) }
                else if endpoint.isEmpty { Text(t("请先保存账号服务器地址")).font(.caption) }
            }
            if !status.isEmpty { Text(status.rendered(language)).font(.caption) }
        }.task(id: subject) { await checkCredential() }
        .onReceive(NotificationCenter.default.publisher(for: ASAuthorizationAppleIDProvider.credentialRevokedNotification)) { _ in Task { await checkCredential() } }
    }
    @MainActor private func signIn(linking: Bool) async {
        guard !busy, let url = URL(string: endpoint), HTTPSyncTransport.accepts(endpoint: url) else { return }
        busy = true
        defer { busy = false }
        let currentNonce = UUID().uuidString + UUID().uuidString
        let appleRequest = ASAuthorizationAppleIDProvider().createRequest()
        appleRequest.nonce = CryptoService.sha256(Data(currentNonce.utf8))
        do {
            guard case .appleID(let credential) = try await authorization.performRequest(appleRequest),
                  let jwt = credential.identityToken.flatMap({ String(data: $0, encoding: .utf8) }),
                  let code = credential.authorizationCode.flatMap({ String(data: $0, encoding: .utf8) }) else {
                status = .key("Apple 登录凭证无效")
                return
            }
            var request = URLRequest(url:url.appendingPathComponent(linking ? "v1/auth/apple/link" : "v1/auth/apple"))
            if linking {
                guard let data = try await keys.read("sync-token:"+userID) else { throw SyncFailure.invalidAccount }
                request.setValue("Bearer "+String(decoding:data,as:UTF8.self),forHTTPHeaderField:"Authorization")
            }
            request.httpMethod = "POST"
            request.setValue("application/json",forHTTPHeaderField:"Content-Type")
            request.httpBody = try JSONEncoder().encode(["identityToken":jwt,"authorizationCode":code,"nonce":currentNonce])
            struct Session:Decodable { let userID, accessToken:String }
            let session = try await NetworkClient().decode(Session.self,request:request)
            guard endpoint == url.absoluteString, !session.userID.isEmpty,!session.accessToken.isEmpty else { throw SyncFailure.invalidAccount }
            try await keys.write(Data(session.accessToken.utf8),name:"sync-token:" + session.userID)
            subject = credential.user; linkedID = session.userID; if !linking { method = "apple" }; origin = endpoint; userID = session.userID; status = .key("")
        } catch ASAuthorizationError.canceled {
            return
        } catch {
            status = .diagnostic(error.localizedDescription)
        }
    }
    private func checkCredential() async {
        guard configured, method == "apple", !subject.isEmpty, !userID.isEmpty else { return }
        let checked = subject, account = userID
        guard let state = try? await ASAuthorizationAppleIDProvider().credentialState(forUserID:checked),
              state == .revoked || state == .notFound, checked == subject, account == userID, method == "apple" else { return }
        try? await keys.remove("sync-token:"+account)
        userID = ""; origin = ""; subject = ""; method = ""; status = .key("Apple 授权已失效，请重新登录。")
    }
}
