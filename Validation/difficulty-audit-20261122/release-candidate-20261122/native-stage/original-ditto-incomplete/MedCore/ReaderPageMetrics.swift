import AppKit
import CryptoKit

/// Deterministic page geometry. Rendering must use these same block heights/fonts,
/// padding and spacing, and NSTextContainer.widthTracksTextView = false.
@MainActor
enum ReaderPageMetrics {
    static let outerPadding: CGFloat = 20
    static let blockSpacing: CGFloat = 18
    static let pageSpacing: CGFloat = 28
    static let headerFontSize: CGFloat = 20
    static let captionFontSize: CGFloat = 11
    static let dividerHeight: CGFloat = 1
    struct FigureInput {
        let caption: String
        let ratio: CGFloat
    }
    struct BodyPart {
        let text: String
        let textHeight: CGFloat
        let padding: CGFloat
        var height: CGFloat { textHeight + padding * 2 }
    }
    struct Figure {
        let imageHeight: CGFloat
        let captionHeight: CGFloat
    }
    struct Page {
        let width: CGFloat
        let contentWidth: CGFloat
        let headerHeight: CGFloat
        let bodyParts: [BodyPart]
        let figures: [Figure]
        let totalHeight: CGFloat
    }
    private final class Box { let value: Page; init(_ value: Page) { self.value = value } }
    private static let cache = NSCache<NSString, Box>()

    static func textHeight(_ text: String, width: CGFloat, font: NSFont, lineSpacing: CGFloat, minimum: CGFloat = 0) -> CGFloat {
        let style = NSMutableParagraphStyle(); style.lineSpacing = lineSpacing
        let storage = NSTextStorage(string: text, attributes: [.font: font, .paragraphStyle: style])
        let manager = NSLayoutManager()
        let container = NSTextContainer(containerSize: NSSize(width: max(1, width), height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        container.widthTracksTextView = false
        manager.addTextContainer(container); storage.addLayoutManager(manager)
        manager.ensureLayout(for: container)
        return max(minimum, ceil(manager.usedRect(for: container).height))
    }

    static func measure(page: Int, text: String, width: CGFloat, fontSize: Double,
                        figures: [FigureInput], citationParagraph: String? = nil) -> Page {
        let safeWidth = width.isFinite ? max(1, width) : 1
        let size = fontSize.isFinite ? max(1, fontSize) : 18
        // Entire source plus all geometry forms the key; source edits cannot reuse
        // stale heights. Cache is process-local and never written to preferences.
        var fields = [String(page), String(Double(safeWidth)), String(size), text, citationParagraph ?? ""]
        fields += figures.flatMap { [$0.caption, String(Double($0.ratio))] }
        let encoded = (try? JSONEncoder().encode(fields)) ?? Data()
        let key = SHA256.hash(data: encoded).map { String(format: "%02x", $0) }.joined() as NSString
        if let found = cache.object(forKey: key) { return found.value }
        let inner = max(1, safeWidth - outerPadding * 2)
        let header = textHeight("第\(page)页", width: inner, font: .systemFont(ofSize: headerFontSize, weight: .bold), lineSpacing: 0)
        let chunks = citationParagraph == nil ? [text] : text.components(separatedBy: "\n\n")
        let body = chunks.map { part -> BodyPart in
            let padding: CGFloat = citationParagraph != nil && part == citationParagraph ? 10 : 0
            return BodyPart(text: part, textHeight: textHeight(part, width: max(1, inner-padding*2), font: .systemFont(ofSize: size), lineSpacing: 7, minimum: 30), padding: padding)
        }
        let images = figures.map { input -> Figure in
            let ratio = input.ratio.isFinite && input.ratio > 0 ? input.ratio : 1
            return Figure(imageHeight: inner / ratio,
                          captionHeight: textHeight(input.caption, width: inner, font: .systemFont(ofSize: captionFontSize), lineSpacing: 0))
        }
        // Header + each body paragraph + image/caption pairs + final divider.
        let blockCount = 2 + body.count + images.count * 2
        let total = outerPadding * 2 + header + body.reduce(0) { $0 + $1.height }
            + images.reduce(0) { $0 + $1.imageHeight + $1.captionHeight }
            + dividerHeight + CGFloat(max(0, blockCount-1)) * blockSpacing
        let result = Page(width: safeWidth, contentWidth: inner, headerHeight: header,
                          bodyParts: body, figures: images, totalHeight: total)
        cache.countLimit = 512; cache.totalCostLimit = 16 * 1024 * 1024
        cache.setObject(Box(result), forKey: key, cost: text.utf8.count + 512)
        return result
    }
}

@MainActor
func checkReaderPageMetrics() throws {
    struct Failure: Error { let name: String }
    func require(_ ok: Bool, _ name: String) throws { if !ok { throw Failure(name: name) } }
    let text = (0..<40).map { "合成表格第\($0)行\t列甲\t列乙\n合成正文不包含用户资料。" + String(repeating: " abcdefghijklmnopqrstuvwxyz", count: 5) }.joined(separator: "\n")
    let wide = ReaderPageMetrics.measure(page: 63, text: text, width: 900, fontSize: 18, figures: [])
    let narrow = ReaderPageMetrics.measure(page: 63, text: text, width: 280, fontSize: 18, figures: [])
    try require(narrow.totalHeight > wide.totalHeight, "narrow reflow increases height")
    let native = NSTextView()
    native.textContainerInset = .zero
    native.textContainer?.lineFragmentPadding = 0
    native.textContainer?.widthTracksTextView = false
    let paragraph = NSMutableParagraphStyle(); paragraph.lineSpacing = 7
    native.textStorage?.setAttributedString(NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: 18), .paragraphStyle: paragraph]))
    guard let container = native.textContainer, let manager = native.layoutManager else { throw Failure(name: "TextKit unavailable") }
    container.containerSize = NSSize(width: narrow.contentWidth, height: .greatestFiniteMagnitude)
    manager.ensureLayout(for: container)
    try require(narrow.bodyParts[0].textHeight == max(30,ceil(manager.usedRect(for: container).height)), "actual NSTextView metric matches")
    try require(narrow.bodyParts[0].text == text, "table whitespace preserved")
    let repeatValue = ReaderPageMetrics.measure(page: 63, text: text, width: 280, fontSize: 18, figures: [])
    try require(repeatValue.totalHeight == narrow.totalHeight, "cached deterministic height")
    let figure = ReaderPageMetrics.measure(page: 80, text: text, width: 460, fontSize: 18, figures: [.init(caption: "合成图注", ratio: 2)])
    try require(figure.figures[0].imageHeight == 210, "image exact aspect ratio")
    let split = ReaderPageMetrics.measure(page: 2, text: "合成甲\n\n合成乙", width: 280, fontSize: 18, figures: [], citationParagraph: "合成乙")
    try require(split.bodyParts.count == 2 && split.bodyParts[0].padding == 0 && split.bodyParts[1].padding == 10, "citation split/padding measured")
    let bigger = ReaderPageMetrics.measure(page: 63, text: text, width: 280, fontSize: 24, figures: [])
    try require(bigger.totalHeight > narrow.totalHeight, "font included in cache identity")
    print("Reader page metrics: 7 synthetic checks passed; exact renderer block-height integration still required")
}
