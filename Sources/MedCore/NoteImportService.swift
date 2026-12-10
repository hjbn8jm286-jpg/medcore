import AppKit
import MedCoreCore

/// The macOS Services menu accepts selected text from any participating note editor.
@MainActor final class NoteImportService: NSObject, NSApplicationDelegate {
    private var scrollMonitor: Any?

    func applicationWillFinishLaunching(_ notification: Notification) {
        StudyNotifications.shared.register()
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { event in
            guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
                  let window = event.window, !(window is NSPanel), let content = window.contentView,
                  let target = content.hitTest(content.superview?.convert(event.locationInWindow, from: nil) ?? event.locationInWindow),
                  target.enclosingScrollView != nil || target is NSScrollView else { return event }
            return StudyScroll.accelerated(event)
        }
        RemoteAnnouncements.shared.refresh()
        NSApp.servicesProvider = self
        MedCoreIcon.restore()
        NSUpdateDynamicServices()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows _: Bool) -> Bool {
        // Keep SwiftUI's usual reopen behavior except when we restore an existing study window.
        !StudyWindowReopen.shared.restoreMinimizedStudyWindow(in: sender)
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let scrollMonitor { NSEvent.removeMonitor(scrollMonitor) }
    }
    func application(_ application: NSApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        RemoteAnnouncements.shared.registered(deviceToken)
    }
    func application(_ application: NSApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        RemoteAnnouncements.shared.failed()
    }
    @objc(importStudyNote:userData:error:)
    func importStudyNote(_ pasteboard: NSPasteboard, userData: String?,
                         error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        guard let value = pasteboard.string(forType: .string)?.trimmingCharacters(in:.whitespacesAndNewlines),
              !value.isEmpty else { error.pointee = "请选择要存入私人知识点的文字。"; return }
        let title = String(value.prefix { !$0.isNewline }.prefix(80))
        Task {
            do {
                let store = try await PrivateSyncRuntime.currentLibrary()
                try await store.saveKnowledge(KnowledgePoint(title:title, body:value, origin:"imported"))
                NotificationCenter.default.post(name: .importedStudyNote, object:nil)
                NSApp.activate(ignoringOtherApps:true)
            } catch {
                NSAlert(error:error).runModal()
            }
        }
    }
}
extension Notification.Name {
    static let importedStudyNote = Self("MedCore.importedStudyNote")
}
