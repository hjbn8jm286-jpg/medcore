import SwiftUI
import MedCoreCore
import AppKit

/// Account export and strictly confirmed deletion. These controls never run by themselves
/// and must not be invoked against a real everyday account during automated work.
struct AccountDataControls: View {
    @AppStorage(StudyLanguage.preference) private var language = "zh-Hans"
    private func t(_ key: String) -> String { InterfaceLanguage.text(key, language) }
    @AppStorage("sync.endpoint") private var endpoint = MedCoreRuntimeProfile.defaultEndpoint
    @AppStorage("account.apple.userID") private var userID = ""
    @AppStorage("account.apple.origin") private var origin = ""
    @AppStorage("account.method") private var method = ""
    @State private var password = ""
    @State private var confirmText = ""
    @State private var exportMessage = ""
    @State private var deleteMessage = ""
    @State private var busy = false
    @State private var confirmDelete = false
    private let keys = KeychainStore()

    var body: some View {
        if !userID.isEmpty, origin == endpoint {
            Section(t("账号数据")) {
                Text(t("导出仅包含当前登录账号自己的资料与同步记录，不会包含其他用户或密码哈希。删除账号需在下方输入 DELETE 并确认；若账号设有密码，还须输入该密码。删除服务器账号不会自动清空本机题库。")).font(.caption).foregroundStyle(.secondary)
                Button(t("导出我的账号数据…")) { Task { await exportAccount() } }.disabled(busy)
                if !exportMessage.isEmpty { Text(exportMessage).font(.caption) }
                SecureField(t("账号密码（若已设置）"), text: $password)
                TextField(t("输入 DELETE 以确认删除"), text: $confirmText)
                Button(t("删除服务器账号…"), role: .destructive) { confirmDelete = true }
                    .disabled(busy || confirmText != "DELETE")
                if !deleteMessage.isEmpty { Text(deleteMessage).font(.caption).foregroundStyle(.red) }
            }
            .alert(t("确认删除服务器账号？"), isPresented: $confirmDelete) {
                Button(t("取消"), role: .cancel) {}
                Button(t("永久删除此账号"), role: .destructive) { Task { await deleteAccount() } }
            } message: {
                Text(t("此操作不可撤销。只会删除当前登录账号在服务器上的会话、同步数据和账号记录，不会删除其他账号，也不会在此时自动打开或改写本机常用数据库。公共教材不会被删除。"))
            }
        }
    }

    private func authorizedRequest(path: String, body: [String: String]) async throws -> (Data, URL) {
        guard let url = URL(string: endpoint), HTTPSyncTransport.accepts(endpoint: url) else { throw SyncFailure.invalidAccount }
        guard let token = try await keys.read("sync-token:"+userID), let text = String(data: token, encoding: .utf8), !text.isEmpty else { throw SyncFailure.invalidAccount }
        var request = URLRequest(url: url.appendingPathComponent(path))
        request.httpMethod = "POST"
        request.setValue("Bearer "+text, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(body)
        return (try await NetworkClient().data(for: request, maximumBytes: 4_000_000), url)
    }

    private func exportAccount() async {
        busy = true; exportMessage = ""; defer { busy = false }
        do {
            let requestedUser = userID, requestedEndpoint = endpoint
            var totalBytes = 0
            var pages: [[String: Any]] = []
            var cursor = ""
            repeat {
                guard userID == requestedUser, endpoint == requestedEndpoint, origin == requestedEndpoint else { throw SyncFailure.invalidAccount }
                struct Page: Decodable {
                    var cursor: String?
                    var hasMore: Bool?
                    // Preserve unknown keys by re-parsing the raw object after a size-bounded fetch.
                }
                guard let url = URL(string: endpoint), HTTPSyncTransport.accepts(endpoint: url) else { throw SyncFailure.invalidAccount }
                guard let token = try await keys.read("sync-token:"+userID), let text = String(data: token, encoding: .utf8), !text.isEmpty else { throw SyncFailure.invalidAccount }
                var request = URLRequest(url: url.appendingPathComponent("v1/account/export"))
                request.httpMethod = "POST"
                request.setValue("Bearer "+text, forHTTPHeaderField: "Authorization")
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                request.httpBody = try JSONSerialization.data(withJSONObject: ["cursor": cursor, "limit": 100, "userID": userID])
                let data = try await NetworkClient().data(for: request, maximumBytes: 4_000_000)
                guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw SyncFailure.invalidRecord }
                if let exported = object["userID"] as? String, !exported.isEmpty, exported != userID { throw SyncFailure.invalidAccount }
                totalBytes += data.count
                guard totalBytes <= 128_000_000, pages.count < 10000 else { throw NetworkError.responseTooLarge }
                pages.append(object)
                let previousCursor = cursor
                cursor = object["cursor"] as? String ?? ""
                if object["hasMore"] as? Bool == true, (cursor.isEmpty || cursor == previousCursor) { throw SyncFailure.invalidCursor }
                if object["hasMore"] as? Bool != true { break }
            } while !cursor.isEmpty
            guard userID == requestedUser, endpoint == requestedEndpoint else { throw SyncFailure.invalidAccount }
            let payload = try JSONSerialization.data(withJSONObject: ["exportedAt": ISO8601DateFormatter().string(from: Date()), "userID": userID, "pages": pages], options: [.prettyPrinted, .sortedKeys])
            await MainActor.run {
                let panel = NSSavePanel()
                panel.allowedContentTypes = [.json]
                panel.nameFieldStringValue = "medcore-account-export.json"
                panel.canCreateDirectories = true
                guard panel.runModal() == .OK, let url = panel.url else { exportMessage = t("已取消导出。"); return }
                do { try payload.write(to: url, options: .atomic); exportMessage = t("已保存当前账号导出文件。") }
                catch { exportMessage = error.localizedDescription }
            }
        } catch NetworkError.status(let status) {
            exportMessage = status == 401 ? t("登录已失效，请重新登录后再导出。") : String(format: t("导出失败（HTTP %d）。"), status)
        } catch { exportMessage = error.localizedDescription }
    }

    private func deleteAccount() async {
        guard confirmText == "DELETE" else { deleteMessage = t("请输入 DELETE 后才能删除。"); return }
        busy = true; deleteMessage = ""; defer { busy = false }
        do {
            let deletingUser = userID, deletingEndpoint = endpoint
            var body = ["confirm": "DELETE", "userID": deletingUser]
            let secret = password
            if !secret.isEmpty { body["password"] = secret }
            _ = try await authorizedRequest(path: "v1/account/delete", body: body)
            try await keys.remove("sync-token:"+deletingUser)
            try? await keys.remove("session-renewal:"+deletingUser)
            guard userID == deletingUser, endpoint == deletingEndpoint else { return }
            password = ""; confirmText = ""
            userID = ""; origin = ""; method = ""
            deleteMessage = t("服务器账号已删除，本机已退出登录。本机题库未被自动删除。")
        } catch NetworkError.status(let status) {
            deleteMessage = switch status {
            case 401: t("密码不正确，或登录已失效。")
            case 400: t("请确认已输入 DELETE，且在需要时提供密码。")
            case 403: t("只能删除当前登录的账号。")
            default: String(format: t("删除失败（HTTP %d）。"), status)
            }
        } catch { deleteMessage = error.localizedDescription }
    }
}

struct SyncProtocolUpgradeControls: View {
    @AppStorage(StudyLanguage.preference) private var language = "zh-Hans"
    private func t(_ key: String) -> String { InterfaceLanguage.text(key, language) }
    @AppStorage("sync.endpoint") private var endpoint = MedCoreRuntimeProfile.defaultEndpoint
    @AppStorage("account.apple.userID") private var userID = ""
    @AppStorage("account.apple.origin") private var origin = ""
    @State private var capabilities: SyncCapabilities?
    @State private var message = ""
    @State private var busy = false
    @State private var confirm = false
    private let keys = KeychainStore()
    var body: some View {
        if !userID.isEmpty, origin == endpoint {
            Section(t("同步协议")) {
                if let capabilities {
                    Text(t("当前账号协议：") + String(capabilities.activeProtocol)).font(.caption)
                    if capabilities.activeProtocol == 1, capabilities.explicitUpgradeRequired, capabilities.serverProtocols.contains(2) {
                        Text(t("当前账号仍使用兼容旧客户端的同步协议 1。收藏与私人教材元数据的独立同步需要明确升级到协议 2。升级不会自动发生。")).font(.caption).foregroundStyle(.secondary)
                        if capabilities.legacyDevices > 0 {
                            Text(t("还有已注册设备尚未声明支持协议 2，现在不能升级。请先在那些设备上打开新版客户端。")).font(.caption).foregroundStyle(.orange)
                        }
                        Button(t("升级到同步协议 2…")) { confirm = true }
                            .disabled(busy || capabilities.legacyDevices > 0)
                    } else if capabilities.activeProtocol >= 2 {
                        Text(t("此账号已使用同步协议 2。本机使用独立的协议 2 同步检查点。")).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Button(t(busy ? "正在检查…" : "检查同步协议")) { Task { await refresh() } }.disabled(busy)
                if !message.isEmpty { Text(message).font(.caption) }
            }
            .task { await refresh() }
            .alert(t("确认升级同步协议？"), isPresented: $confirm) {
                Button(t("取消"), role: .cancel) {}
                Button(t("确认升级")) { Task { await upgrade() } }
            } message: {
                Text(t("升级后，未更新的旧客户端将无法继续同步该账号，以免收到无法解码的数据。本机将使用独立的协议 2 同步检查点，不会沿用旧游标。"))
            }
        }
    }
    private func authorized(_ path: String, method: String, body: [String: String]? = nil) async throws -> Data {
        guard let url = URL(string: endpoint), HTTPSyncTransport.accepts(endpoint: url) else { throw SyncFailure.invalidAccount }
        guard let token = try await keys.read("sync-token:"+userID), let text = String(data: token, encoding: .utf8), !text.isEmpty else { throw SyncFailure.invalidAccount }
        var request = URLRequest(url: url.appendingPathComponent(path))
        request.httpMethod = method
        request.setValue("Bearer "+text, forHTTPHeaderField: "Authorization")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(body)
        }
        return try await NetworkClient().data(for: request, maximumBytes: 65536)
    }
    private func refresh() async {
        busy = true; message = ""; defer { busy = false }
        do {
            let data = try await authorized("v1/private-sync/capabilities", method: "GET")
            capabilities = try JSONDecoder().decode(SyncCapabilities.self, from: data)
        } catch NetworkError.status(let status) {
            message = status == 401 ? t("登录已失效，请重新登录。") : String(format: t("无法读取同步协议（HTTP %d）。"), status)
        } catch { message = error.localizedDescription }
    }
    private func upgrade() async {
        busy = true; message = ""; defer { busy = false }
        do {
            let device: String
            if let data = try await keys.read("sync-device-id"), let value = String(data: data, encoding: .utf8), !value.isEmpty {
                device = value
            } else { message = t("尚未完成本机设备注册，请先成功登录并等待同步连接。"); return }
            _ = try await authorized("v1/private-sync/upgrade", method: "POST", body: ["deviceID": device, "confirm": "UPGRADE_SYNC_V2"])
            message = t("已升级到同步协议 2。请等待本机同步重新连接。")
            NotificationCenter.default.post(name:Notification.Name("MedCore.syncProtocolChanged"),object:nil)
            await refresh()
        } catch NetworkError.status(let status) {
            message = status == 409 ? t("还有设备未声明支持协议 2，或本机尚未声明支持。服务器未升级该账号。") : String(format: t("升级失败（HTTP %d）。"), status)
        } catch { message = error.localizedDescription }
    }
}
