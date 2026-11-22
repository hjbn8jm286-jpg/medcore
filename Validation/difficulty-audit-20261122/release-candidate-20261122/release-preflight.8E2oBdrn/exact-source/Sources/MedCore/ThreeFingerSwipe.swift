import AppKit
import SwiftUI

struct ThreeFingerSwipe: NSViewRepresentable {
    let active: Bool
    let next: () -> Void
    let previous: () -> Void

    final class Marker: NSView {
        var navigate: ((Bool) -> Void)?
        private var monitor: Any?
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stopMonitoring()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .swipe) { [weak self] event in
                guard let self, let window = self.window, window === event.window,
                      window.isKeyWindow, window.attachedSheet == nil, !self.isHiddenOrHasHiddenAncestor,
                      self.bounds.contains(self.convert(event.locationInWindow, from: nil)),
                      abs(event.deltaX) > abs(event.deltaY), let navigate = self.navigate else { return event }
                // AppKit supplies discrete horizontal swipe events after system gesture arbitration.
                navigate(event.deltaX > 0)
                return nil
            }
        }
        func stopMonitoring() {
            if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
        }
    }

    func makeNSView(context: Context) -> Marker { Marker() }
    func updateNSView(_ view: Marker, context: Context) {
        view.navigate = active ? { forward in if forward { next() } else { previous() } } : nil
    }
    static func dismantleNSView(_ view: Marker, coordinator: ()) { view.stopMonitoring() }
}
