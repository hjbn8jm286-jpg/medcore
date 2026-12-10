import SwiftUI
import MedCoreCore

struct AccountMethodsView: View {
    private struct Methods: Decodable {
        let userID: String
        let email: String?
        let apple: Bool
    }
    @AppStorage("account.apple.userID") private var userID = ""
    @AppStorage("account.apple.origin") private var origin = ""
    @AppStorage("sync.endpoint") private var endpoint = MedCoreRuntimeProfile.defaultEndpoint
    @AppStorage("account.method") private var method = ""
    @AppStorage("account.apple.linkedID") private var linkedID = ""
    @State private var methods: Methods?
    @State private var email = ""
    @State private var code = ""
    @State private var message = ""
    @State private var olderService = false
    @State private var busy = false
    @State private var reload = UUID()

    var body: some View {
        if userID.isEmpty {
            AppleAccountView()
        } else if origin == endpoint {
            VStack(alignment: .leading, spacing: 8) {
                if let methods, methods.userID == userID {
                    LabeledContent("邮箱登录", value: methods.email ?? "未绑定")
                    LabeledContent("Apple 登录", value: methods.apple ? "已绑定" : "未绑定")
                    if !methods.apple {
                        AppleAccountView(managePath: "apple/link") { reload = UUID() }
                    } else {
                        if methods.email == nil { TextField("要绑定的邮箱", text: $email) }
                        let path = methods.email == nil ? "email/link" : "apple/unlink"
                        HStack {
                            TextField("邮箱验证码", text: $code).textContentType(.oneTimeCode)
                            Button("发送验证码") { Task { await perform(path + "/request") } }
                                .disabled(methods.email == nil && email.isEmpty)
                        }
                        Button(methods.email == nil ? "验证并绑定邮箱" : "验证并解绑 Apple 登录") {
                            Task { await perform(path) }
                        }.disabled(code.count != 6)
                        if methods.email != nil {
                            AppleAccountView(managePath: "email/unlink") { reload = UUID() }
                        }
                    }
                }
                if olderService { AppleAccountView() }
                if !message.isEmpty { Text(message).font(.caption) }
                if methods == nil { Button("刷新登录方式") { reload = UUID() } }
            }.disabled(busy)
            .task(id: "\(userID)|\(endpoint)|\(reload)") {
                olderService = false
                methods = nil
                code = ""
                email = ""
                await perform("methods")
            }
        }
    }

    @MainActor private func perform(_ path: String) async {
        let id = userID, server = endpoint
        guard !id.isEmpty, origin == server, let url = URL(string: server), HTTPSyncTransport.accepts(endpoint: url) else { return }
        busy = true
        defer { busy = false }
        do {
            guard let token = try await KeychainStore().read("sync-token:" + id) else { throw SyncFailure.invalidAccount }
            var request = URLRequest(url: url.appendingPathComponent("v1/auth/" + path))
            request.setValue("Bearer " + String(decoding: token, as: UTF8.self), forHTTPHeaderField: "Authorization")
            if path != "methods" {
                request.httpMethod = "POST"
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                request.httpBody = try JSONEncoder().encode(["email": email, "code": code])
            }
            let data = try await NetworkClient().data(for: request, maximumBytes: 32768)
            guard id == userID, server == endpoint, origin == server, !Task.isCancelled else { return }
            if path == "methods" {
                let value = try JSONDecoder().decode(Methods.self, from: data)
                guard value.userID == id else { throw SyncFailure.invalidAccount }
                methods = value
                message = ""
            } else if path.hasSuffix("/request") {
                message = "验证码已发送，十分钟内有效。"
            } else {
                if path == "apple/unlink" { method = "email"; linkedID = "" }
                reload = UUID()
            }
        } catch NetworkError.status(404) where path == "methods" {
            olderService = true
            message = "当前服务器尚未开放登录方式管理。"
        } catch NetworkError.status(401) {
            message = "请检查验证码。若登录已超过十分钟，请重新登录再操作。"
        } catch NetworkError.status(409) {
            message = "登录方式已发生变化，或该邮箱已绑定账号。请刷新后重试。"
        } catch {
            if !Task.isCancelled { message = "无法更新登录方式。请检查网络和账号服务版本。" }
        }
    }
}
