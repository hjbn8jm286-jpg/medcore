#if DEBUG
import AppKit
import SwiftUI
import MedCoreCore

/// Actual pinned local book and actual reader, mounted only in an invisible window.
/// Logs geometry/counts only, never textbook or private text.
@MainActor
func checkReaderRealLayout(allowBackgroundWindow: Bool = false, language:String = "zh-Hans", compact:Bool = false, translated:Bool = false) async throws {
    struct Failure: Error { let message: String }
    func require(_ value: Bool, _ message: String) throws { if !value { throw Failure(message: message) } }
    let source = LocalTextbookOriginal.file(in: try LocalTextbookOriginal.root())
    let document = try LocalTextbookOriginal.parse(Data(contentsOf: source))
    let suite = "MedCore.ReaderRealLayout." + UUID().uuidString
    guard let defaults = UserDefaults(suiteName: suite) else { throw Failure(message: "isolated defaults unavailable") }
    defaults.set(false, forKey: RubricReview.enabledKey)
    defaults.set(language, forKey: StudyLanguage.preference)
    defer { defaults.removePersistentDomain(forName: suite) }
    var observed: Int?
    var viewport = CGSize.zero
    var maxMountedTextViews = 0
    func content(_ page: Int, info: CGFloat = 40, zoom: Double = 1) -> some View {
        var reader = TextbookOriginalView(editionID: LocalTextbookOriginal.edition, initialPage: 2, showsClose: false)
        reader.readerDefaults = defaults
        reader.navigationRequest = page
        reader.translationRequest = translated
        reader.onPageObservation = { observed = $0 }
        reader.infoHeightRequest = info
        reader.zoomRequest = zoom
        reader.onViewportObservation = { viewport = $0 }
        return reader.defaultAppStorage(defaults).environment(\.locale,Locale(identifier:language)).environment(\.layoutDirection,language == "ar" ? .rightToLeft:.leftToRight)
    }
    func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap { descendants($0) } }
    let host = NSHostingView(rootView: content(2))
    host.sizingOptions = []
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 1000), styleMask: [.titled,.resizable], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false; window.contentView = host
    defer { window.contentView = nil; window.close() }
    if allowBackgroundWindow { window.orderBack(nil) }
    var samples = 0
    for target in (compact ? [2] : [2, 63, 80]) {
        guard let original = document.pages[target], !original.isEmpty else { throw Failure(message: "requested real page missing") }
        let exact = translated ? (original.applyingTransform(StringTransform("Hans-Hant"),reverse:false) ?? original):original
        // Reassign the same root type, never .id or a fresh NSHostingView.
        host.rootView = content(target)
        for width: CGFloat in (compact ? [460,280] : [900, 460, 280, 460]) {
            window.setContentSize(NSSize(width: width, height: 1000))
            host.needsLayout = true; host.layoutSubtreeIfNeeded()
            let deadline = Date().addingTimeInterval(2)
            var stable = 0
            var body: NSTextView?
            while Date() < deadline {
                try await Task.sleep(for: .milliseconds(100))
                host.layoutSubtreeIfNeeded()
                body = descendants(host).compactMap { $0 as? NSTextView }.first { $0.string == exact }
                if observed == target && body != nil { stable += 1 } else { stable = 0 }
                if stable >= 3 { break }
            }
            if stable < 3 || observed != target {
                let all = descendants(host)
                let texts = all.compactMap { $0 as? NSTextView }
                let scrolls = all.compactMap { $0 as? NSScrollView }
                print("Reader layout diagnostic: page=\(target) width=\(width) observed=\(observed.map(String.init) ?? "nil") visible=\(window.isVisible) viewCount=\(all.count) textLengths=\(texts.prefix(8).map { $0.string.count }) scrollFrames=\(scrolls.prefix(3).map { NSStringFromRect($0.frame) }) host=\(NSStringFromRect(host.frame))")
                for view in all.prefix(16) { print("Reader hierarchy: \(String(describing: type(of: view))) frame=\(NSStringFromRect(view.frame))") }
            }
            if stable < 3 || observed != target {
                for tv in descendants(host).compactMap({$0 as? NSTextView}) {
                    if let clip=tv.enclosingScrollView?.contentView {
                        print("READER_TEXT_GEOMETRY",document.pages.filter{$0.value==tv.string}.map{$0.key},tv.string.count,"clip",clip.bounds,"relative",tv.convert(tv.bounds,to:clip).offsetBy(dx:-clip.bounds.minX,dy:-clip.bounds.minY))
                    }
                }
            }
            try require(stable >= 3 && observed == target, "page \(target) did not retain real mounted content at width \(width)")
            guard let body, let scroll = body.enclosingScrollView else { throw Failure(message: "real body/scroll unavailable") }
            let clip = scroll.contentView
            let rect = body.convert(body.bounds, to: clip)
            maxMountedTextViews = max(maxMountedTextViews, descendants(host).compactMap { $0 as? NSTextView }.count)
            try require(rect.minY - clip.bounds.minY >= -1 && rect.minY - clip.bounds.minY < 150, "requested page not at actual viewport top")
            try require(abs(clip.bounds.origin.x) <= 1, "horizontal origin not left at 100 percent, page \(target), width \(width)")
            try require(body.bounds.width > 0 && body.bounds.width <= clip.bounds.width + 1, "body wider than viewport, page \(target), width \(width)")
            try require(rect.minX >= clip.bounds.minX - 1 && rect.maxX <= clip.bounds.maxX + 1, "body edges clipped horizontally, page \(target), width \(width)")
            try require(body.string == exact, "real page/table text was stripped")
            try require((allowBackgroundWindow ? !window.isKeyWindow : !window.isVisible) && abs(host.bounds.width - width) < 1, "hidden host resize failed")
            samples += 1
        }
    }
    if compact { print("Localized actual reader: \(language), \(samples) narrow samples passed; source unchanged; translated=\(translated)"); return }
    guard let exact = document.pages[80] else { throw Failure(message: "page 80 unavailable") }
    func settled(_ condition: @MainActor (NSTextView, NSClipView) -> Bool) async throws -> (NSTextView, NSClipView) {
        let deadline = Date().addingTimeInterval(3)
        var stable = 0
        while Date() < deadline {
            try await Task.sleep(for: .milliseconds(100))
            host.layoutSubtreeIfNeeded()
            if let body = descendants(host).compactMap({ $0 as? NSTextView }).first(where: { $0.string == exact }),
               let clip = body.enclosingScrollView?.contentView {
                maxMountedTextViews = max(maxMountedTextViews, descendants(host).compactMap { $0 as? NSTextView }.count)
                let relativeY = body.convert(body.bounds, to: clip).minY - clip.bounds.minY
                if observed == 80 && relativeY >= -1 && relativeY < 150 && condition(body, clip) { stable += 1 } else { stable = 0 }
                if stable >= 3 { return (body, clip) }
            }
        }
        throw Failure(message: "info/zoom actual viewport did not settle on page 80")
    }
    host.rootView = content(80, info: 40)
    let (selectedBody, baselineClip) = try await settled { _, clip in clip.bounds.width > 0 }
    let baselineHeight = baselineClip.bounds.height
    let selection = NSRange(location: 0, length: min(3, (selectedBody.string as NSString).length))
    selectedBody.setSelectedRange(selection)
    host.rootView = content(80, info: 0)
    let (_, expandedClip) = try await settled { _, clip in abs(clip.bounds.height - baselineHeight - 40) <= 2 }
    try require(abs(viewport.height - expandedClip.bounds.height) <= 2, "viewport hook agrees with actual clip")
    host.rootView = content(80, info: 80)
    let (retainedBody, _) = try await settled { _, clip in abs(clip.bounds.height - baselineHeight + 40) <= 2 }
    try require(retainedBody.selectedRange() == selection, "selection retained during info divider resize")
    host.rootView = content(80, info: 80, zoom: 1.5)
    let (zoomedBody, zoomedClip) = try await settled { body, clip in body.bounds.width > clip.bounds.width + 20 }
    try require(zoomedBody.string == exact, "zoom retains exact source text")
    zoomedClip.scroll(to: CGPoint(x: 60, y: zoomedClip.bounds.minY))
    zoomedClip.enclosingScrollView?.reflectScrolledClipView(zoomedClip)
    try require(zoomedClip.bounds.minX > 1, "synthetic horizontal scroll took effect")
    host.rootView = content(80, info: 80, zoom: 1)
    _ = try await settled { body, clip in abs(clip.bounds.minX) <= 1 && body.bounds.width <= clip.bounds.width + 1 }
    try require(allowBackgroundWindow ? !window.isKeyWindow : !window.isVisible, "test must not activate window")
    print("Reader additional checks: info40/0/80 actual height, page/selection retained, zoom150/100 left reset passed; peak mounted NSTextViews=\(maxMountedTextViews) (not FPS)")
    print("Actual reader layout: \(samples) page/width samples passed; pages 2/63/80 exact text retained, left origin, backgroundPreview=\(allowBackgroundWindow), isolated preferences")
}
#endif
