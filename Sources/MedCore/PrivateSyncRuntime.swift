import Foundation
import SwiftUI
import MedCoreCore
import Darwin

/// A process-wide advisory lease serializes windows/processes sharing a business store.
/// The lease is owned by one task, not a mutable singleton that another window can stop.
private final class PrivateSyncLease {
    private var descriptor: Int32
    init(directory: URL) throws {
        descriptor = Darwin.open(directory.appendingPathComponent("private-sync.lock").path, O_CREAT | O_RDWR, S_IRUSR | S_IWUSR)
        guard descriptor >= 0 else { throw SyncFailure.alreadyRunning }
        guard flock(descriptor,LOCK_EX | LOCK_NB) == 0 else {
            Darwin.close(descriptor); descriptor = -1; throw SyncFailure.alreadyRunning
        }
    }
    func release() { if descriptor >= 0 { flock(descriptor,LOCK_UN); Darwin.close(descriptor); descriptor = -1 } }
    deinit { release() }
}

@MainActor
final class PrivateSyncRuntime: ObservableObject {
    @Published private(set) var session: PrivateSyncSession?
    @Published private(set) var message: CloudInterfaceMessage = .key("")
    @Published private(set) var needsConsent = false
    @Published private(set) var capabilities: SyncCapabilities?
    @Published private(set) var offersProtocolUpgrade = false
    private let keys = KeychainStore()
    private var generation = UUID()

    static func endpointIdentity(_ text: String) -> String? {
        guard let url=URL(string:text), HTTPSyncTransport.accepts(endpoint:url), var parts=URLComponents(url:url,resolvingAgainstBaseURL:false) else { return nil }
        parts.scheme="https"; parts.host=parts.host?.lowercased()
        if parts.port == 443 { parts.port=nil }
        while parts.path.hasSuffix("/") { parts.path.removeLast() }
        return parts.string
    }
    static func scope(userID:String,endpoint:String) -> String? {
        guard !userID.isEmpty, let endpoint=endpointIdentity(endpoint), let data=try? JSONEncoder().encode([endpoint,userID]) else { return nil }
        return CryptoService.sha256(data)
    }
    static func currentLibrary() async throws -> Store {
        let defaults = UserDefaults.standard
        let user = defaults.string(forKey: "account.apple.userID") ?? ""
        let origin = defaults.string(forKey: "account.apple.origin") ?? ""
        let scope = Self.scope(userID: user, endpoint: origin)
        guard user.isEmpty || scope != nil else { throw SyncFailure.invalidAccount }
        return try await Store().library(forAccount: scope)
    }
    func claim(store: Store?, userID: String, endpoint: String, origin: String) async {
        guard let store, Self.endpointIdentity(endpoint) == Self.endpointIdentity(origin), let scope=Self.scope(userID:userID,endpoint:endpoint) else { return }
        do {
            guard try await store.privateSyncOwnership(scope:scope,claim:true) else {
                message = .key("已阻止上传：此私人库属于其他账号/服务器，或恢复过备份而需要独立同步配置。不会把旧账号数据传给新账号。"); needsConsent=false; return
            }
            needsConsent=false
        } catch { message = .key("无法绑定同步，请重试。本机数据未上传。") }
    }
    /// This function remains alive for the SwiftUI task's entire lifetime.
    /// Cancellation drains the runner before releasing the business-store lease.
    func run(store: Store?, userID: String, endpoint: String, origin: String) async {
        let current=UUID(); generation=current; session=nil; needsConsent=false; message = .key("")
        guard let store, !userID.isEmpty, let server=Self.endpointIdentity(endpoint), server == Self.endpointIdentity(origin), let url=URL(string:server), let scope=Self.scope(userID:userID,endpoint:server), !CommandLine.arguments.contains("--ui-check"), !CommandLine.arguments.contains(where:{$0.hasPrefix("--workspace-check=")}) else { return }
        var lease: PrivateSyncLease?
        var runner: SyncRunner?
        do {
            while true {
                try Task.checkCancellation()
                guard generation == current else { throw CancellationError() }
                guard try await store.privateSyncOwnership(scope:scope) else {
                    let canClaim=try await store.canClaimPrivateSync(scope:scope)
                    if generation == current {
                        needsConsent=canClaim
                        message = .key(canClaim ? "首次同步前，请确认将本机私人数据绑定到当前账号和服务器。其他账号不会自动接管此私人库。" : "已暂停同步：私人库属于其他账号/服务器，或恢复了备份而需要独立同步配置。本机数据不会上传。")
                    }
                    try await Task.sleep(for:.seconds(1)); continue
                }
                if generation == current { needsConsent=false }
                do { lease=try PrivateSyncLease(directory:store.folder); break }
                catch { if generation == current { message = .key("其他窗口正在同步此私人库。") }; try await Task.sleep(for:.seconds(2)) }
            }
            try Task.checkCancellation()
            guard let token=try await keys.read("sync-token:"+userID), !token.isEmpty else { throw SyncFailure.invalidAccount }
            let documents = try PrivateDocumentLibrary.forAccount(endpoint:url,user:userID,token:String(decoding:token,as:UTF8.self))
            let fileSync = Task {
                while !Task.isCancelled {
                    do { try await documents.synchronize() }
                    catch NetworkError.status(404) { return }
                    catch { /* Pending edits are retained and displayed by the document library. */ }
                    do { try await Task.sleep(for:.seconds(30)) } catch { return }
                }
            }
            defer { fileSync.cancel() }
            let deviceID=try await deviceIdentifier()
            try Task.checkCancellation()
            try await registerDevice(url:url,deviceID:deviceID,token:token)
            try Task.checkCancellation()
            let capabilities=try await fetchCapabilities(url:url,token:token)
            if generation == current {
                self.capabilities=capabilities
                offersProtocolUpgrade = capabilities.activeProtocol==1 && capabilities.explicitUpgradeRequired && capabilities.serverProtocols.contains(2)
            }
            let active=capabilities.activeProtocol==2 ? 2 : 1
            try Task.checkCancellation()
            guard generation == current else { throw CancellationError() }
            // Protocol 2 uses a separate ledger/checkpoint namespace because server cursors are bound to a different HMAC domain.
            let directory=store.folder.appendingPathComponent(active==2 ? "PrivateSync-v2" : "PrivateSync",isDirectory:true)
            let ledger=try SyncLedger(directory:directory,userID:userID,endpoint:server)
            let adapter=AppPrivateSyncAdapter(store:store,ledger:ledger,scope:scope,userID:userID,deviceID:deviceID,syncProtocol:active)
            let engine=SyncEngine(userID:userID,deviceID:deviceID,ledger:ledger,transport:try HTTPSyncTransport(endpoint:url,keys:keys,bearerToken:token,protocolVersion:active),adapter:adapter)
            let activeRunner=SyncRunner(engine:engine); runner=activeRunner
            try Task.checkCancellation()
            await activeRunner.start()
            if generation == current { session=PrivateSyncSession(ledger:ledger,engine:engine); message = .key("") }
            while true {
                try await Task.sleep(for:.seconds(2))
                guard try await store.privateSyncOwnership(scope:scope) else { throw SyncFailure.invalidAccount }
                let warning=await adapter.warning()
                if generation == current {message=SettingsAccountStrings.syncWarning(warning)}
            }
        } catch is CancellationError { }
        catch NetworkError.status(426) {
            if generation == current { message = .key("此账号已改用同步协议 2。请使用已更新的客户端；本机数据已保留，不会用旧协议继续同步。") }
        } catch {
            if generation == current { message = .key("同步未连接或配置不可用。本机数据已保留；请检查服务器并重新登录。") }
        }
        if let runner { await runner.stop() }
        lease?.release()
        if generation == current { session=nil }
    }
    private func deviceIdentifier() async throws -> String {
        // The exclusive store lease avoids racing two first-run device creations.
        if let data=try await keys.read("sync-device-id"), let value=String(data:data,encoding:.utf8), !value.isEmpty { return value }
        let value=UUID().uuidString
        try await keys.write(Data(value.utf8),name:"sync-device-id"); return value
    }
    private func registerDevice(url:URL,deviceID:String,token:Data) async throws {
        guard let text=String(data:token,encoding:.utf8), !text.contains("\r"), !text.contains("\n") else { throw SyncFailure.invalidAccount }
        var request=URLRequest(url:url.appendingPathComponent("v1/auth/device")); request.httpMethod="POST"
        request.setValue("Bearer "+text,forHTTPHeaderField:"Authorization"); request.setValue("application/json",forHTTPHeaderField:"Content-Type")
        // Advertising support does not activate protocol 2 for the account.
        struct Body:Encodable{let deviceID:String;let supportedSyncProtocol:Int}; request.httpBody=try JSONEncoder().encode(Body(deviceID:deviceID,supportedSyncProtocol:2))
        _ = try await NetworkClient().data(for:request,maximumBytes:32768)
    }
    private func fetchCapabilities(url:URL,token:Data) async throws -> SyncCapabilities {
        guard let text=String(data:token,encoding:.utf8), !text.contains("\r"), !text.contains("\n") else { throw SyncFailure.invalidAccount }
        var request=URLRequest(url:url.appendingPathComponent("v1/private-sync/capabilities")); request.httpMethod="GET"
        request.setValue("Bearer "+text,forHTTPHeaderField:"Authorization")
        do { return try await NetworkClient().decode(SyncCapabilities.self,request:request,maximumBytes:65536) }
        catch NetworkError.status(404) {
            return try JSONDecoder().decode(SyncCapabilities.self,from:Data("{\"serverProtocols\":[1],\"activeProtocol\":1,\"entities\":[],\"legacyDevices\":0,\"explicitUpgradeRequired\":false}".utf8))
        }
    }
}

@MainActor struct PrivateSyncBootstrap: ViewModifier {
    let store: Store?
    @AppStorage(StudyLanguage.preference) private var language = "zh-Hans"
    private func t(_ key: String) -> String { InterfaceLanguage.text(key, language) }
    @AppStorage("account.apple.userID") private var userID=""
    @AppStorage("sync.endpoint") private var endpoint=MedCoreRuntimeProfile.defaultEndpoint
    @AppStorage("account.apple.origin") private var origin=""
    @StateObject private var runtime=PrivateSyncRuntime()
    @State private var confirming=false
    @State private var protocolRevision=UUID()
    @State private var wasOffline = false
    func body(content:Content) -> some View {
        content.environment(\.privateSyncSession,runtime.session)
            .safeAreaInset(edge:.bottom) {
                if !runtime.message.isEmpty || runtime.offersProtocolUpgrade {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: "icloud").foregroundStyle(.secondary).accessibilityHidden(true)
                        if !runtime.message.isEmpty { Text(runtime.message.rendered(language)).textSelection(.enabled) }
                        else if runtime.offersProtocolUpgrade { Text(t("此账号仍使用同步协议 1。如需收藏与私人教材独立同步，请在设置中手动升级。不会自动升级。")).font(.caption) }
                        if runtime.needsConsent { Button(t("绑定当前账号并同步")) { confirming=true } }
                    }.font(.callout).padding(.horizontal, 16).padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading).background(.bar)
                }
            }
            .alert(t("将本机私人数据同步到当前账号？"),isPresented:$confirming) {
                Button(t("取消"),role:.cancel) {}
                Button(t("确认绑定")) { Task { await runtime.claim(store:store,userID:userID,endpoint:endpoint,origin:origin) } }
            } message: { Text(t("做题记录、错题、收藏、备注、私人题目、私人知识点及试卷/模板定义将上传到设置中的服务器。私人库绑定后，不会被另一个账号自动接管。公共教材和公共题目正文不上传。")) }
            .onReceive(NotificationCenter.default.publisher(for: Connectivity.changed)) { _ in
                if Connectivity.shared.online {
                    if wasOffline { protocolRevision = UUID() }
                    wasOffline = false
                } else {
                    wasOffline = true
                }
            }
            .onReceive(NotificationCenter.default.publisher(for:Notification.Name("MedCore.syncProtocolChanged"))) { _ in protocolRevision=UUID() }
            .task(id:"\(protocolRevision)|\(store.map { ObjectIdentifier($0).hashValue } ?? 0)|\(userID)|\(endpoint)|\(origin)") {
                var delay=5.0
                while !Task.isCancelled {
                    await runtime.run(store:store,userID:userID,endpoint:endpoint,origin:origin)
                    do { try await Task.sleep(for:.seconds(delay)) } catch { return }
                    delay=min(delay*2,300)
                }
            }
    }
}
