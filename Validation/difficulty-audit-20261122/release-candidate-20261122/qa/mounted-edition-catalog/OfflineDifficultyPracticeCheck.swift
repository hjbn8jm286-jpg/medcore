import SwiftUI
import AppKit
import MedCoreCore

@MainActor final class OfflineDifficultyProbe: ObservableObject {
    enum Action { case show(Int, String), more, subject(String, String) }
    struct Row { let id: String; let level: Int }
    struct Result { let rows: [Row]; let counts: [String:Int]; let hasMore: Bool; let error: String? }
    @Published var serial = 0
    var action: Action = .show(0,"")
    var result: Result?
    let store: Store
    let packages: [InstalledResource]
    init(store: Store, packages: [InstalledResource]) { self.store = store; self.packages = packages }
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
    let suite = "MedCore.DifficultyProbe." + UUID().uuidString
    guard let defaults = UserDefaults(suiteName: suite) else { throw Failure(message: "Isolated settings inaccessible") }
    defaults.set(false,forKey:RubricReview.enabledKey)
    defaults.set(false,forKey:"search.remember")
    defer { defaults.removePersistentDomain(forName:suite) }
    let probe = OfflineDifficultyProbe(store:store,packages:packages)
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
    let anatomyCount = base.counts.values.reduce(0,+)
    try check(anatomyCount == 1293, "Anatomy aggregate unfiltered count mismatch")
    let axBase = accessibility()
    let counted = try await drive(.show(1,""))
    let filteredCount = counted.counts.values.reduce(0,+)
    try check(filteredCount > 100 && filteredCount < anatomyCount, "Grade 1 did not narrow aggregate")
    let axFiltered = accessibility()
    let first = try await drive(.show(1,"单选"))
    try check(first.rows.count == 50 && first.hasMore && first.rows.allSatisfy{$0.level == 1}, "Grade 1 first page not full/in scope")
    let axRows = accessibility()
    let second = try await drive(.more)
    let ids = second.rows.map(\.id)
    try check(second.rows.count == 100 && Set(ids).count == 100 && second.rows.allSatisfy{$0.level == 1} &&
              ids.prefix(first.rows.count).elementsEqual(first.rows.map(\.id)), "Page append not ordered/unique/in scope")
    let anatomy5 = try await drive(.show(5,""))
    try check(anatomy5.counts.values.reduce(0,+) == 1 && anatomy5.rows.isEmpty, "Rare L5 anatomy count mismatch")
    let types = anatomy5.counts.filter { $0.value > 0 }.keys
    try check(types.count == 1, "Rare anatomy grade was mixed")
    let finalAnatomy = try await drive(.show(5,types.first!))
    try check(finalAnatomy.rows.map(\.id) == ["E1CB0001-0000-4000-8000-000000000001:98"] && finalAnatomy.rows.first?.level == 5, "Rare L5 anatomy identity mismatch")
    let switched = try await drive(.subject("中医基础理论","9787524703235"))
    let tcm5 = try await drive(.show(5,""))
    try check(tcm5.counts.values.reduce(0,+) == 2 && tcm5.rows.isEmpty, "Rare L5 TCM count mismatch")
    let tcm = switched.counts.values.reduce(0,+)
    try check(tcm >= 577 && tcm <= 578, "TCM reset count mismatch")
    try check(!window.isVisible, "Must not open foreground or visible window")
    let label = NavigationInterfaceTranslations.difficultyLabel(1, "zh-Hans")
    let axPickerNow = axFiltered.contains{ $0.contains(label) }
    print("Mounted actual edition catalog: anatomy=\(anatomyCount) filtered=\(filteredCount) first=50 second=100 anatomyL5=1 TCM=\(tcm) tcmL5=2 viewCount=\(descendants(host).count) AXValues=\(axBase.count)/\(axFiltered.count)/\(axRows.count) renderedPickerL1=\(axPickerNow)")
}
