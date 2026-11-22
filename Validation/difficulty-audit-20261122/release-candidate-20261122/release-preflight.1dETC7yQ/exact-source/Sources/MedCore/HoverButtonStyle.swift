import AppKit
import SwiftUI

/// Pointer movement updates only the highlight layer, without invalidating the SwiftUI row.
final class HoverHighlightView: NSView {
    private var area: NSTrackingArea?
    private var hovered = false
    var pressed = false
    var enabled = true
    var highContrast = false
    var capsule = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        setAccessibilityElement(false)
    }
    required init?(coder: NSCoder) { nil }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if area == nil {
            let tracker = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
            addTrackingArea(tracker)
            area = tracker
        }
        setHover(window.map { visibleRect.contains(convert($0.mouseLocationOutsideOfEventStream, from: nil)) } ?? false)
    }
    private func setHover(_ value: Bool) {
        guard value != hovered else { return }
        hovered = value
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.opacity = enabled && (value || pressed) ? 1 : 0
        CATransaction.commit()
        CATransaction.flush()
    }
    override func mouseEntered(with event: NSEvent) { setHover(true) }
    override func mouseMoved(with event: NSEvent) { setHover(true) }
    override func mouseExited(with event: NSEvent) { setHover(false) }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); refresh() }
    override func layout() { super.layout(); refresh() }

    func refresh() {
        guard let layer else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.opacity = enabled && (hovered || pressed) ? 1 : 0
        layer.cornerRadius = capsule ? bounds.height / 2 : 5
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer.backgroundColor = NSColor.labelColor.withAlphaComponent(pressed ? 0.17 : 0.11).cgColor
            layer.borderColor = NSColor.labelColor.withAlphaComponent(pressed ? 0.8 : 0.55).cgColor
        }
        layer.borderWidth = highContrast ? 1 : 0
        CATransaction.commit()
    }
}

private struct HoverHighlight: NSViewRepresentable {
    let pressed: Bool
    let capsule: Bool
    func makeNSView(context: Context) -> HoverHighlightView { HoverHighlightView(frame: .zero) }
    func updateNSView(_ view: HoverHighlightView, context: Context) {
        view.enabled = context.environment.isEnabled
        view.highContrast = context.environment.colorSchemeContrast == .increased
        view.pressed = pressed
        view.capsule = capsule
        view.refresh()
    }
}

struct ButtonFeedback: ViewModifier {
    let pressed: Bool
    var capsule = false
    func body(content: Content) -> some View {
        content.overlay {
            HoverHighlight(pressed: pressed, capsule: capsule)
                .allowsHitTesting(false).accessibilityHidden(true)
        }
    }
}

struct HoverButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.modifier(ButtonFeedback(pressed: configuration.isPressed))
    }
}


/// Keep the native action, keyboard shortcuts and pressed appearance for each bezel.
struct PointerButtonStyle<Base: PrimitiveButtonStyle>: PrimitiveButtonStyle {
    let base: Base

    init(_ base: Base) { self.base = base }

    func makeBody(configuration: Configuration) -> some View {
        Button(configuration)
            .buttonStyle(base)
            .modifier(ButtonFeedback(pressed: false))
    }
}
