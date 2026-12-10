import SwiftUI
import MedCoreCore

struct EmailAccountView: View {
    @AppStorage(StudyLanguage.preference) private var language = "zh-Hans"
    private func t(_ key: String) -> String { InterfaceLanguage.text(key, language) }
    @AppStorage("sync.endpoint") private var endpoint = MedCoreRuntimeProfile.defaultEndpoint
    @AppStorage("account.apple.userID") private var userID = ""
    @AppStorage("account.apple.origin") private var origin = ""
    @AppStorage("account.method") private var method = ""
    @State private var email = ""
    @State private var password = ""
    @State private var code = ""
    @State private var feedback: CloudInterfaceMessage = .key("")
    @State private var useCode = false
    @State private var setPassword = false
    @State private var registering = false
    @State private var resetMode = false
    @State private var busy = false
    private var hasEmail: Bool { !email.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var hasCode: Bool {
        let digits = code.trimmingCharacters(in: .whitespacesAndNewlines).utf8
        return digits.count == 6 && digits.allSatisfy { (48...57).contains($0) }
    }
    let landing: Bool
    init(startRegistering: Bool = false, landing: Bool = false) {
        self.landing = landing
        _registering = State(initialValue: startRegistering)
    }
    private let keys = KeychainStore()
    var body: some View {
        VStack(alignment:.leading,spacing: landing ? 14 : 8) {
            if !userID.isEmpty && origin == endpoint {
                LabeledContent(t(method == "email" ? "邮箱账户" : (method == "google" ? "Google 账户" : "Apple 账户")), value:userID)
                Button(t("退出登录")) { perform("logout") }
            } else if registering {
                Text(t("邮箱注册")).font(landing ? .title.bold() : .headline)
                Text(t("验证后自动登录。已有账户将直接登录。")).font(.caption)
                TextField(t("邮箱地址"), text: $email).textContentType(.emailAddress)
                HStack {
                    TextField(t("六位验证码"), text: $code).textContentType(.oneTimeCode)
                    Button(t("发送验证码")) { perform("email/code/request") }
                        .disabled(!hasEmail)
                }
                Button { perform("email/code") } label: { Text(t("邮箱注册")).frame(maxWidth: landing ? .infinity : nil, minHeight: landing ? 26 : nil) }
                    .buttonStyle(PointerButtonStyle(.borderedProminent)).disabled(!hasEmail || !hasCode)
                Button(t("返回登录")) { registering = false; code = ""; feedback = .key("") }
            } else if resetMode {
                Text(t("独立密码重置")).font(landing ? .title.bold() : .headline)
                Text(t("使用专门的重置验证码设置新密码。登录验证码不能用于此步骤，重置成功后不会自动登录。")).font(.caption).foregroundStyle(.secondary)
                TextField(t("邮箱地址"),text:$email).textContentType(.emailAddress)
                HStack { TextField(t("六位重置验证码"),text:$code).textContentType(.oneTimeCode); Button(t("发送重置验证码")) { perform("email/password/reset/request") }.disabled(!hasEmail) }
                SecureField(t("新密码（至少八个字符）"),text:$password)
                Button { perform("email/password/reset") } label: { Text(t("确认重置密码")).frame(maxWidth: landing ? .infinity : nil, minHeight: landing ? 26 : nil) }
                    .buttonStyle(PointerButtonStyle(.borderedProminent)).disabled(!hasEmail || !hasCode || password.count < 8)
                Button(t("返回登录")) { resetMode=false; code=""; password=""; feedback = .key("") }
            } else {
                if landing { Text(t("邮箱登录")).font(.title.bold()) }
                Picker(t("邮箱登录方式"),selection:$useCode) { Text(t("密码")).tag(false); Text(t("验证码")).tag(true) }.pickerStyle(.segmented).labelsHidden()
                TextField(t("邮箱地址"),text:$email).textContentType(.emailAddress)
                if useCode {
                    HStack { TextField(t("六位验证码"),text:$code).textContentType(.oneTimeCode); Button(t("发送验证码")) { perform("email/code/request") }.disabled(!hasEmail) }
                    Toggle(t("设置初始密码"),isOn:$setPassword)
                }
                if !useCode || setPassword { SecureField(t("密码"),text:$password) }
                Button { perform(useCode ? "email/code" : "email/password") } label: { Text(t("邮箱登录")).frame(maxWidth: landing ? .infinity : nil, minHeight: landing ? 26 : nil) }
                    .buttonStyle(PointerButtonStyle(.borderedProminent))
                    .disabled(!hasEmail || (useCode ? !hasCode || (setPassword && password.count < 8) : password.isEmpty))
                HStack {
                    Button(t("邮箱注册")) { registering = true; setPassword = false; code = ""; password = ""; feedback = .key("") }
                    Spacer()
                    Button(t("忘记密码？")) { resetMode=true; setPassword=false; code=""; password=""; feedback = .key("") }
                }.buttonStyle(PointerButtonStyle(.link))
                if useCode { Text(t("首次验证后创建账户。")).font(.caption) }
            }
            if !feedback.isEmpty { Text(feedback.rendered(language)).font(.caption) }
        }.disabled(busy)
    }
    private func perform(_ path: String) {
        guard let url = URL(string:endpoint), HTTPSyncTransport.accepts(endpoint:url) else { feedback = .key("请先保存 HTTPS 账号服务器地址。"); return }
        let address = email.trimmingCharacters(in:.whitespacesAndNewlines)
        guard path == "logout" || !address.isEmpty else { feedback = .key("请输入邮箱地址。"); return }
        var fields = ["email":address]
        if path == "email/code" || path == "email/password/reset" { fields["code"] = code.trimmingCharacters(in:.whitespacesAndNewlines) }
        if path == "email/password" || (path == "email/code" && setPassword) || path == "email/password/reset" { fields["password"] = password }
        let server = endpoint
        busy = true; feedback = .key("")
        Task {
            defer { busy = false }
            do {
                var request = URLRequest(url:url.appendingPathComponent("v1/auth/"+path))
                request.setValue("1", forHTTPHeaderField: "MedCore-Session-Renewal")
                request.httpMethod = "POST"; request.setValue("application/json",forHTTPHeaderField:"Content-Type")
                if path == "logout" {
                    let previousID = userID
                    guard origin == server else { throw SyncFailure.invalidAccount }
                    let token = try await keys.read("sync-token:"+previousID)
                    guard userID == previousID, origin == server else { throw SyncFailure.invalidAccount }
                    if let token { try await PendingLogout.shared.enqueue(endpoint: url, token: token) }
                    guard userID == previousID, origin == server else { return }
                    try await keys.remove("sync-token:"+previousID)
                    try? await keys.remove("session-renewal:"+previousID)
                    guard userID == previousID, origin == server else { return }
                    userID = ""; origin = ""; method = ""; password = ""; code = ""
                    Task { await PendingLogout.shared.retry() }
                    return
                }
                request.httpBody = try JSONEncoder().encode(fields)
                let data = try await NetworkClient().data(for:request,maximumBytes:32768)
                guard endpoint == server else { throw SyncFailure.invalidAccount }
                if path.hasSuffix("/request") {
                    feedback = .key(path.contains("password/reset") ? "如该邮箱已注册，将收到密码重置验证码，有效期十分钟。" : "验证码已发送，有效期十分钟。")
                    return
                }
                if path == "email/password/reset" {
                    password = ""; code = ""; resetMode = false
                    feedback = .key("密码已重置。请使用新密码重新登录，系统不会自动登录。")
                    return
                }
                let session = try JSONDecoder().decode(AccountSessionResponse.self,from:data)
                guard !session.userID.isEmpty,!session.accessToken.isEmpty else { throw SyncFailure.invalidAccount }
                try await session.save(in: keys)
                registering = false; method = "email"; origin = server; userID = session.userID; password = ""; code = ""
            } catch NetworkError.status(let status) {
                feedback = switch status {
                case 409: .key("忘记密码？")
                case 401: .failure(path.contains("password/reset") ? "重置验证码无效或已过期。" : "邮箱、密码或验证码无效。", "HTTP \(status)")
                case 429: .failure("尝试过于频繁，请稍后重试。", "HTTP \(status)")
                case 400: .failure("请检查邮箱、验证码和密码格式（新密码至少八个字符）。", "HTTP \(status)")
                default: .formatted("账号服务暂不可用（HTTP %@）。", [String(status)])
                }
            } catch { feedback = .diagnostic(error.localizedDescription) }
        }
    }
}
