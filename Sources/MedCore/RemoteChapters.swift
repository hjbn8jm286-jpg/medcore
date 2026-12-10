import SwiftUI
import CryptoKit
import MedCoreCore

/// Only public material uses the HTTP cache. Account requests use the ephemeral client.
private let catalogClient = NetworkClient(cachePublicResponses: true)

private final class ChapterDownloads: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    static let shared = ChapterDownloads()
    private var handlers: [Int: CheckedContinuation<URL, Error>] = [:]
    private let lock = NSLock()
    private let sessionQueue = OperationQueue()
    private lazy var session = URLSession(configuration: .background(withIdentifier:"app.medcore.mac.chapters.v1"), delegate:self, delegateQueue:sessionQueue)

    @MainActor func fetch(_ url: URL) async throws -> URL {
        try Connectivity.shared.requireOnline()
        return try await withCheckedThrowingContinuation { continuation in
            let task = session.downloadTask(with:url)
            lock.withLock { handlers[task.taskIdentifier] = continuation }
            task.resume()
        }
    }
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo file: URL) {
        guard let handler = lock.withLock({ handlers.removeValue(forKey:downloadTask.taskIdentifier) }) else { return }
        do {
            guard let response = downloadTask.response as? HTTPURLResponse, (200..<300).contains(response.statusCode),
                  response.url?.scheme == "https" else { throw NetworkError.invalidResponse }
            let copy = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.moveItem(at:file,to:copy)
            handler.resume(returning:copy)
        } catch { handler.resume(throwing:error) }
    }
    func urlSession(_ session:URLSession, task:URLSessionTask, didCompleteWithError error:Error?) {
        if let handler = lock.withLock({ handlers.removeValue(forKey:task.taskIdentifier) }) {
            handler.resume(throwing:error ?? NetworkError.invalidResponse)
        }
    }
}

struct RemoteChapters: View {
    let subject: SubjectResourcePlan
    let store: Store
    let changed: () -> Void
    @AppStorage("sync.endpoint") private var endpoint = MedCoreRuntimeProfile.defaultEndpoint
    @AppStorage("packages.publisherKey") private var publisherKey = ""
    @State private var catalog: TextbookCatalog?
    @State private var status = ""
    @State private var busy = false
    @State private var online = Connectivity.shared.online
    var body: some View {
        HStack {
            Button("检查在线章节") { Task { await refresh() } }.disabled(endpoint.isEmpty || busy || !online)
            if let catalog {
                Menu("下载或更新章节") {
                    ForEach(catalog.chapters,id:\.packageID) { chapter in
                        Button { Task { await install(chapter, catalog:catalog) } } label: { CatalogLabel(chapter.title) }
                    }
                }.disabled(busy || !online || publisherKey.isEmpty)
            }
            if busy { ProgressView().controlSize(.small) }
            Text(status).font(.caption).foregroundStyle(.secondary)
        }.onReceive(NotificationCenter.default.publisher(for:Connectivity.changed)) { _ in online=Connectivity.shared.online }
        .onChange(of:endpoint) { catalog=nil; status="" }
    }

    private func refresh() async {
        guard !busy, let url = URL(string:endpoint), HTTPSyncTransport.accepts(endpoint:url) else { return }
        busy=true; defer { busy=false }
        do {
            let result = try await catalogClient.decode(TextbookCatalog.self,request: URLRequest(url:url.appendingPathComponent("v1/textbooks/\(subject.id)/catalog")))
            try result.validate()
            guard result.title == subject.title else { throw PackageError.identityConflict }
            catalog=result; status="\(result.chapters.count) 个可用章节"
        } catch { status=error.localizedDescription }
    }
    private func install(_ chapter:ChapterResource, catalog:TextbookCatalog) async {
        guard !busy else { return }
        busy=true; defer { busy=false }
        do {
            status="正在检查 " + chapter.title
            let updated = try await PublicChapterUpdater.install(chapter, catalog:catalog, publisherKey:publisherKey, store:store)
            guard updated else { status="本地已有此版本"; return }
            status="已安装 " + chapter.title; changed()
        } catch { status=error.localizedDescription }
    }
}

@MainActor
final class PublicChapterUpdater {
    static let shared = PublicChapterUpdater()
    private var nextCheck = Date.distantPast
    private var checking = false

    static func install(_ chapter: ChapterResource, catalog: TextbookCatalog, publisherKey: String, store: Store) async throws -> Bool {
            guard let key = Data(base64Encoded:publisherKey) else { throw PackageError.invalidSignature }
            let manifest = try await catalogClient.data(for:URLRequest(url:chapter.manifestURL),maximumBytes:65536)
            let signature = try await catalogClient.data(for:URLRequest(url:chapter.signatureURL),maximumBytes:64)
            guard try Curve25519.Signing.PublicKey(rawRepresentation:key).isValidSignature(signature,for:manifest) else { throw PackageError.invalidSignature }
            let info = try JSONDecoder().decode(PackageManifest.self,from:manifest)
            guard info.packageID==chapter.packageID, info.chapterID==chapter.chapterID, info.textbookID==catalog.textbookID, info.title==catalog.title else { throw PackageError.identityConflict }
            if try await store.installedResources().contains(where:{$0.id==info.packageID && $0.fileAvailable && $0.version >= info.contentVersion}) {
                return false
            }
            let file = try await ChapterDownloads.shared.fetch(chapter.databaseURL)
            defer { try? FileManager.default.removeItem(at:file) }
            _ = try await store.installPackage(database:file,manifest:manifest,signature:signature,trustedPublisherKey:key)
            await StudyNotifications.shared.chapterInstalled(chapter.title,id:chapter.packageID)
            return true
    }

    func refreshInstalled(store: Store, force:Bool = false) async -> Bool {
        let defaults = UserDefaults.standard
        guard !checking, (force || Date() >= nextCheck), Connectivity.shared.online,
              let endpoint = defaults.string(forKey: "sync.endpoint").flatMap(URL.init(string:)), HTTPSyncTransport.accepts(endpoint: endpoint),
              let key = defaults.string(forKey:"packages.publisherKey"), Data(base64Encoded:key)?.count == 32 else { return false }
        checking = true
        defer { checking = false }
        var changed = false
        do {
            let installed = try await store.installedResources().filter(\.fileAvailable)
            for subject in SubjectResourcePlan.builtIn {
                let packs = installed.filter { $0.subjectTitle == subject.title }
                guard !packs.isEmpty else { continue }
                let address = endpoint.appendingPathComponent("v1/textbooks/\(subject.id)/catalog")
                let catalog = try await catalogClient.decode(TextbookCatalog.self,request:URLRequest(url:address))
                try catalog.validate()
                guard catalog.title == subject.title else { throw PackageError.identityConflict }
                for chapter in catalog.chapters where packs.contains(where: { $0.id == chapter.packageID && $0.textbookID == catalog.textbookID }) {
                    if try await Self.install(chapter,catalog:catalog,publisherKey:key,store:store) { changed = true }
                }
            }
            nextCheck = Date().addingTimeInterval(900)
            defaults.set("已检查已安装章节 · " + Date().formatted(),forKey:"packages.updateStatus")
        } catch {
            nextCheck = Date().addingTimeInterval(60)
            defaults.set(error.localizedDescription, forKey:"packages.updateStatus")
        }
        return changed
    }
}
