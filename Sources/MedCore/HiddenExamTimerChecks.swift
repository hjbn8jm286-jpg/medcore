#if DEBUG
import AppKit
import SwiftUI
import MedCoreCore

/// Mount the actual session view without showing a window. The deadline starts in
/// the future, so onAppear cannot masquerade as a successful timer-delivery test.
@MainActor
func checkHiddenExamTimer() async throws {
    struct Failure: Error { let message: String }
    func require(_ value: Bool, _ message: String) throws { if !value { throw Failure(message: message) } }
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("MedCore-HiddenExam-" + UUID().uuidString)
    let suite = "MedCore.HiddenExam." + UUID().uuidString
    guard let defaults = UserDefaults(suiteName: suite) else { throw Failure(message: "isolated defaults unavailable") }
    defaults.set(false, forKey: RubricReview.enabledKey)
    defaults.set("zh-Hans", forKey: StudyLanguage.preference)
    defer {
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: root)
    }
    let store = try Store(directory: root)
    let inputs = (0..<2).map { i in
        ExchangeQuestion(textbook: "Synthetic hidden timer", prompt: "Synthetic timer item \(i)", options: ["Synthetic A", "Synthetic B"], answer: 0, explanation: "Synthetic timer only")
    }
    let receipt = try await store.importQuestionsWithReceipt(inputs)
    let questions = try await store.browse(textbook: receipt.textbook)
    try require(questions.count == 2, "two isolated questions")
    let before = try await store.personalSummary().attempts
    var rules = ExamRules(); rules.name = "Synthetic hidden countdown"; rules.minutes = 1; rules.strict = false
    let paper = FixedExam(rules: rules, items: questions.map { FixedExam.Item(question: $0, points: 1) })
    let shelf = ExamShelf(root: root); try shelf.save(paper)
    var attempt = ExamAttempt(paper: paper, now: Date().addingTimeInterval(-58))
    try shelf.save(&attempt)
    let view = ExamSessionView(store: store, paper: paper, initial: attempt, shelf: shelf, isInteractive: false, onExit: {})
        .defaultAppStorage(defaults)
        .opacity(0)
        .allowsHitTesting(false)
    let host = NSHostingView(rootView: view)
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 650), styleMask: [.titled], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = host
    defer { window.contentView = nil; window.close() }
    host.frame = NSRect(x: 0, y: 0, width: 800, height: 650)
    host.layoutSubtreeIfNeeded()
    try require(!window.isVisible && Date() < attempt.deadline, "mounted invisibly before expiry")
    try await Task.sleep(for: .milliseconds(200))
    try require(Date() < attempt.deadline, "pre-expiry observation must truly precede deadline")
    try require(try await store.personalSummary().attempts == before, "no premature submission from mount")
    let stop = Date().addingTimeInterval(5)
    var completed = false
    while Date() < stop {
        try await Task.sleep(for: .milliseconds(100))
        if let saved = try shelf.all(.attempts, as: ExamAttempt.self).first, saved.recorded {
            try require(saved.id == attempt.id && saved.deadline == attempt.deadline && saved.events == attempt.events, "timer preserves session identity")
            completed = true; break
        }
    }
    try require(completed, "actual hidden ExamSessionView timer did not finalize within five seconds; do not claim UI timer passed")
    try require(try await store.personalSummary().attempts == before + 2, "actual timer records exactly two answers")
    try await Task.sleep(for: .milliseconds(1250))
    try require(try await store.personalSummary().attempts == before + 2, "subsequent timer tick does not score twice")
    try require(!window.isVisible, "test window never shown")
    print("Hidden exam timer passed: actual future-deadline view, invisible host, two records once; isolated defaults AI off")
}
#endif
