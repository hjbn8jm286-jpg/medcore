import SwiftUI
import MedCoreCore

private enum FocusActivity: Identifiable {
    case practice(UUID, FocusLesson), repeatTest(UUID, [Question]), generate(UUID, FocusLesson), coach(UUID, FocusLesson)
    var id: UUID {
        switch self {
        case let .practice(id,_), let .repeatTest(id,_), let .generate(id,_), let .coach(id,_): id
        }
    }
}

struct FocusReviewCard: View {
    let store: Store
    var book: String?
    var edition = ""
    var revision = 0
    var dueOnly = false
    var allHistory = false
    @State private var lesson: FocusLesson?
    @State private var history = [FocusFollowUp]()
    @State private var activity: FocusActivity?
    @State private var error = ""
    @State private var reload = 0
    @Environment(\.scenePhase) private var phase

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let lesson {
                Text(verbatim: lesson.topic).font(.headline)
                Text("近期该考点作答 \(lesson.attempts) 次，错 \(lesson.errors) 次。").font(.caption)
                DisclosureGroup("查看错答依据") {
                    ScrollView { Text(verbatim: lesson.material).textSelection(.enabled) }.frame(maxHeight: 130)
                    Button("追问错因") { activity = .coach(UUID(), lesson) }
                }
                Button("专项练习（\(lesson.questions.count) 题）") { activity = .practice(UUID(), lesson) }
                if lesson.questions.count < 5 {
                    Button("根据错题材料补题") { activity = .generate(UUID(), lesson) }
                }
            }
            ForEach(history, id: \.checkpoint.id) { row in
                let cp = row.checkpoint
                DisclosureGroup {
                    Text("专项首轮答对 \(cp.correct) / \(cp.count)")
                    if row.answered > 0 {
                        Text("复测新题首次答对 \(row.correct) / \(row.answered)（\(100 * row.correct / row.answered)%）")
                    } else { Text("复测尚无有效作答") }
                    if !row.available.isEmpty, Date() >= cp.due, Date() <= cp.end {
                        Button("开始复测（\(row.available.count) 题）") { activity = .repeatTest(UUID(), row.available) }
                    } else if !row.available.isEmpty {
                        Text(verbatim: "复测开放于 " + cp.due.formatted(date: .abbreviated, time: .shortened))
                    }
                } label: { Text(verbatim: "专项复测 · " + cp.topic) }
            }
            if !error.isEmpty { Text(verbatim: error).foregroundStyle(.secondary) }
        }
        .task(id: [book ?? "", edition, String(revision), String(reload), String(describing: phase)]) {
            guard phase == .active else { return }
            do {
                let candidate: FocusLesson?
                if let book { candidate = try await store.focusLesson(book: book, edition: edition) }
                else { candidate = nil }
                let now = Date()
                let rows = try await store.focusFollowUps(book: allHistory ? nil : book, now: now).filter { edition.isEmpty || $0.checkpoint.edition == edition }
                try Task.checkCancellation()
                lesson = candidate
                history = dueOnly ? rows.filter { $0.checkpoint.due <= now && !$0.available.isEmpty } : rows
                error = ""
                if let next = rows.flatMap({ [$0.checkpoint.due, $0.checkpoint.end] }).filter({ $0 > now }).min() {
                    try await Task.sleep(for: .seconds(next.timeIntervalSince(now) + 0.1))
                    reload += 1
                }
            } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
        }
        .sheet(item: $activity, onDismiss: { reload += 1 }) { item in
            switch item {
            case let .coach(_, lesson):
                DeepSeekDesk(material: lesson.material, attach: true, openingQuestion: lesson.diagnosticQuestion, guidance: "结合学生对这个问题的回应来检验错因：" + lesson.diagnosticQuestion)
            case let .generate(_, lesson):
                StudyGenerator(mode: .quiz, material: lesson.material, textbook: lesson.book, store: store, source: lesson.topic, edition: lesson.edition, initialCount: max(1, 5 - lesson.questions.count))
            case let .practice(id, lesson):
                practicePane { QuizPractice(questions: lesson.questions, store: store) { answers in
                    try await store.finishFocus(lesson, id: id, answers: answers)
                } }
            case let .repeatTest(_, questions):
                practicePane { QuizPractice(questions: questions, store: store) }
            }
        }
    }

    private func practicePane<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .trailing) {
            Button("关闭") { activity = nil }
            content()
        }.padding().frame(minWidth: 540, minHeight: 440)
    }
}
