import AppKit
import SwiftUI

/// Only the primary Study scene (including its login gate) participates.
@MainActor final class StudyWindowReopen: NSObject {
    static let shared = StudyWindowReopen()

    private final class Entry {
        weak var window: NSWindow?
        var lastUsed: UInt64
        init(window: NSWindow, lastUsed: UInt64) {
            self.window = window
            self.lastUsed = lastUsed
        }
    }

    private var entries: [ObjectIdentifier: Entry] = [:]
    private var order: UInt64 = 0

    override init() {
        super.init()
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(markUsed(_:)), name: NSWindow.didBecomeKeyNotification, object: nil)
        center.addObserver(self, selector: #selector(markUsed(_:)), name: NSWindow.didMiniaturizeNotification, object: nil)
        center.addObserver(self, selector: #selector(remove(_:)), name: NSWindow.willCloseNotification, object: nil)
    }

    func register(_ window: NSWindow) {
        entries = entries.filter { $0.value.window != nil }
        let id = ObjectIdentifier(window)
        guard entries[id] == nil else { return }
        order &+= 1
        entries[id] = Entry(window: window, lastUsed: order)
    }

    @objc private func markUsed(_ notification: Notification) {
        guard let window = notification.object as? NSWindow,
              let entry = entries[ObjectIdentifier(window)] else { return }
        order &+= 1
        entry.lastUsed = order
    }

    @objc private func remove(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        entries.removeValue(forKey: ObjectIdentifier(window))
    }

    /// Return true only when an existing study window was explicitly restored.
    func restoreMinimizedStudyWindow(in application: NSApplication) -> Bool {
        guard application.modalWindow == nil else { return false }
        let studyWindows = entries.values.compactMap { entry in
            entry.window.map { (window: $0, lastUsed: entry.lastUsed) }
        }
        guard !studyWindows.contains(where: { $0.window.isVisible && !$0.window.isMiniaturized }),
              let window = studyWindows.filter({ $0.window.isMiniaturized })
                .max(by: { $0.lastUsed < $1.lastUsed })?.window else { return false }
        window.deminiaturize(nil)
        window.makeKeyAndOrderFront(nil)
        return true
    }
}

/// Runs once a SwiftUI study view belongs to a native window; no title matching or state changes.
struct StudyWindowRegistration: NSViewRepresentable {
    final class View: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window { StudyWindowReopen.shared.register(window) }
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    func makeNSView(context: Context) -> View { View(frame: .zero) }
    func updateNSView(_ nsView: View, context: Context) {}
}
