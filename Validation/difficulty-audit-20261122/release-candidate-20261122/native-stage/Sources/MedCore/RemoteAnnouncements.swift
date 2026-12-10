import AppKit
import Combine
import Foundation
import MedCoreCore
import Security
import UserNotifications

enum AnnouncementConfigurationError: LocalizedError {
    case missingEndpoint, unsignedBuild

    var key: String {
        switch self {
        case .missingEndpoint: "请先保存 HTTPS 公告服务器地址。"
        case .unsignedBuild: "此构建尚未配置 Apple 远程推送签名。"
        }
    }

    var errorDescription: String? {
        let language = UserDefaults.standard.string(forKey: StudyLanguage.preference) ?? "zh-Hans"
        return InterfaceLanguage.text(key, language)
    }
}

/// Subscription is scoped to this installation and the HTTPS endpoint explicitly enabled by the user.
@MainActor
final class RemoteAnnouncements: ObservableObject {
    static let shared = RemoteAnnouncements()
    @Published private(set) var enabled: Bool
    @Published private(set) var status = ""
    private let defaults = UserDefaults.standard
    private let keys = KeychainStore(service:"app.medcore.announcements")
    private let originKey = "notifications.announcements.origin"
    private let removalsKey = "notifications.announcements.removals"
    private var origin: String { defaults.string(forKey:originKey) ?? "" }
    private var token: String?
    private var postedToken: String?
    private var registering = false
    private var working = false
    private var changed = false

    private init() {
        enabled = !(UserDefaults.standard.string(forKey:"notifications.announcements.origin") ?? "").isEmpty
    }
    private var environment: String? {
        guard let task = SecTaskCreateFromSelf(nil),
              let value = SecTaskCopyValueForEntitlement(task,"com.apple.developer.aps-environment" as CFString,nil) as? String,
              ["development","production"].contains(value) else { return nil }
        return value
    }
    func enable() async throws {
        guard let url = defaults.string(forKey:"sync.endpoint").flatMap(URL.init(string:)), HTTPSyncTransport.accepts(endpoint:url)
        else { throw AnnouncementConfigurationError.missingEndpoint }
        guard environment != nil else { throw AnnouncementConfigurationError.unsignedBuild }
        try await StudyNotifications.shared.requestAccess()
        guard defaults.string(forKey:"sync.endpoint") == url.absoluteString else { throw NetworkError.invalidResponse }
        defaults.set(url.absoluteString,forKey:originKey)
        enabled = true
        refresh()
    }
    func disable() {
        if !origin.isEmpty {
            let removals = Set((defaults.stringArray(forKey:removalsKey) ?? []) + [origin])
            defaults.set(Array(removals),forKey:removalsKey)
        }
        defaults.removeObject(forKey:originKey)
        enabled = false; token = nil; postedToken = nil; registering = false
        if StudyNotifications.bundled, environment != nil { NSApp.unregisterForRemoteNotifications() }
        status = ""
        reconcile()
    }
    func refresh() {
        if enabled && origin != defaults.string(forKey:"sync.endpoint") { disable(); return }
        if enabled, StudyNotifications.bundled, environment != nil, !registering, token == nil {
            registering = true
            status = "正在向 Apple 登记设备…"
            NSApp.registerForRemoteNotifications()
        }
        if enabled || !(defaults.stringArray(forKey:removalsKey) ?? []).isEmpty { reconcile() }
    }
    func registered(_ data: Data) {
        guard enabled, !data.isEmpty else { return }
        registering = false
        token = data.map { String(format:"%02x",$0) }.joined()
        reconcile()
    }
    func failed() {
        registering = false
        if enabled { status = "Apple 设备登记未完成，将自动重试。" }
    }
    private func reconcile() {
        if working { changed = true; return }
        working = true
        Task {
            defer { working = false }
            repeat {
                changed = false
                await synchronize()
            } while changed
        }
    }
    private func synchronize() async {
        for old in defaults.stringArray(forKey:removalsKey) ?? [] {
            do {
                try await send(origin:old, token:nil)
                defaults.set((defaults.stringArray(forKey:removalsKey) ?? []).filter { $0 != old },forKey:removalsKey)
                if old == origin { postedToken = nil }
            } catch { if !enabled { status = "退订请求等待联网同步。" } }
        }
        guard enabled, let token, postedToken != token else { return }
        let target = origin
        do {
            try await send(origin:target,token:token)
            guard enabled, origin == target, self.token == token else { return }
            postedToken = token; status = "教材公告已订阅"
        } catch { if enabled { status = "公告订阅尚未同步，将自动重试。" } }
    }
    private func send(origin: String, token: String?) async throws {
        guard let url = URL(string:origin), HTTPSyncTransport.accepts(endpoint:url) else { throw NetworkError.insecureURL }
        let name = CryptoService.sha256(Data(origin.utf8))
        let secret: Data
        if let stored = try await keys.read(name) { secret = stored }
        else {
            guard token != nil else { return }
            var random = [UInt8](repeating:0,count:32)
            guard SecRandomCopyBytes(kSecRandomDefault,random.count,&random) == errSecSuccess else { throw KeychainError.invalidData }
            secret = Data(random.map { String(format:"%02x",$0) }.joined().utf8)
            try await keys.write(secret,name:name)
        }
        var req = URLRequest(url:url.appendingPathComponent("v1/announcements/subscription"))
        req.setValue("Bearer " + String(decoding:secret,as:UTF8.self),forHTTPHeaderField:"Authorization")
        req.httpMethod = token == nil ? "DELETE" : "PUT"
        if let token {
            guard let environment, enabled, self.origin == origin else { throw CancellationError() }
            req.setValue("application/json",forHTTPHeaderField:"Content-Type")
            req.httpBody = try JSONEncoder().encode(["environment":environment,"token":token])
        }
        _ = try await NetworkClient().data(for:req, maximumBytes:8192)
    }
}
