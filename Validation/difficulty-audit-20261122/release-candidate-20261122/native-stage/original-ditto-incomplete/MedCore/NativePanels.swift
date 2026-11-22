import AppKit
import MedCoreCore
import UniformTypeIdentifiers

/// Present sheets asynchronously: button actions finish immediately without nested modal loops.
@MainActor enum NativePanels {
    private static var presenting = false
    static func open(types: [UTType], directory: Bool = false) async -> URL? {
        guard !presenting else { return nil }
        presenting = true; defer { presenting = false }
        let panel = NSOpenPanel(); panel.allowsMultipleSelection = false; panel.allowedContentTypes = types
        panel.canChooseDirectories = directory; panel.canChooseFiles = !directory
        panel.canCreateDirectories = directory
        return await withCheckedContinuation { continuation in
            let completion: (NSApplication.ModalResponse) -> Void = { response in continuation.resume(returning: response == .OK ? panel.url : nil) }
            if let window = NSApp.keyWindow { panel.beginSheetModal(for: window, completionHandler: completion) }
            else { panel.begin(completionHandler: completion) }
        }
    }
    static func save(name: String, types: [UTType]) async -> URL? {
        guard !presenting else { return nil }
        presenting = true; defer { presenting = false }
        let panel = NSSavePanel(); panel.nameFieldStringValue = name; panel.allowedContentTypes = types
        return await withCheckedContinuation { continuation in
            let completion: (NSApplication.ModalResponse) -> Void = { response in continuation.resume(returning: response == .OK ? panel.url : nil) }
            if let window = NSApp.keyWindow { panel.beginSheetModal(for: window, completionHandler: completion) }
            else { panel.begin(completionHandler: completion) }
        }
    }
    static func exportImages(_ questions: [ExchangeQuestion], teacher: Bool, language: String = "zh-Hans") async throws -> URL? {
        guard let folder = await open(types: [], directory: true) else { return nil }
        let first = try await Task.detached(priority: .userInitiated) {
            try QuestionImageExport.write(questions, teacher: teacher, in: folder, language: language)
        }.value
        NSWorkspace.shared.activateFileViewerSelecting([first])
        return first
    }
    static func confirm(title: String, detail: String, action: String) async -> Bool {
        guard !presenting else { return false }
        presenting = true; defer { presenting = false }
        let alert = NSAlert(); alert.messageText = CatalogLanguage.current(title); alert.informativeText = CatalogLanguage.current(detail)
        alert.addButton(withTitle: CatalogLanguage.current("取消")); alert.addButton(withTitle: CatalogLanguage.current(action))
        if let window = NSApp.keyWindow {
            return await withCheckedContinuation { continuation in alert.beginSheetModal(for: window) { continuation.resume(returning: $0 == .alertSecondButtonReturn) } }
        }
        return alert.runModal() == .alertSecondButtonReturn
    }
}
