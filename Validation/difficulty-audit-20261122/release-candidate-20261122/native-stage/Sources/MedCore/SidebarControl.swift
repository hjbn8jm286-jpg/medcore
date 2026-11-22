import AppKit
import SwiftUI

/// The same control receives the window-activation click and the navigation action.
final class SidebarNativeButton: NSButton {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    // SwiftUI draws the shared sidebar label. AppKit owns first-click activation
    // and the accessibility action over the same full-width hit area.
    private var hoverArea: NSTrackingArea?
    private let feedbackLayer = CALayer()
    var increasedContrast = false { didSet { if oldValue != increasedContrast { updateFeedback() } } }
    private var hovered = false {
        didSet {
            if oldValue != hovered {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                feedbackLayer.opacity = isEnabled && (isHighlighted || hovered) ? 1 : 0
                CATransaction.commit()
                CATransaction.flush()
            }
        }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.addSublayer(feedbackLayer)
        updateFeedback()
    }
    required init?(coder: NSCoder) { nil }
    override func layout() { super.layout(); updateFeedback() }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); updateFeedback() }
    override var isEnabled: Bool { didSet { updateFeedback() } }
    override func highlight(_ flag: Bool) { super.highlight(flag); updateFeedback() }

    private func updateFeedback() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        feedbackLayer.frame = bounds.insetBy(dx: 0.5, dy: 0.5)
        feedbackLayer.cornerRadius = 5
        feedbackLayer.borderWidth = increasedContrast ? 1 : 0
        effectiveAppearance.performAsCurrentDrawingAppearance {
            feedbackLayer.backgroundColor = NSColor.labelColor.withAlphaComponent(isHighlighted ? 0.17 : 0.11).cgColor
            feedbackLayer.borderColor = NSColor.labelColor.withAlphaComponent(0.55).cgColor
        }
        feedbackLayer.opacity = isEnabled && (isHighlighted || hovered) ? 1 : 0
        CATransaction.commit()
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if hoverArea == nil {
            let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
            addTrackingArea(area)
            hoverArea = area
        }
        hovered = window.map { visibleRect.contains(convert($0.mouseLocationOutsideOfEventStream, from: nil)) } ?? false
    }
    override func mouseEntered(with event: NSEvent) { hovered = true }
    override func mouseMoved(with event: NSEvent) { hovered = true }
    override func mouseExited(with event: NSEvent) { hovered = false }
    override func draw(_ dirtyRect: NSRect) {
        // The SwiftUI label and the feedback layer provide all visible content.
    }
    override var focusRingMaskBounds: NSRect { bounds }
    override func drawFocusRingMask() {
        NSBezierPath(roundedRect: bounds.insetBy(dx: 2, dy: 2), xRadius: 5, yRadius: 5).fill()
    }
    override var mouseDownCanMoveWindow: Bool { false }
}

struct SidebarControl: NSViewRepresentable {
    let title: String
    var icon: String? = nil
    var selected = false
    let action: () -> Void

    final class Coordinator: NSObject {
        var action: () -> Void
        var previousTitle: String?
        var previousLanguage: String?
        var previousIcon: String?
        var previousSelection: Bool?
        init(_ action: @escaping () -> Void) { self.action = action }
        @objc func activate(_ sender: NSButton) { action() }
    }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: SidebarNativeButton, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? nsView.intrinsicContentSize.width, height: proposal.height ?? 30)
    }
    func makeCoordinator() -> Coordinator { Coordinator(action) }
    func makeNSView(context: Context) -> SidebarNativeButton {
        let button = SidebarNativeButton()
        button.setButtonType(.momentaryPushIn)
        button.isBordered = false
        button.focusRingType = .exterior
        button.alignment = .left
        button.imagePosition = .imageLeading
        button.lineBreakMode = .byTruncatingTail
        button.target = context.coordinator
        button.action = #selector(Coordinator.activate(_:))
        button.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return button
    }
    func updateNSView(_ button: SidebarNativeButton, context: Context) {
        context.coordinator.action = action
        button.increasedContrast = context.environment.colorSchemeContrast == .increased
        if button.isEnabled != context.environment.isEnabled { button.isEnabled = context.environment.isEnabled }
        let language = context.environment.locale.identifier
        let coordinator = context.coordinator
        if coordinator.previousTitle != title || coordinator.previousLanguage != language {
            let localized = Bundle.main.path(forResource: language, ofType: "lproj").flatMap(Bundle.init(path:))
            button.title = localized?.localizedString(forKey:title,value:CatalogLanguage.title(title,language),table:nil) ?? CatalogLanguage.title(title,language)
            button.toolTip = button.title
            button.setAccessibilityLabel(button.title)
            coordinator.previousTitle = title
            coordinator.previousLanguage = language
        }
        if coordinator.previousSelection != selected {
            button.font = .systemFont(ofSize:NSFont.preferredFont(forTextStyle:.body).pointSize,weight:selected ? .semibold : .regular)
            button.state = selected ? .on : .off
            button.contentTintColor = selected ? .controlAccentColor : .labelColor
            coordinator.previousSelection = selected
        }
        if coordinator.previousIcon != icon {
            button.image = icon.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }
            coordinator.previousIcon = icon
        }
    }
}


struct SidebarRowLabel: View {
    let title: String
    let icon: String?
    var accessory: String? = nil
    var selected = false

    var body: some View {
        HStack(spacing: 8) {
            if let icon {
                Image(systemName: icon).frame(width: 18).accessibilityHidden(true)
            }
            Text(verbatim: title).lineLimit(2).multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            if let accessory {
                Image(systemName: accessory).font(.caption2).foregroundStyle(.secondary).accessibilityHidden(true)
            }
        }
        .font(.body.weight(selected ? .semibold : .regular))
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
        .contentShape(Rectangle())
    }
}

struct SidebarDisclosureStyle: DisclosureGroupStyle {
    func makeBody(configuration: Configuration) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Button { configuration.isExpanded.toggle() } label: {
                configuration.label
                    .padding(.trailing, 18)
                    .overlay(alignment: .trailing) {
                        Image(systemName: configuration.isExpanded ? "chevron.down" : "chevron.forward")
                            .font(.caption2).foregroundStyle(.secondary).padding(.trailing, 8)
                    }
                    .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
                    .contentShape(Rectangle())
            }.buttonStyle(HoverButtonStyle())
            if configuration.isExpanded {
                VStack(alignment: .leading, spacing: 2) { configuration.content }.padding(.leading, 26)
            }
        }
    }
}
