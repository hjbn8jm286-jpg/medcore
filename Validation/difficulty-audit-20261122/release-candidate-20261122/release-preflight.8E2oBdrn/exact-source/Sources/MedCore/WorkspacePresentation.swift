import SwiftUI
import AppKit

/// Native hosting boundaries preserve workspace state while excluding inactive pages
/// from AppKit hit testing, first-responder handling and accessibility traversal.
struct WorkspaceVisibility: ViewModifier {
    let active: Bool
    func body(content: Content) -> some View {
        WorkspaceHost(active: active, content: content)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Update the visible page through a stable NSHostingView + ObservableObject.
/// Do not replace `rootView`, and do not wrap the page in AnyView: both force a
/// full tree rebuild and stall the main thread long enough for the wait cursor.
/// Hidden workspaces keep their last concrete tree.
private struct WorkspaceHost<Content: View>: NSViewRepresentable {
    let active: Bool
    @Environment(\.locale) private var locale
    @Environment(\.layoutDirection) private var direction
    let content: Content

    final class Model: ObservableObject {
        var content: Content
        var disabled = true
        var locale = Locale.current
        var direction = LayoutDirection.leftToRight
        var mounted = false
        var updateCount = 0

        init(content: Content) { self.content = content }

        func apply(content: Content?, disabled: Bool, locale: Locale, direction: LayoutDirection, mounted: Bool) {
            var changed = false
            if let content {
                self.content = content
                changed = true
            }
            if self.disabled != disabled { self.disabled = disabled; changed = true }
            if self.locale != locale { self.locale = locale; changed = true }
            if self.direction != direction { self.direction = direction; changed = true }
            if self.mounted != mounted { self.mounted = mounted; changed = true }
            if changed {
                updateCount += 1
                objectWillChange.send()
            }
        }
    }

    final class Coordinator {
        let model: Model
        var applying = false
        init(content: Content) { model = Model(content: content) }
    }

    struct Root: View {
        @ObservedObject var model: Model
        var body: some View {
            if model.mounted {
                model.content
                    .buttonStyle(PointerButtonStyle(.automatic))
                    .disabled(model.disabled)
                    .environment(\.locale, model.locale)
                    .environment(\.layoutDirection, model.direction)
            }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(content: content) }

    func makeNSView(context: Context) -> NSHostingView<Root> {
        let model = context.coordinator.model
        if active {
            model.content = content
            model.disabled = false
            model.locale = locale
            model.direction = direction
            model.mounted = true
        }
        let view = NSHostingView(rootView: Root(model: model))
        view.sizingOptions = []
        view.isHidden = !active
        view.setAccessibilityHidden(!active)
        return view
    }

    func updateNSView(_ view: NSHostingView<Root>, context: Context) {
        if context.coordinator.applying { return }
        context.coordinator.applying = true
        defer { context.coordinator.applying = false }
        if active {
            context.coordinator.model.apply(
                content: content,
                disabled: false,
                locale: locale,
                direction: direction,
                mounted: true
            )
        } else if context.coordinator.model.mounted {
            context.coordinator.model.apply(
                content: nil,
                disabled: true,
                locale: context.coordinator.model.locale,
                direction: context.coordinator.model.direction,
                mounted: true
            )
        }
        view.isHidden = !active
        view.setAccessibilityHidden(!active)
        if !active, let responder = view.window?.firstResponder as? NSView, responder.isDescendant(of: view) {
            view.window?.makeFirstResponder(nil)
        }
    }
}

@MainActor
func checkWorkspaceResponsiveness() async throws {
    struct Failure: Error { let message: String }
    func require(_ value: Bool, _ message: String) throws { if !value { throw Failure(message: message) } }

    try checkStudyPanePolicy()

    struct Probe: View {
        let tick: Int
        var body: some View {
            HStack(spacing: 0) {
                List(0..<26, id: \.self) { index in
                    HStack {
                        Text("脏腑经络先后病脉证 · \(index)")
                        Spacer()
                        Image(systemName: "chevron.forward")
                    }.padding(.vertical, 3)
                }.frame(width: 280)
                VStack(alignment: .leading, spacing: 8) {
                    Text("章节目录")
                    Text("tick \(tick)").foregroundStyle(.secondary)
                    Spacer()
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(width: 720, height: 560)
            .modifier(WorkspaceVisibility(active: true))
        }
    }

    let host = NSHostingView(rootView: Probe(tick: 0))
    host.sizingOptions = []
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 720, height: 560), styleMask: [.titled], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = host
    defer { window.contentView = nil; window.close() }
    host.needsLayout = true
    host.layoutSubtreeIfNeeded()

    // Warm up once so font/cache work is not billed to click updates.
    host.rootView = Probe(tick: -1)
    host.needsLayout = true
    host.layoutSubtreeIfNeeded()
    try await Task.sleep(for: .milliseconds(30))

    var durations: [Double] = []
    for tick in 1...20 {
        let started = CFAbsoluteTimeGetCurrent()
        host.rootView = Probe(tick: tick)
        host.needsLayout = true
        host.layoutSubtreeIfNeeded()
        durations.append(CFAbsoluteTimeGetCurrent() - started)
    }
    let maxDuration = durations.max() ?? 1
    let median = durations.sorted()[durations.count / 2]
    try require(maxDuration < 0.30, "workspace update hitch \(maxDuration)s (median \(median)s)")
    try require(median < 0.08, "workspace update median \(median)s is still too slow")
    // A feedback loop would explode the hosting tree; keep descendant count bounded.
    func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap { descendants($0) } }
    let count = descendants(host).count
    try require(count < 400, "workspace host tree grew to \(count) views after repeated updates")
    print(String(format: "Workspace responsiveness: 20 catalog-style updates, median %.1f ms, max %.1f ms, views %d", median * 1000, maxDuration * 1000, count))
}

// Settings windows can receive a system-generated title after the SwiftUI scene opens.
struct LocalizedWindowTitle: NSViewRepresentable {
    let title: String
    final class TitleView: NSView {
        var title = "" { didSet { apply() } }
        private var observation: NSKeyValueObservation?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            observation = window?.observe(\.title, options: [.new]) { [weak self] _, _ in
                DispatchQueue.main.async { self?.apply() }
            }
            apply()
        }
        func apply() {
            guard !title.isEmpty, let window else { return }
            if window.title != title { window.title = title }
            window.titleVisibility = .hidden
        }
    }
    func makeNSView(context: Context) -> TitleView { TitleView() }
    func updateNSView(_ view: TitleView, context: Context) { view.title = title }
}
