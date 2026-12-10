import AppKit
import UniformTypeIdentifiers
import MedCoreCore

struct EditorApplication: Identifiable {
    let id: String
    let url: URL
    let name: String
}

@MainActor enum DocumentEditor {
    static let preferenceKey = "preferredDocumentEditor"
    static func applications(for document: URL? = nil) -> [EditorApplication] {
        let sample = document ?? URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("MedCore.docx")
        var seen = Set<String>()
        return NSWorkspace.shared.urlsForApplications(toOpen: sample).compactMap { url in
            guard let id = Bundle(url: url)?.bundleIdentifier, seen.insert(id).inserted else { return nil }
            return EditorApplication(id: id, url: url, name: FileManager.default.displayName(atPath: url.path))
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
    static func choose() -> EditorApplication? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.applicationBundle]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.message = CatalogLanguage.current("选择 WPS、Word 或其他可编辑 DOCX 的应用。")
        guard panel.runModal() == .OK, let url = panel.url, let id = Bundle(url: url)?.bundleIdentifier else { return nil }
        return EditorApplication(id: id, url: url, name: FileManager.default.displayName(atPath: url.path))
    }
    static func open(_ document: URL, bundleID explicitID: String? = nil) async throws {
        let id = explicitID ?? UserDefaults.standard.string(forKey: preferenceKey) ?? ""
        let application: URL?
        if id.isEmpty { application = NSWorkspace.shared.urlForApplication(toOpen: document) }
        else { application = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) }
        guard let application else { throw ExchangeError.invalid("常用编辑器不可用，请重新选择 WPS、Word 或其他兼容应用。文档已保存。") }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            NSWorkspace.shared.open([document], withApplicationAt: application, configuration: NSWorkspace.OpenConfiguration()) { _, error in
                if let error { continuation.resume(throwing: error) }
                else { continuation.resume() }
            }
        }
    }
    static func openExisting() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = ["docx", "doc", "rtf"].compactMap { UTType(filenameExtension: $0) }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task {
            do { try await open(url) }
            catch { let alert = NSAlert(); alert.messageText = "无法启动编辑器"; alert.informativeText = error.localizedDescription; alert.runModal() }
        }
    }
}
