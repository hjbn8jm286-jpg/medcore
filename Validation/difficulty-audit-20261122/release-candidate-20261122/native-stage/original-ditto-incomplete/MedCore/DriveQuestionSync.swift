import AppKit
import Foundation
import MedCoreCore

/// Private question imports are append-only. Immutable batches allow independent devices
/// to publish concurrently, with the private importer providing idempotent replay.
actor DriveQuestionSync {
    static let shared = DriveQuestionSync()
    static let preference = "sync.drive.folderBookmark"
    static let changed = Notification.Name("MedCore.DriveQuestionStatus")
    private var running = false
    private(set) var status = ""

    func synchronize(store: Store) async {
        guard !running, Connectivity.shared.online,
              let data = UserDefaults.standard.data(forKey: Self.preference), !data.isEmpty else { return }
        running = true
        defer { running = false; NotificationCenter.default.post(name: Self.changed, object: nil) }
        do {
            var stale = false
            let root = try URL(resolvingBookmarkData: data, options: [.withSecurityScope], relativeTo: nil, bookmarkDataIsStale: &stale)
            guard root.startAccessingSecurityScopedResource() else { throw CocoaError(.fileReadNoPermission) }
            defer { root.stopAccessingSecurityScopedResource() }
            guard FileManager.default.isUbiquitousItem(at: root) else { throw ExchangeError.invalid("请选择 iCloud Drive 内的文件夹。") }
            if stale { UserDefaults.standard.set(try root.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil), forKey: Self.preference) }
            let profile = store.folder.deletingLastPathComponent().lastPathComponent == "Profiles" ? store.folder.lastPathComponent : "legacy"
            let base = root.appendingPathComponent("MedCore-PrivateQuestions-v1", isDirectory: true)
            let active = await MainActor.run {
                let defaults = UserDefaults.standard
                let user = defaults.string(forKey: "account.apple.userID") ?? ""
                let scope = PrivateSyncRuntime.scope(userID: user, endpoint: defaults.string(forKey: "account.apple.origin") ?? "")
                return (user.isEmpty, scope)
            }
            let namespace: String
            if let scope = active.1 {
                guard (profile == scope || profile == "legacy"), try await store.privateSyncOwnership(scope: scope) else { return }
                namespace = scope
            } else {
                guard active.0, profile == "legacy" || profile == "offline", try await store.canClaimPrivateSync(scope: "offline") else { return }
                namespace = profile
            }
            let dir = namespace == "legacy" ? base : base.appendingPathComponent(namespace, isDirectory: true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let cacheKey = "sync.drive.progress." + CryptoService.sha256(data) + (namespace == "legacy" ? "" : "." + namespace)
            let defaults = UserDefaults.standard
            var seen = Set(defaults.stringArray(forKey: cacheKey) ?? [])
            let originalSeen = seen
            defer { if seen != originalSeen { defaults.set(Array(seen), forKey: cacheKey) } }
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            // A content-addressed page can be uploaded again after a crash without duplication.
            for book in try await store.textbooks() where book.hasPrefix("私人 · ") {
                var cursor: Int64 = 0
                while true {
                    let page = try await store.page(textbook: book, after: cursor)
                    guard let last = page.last else { break }
                    cursor = last.localID
                    let bytes = try encoder.encode(page.map(ExchangeQuestion.init(question:)))
                    let name = CryptoService.sha256(bytes) + ".json"
                    if !seen.contains(name) {
                        let target = dir.appendingPathComponent(name)
                        if !FileManager.default.fileExists(atPath: target.path) { try bytes.write(to: target, options: .atomic) }
                        seen.insert(name)
                    }
                }
            }
            var waiting = false
            var firstFailure: Error?
            for url in try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.ubiquitousItemDownloadingStatusKey]) {
                try Task.checkCancellation()
                do {
                let name = url.lastPathComponent
                if name.hasSuffix(".icloud") { try FileManager.default.startDownloadingUbiquitousItem(at: url); waiting = true; continue }
                guard name.count == 69, name.hasSuffix(".json"), !seen.contains(name) else { continue }
                if try url.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey]).ubiquitousItemDownloadingStatus == .notDownloaded {
                    try FileManager.default.startDownloadingUbiquitousItem(at: url); waiting = true; continue
                }
                let values = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])
                guard values.isRegularFile == true, values.isSymbolicLink != true else { throw StoreError.invalidInput }
                let bytes = try Data(contentsOf: url, options: .mappedIfSafe)
                guard CryptoService.sha256(bytes) + ".json" == name else { throw PackageError.checksum }
                let records = try JSONDecoder().decode([ExchangeQuestion].self, from: bytes)
                guard records.count <= 50, records.allSatisfy({ $0.textbook.hasPrefix("私人 · ") }) else { throw StoreError.invalidInput }
                _ = try await store.importQuestions(records)
                seen.insert(name)
                } catch { if firstFailure == nil { firstFailure = error } }
            }
            if let firstFailure { throw firstFailure }
            status = waiting ? "等待 iCloud 下载" : "上次检查 " + Date().formatted(date:.omitted,time:.shortened)
        } catch { status = error.localizedDescription }
    }
}
