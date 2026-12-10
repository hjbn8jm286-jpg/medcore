import SwiftUI
import AppKit
import MedCoreCore

@MainActor final class OfflineDifficultyProbe: ObservableObject {
    enum Action { case show(Int, String), more }
    struct Row { let id: String; let level: Int }
    struct Result { let rows: [Row]; let counts: [String:Int]; let hasMore: Bool; let error: String? }
    @Published var serial = 0
    var action: Action = .show(0,"")
    var result: Result?
    let store: Store
    let book: String
    init(store: Store, book: String) { self.store = store; self.book = book }
}
struct OfflineDifficultyPracticeHost<Content: View>: View {
    @ObservedObject var probe: OfflineDifficultyProbe
    let content: Content
    let apply: @MainActor (OfflineDifficultyProbe.Action) async -> Void
    var body: some View {
        content.task(id: probe.serial) { await apply(probe.action) }
    }
}

@MainActor func checkOfflineDifficultyPractice(root: URL) async throws {
    struct Failure: LocalizedError { let message: String; var errorDescription: String? { message } }
    func check(_ value: Bool, _ message: String) throws { if !value { throw Failure(message: message) } }
    let canonical = root.resolvingSymlinksInPath()
    try check((canonical.deletingLastPathComponent().path == "/private/tmp" || canonical.deletingLastPathComponent().path == "/tmp") && canonical.lastPathComponent.hasPrefix("medcore-difficulty-gui-data."), "Refusing non-GUI-scratch Store")
    try check(Bundle.main.bundleIdentifier == "app.medcore.mac.difficultycheck", "Refusing non-isolated bundle")
    _ = NSApplication.shared
    NSApplication.shared.setActivationPolicy(.prohibited)
    let store = try Store(directory: canonical)
    let packages = try await store.installedResources()
    let list = packages.filter { $0.fileAvailable && $0.questionCount == 982 }
    try check(list.count == 1, "Pinned 982-question public fixture not found")
    let bank = list[0].displayTitle
    let suite = "MedCore.DifficultyProbe." + UUID().uuidString
    guard let defaults = UserDefaults(suiteName: suite) else { throw Failure(message: "Isolated settings inaccessible") }
    defaults.set(false,forKey:RubricReview.enabledKey)
    defaults.set(false,forKey:"search.remember")
    defer { defaults.removePersistentDomain(forName:suite) }
    let probe = OfflineDifficultyProbe(store:store,book:bank)
    let rootView = StudyView(offlineDifficultyProbe:probe).defaultAppStorage(defaults).environment(\.locale,Locale(identifier:"zh-Hans"))
    let host = NSHostingView(rootView:rootView)
    host.sizingOptions = []
    let window = NSWindow(contentRect:NSRect(x:0,y:0,width:520,height:780),styleMask:[.titled],backing:.buffered,defer:false)
    window.isReleasedWhenClosed = false
    window.contentView = host
    defer { window.contentView = nil; window.close() }

    func descendants(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap { descendants($0) } }
    func accessibility() -> [String] {
        var values = [String]()
        var seen = Set<ObjectIdentifier>()
        var budget = 900
        func descend(_ object: AnyObject?, depth: Int) {
            guard let object, depth <= 14, budget > 0,
                  seen.insert(ObjectIdentifier(object)).inserted else { return }
            budget -= 1
            guard let item = object as? NSObject else { return }
            func ax(_ name: String) -> AnyObject? {
                let selector = NSSelectorFromString(name)
                guard item.responds(to: selector) else { return nil }
                return item.perform(selector)?.takeUnretainedValue()
            }
            for name in ["accessibilityLabel","accessibilityTitle","accessibilityValue"] {
                if let value = ax(name) as? String, !value.isEmpty { values.append(value) }
            }
            for child in ax("accessibilityChildren") as? [AnyObject] ?? [] { descend(child, depth:depth+1) }
        }
        descend(window,depth:0)
        descendants(host).prefix(150).forEach { descend($0,depth:0) }
        return values
    }
    func drive(_ action: OfflineDifficultyProbe.Action) async throws -> OfflineDifficultyProbe.Result {
        probe.result = nil
        probe.action = action
        probe.serial += 1
        for _ in 0..<45 {
            try await Task.sleep(for:.milliseconds(75))
            host.layoutSubtreeIfNeeded()
            if let r = probe.result { 
                try check(r.error == nil, "Mounted bank returned nonempty error")
                try await Task.sleep(for:.milliseconds(150))
                host.layoutSubtreeIfNeeded()
                return r
            }
        }
        throw Failure(message:"Actual mounted bank did not settle")
    }
    let base = try await drive(.show(0,""))
    try check(base.counts.values.reduce(0,+) == 982, "Unfiltered type count did not match fixture")
    let axBase = accessibility()
    let counted = try await drive(.show(1,""))
    let filteredCount = counted.counts.values.reduce(0,+)
    try check(filteredCount == 474, "Grade 1 count did not narrow fixture")
    let axFiltered = accessibility()
    let first = try await drive(.show(1,"单选"))
    try check(first.rows.count == 50 && first.hasMore && first.rows.allSatisfy{$0.level == 1}, "Grade 1 first page not full/in scope")
    let axRows = accessibility()
    let second = try await drive(.more)
    let ids = second.rows.map(\.id)
    try check(second.rows.count == 100 && Set(ids).count == 100 && second.rows.allSatisfy{$0.level == 1} &&
              ids.prefix(first.rows.count).elementsEqual(first.rows.map(\.id)), "Page append not ordered/unique/in scope")
    let capped = try await drive(.show(4,"单选"))
    try check(capped.rows.allSatisfy{$0.level == 4} && capped.rows.count < 50 && !capped.hasMore, "Grade switch retained stale rows or page state")
    try check(!window.isVisible, "Must not open foreground or visible window")
    let label = NavigationInterfaceTranslations.difficultyLabel(1, "zh-Hans")
    let countLabel = InterfaceLanguage.format("%lld 题","zh-Hans",Int64(filteredCount))
    let loadedLabel = InterfaceLanguage.format("已载入 %lld 题","zh-Hans",Int64(first.rows.count))
    let renderedDifficulty = axRows.contains{ $0.contains(label) }
    let renderedCount = axFiltered.contains{ $0.contains(countLabel) }
    let renderedPaging = axRows.contains{ $0.contains("加载更多题目") }
    let renderedLoaded = axRows.contains{ $0.contains(loadedLabel) }
    print("Mounted actual bank: unfiltered=982 filtered=\(filteredCount) first=50 second=100 grade4=\(capped.rows.count) viewCount=\(descendants(host).count) AXValues=\(axBase.count)/\(axFiltered.count)/\(axRows.count) renderedGrade=\(renderedDifficulty) renderedCount=\(renderedCount) renderedPaginationControl=\(renderedPaging) renderedLoadedCount=\(renderedLoaded)")
}
