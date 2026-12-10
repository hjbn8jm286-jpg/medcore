import AppKit
import SwiftUI

/// One hosting view, moved between containers. Callers must keep this representable
/// alive for the session and explicitly inject any required SwiftUI environment.
@MainActor
struct DetachablePane<Content: View>: NSViewRepresentable {
    let title: String
    let language: String
    let content: Content
    let onDetachedChange: (Bool) -> Void

    init(title: String, language: String = "zh-Hans", onDetachedChange: @escaping (Bool) -> Void = { _ in }, @ViewBuilder content: () -> Content) {
        self.title = title
        self.language = language
        self.content = content()
        self.onDetachedChange = onDetachedChange
    }

    func makeCoordinator() -> Coordinator { Coordinator(title: title, language: language, content: content, onDetachedChange: onDetachedChange) }
    func makeNSView(context: Context) -> NSView {
        context.coordinator.embedded
    }
    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.onDetachedChange = onDetachedChange
        context.coordinator.title = title
        context.coordinator.language = language
        context.coordinator.apply(content)
        context.coordinator.refreshTitle()
    }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSView, context: Context) -> CGSize? {
        // This AppKit viewport is not an intrinsic-size content view. Its SwiftUI
        // parent supplies the available space; hosted minimum widths must not win.
        guard let width = proposal.width, let height = proposal.height,
              width.isFinite, height.isFinite else { return nil }
        return CGSize(width: max(0, width), height: max(0, height))
    }
    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.dispose()
    }

    final class Model: ObservableObject {
        var content: AnyView
        init(_ content: AnyView) { self.content = content }
        func apply(_ content: AnyView) {
            self.content = content
            objectWillChange.send()
        }
    }

    struct PaneRoot: View {
        @ObservedObject var model: Model
        var body: some View { model.content.buttonStyle(PointerButtonStyle(.automatic)) }
    }

    @MainActor
    final class Coordinator: NSObject, NSWindowDelegate {
        var title: String
        var language: String
        var onDetachedChange: (Bool) -> Void
        let model: Model
        let host: NSHostingView<PaneRoot>
        private var applying = false
        let embedded = NSView(frame: NSRect(x: 0, y: 0, width: 700, height: 600))
        private let embeddedBody = NSView()
        private let placeholder = NSView()
        private let handle = DetachablePaneHandle()
        private let openButton = NSButton(title: "", target: nil, action: nil)
        private let returnButton = NSButton(title: "", target: nil, action: nil)
        private let note = NSTextField(wrappingLabelWithString: "")
        private(set) var detachedWindow: NSWindow?
        private var constraints: [NSLayoutConstraint] = []
        private(set) var disposed = false

        init(title: String, language: String = "zh-Hans", content: Content, onDetachedChange: @escaping (Bool) -> Void = { _ in }) {
            self.title = title
            self.language = language
            self.onDetachedChange = onDetachedChange
            model = Model(AnyView(content))
            host = NSHostingView(rootView: PaneRoot(model: model))
            host.sizingOptions = []
            super.init()
            handle.setContentHuggingPriority(.defaultLow, for: .horizontal)
            handle.setContentCompressionResistancePriority(.init(1), for: .horizontal)
            handle.onDropOutside = { [weak self] point in self?.detach(at: point) }
            openButton.target = self; openButton.action = #selector(openDetached)
            openButton.bezelStyle = .rounded
            openButton.setContentCompressionResistancePriority(.required, for: .horizontal)
            openButton.setContentHuggingPriority(.required, for: .horizontal)
            returnButton.target = self; returnButton.action = #selector(returnEmbedded)
            returnButton.bezelStyle = .rounded
            let toolbar = NSStackView(views: [handle, openButton])
            toolbar.orientation = .horizontal
            toolbar.spacing = 10
            for view in [toolbar, embeddedBody, placeholder] {
                view.translatesAutoresizingMaskIntoConstraints = false
                embedded.addSubview(view)
            }
            let buttons = NSStackView(views: [note, returnButton])
            buttons.orientation = .vertical; buttons.spacing = 14
            buttons.translatesAutoresizingMaskIntoConstraints = false
            placeholder.addSubview(buttons)
            NSLayoutConstraint.activate([
                toolbar.topAnchor.constraint(equalTo: embedded.topAnchor, constant: 6),
                toolbar.leadingAnchor.constraint(equalTo: embedded.leadingAnchor, constant: 8),
                toolbar.trailingAnchor.constraint(equalTo: embedded.trailingAnchor, constant: -8),
                toolbar.heightAnchor.constraint(equalToConstant: 30),
                embeddedBody.topAnchor.constraint(equalTo: toolbar.bottomAnchor, constant: 6),
                embeddedBody.leadingAnchor.constraint(equalTo: embedded.leadingAnchor),
                embeddedBody.trailingAnchor.constraint(equalTo: embedded.trailingAnchor),
                embeddedBody.bottomAnchor.constraint(equalTo: embedded.bottomAnchor),
                placeholder.topAnchor.constraint(equalTo: embeddedBody.topAnchor),
                placeholder.leadingAnchor.constraint(equalTo: embeddedBody.leadingAnchor),
                placeholder.trailingAnchor.constraint(equalTo: embeddedBody.trailingAnchor),
                placeholder.bottomAnchor.constraint(equalTo: embeddedBody.bottomAnchor),
                handle.widthAnchor.constraint(greaterThanOrEqualToConstant: 0),
                buttons.leadingAnchor.constraint(greaterThanOrEqualTo: placeholder.leadingAnchor, constant: 8),
                buttons.trailingAnchor.constraint(lessThanOrEqualTo: placeholder.trailingAnchor, constant: -8),
                buttons.centerXAnchor.constraint(equalTo: placeholder.centerXAnchor),
                buttons.centerYAnchor.constraint(equalTo: placeholder.centerYAnchor)
            ])
            placeholder.isHidden = true
            moveHost(to: embeddedBody)
            refreshTitle()
        }

        func refreshTitle() {
            let drag = InterfaceLanguage.text("拖到窗口外", language)
            handle.label = title + " · " + drag
            detachedWindow?.title = title
            openButton.title = InterfaceLanguage.text(detachedWindow == nil ? "在独立窗口打开" : "显示独立窗口", language)
            openButton.setAccessibilityLabel(openButton.title + ": " + title)
            returnButton.title = InterfaceLanguage.text("移回此处", language)
            note.stringValue = InterfaceLanguage.text("内容已在独立窗口打开，关闭独立窗口即可移回。", language)
        }

        func apply(_ content: Content) {
            if applying { return }
            applying = true
            defer { applying = false }
            model.apply(AnyView(content))
        }

        private func moveHost(to destination: NSView) {
            NSLayoutConstraint.deactivate(constraints)
            host.removeFromSuperview()
            host.translatesAutoresizingMaskIntoConstraints = false
            destination.addSubview(host)
            constraints = [host.topAnchor.constraint(equalTo: destination.topAnchor),
                           host.bottomAnchor.constraint(equalTo: destination.bottomAnchor),
                           host.leadingAnchor.constraint(equalTo: destination.leadingAnchor),
                           host.trailingAnchor.constraint(equalTo: destination.trailingAnchor)]
            NSLayoutConstraint.activate(constraints)
        }

        @objc private func openDetached() { detach() }
        @objc private func returnEmbedded() { reattach() }

        // `show` exists solely for isolated, never-visible regression checks.
        func detach(at screenPoint: NSPoint? = nil, show: Bool = true) {
            guard !disposed else { return }
            if let window = detachedWindow {
                if show { window.makeKeyAndOrderFront(nil) }
                return
            }
            let size = NSSize(width: max(640, embedded.bounds.width), height: max(500, embedded.bounds.height))
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable],
                                  backing: .buffered, defer: false)
            window.title = title; window.isReleasedWhenClosed = false
            window.contentMinSize = NSSize(width: 440, height: 320)
            window.delegate = self
            let destination = NSView(frame: NSRect(origin: .zero, size: size))
            window.contentView = destination
            detachedWindow = window
            moveHost(to: destination)
            embeddedBody.isHidden = true; placeholder.isHidden = false
            refreshTitle()
            notifyDetachedChange(true)
            if let point = screenPoint {
                window.setFrameTopLeftPoint(point)
            } else if let originWindow = embedded.window {
                window.setFrameTopLeftPoint(NSPoint(x: originWindow.frame.minX + 40, y: originWindow.frame.maxY - 40))
            } else { window.center() }
            if show { window.makeKeyAndOrderFront(nil) }
        }

        func reattach() {
            guard !disposed, let window = detachedWindow else { return }
            window.delegate = nil
            moveHost(to: embeddedBody)
            detachedWindow = nil
            embeddedBody.isHidden = false; placeholder.isHidden = true
            refreshTitle()
            window.orderOut(nil); window.close()
            notifyDetachedChange(false)
        }
        func windowShouldClose(_ sender: NSWindow) -> Bool {
            guard sender === detachedWindow else { return true }
            reattach()
            return false // reattach already closed the now-empty window without a delegate
        }
        private func notifyDetachedChange(_ detached: Bool) {
            // Queue outside representable updates; each actual transition is delivered
            // in order, with the callback belonging to the same session transition.
            let callback = onDetachedChange
            DispatchQueue.main.async { callback(detached) }
        }
        func dispose() {
            guard !disposed else { return }
            reattach()
            disposed = true
            handle.onDropOutside = nil
            NSLayoutConstraint.deactivate(constraints); constraints = []
            host.removeFromSuperview()
        }
        func checkEmbeddedWidth(_ width: CGFloat) -> Bool {
            embedded.setFrameSize(NSSize(width: width, height: 600))
            embedded.needsLayout = true
            embedded.layoutSubtreeIfNeeded()
            let buttonRect = openButton.convert(openButton.bounds, to: embedded)
            return abs(host.frame.width - embeddedBody.bounds.width) < 0.5
                && abs(host.frame.minX) < 0.5 && abs(host.frame.maxX - width) < 0.5
                && buttonRect.minX >= 0 && buttonRect.maxX <= width + 0.5
                && openButton.bounds.width + 0.5 >= openButton.intrinsicContentSize.width
        }
        var isEmbeddedOwner: Bool { host.superview === embeddedBody && detachedWindow == nil }
    }
}

/// Dedicated drag area. No global monitor, drag of body text, or simulated OS input.
@MainActor
private final class DetachablePaneHandle: NSView {
    var label = "" { didSet { needsDisplay = true; setAccessibilityLabel(label) } }
    var onDropOutside: ((NSPoint) -> Void)?
    private var start: NSPoint?
    private var sourceFrame: NSRect?
    override var intrinsicContentSize: NSSize { NSSize(width: 260, height: 28) }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
    override func draw(_ dirtyRect: NSRect) {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail
        let attributes: [NSAttributedString.Key: Any] = [.paragraphStyle: paragraph, .font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.secondaryLabelColor]
        ("⠿  \(label)" as NSString).draw(in: bounds.insetBy(dx: 5, dy: 5), withAttributes: attributes)
    }
    override func mouseDown(with event: NSEvent) {
        guard let window else { return }
        start = window.convertPoint(toScreen: event.locationInWindow)
        sourceFrame = window.frame
    }
    override func mouseDragged(with event: NSEvent) { /* retain original window until drop */ }
    override func mouseUp(with event: NSEvent) {
        defer { start = nil; sourceFrame = nil }
        guard let start, let sourceFrame, let window else { return }
        let end = window.convertPoint(toScreen: event.locationInWindow)
        if Self.shouldDetach(start: start, end: end, sourceFrame: sourceFrame) { onDropOutside?(end) }
    }
    static func shouldDetach(start: NSPoint, end: NSPoint, sourceFrame: NSRect) -> Bool {
        hypot(end.x - start.x, end.y - start.y) >= 12 && !sourceFrame.insetBy(dx: -8, dy: -8).contains(end)
    }
}

/// Synthetic AppKit objects only: no Store, files, network, visible windows or app launch.
@MainActor
func checkDetachablePane() throws {
    struct Failure: Error { let message: String }
    func require(_ value: Bool, _ message: String) throws { if !value { throw Failure(message: message) } }
    let coordinator = DetachablePane<Text>.Coordinator(title: "隔离测试", content: Text("fixture"))
    let identity = ObjectIdentifier(coordinator.host)
    try require(coordinator.isEmbeddedOwner, "initial owner")
    for width: CGFloat in [240, 460, 900] {
        try require(coordinator.checkEmbeddedWidth(width), "host edges and open button fit width \(width)")
    }
    coordinator.detach(show: false)
    guard let first = coordinator.detachedWindow else { throw Failure(message: "missing detached window") }
    try require(!first.isVisible && coordinator.host.window === first, "single detached owner, hidden")
    coordinator.detach(show: false)
    try require(coordinator.detachedWindow === first, "repeat does not duplicate")
    _ = coordinator.windowShouldClose(first)
    try require(coordinator.isEmbeddedOwner && ObjectIdentifier(coordinator.host) == identity, "close returns same host")
    coordinator.detach(show: false); coordinator.reattach()
    try require(coordinator.isEmbeddedOwner && ObjectIdentifier(coordinator.host) == identity, "second round same host")
    let frame = NSRect(x: 0, y: 0, width: 500, height: 500)
    try require(!DetachablePaneHandle.shouldDetach(start: .init(x: 100, y: 100), end: .init(x: 200, y: 200), sourceFrame: frame), "inside no detach")
    try require(!DetachablePaneHandle.shouldDetach(start: .init(x: 498, y: 100), end: .init(x: 503, y: 100), sourceFrame: frame), "jitter no detach")
    try require(DetachablePaneHandle.shouldDetach(start: .init(x: 100, y: 100), end: .init(x: 530, y: 100), sourceFrame: frame), "outside detaches")
    coordinator.detach(show: false); coordinator.dispose(); coordinator.dispose()
    try require(coordinator.detachedWindow == nil && coordinator.host.superview == nil, "dispose no orphan")
    coordinator.detach(show: false)
    try require(coordinator.detachedWindow == nil, "disposed cannot reopen")
    print("DetachablePane isolated checks: 13 passed (responsive edges/button, hosting identity/ownership/drag gates; no visible UI)")
}
