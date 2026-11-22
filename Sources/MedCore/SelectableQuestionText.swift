import AppKit
import SwiftUI
import MedCoreCore

/// Native text selection, word/paragraph navigation, Services and Copy for a read-only stem.
struct SelectableQuestionText: NSViewRepresentable {
    let source: String
    let query: String
    let context: String
    var glossary: [String:String] = [:]
    var explanation = false

    func makeNSView(context: Context) -> NSTextView {
        let view = NSTextView()
        view.isEditable = false
        view.isSelectable = true
        view.drawsBackground = false
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = 0
        view.textContainer?.widthTracksTextView = true
        view.isHorizontallyResizable = false
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return view
    }

    func updateNSView(_ view: NSTextView, context: Context) {
        let para = NSMutableParagraphStyle()
        para.lineSpacing = 7
        let text = NSMutableAttributedString(string: source, attributes: [
            .font: NSFont.preferredFont(forTextStyle: explanation ? .body : .title2),
            .foregroundColor: NSColor.labelColor, .paragraphStyle: para
        ])
        let string = source as NSString
        for word in Set(MedicalSearch.highlights(query, context: self.context)) where !word.isEmpty {
            var start = 0
            while start < string.length {
                let range = string.range(of: word, options: .caseInsensitive, range: NSRange(location: start, length: string.length-start))
                guard range.location != NSNotFound else { break }
                text.addAttribute(.backgroundColor, value: NSColor.systemYellow.withAlphaComponent(0.35), range: range)
                start = NSMaxRange(range)
            }
        }
        for term in glossary.keys.sorted(by: { $0.count < $1.count }) {
            var remaining = NSRange(location: 0, length: string.length)
            while remaining.length > 0 {
                let hit = string.range(of: term, range: remaining)
                guard hit.location != NSNotFound else { break }
                text.addAttribute(.toolTip, value: glossary[term]!, range: hit)
                text.addAttribute(.underlineStyle, value: NSUnderlineStyle.patternDot.rawValue | NSUnderlineStyle.single.rawValue, range: hit)
                remaining = NSRange(location:NSMaxRange(hit),length:string.length-NSMaxRange(hit))
            }
        }
        if view.textStorage?.isEqual(to: text) != true { view.textStorage?.setAttributedString(text) }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSTextView, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite, width > 0 else { return nil }
        // SwiftUI probes several widths. Measuring must not resize the displayed text container.
        let storage = NSTextStorage(attributedString: nsView.attributedString())
        let layout = NSLayoutManager()
        let container = NSTextContainer(size: NSSize(width: width, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)
        layout.ensureLayout(for: container)
        return CGSize(width: width, height: ceil(layout.usedRect(for: container).height))
    }
}
