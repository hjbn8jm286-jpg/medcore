import SwiftUI
import Combine
import AVFoundation
import AppKit
import UniformTypeIdentifiers
import CryptoKit
import MedCoreCore

struct TextbookOriginalPages: Sendable {
    let pages: [Int: String]
    let lastPage: Int
    init(text: String) throws {
        let regex = try NSRegularExpression(pattern: #"^第([0-9]+)页(?:〔[^〕]*〕)?$"#)
        var result: [Int: String] = [:]
        var current: Int?
        var lines: [String] = []
        func finish() { if let current { result[current] = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines) } }
        for raw in text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n").components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if let match = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
               let range = Range(match.range(at: 1), in: line), let number = Int(line[range]) {
                guard (1...5000).contains(number), result[number] == nil, current != number,
                      current.map({ number > $0 }) ?? true else { throw OriginalTextError.invalid("页码重复、倒序或超出范围。") }
                finish(); current = number; lines = []
            } else if current != nil { lines.append(raw) }
        }
        finish()
        guard !result.isEmpty, result.values.contains(where: { !$0.isEmpty }) else { throw OriginalTextError.invalid("未找到独立的‘第N页’页码与正文，未保存。") }
        pages = result; lastPage = result.keys.max()!
    }
}
enum OriginalTextError: LocalizedError {
    case invalid(String)
    var errorDescription: String? { if case .invalid(let value) = self { return value }; return nil }
}
enum LocalTextbookOriginal {
    static let edition = "9787524700302"
    static let expectedSHA = "c6fd9007f98277b36edf8ade9e730dd26201e0181e4cf5e10999371ba91f32fd"
    static let previousReadingSHA = "381290f4ca17c6a109a4ef11e1d5525c77bb344cdb9d12e76191c836cc18a6cd"
    static let intermediateReadingSHA = "6db6e8871db8e5bc315fa1e2c51aa03fa0ddc0724cd33ee5e79c25e3be7b0f5c"
    static let cleanReadingSHA = "43986f773e936f96e1f66b93b7ddef68345c6b8ac585207342e99bed07bd255c"
    static func acceptedPages(hash: String) -> ClosedRange<Int>? { (hash == cleanReadingSHA || hash == previousReadingSHA || hash == intermediateReadingSHA) ? 1...244 : hash == expectedSHA ? 4...244 : nil }
    static func root() throws -> URL {
        try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: false).appendingPathComponent("MedCoreTextbookOriginals", isDirectory: true)
    }
    static func versionFile(in root: URL, latest: Bool) -> URL { root.appendingPathComponent(edition + (latest ? "-clean-reading-final" : "")).appendingPathExtension("txt") }
    static func file(in root: URL) -> URL {
        let latest = versionFile(in: root, latest: true)
        if FileManager.default.fileExists(atPath: latest.path) { return latest }
        let intermediate = root.appendingPathComponent(edition + "-clean-reading-updated.txt")
        if FileManager.default.fileExists(atPath: intermediate.path) { return intermediate }
        let previous = root.appendingPathComponent(edition + "-clean-reading.txt")
        return FileManager.default.fileExists(atPath: previous.path) ? previous : versionFile(in: root, latest: false)
    }
    static func parse(_ data: Data) throws -> TextbookOriginalPages {
        guard data.count <= 10_000_000, let text = String(data: data, encoding: .utf8) else { throw OriginalTextError.invalid("只支持 10 MB 内的 UTF-8 清理文本。") }
        return try TextbookOriginalPages(text: text)
    }
    static func save(_ data: Data, in root: URL) throws -> TextbookOriginalPages {
        // This import is deliberately pinned to the owner's reviewed cleaned edition,
        // not a generic route that silently attaches a different textbook.
        let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        guard let pageRange = acceptedPages(hash: hash) else { throw OriginalTextError.invalid("请选择已确认的第1–244页正文净读版或旧第4–244页清理版 TXT；文件内容/编码须保持原样。") }
        let parsed = try parse(data)
        guard parsed.lastPage == 244, Set(parsed.pages.keys) == Set(pageRange) else { throw OriginalTextError.invalid("页码与已确认版本不一致，未保存。") }
        // Each allowlisted edition revision has its own sidecar. Never overwrite
        // the legacy file when installing the newer clean-reading text.
        let target = hash == intermediateReadingSHA ? root.appendingPathComponent(edition + "-clean-reading-updated.txt") : hash == previousReadingSHA ? root.appendingPathComponent(edition + "-clean-reading.txt") : versionFile(in: root, latest: hash == cleanReadingSHA)
        if FileManager.default.fileExists(atPath: target.path) {
            guard try Data(contentsOf: target) == data else { throw OriginalTextError.invalid("此教材已有不同原文，已保留旧文件，未覆盖。") }
            return parsed
        }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        var directory = root; var values = URLResourceValues(); values.isExcludedFromBackup = true
        try directory.setResourceValues(values)
        try installNew(data, at: target)
        var saved = target; try saved.setResourceValues(values)
        return parsed
    }
    static func installNew(_ data: Data, at target: URL) throws {
        // Stage fully, then link into place only if the destination does not exist.
        let staged = target.deletingLastPathComponent().appendingPathComponent(".import-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: staged) }
        try data.write(to: staged, options: .atomic)
        try FileManager.default.linkItem(at: staged, to: target)
    }
}

enum OriginalPageNavigation {
    static func visible(_ frames: [Int: CGRect]) -> Int? {
        frames.filter { $0.value.maxY > 1 }.min { $0.value.minY < $1.value.minY }?.key
    }
    static func destination(_ input: Int, last: Int) -> Int { min(max(1, input), last) }
}
private struct OriginalPageFrames: PreferenceKey {
    static let defaultValue: [Int: CGRect] = [:]
    static func reduce(value: inout [Int: CGRect], nextValue: () -> [Int: CGRect]) { value.merge(nextValue(), uniquingKeysWith: { _, new in new }) }
}
@MainActor private final class OriginalPageSpeech: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    private let synthesizer = AVSpeechSynthesizer()
    @Published var speakingPage: Int?
    @Published var paused = false
    override init() { super.init(); synthesizer.delegate = self }
    func read(_ text: String, page: Int) {
        stop()
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: "zh-CN")
        speakingPage = page; synthesizer.speak(utterance)
    }
    func togglePause() {
        if paused { _ = synthesizer.continueSpeaking(); paused = false }
        else { paused = synthesizer.pauseSpeaking(at: .word) }
    }
    func stop() { synthesizer.stopSpeaking(at: .immediate); speakingPage = nil; paused = false }
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor [weak self] in
            guard let self, !self.synthesizer.isSpeaking else { return }
            self.speakingPage = nil; self.paused = false
        }
    }
}

struct TextbookOriginalView: View {
    @AppStorage(StudyLanguage.preference) private var interfaceLanguage = "zh-Hans"
    private func ui(_ key:String)->String {InterfaceLanguage.text(key,interfaceLanguage)}
    var editionID: String = LocalTextbookOriginal.edition
    var initialPage: Int? = nil
    var showsClose = true
    var onDetachedChange: (Bool) -> Void = { _ in }
    var readerDefaults: UserDefaults = .standard
    var navigationRequest: Int? = nil
    var translationRequest: Bool? = nil
    var onPageObservation: ((Int) -> Void)? = nil
    var infoHeightRequest: CGFloat? = nil
    var zoomRequest: Double? = nil
    var onViewportObservation: ((CGSize) -> Void)? = nil
    var markStore: Store? = nil
    private var activeEdition: String { citation?.edition ?? editionID }
    private var illustrated: Bool { activeEdition == LocalIllustratedTextbook.edition }
    private var defaultLastPage: Int { illustrated ? 194 : 244 }
    @State private var showTranslation=false
    @State private var translatedPages=[Int:String]()
    @State private var translationRevision=UUID()
    @State private var translating=false
    @State private var translationStatus=""
    @State private var translationDiagnostic:String?
    private func displayPage(_ number:Int)->String? {
        if showTranslation,!isReference,let value=translatedPages[number] {return value}
        return document?.pages[number]
    }
    @State private var figures: [LocalIllustratedTextbook.Figure] = []
    var citation: VerifiedTextbookLink? = nil
    var referenceMode = false
    private var isReference: Bool { referenceMode || citation != nil }
    @State private var citationParagraph: String?
    @State private var citationJump = true
    @Environment(\.dismiss) private var dismiss
    @State private var document: TextbookOriginalPages?
    @State private var page = 1
    @State private var jumpToken = UUID()
    @State private var jumpTarget = 1
    @State private var awaitingJump = false
    @State private var readerHeight: CGFloat = 500
    @State private var clipWidth: CGFloat = 0
    @State private var measuredPages: [Int:ReaderPageMetrics.Page] = [:]
    @State private var measuredWidth: CGFloat = 0
    @StateObject private var scrollPosition = ReaderScrollPosition()
    @State private var infoHeight: CGFloat = 40
    @State private var infoDragStart: CGFloat?
    @FocusState private var editingPage: Bool
    @StateObject private var speech = OriginalPageSpeech()
    @StateObject private var originalSelection = OriginalSelection()
    @State private var requestedPage = "1"
    @State private var message = ""
    @State private var aiExcerpt: OriginalAIExcerpt?
    @State private var markDrafts: [TextbookMarkDraft] = []
    @State private var markPanel = false
    @State private var markSaving = false
    @State private var markedDraft: TextbookMarkDraft?
    @State private var markStatus = String()
    @State private var canonicalBookSHA256: String?
    @State private var reviewedPage: ReviewedTextbookTranslationView.Page?
    @State private var reviewedOpen = false
    private var reviewedCurrentPage: ReviewedTextbookTranslationView.Page? {
        guard !isReference, let sha = canonicalBookSHA256 else { return nil }
        return ReviewedTextbookTranslationView.lookup(edition: activeEdition, bookSHA256: sha, page: page, language: interfaceLanguage)
    }
    @State private var importing = false
    @State private var fontSize: Double = 18
    @State private var viewportZoom: Double = 1
    @State private var handTool = false
    @State private var restored = false
    @State private var searchOpen = false
    @State private var searchQuery = ""
    @FocusState private var searchFocused: Bool
    private var searchHits: [OriginalSearchHit] { OriginalReadingTools.search(searchQuery, pages: document?.pages ?? [:]) }
    var body: some View {
        DetachablePane(title: ui("教材原文"), language:interfaceLanguage, onDetachedChange: onDetachedChange) { readerContent }
        .onDisappear { speech.stop(); if restored && !awaitingJump { OriginalReadingTools.save(page:page,font:fontSize,edition:activeEdition,defaults:readerDefaults,preserveExisting:isReference) } }
    }
    private var readerContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            ReaderToolFlow(spacing:6) {
                HStack(spacing: 4) {
                    Button { go(page-1) } label: { Image(systemName:"chevron.left") }
                        .disabled(page<=1).help(ui("上一页")).accessibilityLabel(ui("上一页"))
                    TextField(ui("页码"),text:$requestedPage).focused($editingPage).frame(width:42)
                        .onSubmit { if let p=InterfaceLanguage.pageNumber(requestedPage){go(p)} }.accessibilityLabel(ui("印刷页码"))
                    Text("/ \(document?.lastPage ?? defaultLastPage)").font(.caption).monospacedDigit()
                    Button { if let p=InterfaceLanguage.pageNumber(requestedPage){go(p)} } label: { Image(systemName:"arrow.right.to.line") }
                        .help(ui("前往")).accessibilityLabel(ui("前往"))
                    Button {go(page+1)} label:{Image(systemName:"chevron.right")}
                        .disabled(page >= (document?.lastPage ?? defaultLastPage)).help(ui("下一页")).accessibilityLabel(ui("下一页"))
                }
                Button { searchOpen=true; searchFocused=true } label: { Image(systemName:"magnifyingglass") }
                    .help(ui("查找正文")).accessibilityLabel(ui("查找正文"))
                    .keyboardShortcut("f",modifiers:.command)
                if let reviewed = reviewedCurrentPage {
                    Button {
                        reviewedPage = reviewed
                        reviewedOpen = true
                    } label: { Image(systemName:"checkmark.seal") }
                        .help(ui("已核译文 · 节选")).accessibilityLabel(ui("已核译文 · 节选"))
                }
                if !isReference {
                    Button(ui(showTranslation ? "显示原文":"显示译文")) {showTranslation.toggle()}
                        .help(ui("机器译文，仅供参考"))
                }
                if markStore != nil {
                    Button { prepareMark() } label: { Image(systemName:"highlighter") }
                        .disabled(showTranslation || document?.pages[page] == nil)
                        .help(ui("标记选文")).accessibilityLabel(ui("标记选文"))
                    Button { prepareSuggestions() } label: { Image(systemName:"sparkle.magnifyingglass") }
                        .disabled(showTranslation || document?.pages[page] == nil)
                        .help(ui("划重点（本机）")).accessibilityLabel(ui("划重点（本机）"))
                }
                Menu(ui("更多")) {
                    Button(ui("从第1页")) {go(1)}
                    Menu {
                        Button(ui("缩小")) {viewportZoom=ReaderViewportMath.zoom(viewportZoom-0.25)}
                        Button(ui("放大")) {viewportZoom=ReaderViewportMath.zoom(viewportZoom+0.25)}
                        Button(ui("还原100%")) {viewportZoom=1}
                    } label: {
                        Text(verbatim:viewportZoom.formatted(.percent.precision(.fractionLength(0)).locale(Locale(identifier:interfaceLanguage))))
                    }
                    Toggle(ui("手形平移"),isOn:$handTool)
                    Menu(ui("字号")) {
                        ForEach([14,16,18,20,22,24,26,28],id:\.self) { value in
                            Button(InterfaceLanguage.format("%lld 磅",interfaceLanguage,value)){fontSize=Double(value)}
                        }
                    }
                    Divider()
                    Button(ui("朗读当前页")) {if let text=displayPage(page){speech.read(text,page:page)}}.disabled(document?.pages[page]?.isEmpty != false)
                    Button(ui(speech.paused ? "继续朗读":"暂停朗读")){speech.togglePause()}.disabled(speech.speakingPage==nil)
                    Button(ui("停止朗读")){speech.stop()}.disabled(speech.speakingPage==nil)
                    Button(ui("询问选文 AI")){askSelectedAI()}.keyboardShortcut("a",modifiers:[.command,.shift])
                    Divider()
                    Button(ui(infoHeight>0 ? "收起教材信息":"展开教材信息")){infoHeight=infoHeight>0 ? 0:80}
                    if !isReference && !illustrated {Button(ui("导入已清理 TXT")){importing=true}}
                    if showsClose && !isReference {Button(ui("关闭")){dismiss()}}
                }.help(ui("朗读、查找⌘F、询问AI⌘⇧A、字体、平移和导入"))
                if showsClose && isReference {Button(ui("返回原题")){dismiss()}}
            }
            if !markStatus.isEmpty {
                Text(verbatim: markStatus).font(.caption).foregroundStyle(.secondary)
            }
            if showTranslation {
                Text(verbatim:translationDiagnostic.map {InterfaceLanguage.format("翻译未完成：%@",interfaceLanguage,$0)} ?? ui(translating ? "正在本机翻译…":translationStatus.isEmpty ? (interfaceLanguage == "zh-Hant" ? "繁简字形转换":interfaceLanguage == "zh-Hans" ? "当前语言显示原文":"机器译文，仅供参考"):translationStatus)).font(.caption).foregroundStyle(.secondary)
            }
            if searchOpen {
                HStack {
                    TextField(ui("查找正文"),text:$searchQuery).focused($searchFocused).textFieldStyle(.roundedBorder)
                    Text("\(searchHits.count)").font(.caption)
                    Button {searchOpen=false;searchQuery=""} label:{Image(systemName:"xmark")}
                        .help(ui("关闭")).accessibilityLabel(ui("关闭"))
                }
                if !searchQuery.isEmpty {
                    ScrollView {LazyVStack(alignment:.leading) {
                        ForEach(searchHits) {hit in Button {go(hit.page)} label:{Text("第\(hit.page)页 · \(hit.snippet)").frame(maxWidth:.infinity,alignment:.leading)}.buttonStyle(HoverButtonStyle())}
                    }}.frame(maxHeight:90)
                }
            }
            ScrollView(.vertical) {
                VStack(alignment:.leading,spacing:4) {
                    Text(illustrated ? "中医基础理论 · 第六版 · 李可建、战丽彬":"人体解剖学 · 第六版 · 邵水金").font(.caption.bold())
                    Text(verbatim:InterfaceLanguage.format("ISBN %@ · 仅本机阅读",interfaceLanguage,activeEdition)).font(.caption).foregroundStyle(.secondary)
                    if let citation {Text(verbatim:InterfaceLanguage.format("第%lld页",interfaceLanguage,citation.page)+" · "+citation.heading).font(.caption)}
                    if let note=citation?.supportNote {Text(note).font(.caption).foregroundStyle(.orange)}
                    if citation?.automaticCandidate==true {Text(verbatim:ui("自动候选，未人工核验，不代表答案正确。")).font(.caption).foregroundStyle(.orange)}
                    if citation?.pageNumberInferred==true {Text(verbatim:ui("页码据对页推定，原文段落已核对。")).font(.caption).foregroundStyle(.orange)}
                    if let reading=speech.speakingPage {Text(verbatim:InterfaceLanguage.format("朗读第%lld页",interfaceLanguage,reading)).font(.caption)}
                    if !message.isEmpty {Text(verbatim:ui(message)).font(.caption).foregroundStyle(.secondary)}
                }.frame(maxWidth:.infinity,alignment:.leading)
            }.frame(height:infoHeight).clipped()
            RoundedRectangle(cornerRadius:2).fill(Color.secondary.opacity(0.25)).frame(height:7)
                .overlay(Image(systemName:"ellipsis").font(.system(size:10)).foregroundStyle(.secondary))
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance:1).onChanged {value in
                    if infoDragStart==nil {infoDragStart=infoHeight}
                    infoHeight=ReaderResponsiveMetrics.infoHeight((infoDragStart ?? infoHeight)+value.translation.height)
                }.onEnded {_ in infoDragStart=nil})
                .onTapGesture(count:2){infoHeight=infoHeight>0 ? 0:80}
                .accessibilityLabel(ui("拖动教材信息分隔线；双击收起或展开"))
                .accessibilityAdjustableAction {direction in
                    switch direction {case .increment:infoHeight=ReaderResponsiveMetrics.infoHeight(infoHeight+20)
                    case .decrement:infoHeight=ReaderResponsiveMetrics.infoHeight(infoHeight-20)
                    @unknown default:break}
                }
            if document != nil {
            GeometryReader { viewport in
            let usableWidth = clipWidth > 0 ? min(clipWidth, viewport.size.width) : max(1, viewport.size.width - 16)
            let pageWidth = ReaderResponsiveMetrics.pageWidth(viewport:usableWidth,zoom:viewportZoom)
            ScrollViewReader { proxy in
                ScrollView([.horizontal, .vertical]) {
                    VStack(alignment: .leading, spacing: 28) {
                        ForEach(measuredPages.keys.sorted(), id: \.self) { number in
                            Group {
                            if abs(number-page)<=2 || abs(number-jumpTarget)<=1 {
                            VStack(alignment: .leading, spacing: 18) {
                                Text(verbatim:InterfaceLanguage.format("第%lld页",interfaceLanguage,number)).font(.system(size:20,weight:.bold)).frame(height:measuredPages[number]?.headerHeight,alignment:.topLeading)
                                if let content = displayPage(number), !content.isEmpty {
                                    if citation?.page == number, let exact = citationParagraph {
                                        ForEach(Array(content.components(separatedBy:"\n\n").enumerated()),id:\.offset) { index, paragraph in
                                            SelectableOriginalText(text:paragraph,fontSize:fontSize * viewportZoom,selection:originalSelection,page:number,highlight:searchQuery)
                                                .frame(height:measuredPages[number]?.bodyParts[index].textHeight,alignment:.topLeading)
                                                .padding(paragraph == exact ? 10 : 0)
                                                .background(paragraph == exact ? Color.accentColor.opacity(0.12) : Color.clear)
                                                .id(paragraph == exact ? "citation-anchor" : "citation-part-\(index)")
                                                .onAppear {
                                                    if paragraph == exact && citationJump {
                                                        Task { @MainActor in
                                                            await Task.yield()
                                                            proxy.scrollTo("citation-anchor",anchor:.topLeading)
                                                            citationJump = false
                                                        }
                                                    }
                                                }
                                        }
                                    } else {
                                    SelectableOriginalText(text: content, fontSize: fontSize * viewportZoom, selection: originalSelection, page: number, highlight: markHighlight(number)).frame(height:measuredPages[number]?.bodyParts.first?.textHeight,alignment:.topLeading).frame(maxWidth: .infinity, alignment: .leading)
                                    }
                                } else {
                                    Text(verbatim:ui(document == nil ? "尚未导入本机原文。" : "此页原文待补，未推断缺失内容。")).foregroundStyle(.secondary).font(.title3)
                                }
                                ForEach(figures.filter { $0.page == number }) { figure in
                                    ReaderFigureImage(url:figure.url,caption:figure.caption,width:measuredPages[number]?.contentWidth ?? max(1,pageWidth-40))
                                    Text(figure.caption).font(.system(size:11)).foregroundStyle(.secondary).frame(height:measuredPages[number]?.figures[figures.filter{$0.page==number}.firstIndex(where:{$0.id==figure.id}) ?? 0].captionHeight,alignment:.topLeading)
                                }
                                Divider().frame(height:1)
                            }.padding(20).frame(width: measuredWidth > 0 ? measuredWidth:pageWidth, height:measuredPages[number]?.totalHeight, alignment: .topLeading)
                            } else { Color.clear.frame(width:measuredWidth,height:measuredPages[number]?.totalHeight) }
                            }
                                .id(number)
                                .background(GeometryReader { geo in Color.clear.preference(key: OriginalPageFrames.self, value: [number: geo.frame(in: .named("original-pages"))]) })
                        }
                    }
                    .environment(\.layoutDirection,.leftToRight)
                    .frame(minWidth:usableWidth,alignment:.leading)
                    .background(ReaderClipWidthProbe(zoom:viewportZoom,position:scrollPosition) { width in
                        guard abs(width - clipWidth) > 0.5 else { return }
                        clipWidth=width
                        awaitingJump=true
                    })
                }
                    .coordinateSpace(name: "original-pages")
                    .background(ReaderPanSurface(enabled: handTool))
                    .background(GeometryReader { geometry in Color.clear.onAppear { readerHeight = geometry.size.height; onViewportObservation?(geometry.size) }.onChange(of: geometry.size) { readerHeight = $0.height; onViewportObservation?($0) } })
                    .onPreferenceChange(OriginalPageFrames.self) { frames in
                        // Reflow can temporarily expose the preceding page before
                        // the NSClipView resize notification arrives. Keep the
                        // existing reading page until the new viewport is measured.
                        guard clipWidth == 0 || abs(clipWidth - viewport.size.width) < 2 else { return }
                        if awaitingJump {
                            if let rect=frames[jumpTarget],abs(rect.minY)<2 {awaitingJump=false}
                            return
                        }
                        if let current = OriginalPageNavigation.visible(frames), current != page {
                            page = current
                            if !editingPage { requestedPage = String(current) }
                        }
                    }
                    .task(id: jumpToken) {
                        guard !measuredPages.isEmpty else{return}
                        let target=jumpTarget
                        await Task.yield()
                        proxy.scrollTo(target,anchor:.topLeading)
                        do {try await Task.sleep(for:.milliseconds(150));try Task.checkCancellation()} catch{return}
                        proxy.scrollTo(target,anchor:.topLeading)

                        awaitingJump=false
                    }
            }
            .task(id:"\(pageWidth)|\(fontSize)|\(figures.count)|\(translationRevision)|\(showTranslation)") {
                guard let document else{return}
                awaitingJump=true
                let preserved=page
                var next=[Int:ReaderPageMetrics.Page]()
                for number in 1...document.lastPage {
                    if Task.isCancelled{return}
                    next[number]=ReaderPageMetrics.measure(page:number,text:displayPage(number) ?? "此页原文待补，未推断缺失内容。",width:pageWidth,fontSize:fontSize*viewportZoom,figures:figures.filter{$0.page==number}.map{.init(caption:$0.caption,ratio:ReaderImageCache.ratio($0.url))},citationParagraph:citation?.page==number ? citationParagraph:nil)
                    if number % 8 == 0 {await Task.yield()}
                }
                if Task.isCancelled{return}
                measuredWidth=pageWidth;measuredPages=next;go(preserved)

            }
            }
            } else {
                Text(verbatim:ui(message.isEmpty ? "正在验证并定位教材依据…" : "教材尚未打开，请查看下方提示。")).foregroundStyle(.secondary)
            }
            if citation != nil && document == nil { Text(verbatim:InterfaceLanguage.format("依据未打开：%@",interfaceLanguage,ui(message))).foregroundStyle(.orange).font(.headline) }
            if document == nil && !message.isEmpty { Text(verbatim:message).font(.caption).foregroundStyle(.secondary) }
        }.padding(12).frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
        .sheet(item: $aiExcerpt) { TextbookSelectionAIView(excerpt: $0.text, sourcePage: $0.page) }
        .sheet(isPresented: $reviewedOpen, onDismiss: { reviewedPage = nil }) {
            if let reviewedPage { ReviewedTextbookTranslationView(page: reviewedPage) }
        }
        .sheet(isPresented: $markPanel) {
            VStack(alignment: .leading, spacing: 12) {
                Text("教材重點預覽").font(.headline)
                Text("只擷取原文。本機規則建議不是外部 AI 生成，不會自動保存或傳送。").foregroundStyle(.secondary)
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(markDrafts) { draft in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(verbatim: draft.quote).textSelection(.enabled)
                                Text("ISBN \(draft.edition) · 第 \(draft.page) 頁 · 第 \(draft.paragraphIndex + 1) 段").font(.caption)
                                Button("存入私人知識點") { Task { await saveMark(draft) } }.disabled(markSaving)
                            }
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.frame(maxHeight: 360)
                Text(verbatim: markStatus).font(.caption).foregroundStyle(.secondary)
                Button("關閉") { markPanel = false }.disabled(markSaving)
            }.padding(20).frame(minWidth: 420)
        }
        .task { await load() }
        .onChange(of:translationRequest,initial:true) {if let value=translationRequest {showTranslation=value}}
        .onChange(of:interfaceLanguage,initial:true) {translatedPages=[:];translationStatus="";translationRevision=UUID();showTranslation = translationRequest ?? (!isReference && interfaceLanguage != "zh-Hans")}
        .task(id:"adapt|\(activeEdition)|\(interfaceLanguage)|\(restored)") {
            guard !isReference, restored else {return}
            NotificationCenter.default.post(name:Notification.Name("MedCoreContentSourceChanged"),object:nil)
        }
        .task(id:"\(page)|\(interfaceLanguage)|\(showTranslation)|\(restored)") {
            guard showTranslation,!isReference,let source=document?.pages[page] else {translating=false;return}
            let requested=page, target=interfaceLanguage
            if StudyLanguage.reviewedOnly.contains(target) {
                translating=false; translationDiagnostic=nil
                translationStatus=StudyLanguage.unavailableReviewedContentKey
                return
            }
            if translatedPages[requested] != nil {translating=false;translationStatus="";translationDiagnostic=nil;return}
            translating=true;translationStatus="";translationDiagnostic=nil
            do {
                let value=try await ReaderContentSegments.translate(source,target:target)
                try Task.checkCancellation()
                guard requested==page,target==interfaceLanguage,showTranslation else{return}
                if translatedPages.count>=8 {translatedPages=[:]}
                translatedPages[requested]=value;translationRevision=UUID();translating=false
            } catch is CancellationError {return}
            catch {
                guard !Task.isCancelled,requested==page,target==interfaceLanguage else{return}
                translating=false
                if let failure=error as? OnDeviceContentTranslation.Failure {translationStatus=failure.uiKey;translationDiagnostic=failure.diagnostic}
                else {translationStatus="翻译未完成：%@";translationDiagnostic=error.localizedDescription}
            }
        }
        .onChange(of: infoHeightRequest) { if let value=infoHeightRequest {infoHeight=ReaderResponsiveMetrics.infoHeight(value)} }
        .onChange(of: zoomRequest) { if let value=zoomRequest {viewportZoom=ReaderViewportMath.zoom(value)} }
        .onChange(of: navigationRequest) { if let request=navigationRequest, restored {go(request)} }
        .onChange(of: page) {onPageObservation?(page)}
        .onChange(of: viewportZoom) { if restored { go(page) } }
        .task(id: "\(page)|\(fontSize)|\(awaitingJump)") {
            guard restored && !awaitingJump else {return}
            do {try await Task.sleep(for:.milliseconds(350));try Task.checkCancellation()
                OriginalReadingTools.save(page:page,font:fontSize,edition:activeEdition,defaults:readerDefaults,preserveExisting:isReference)
            } catch {}
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.plainText]) { result in
            do {
                let url = try result.get(); let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                guard (try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0) <= 10_000_000 else { throw OriginalTextError.invalid("文本超过10 MB。") }
                document = try LocalTextbookOriginal.save(Data(contentsOf: url), in: LocalTextbookOriginal.root())
                restored = false
                Task { await load(); go(1); message = "已保存到本机教材原文目录。净读版优先显示，旧版文件保留。" }
            } catch { message = error.localizedDescription }
        }
    }
    private func markHighlight(_ number: Int) -> String {
        guard searchQuery.isEmpty, !showTranslation, let draft = markedDraft, draft.page == number,
              let source = document?.pages[number],
              TextbookMarkDraft.exact(edition: activeEdition, page: number, source: source, quote: draft.quote)?.id == draft.id else { return searchQuery }
        return draft.quote
    }

    private func prepareMark() {
        guard !showTranslation, let selectedPage = originalSelection.page, selectedPage == page,
              let source = document?.pages[selectedPage], let quote = originalSelection.excerpt(),
              let view = originalSelection.textView,
              view.string == source || source.components(separatedBy: "\n\n").contains(view.string),
              let draft = TextbookMarkDraft.exact(edition: activeEdition, page: selectedPage, source: source, quote: quote) else {
            markStatus = "請先選取當前原文頁面內單一段落中可唯一定位的文字。"; return
        }
        markDrafts = [draft]; markStatus = ""; markPanel = true
    }

    private func prepareSuggestions() {
        guard !showTranslation, let source = document?.pages[page] else { return }
        markDrafts = TextbookMarkDraft.suggestions(edition: activeEdition, page: page, source: source)
        guard !markDrafts.isEmpty else { markStatus = "本頁找不到可唯一定位的原文重點。"; return }
        markStatus = ""; markPanel = true
    }

    private func saveMark(_ draft: TextbookMarkDraft) async {
        guard !markSaving, !showTranslation, draft.page == page, draft.edition == activeEdition,
              let store = markStore, let source = document?.pages[draft.page],
              TextbookMarkDraft.exact(edition: activeEdition, page: draft.page, source: source, quote: draft.quote)?.id == draft.id else {
            markStatus = "原文位置已變更，未保存。"; return
        }
        markSaving = true
        defer { markSaving = false }
        do {
            let saved = try await store.saveTextbookSelectionIfNew(draft.point(textbook: illustrated ? "中医基础理论" : "人体解剖学"))
            if saved { markedDraft = draft }
            markStatus = saved ? "已保存到本機私人知識點，未加入同步佇列。" : "同一位置已處理，不重複新增或覆寫。"
        } catch { markStatus = "未能保存：\(error.localizedDescription)" }
    }

    private func askSelectedAI() {
        if let selected=originalSelection.excerpt(){aiExcerpt=OriginalAIExcerpt(text:selected,page:originalSelection.page ?? page)}
        else {message="请先选中文字，再按⌘⇧A；不会发送整页。";infoHeight=max(40,infoHeight)}
    }
    private func go(_ value: Int) { page = OriginalPageNavigation.destination(value, last: document?.lastPage ?? defaultLastPage); requestedPage = String(page); jumpTarget = page; awaitingJump = true; editingPage = false; jumpToken = UUID(); onPageObservation?(page) }
    @MainActor private func load() async {
        guard !restored else { return }
        canonicalBookSHA256 = nil
        let edition = activeEdition
        let cited = citation
        do {
            if illustrated {
                let loaded = try await Task.detached(priority: .userInitiated) {
                    try LocalIllustratedTextbook.load()
                }.value
                if let cited { citationParagraph = try VerifiedTextbookLinks.paragraph(cited, document: loaded.document) }
                document = loaded.document; figures = loaded.figures
                canonicalBookSHA256 = loaded.canonicalTextSHA256
                let saved = OriginalReadingTools.saved(edition: edition, defaults: readerDefaults)
                fontSize = saved.font; go(cited?.page ?? initialPage ?? saved.page); restored = true
                message = "本机图文原文已验证并载入；图表置于对应印刷页正文后，无同步或外部服务。"
                return
            }
            guard edition == LocalTextbookOriginal.edition else { throw OriginalTextError.invalid("此版教材尚无已确认原文。") }
            let file = LocalTextbookOriginal.file(in: try LocalTextbookOriginal.root())
            guard FileManager.default.fileExists(atPath:file.path) else { throw OriginalTextError.invalid(cited == nil ? "尚未导入本机教材原文。" : "本机教材原文缺失，无法打开依据。请返回原题。") }
            let parsed = try await Task.detached(priority: .userInitiated) {
                try TextbookChapterNavigation.document(edition: edition)
            }.value
            if let cited {
                citationParagraph=try VerifiedTextbookLinks.paragraph(cited,document:parsed)
            }
            document=parsed
            canonicalBookSHA256 = LocalTextbookOriginal.cleanReadingSHA
            let data = try await Task.detached(priority: .userInitiated) { try Data(contentsOf: file) }.value
            let saved=OriginalReadingTools.saved(edition:edition,defaults:readerDefaults)
            fontSize=saved.font; go(cited?.page ?? initialPage ?? saved.page);restored=true;message="本机原文已载入；未连接同步或外部服务。"
            do {
                figures = try await Task.detached(priority: .userInitiated) {
                    try LocalAnatomyFigures.load(bookData: data)
                }.value
            }
            catch { figures = []; message += " 插图图层未启用：" + error.localizedDescription + " 正文和已核验依据仍可阅读。" }

        } catch { message = error.localizedDescription }
    }
}

func checkTextbookOriginal() throws {
    if let path = ProcessInfo.processInfo.environment["MEDCORE_QA_TEXTBOOK_FIXTURE"] {
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: temp) }
        let data = try Data(contentsOf: URL(fileURLWithPath: path))
        let start = Date()
        let parsed = try LocalTextbookOriginal.save(data, in: temp)
        let imported = Date()
        let hits = OriginalReadingTools.search("神经", pages: parsed.pages)
        guard !hits.isEmpty, try Data(contentsOf: LocalTextbookOriginal.file(in:temp)) == data else { throw OriginalTextError.invalid("Benchmark readback mismatch") }
        print("PASS real textbook bytes",data.count,"pages",parsed.pages.count,"import + page map seconds",imported.timeIntervalSince(start),"search + readback seconds",-imported.timeIntervalSinceNow,"matches",hits.count)
    }
    try checkOriginalReadingTools()
    try checkReaderViewport()
    try checkTextbookChapterNavigation()
    func require(_ value: Bool) throws { if !value { throw OriginalTextError.invalid("Synthetic original-text check failed") } }
    let source = "第一段定義甲乙。\n\n第二段說明結構。"
    let draft = TextbookMarkDraft.exact(edition: "test-edition", page: 4, source: source, quote: "說明結構")
    try require(draft?.paragraphIndex == 1 && draft?.offset == 3 && draft?.point(textbook: "測試").isPublic == false)
    try require(draft?.id == TextbookMarkDraft.exact(edition: "test-edition", page: 4, source: source, quote: "說明結構")?.id)
    try require(draft?.id != TextbookMarkDraft.exact(edition: "test-edition", page: 5, source: source, quote: "說明結構")?.id)
    try require(TextbookMarkDraft.exact(edition: "test-edition", page: 4, source: "同文同文", quote: "同文") == nil)
    try require(TextbookMarkDraft.exact(edition: "test-edition", page: 4, source: source, quote: "乙。\n\n第二") == nil)
    let syntheticPage = "甲部位於乙部外側，並由多層組織結構形成。\n\n短句。"
    try require(TextbookMarkDraft.suggestions(edition: "test-edition", page: 4, source: syntheticPage).count == 1)
    let p = try TextbookOriginalPages(text: "Synthetic title\n第4页\n第一段\n正文参见第9页。\n第5页〔原书页码〕\n第二段\n第244页\n末页")
    try require(p.pages.count == 3 && p.pages[1] == nil && p.lastPage == 244)
    try require(p.pages[4]?.contains("正文参见第9页。") == true)
    try require(p.pages[5] == "第二段" && p.pages[244] == "末页")
    try require((try? TextbookOriginalPages(text: "第4页\na\n第4页\nb")) == nil)
    try require((try? TextbookOriginalPages(text: "第5页\na\n第4页\nb")) == nil)
    try require((try? TextbookOriginalPages(text: "仅正文第4页没有独立页标")) == nil)
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("MedCoreOriginalChecks-" + UUID().uuidString)
    let rejected = try? LocalTextbookOriginal.save(Data("第4页\nsynthetic".utf8), in: root)
    try require(rejected == nil && !FileManager.default.fileExists(atPath: root.path))
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let target = root.appendingPathComponent("synthetic.txt")
    try LocalTextbookOriginal.installNew(Data("first".utf8), at: target)
    try require(try Data(contentsOf: target) == Data("first".utf8))
    do { try LocalTextbookOriginal.installNew(Data("second".utf8), at: target); throw OriginalTextError.invalid("Overwrote existing file") } catch is CocoaError { }
    try require(try Data(contentsOf: target) == Data("first".utf8))
    try require(try FileManager.default.contentsOfDirectory(atPath: root.path) == ["synthetic.txt"])
    try require(LocalTextbookOriginal.acceptedPages(hash: LocalTextbookOriginal.cleanReadingSHA) == 1...244)
    try require(LocalTextbookOriginal.acceptedPages(hash: LocalTextbookOriginal.expectedSHA) == 4...244)
    try require(LocalTextbookOriginal.acceptedPages(hash: "untrusted") == nil)
    let oldFile = LocalTextbookOriginal.versionFile(in: root, latest: false)
    let newFile = LocalTextbookOriginal.versionFile(in: root, latest: true)
    try LocalTextbookOriginal.installNew(Data("old".utf8), at: oldFile)
    try require(LocalTextbookOriginal.file(in: root) == oldFile)
    try LocalTextbookOriginal.installNew(Data("new".utf8), at: newFile)
    try require(LocalTextbookOriginal.file(in: root) == newFile && (try Data(contentsOf: oldFile)) == Data("old".utf8))
    try require(LocalTextbookOriginal.acceptedPages(hash: LocalTextbookOriginal.previousReadingSHA) == 1...244)
    try require(OriginalPageNavigation.visible([1:CGRect(x:0,y:-900,width:100,height:800),2:CGRect(x:0,y:-100,width:100,height:800),3:CGRect(x:0,y:700,width:100,height:800)]) == 2)
    try require(OriginalPageNavigation.visible([1:CGRect(x:0,y:-100,width:100,height:800),2:CGRect(x:0,y:700,width:100,height:800)]) == 1)
    try require(OriginalPageNavigation.destination(-2, last:244) == 1 && OriginalPageNavigation.destination(300, last:244) == 244)
    try require(OriginalPageNavigation.destination(206, last:244) == 206 && OriginalPageNavigation.destination(4, last:244) == 4)
    print("Textbook original: 20 synthetic checks passed; no real textbook or Store read")
}
