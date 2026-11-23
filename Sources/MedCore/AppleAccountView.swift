import SwiftUI
import AuthenticationServices
import CryptoKit
import MedCoreCore

struct AppleAccountView: View {
    var managePath: String? = nil
    var didChange: () -> Void = {}
    #if os(macOS)
    @AppStorage(StudyLanguage.preference) private var language = "zh-Hans"
    #else
    // iOS 跟随系统语言；macOS 保持既有默认（简体中文）。
    @AppStorage(StudyLanguage.preference) private var language = MobileLanguage.resolved
    #endif
    private func t(_ key: String) -> String { InterfaceLanguage.text(key, language) }
    @AppStorage("sync.endpoint") private var endpoint = MedCoreRuntimeProfile.defaultEndpoint
    @AppStorage("account.apple.userID") private var userID = ""
    @AppStorage("account.apple.origin") private var origin = ""
    @AppStorage("account.apple.subject") private var subject = ""
    @AppStorage("account.method") private var method = ""
    @AppStorage("account.apple.linkedID") private var linkedID = ""
    @Environment(\.authorizationController) private var authorization
    #if os(macOS)
    @Environment(\.webAuthenticationSession) private var browserSession
    private var usesBrowser: Bool { Bundle.main.object(forInfoDictionaryKey: "MedCoreAppleWebLogin") as? Bool == true }
    /// Services ID 由打包时注入，避免改一次标识符就要改代码。
    private var webClientID: String {
        Bundle.main.object(forInfoDictionaryKey: "MedCoreAppleWebClient") as? String ?? "app.medcore.web"
    }
    @State private var status: CloudInterfaceMessage = .key("")
    #else
    @State private var status = ""
    #endif
    @State private var busy = false
    private let keys = KeychainStore()
    private var configured: Bool {
        #if os(macOS)
        if usesBrowser { return true }
        guard let task = SecTaskCreateFromSelf(nil),
              let values = SecTaskCopyValueForEntitlement(task,"com.apple.developer.applesignin" as CFString,nil) as? [String] else { return false }
        return values.contains("Default")
        #else
        return true
        #endif
    }
    var body: some View {
        VStack(alignment:.leading) {
            if managePath != nil || userID.isEmpty || endpoint != origin || (method == "email" && linkedID != userID) {
                let linking = managePath != nil || !userID.isEmpty && endpoint == origin && method == "email"
                if linking && managePath == nil { Text(t("绑定 Apple ID，下次可用同一学习账户登录。")).font(.caption) }
                Button {
                    Task { await signIn(linking: linking) }
                } label: {
                    Label(t(managePath == "email/unlink" ? "使用 Apple 验证并解绑邮箱" : linking ? "绑定 Apple 登录" : "通过 Apple 登录"), systemImage: "apple.logo").padding(.horizontal, 8)
                }.controlSize(.large).disabled(!configured || busy || URL(string:endpoint).map(HTTPSyncTransport.accepts(endpoint:)) != true)
                if !configured { Text(t("此安装版尚未配置 Apple 登录签名")).font(.caption) }
                else if endpoint.isEmpty { Text(t("请先保存账号服务器地址")).font(.caption) }
            }
            #if os(macOS)
            if !status.isEmpty { Text(status.rendered(language)).font(.caption) }
            #else
            if !status.isEmpty { Text(status).font(.caption) }
            #endif
        }
    }
    private func display(_ text: String, diagnostic: Bool = false) {
        #if os(macOS)
        status = diagnostic ? .diagnostic(text) : .key(text)
        #else
        status = text
        #endif
    }
    @MainActor private func nativeCredential(nonce: String) async throws -> ([String:String], String) {
        let request = ASAuthorizationAppleIDProvider().createRequest()
        request.nonce = CryptoService.sha256(Data(nonce.utf8))
        guard case .appleID(let credential) = try await authorization.performRequest(request),
              let jwt = credential.identityToken.flatMap({ String(data:$0, encoding:.utf8) }),
              let code = credential.authorizationCode.flatMap({ String(data:$0, encoding:.utf8) }) else {
            throw SyncFailure.invalidAccount
        }
        return (["identityToken":jwt,"authorizationCode":code,"nonce":nonce], credential.user)
    }
    @MainActor private func signIn(linking: Bool) async {
        guard !busy, let url = URL(string: endpoint), HTTPSyncTransport.accepts(endpoint: url) else { return }
        busy = true
        defer { busy = false }
        let initialUser = userID
        let currentNonce = UUID().uuidString + UUID().uuidString
        do {
            let fields: [String:String]
            let appleSubject: String
            #if os(macOS)
            if usesBrowser {
                guard url.absoluteString == "https://api.getmedcore.com" else { throw SyncFailure.invalidAccount }
                let state = UUID().uuidString
                var auth = URLComponents(string: "https://appleid.apple.com/auth/authorize")!
                auth.queryItems = [
                    URLQueryItem(name:"client_id", value:webClientID),
                    URLQueryItem(name:"redirect_uri", value:"https://api.getmedcore.com/v1/auth/apple/web/callback"),
                    URLQueryItem(name:"response_type", value:"code"),
                    URLQueryItem(name:"response_mode", value:"form_post"),
                    URLQueryItem(name:"nonce", value:CryptoService.sha256(Data(currentNonce.utf8))),
                    URLQueryItem(name:"state", value:state)
                ]
                let callback = try await browserSession.authenticate(using: auth.url!, callbackURLScheme: "medcore")
                let items = URLComponents(url:callback,resolvingAgainstBaseURL:false)?.queryItems ?? []
                guard callback.scheme == "medcore", callback.host == "apple-login",
                      items.filter({ $0.name == "state" }).map(\.value) == [state],
                      items.allSatisfy({ $0.name != "error" }),
                      let code = items.first(where:{ $0.name == "code" })?.value, !code.isEmpty else { throw SyncFailure.invalidAccount }
                fields = ["flow":"web","authorizationCode":code,"nonce":currentNonce]
                appleSubject = ""
            } else {
                (fields, appleSubject) = try await nativeCredential(nonce:currentNonce)
            }
            #else
            (fields, appleSubject) = try await nativeCredential(nonce:currentNonce)
            #endif
            var request = URLRequest(url:url.appendingPathComponent("v1/auth/" + (managePath ?? (linking ? "apple/link" : "apple"))))
            if linking {
                guard origin == url.absoluteString, userID == initialUser, let data = try await keys.read("sync-token:"+initialUser) else { throw SyncFailure.invalidAccount }
                request.setValue("Bearer "+String(decoding:data,as:UTF8.self),forHTTPHeaderField:"Authorization")
            }
            request.setValue("1", forHTTPHeaderField: "MedCore-Session-Renewal")
            request.httpMethod = "POST"
            request.setValue("application/json",forHTTPHeaderField:"Content-Type")
            request.httpBody = try JSONEncoder().encode(fields)
            let session = try await NetworkClient().decode(AccountSessionResponse.self,request:request)
            guard userID == initialUser, (!linking || session.userID == initialUser), endpoint == url.absoluteString, !session.userID.isEmpty,!session.accessToken.isEmpty else { throw SyncFailure.invalidAccount }
            try await session.save(in: keys)
            subject = appleSubject; linkedID = session.userID; if !linking || managePath == "email/unlink" { method = "apple" }; origin = endpoint; userID = session.userID; display(""); didChange()
            NotificationCenter.default.post(name: Notification.Name("MedCore.syncProtocolChanged"), object: nil)
        } catch ASAuthorizationError.canceled {
            return
        } catch NetworkError.status(401) {
            display("验证已失效，请重新登录后再试。")
        } catch {
            display(error.localizedDescription,diagnostic:true)
        }
    }
}

struct AppleAuthorizationMonitor: ViewModifier {
    @AppStorage("account.apple.userID") private var userID = ""
    @AppStorage("account.apple.origin") private var origin = ""
    @AppStorage("account.apple.subject") private var subject = ""
    @AppStorage("account.method") private var method = ""
    @Environment(\.scenePhase) private var phase
    private let keys = KeychainStore()

    func body(content: Content) -> some View {
        content.task(id: [subject, userID, method, phase == .active ? "active" : "idle"]) {
            if phase == .active { await checkCredential() }
        }.onReceive(NotificationCenter.default.publisher(for: ASAuthorizationAppleIDProvider.credentialRevokedNotification)) { _ in
            Task { await checkCredential() }
        }
    }
    @MainActor private func checkCredential() async {
        guard method == "apple", !subject.isEmpty, !userID.isEmpty,
              let url = URL(string: origin), HTTPSyncTransport.accepts(endpoint: url) else { return }
        let checked = subject, account = userID, server = origin
        guard let state = try? await ASAuthorizationAppleIDProvider().credentialState(forUserID: checked),
              state == .revoked || state == .notFound else { return }
        func unchanged() -> Bool { checked == subject && account == userID && method == "apple" && server == origin }
        guard unchanged() else { return }
        if let token = try? await keys.read("sync-token:"+account), unchanged() {
            try? await PendingLogout.shared.enqueue(endpoint: url, token: token)
        }
        guard unchanged() else { return }
        try? await keys.remove("sync-token:"+account)
        try? await keys.remove("session-renewal:"+account)
        guard unchanged() else { return }
        userID = ""; origin = ""; subject = ""; method = ""
        Task { await PendingLogout.shared.retry() }
    }
}
