import Foundation
import MedCoreCore
import CryptoKit

struct ExamRules: Codable, Identifiable {
    var id = UUID()
    var name = ""
    var minutes = 30
    var strict = true
    var edition = ""
    var book = ""
    var chapters: Set<String> = []
    var section = ""
    var noChaptersSelected: Bool?
    var sectionsByChapter: [String: Set<String>]?
    var mistakes = false
    var diversity = true
    var preferFresh = true
    var counts = ["单选": 20]
    var points = [String: Int]()
    static let kinds = ["单选", "多选", "判断", "名词解释", "简答", "论述", "填空", "配伍"]
    func pointsFor(_ kind: String) -> Int { points[kind] ?? 1 }
}

struct FixedExam: Codable, Identifiable {
    struct Item: Codable, Identifiable {
        let question: Question
        let points: Int
        var catalogChapter: String? = nil
        var id: String { question.id }
        var objective: Bool { ["单选", "多选", "判断"].contains(question.kind) }
    }
    var id = UUID()
    let rules: ExamRules
    var items: [Item]
    var total: Int { items.reduce(0) { $0 + $1.points } }
    /// Validate the whole immutable snapshot before any exam submission is written.
    /// Legacy malformed papers remain on disk for explicit correction/recovery.
    func validateQuestionsForScoring() throws {
        for (index, item) in items.enumerated() {
            do { try ExchangeQuestion(question: item.question).validate() }
            catch { throw ExchangeError.invalid("第 \(index + 1) 题资料无效：\(error.localizedDescription)") }
        }
    }
    func document(teacher: Bool) -> String {
        let lines = items.enumerated().map { offset, item in
            let q = item.question
            let options = q.options.enumerated().map { String(UnicodeScalar(65 + $0.offset)!) + ". " + $0.element }
            var lines = ["\(offset + 1). [\(q.kind) · \(item.points) 分] \(q.prompt)"] + options
            if teacher {
                lines += ["答案：" + ExchangeQuestion(question: q).displayAnswer, "解析：" + q.explanation]
                lines += (q.scoringPoints ?? []).map { "• " + $0 }
            }
            return lines.joined(separator: "\n")
        }
        return ([rules.name, "\(items.count) 题 · \(total) 分 · \(rules.minutes) 分钟"] + lines).joined(separator: "\n\n")
    }
}

struct ExamAttempt: Codable, Identifiable {
    struct Response: Codable {
        var selected = Set<Int>()
        var text = ""
        var mark: Int?
    }
    let id: UUID
    let paperID: UUID
    let started: Date
    let deadline: Date
    let events: [UUID]
    var departures = 0
    var submitted = false
    var recorded = false
    var cursor = 0
    var responses = [String: Response]()
    var revision = 0
    init(paper: FixedExam, now: Date = Date()) {
        id = UUID(); paperID = paper.id; started = now
        deadline = now.addingTimeInterval(Double(paper.rules.minutes * 60))
        events = paper.items.map { _ in UUID() }
    }
    func score(_ item: FixedExam.Item) -> Int? {
        let response = responses[item.id] ?? Response()
        if !item.objective { return response.mark }
        // nil means ungradable, not an incorrect answer or an inferred new key.
        guard let indices = try? ExchangeQuestion(question: item.question).validatedObjectiveAnswerIndices() else { return nil }
        return Set(indices) == response.selected ? item.points : 0
    }
}

// Store immutable papers separately from frequently saved responses. Revisions protect
// against overwriting a newer answer when the same attempt is open in two windows.
@MainActor struct ExamShelf {
    static let paperSaved = Notification.Name("MedCore.paperSaved")
    let root: URL
    init(root: URL) { self.root = root }
    private func folder(_ name: String) throws -> URL {
        let path = root.appendingPathComponent("Exams").appendingPathComponent(name)
        try FileManager.default.createDirectory(at: path, withIntermediateDirectories: true)
        return path
    }
    private func url(_ kind: String, _ id: UUID) throws -> URL {
        try folder(kind).appendingPathComponent(id.uuidString).appendingPathExtension("json")
    }
    enum Entry: String { case papers, templates, attempts }
    func all<T: Decodable>(_ entry: Entry, as: T.Type) throws -> [T] {
        return try PersonalExamArchive.coordinated {
        let files = try FileManager.default.contentsOfDirectory(at: folder(entry.rawValue), includingPropertiesForKeys: [.contentModificationDateKey])
        let sorted = try files.filter { $0.pathExtension == "json" }.map { ($0, try $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate ?? .distantPast) }.sorted { $0.1 > $1.1 }
        return try sorted.map { try JSONDecoder().decode(T.self, from: Data(contentsOf: $0.0)) }
            }
    }
    func saveFocused(_ drill: FocusedPractice) throws {
        var rules = ExamRules()
        rules.book = drill.book
        rules.name = drill.topic + " · " + String(localized: "针对练习")
        rules.strict = false
        rules.counts = Dictionary(grouping: drill.questions, by: \.kind).mapValues(\.count)
        let identity = try JSONEncoder().encode([drill.book, drill.topic] + drill.questions.map(\.id).sorted())
        let id = SHA256.hash(data: identity).withUnsafeBytes { UUID(uuid: $0.loadUnaligned(as: uuid_t.self)) }
        let items = drill.questions.map { FixedExam.Item(question: $0, points: 1, catalogChapter: $0.chapter) }
        try save(FixedExam(id: id, rules: rules, items: items))
    }
    func save(_ paper: FixedExam) throws {
        try PersonalExamArchive.coordinated {
        let path = try url("papers", paper.id)
        if FileManager.default.fileExists(atPath: path.path) { return }
        try JSONEncoder().encode(paper).write(to: path, options: .atomic)
        NotificationCenter.default.post(name: Self.paperSaved, object: root)
            }
    }
    func saveTemplate(_ rules: ExamRules) throws {
        try PersonalExamArchive.coordinated {
        try JSONEncoder().encode(rules).write(to: url("templates", rules.id), options: .atomic)
            }
    }
    func save(_ attempt: inout ExamAttempt) throws {
        try PersonalExamArchive.coordinated {
        let path = try url("attempts", attempt.id)
        if FileManager.default.fileExists(atPath: path.path) {
            let stored = try JSONDecoder().decode(ExamAttempt.self, from: Data(contentsOf: path))
            guard stored.revision == attempt.revision else { throw ExchangeError.invalid("试卷已在另一窗口更新，请重新打开。") }
        }
        var next = attempt
        next.revision += 1
        try JSONEncoder().encode(next).write(to: path, options: .atomic)
        attempt = next
            }
    }
}

struct ExamPool {
    static let sampleSize = 400
    var completeKinds: Set<String> = []
    var counts = [String: Int]()
    var byChapter = [String: [String: Int]]()
    private var chapterNames = [String: [String: String]]()
    private var seen = Set<String>()
    private var sampledCounts = [String: Int]()
    private var samples = [String: [Question]]()
    var recent = Set<String>()
    static func collect(store: Store, sources: [EditionPracticePages.Source], labels: [String: UUID], mistakes: Bool, edition: ApprovedTextbook? = nil, completeKinds: Set<String> = []) async throws -> ExamPool {
        var pool = ExamPool()
        pool.completeKinds = completeKinds
        pool.recent = Set(try await store.recentAttempts().map(\.questionReference))
        for source in sources {
            var after: Int64 = 0
            while true {
                try Task.checkCancellation()
                let rows = try await store.browse(textbook: source.book, after: after, mistakes: mistakes, chapter: source.chapter, topicID: source.topics, hideArchived: true)
                for q in rows {
                    let title = pool.chapterNames[q.textbook]?[q.chapter] ?? edition?.chapter(matching: q.chapter)?.title ?? ChapterDirectory.practiceLabel(q.chapter, edition: labels[source.book])
                    pool.add(q, chapter: title)
                }
                guard rows.count == 50, let last = rows.last else { break }
                after = last.localID
            }
        }
        return pool
    }
    mutating func add(_ q: Question, chapter: String) {
        let row = ExchangeQuestion(question: q)
        guard (try? row.validate()) != nil, seen.insert(row.contentHash).inserted else { return }
        counts[q.kind, default: 0] += 1
        chapterNames[q.textbook, default: [:]][q.chapter] = chapter
        byChapter[chapter, default: [:]][q.kind, default: 0] += 1
        let bucket = q.kind + (recent.contains(q.id) ? "/recent" : "/other")
        sampledCounts[bucket, default: 0] += 1
        let n = samples[bucket, default: []].count
        // Normal papers only need a sample. A large requested allocation needs the full pool for its kind.
        if n < Self.sampleSize || completeKinds.contains(q.kind) { samples[bucket, default: []].append(q) }
        else {
            let i = Int.random(in: 0..<sampledCounts[bucket, default: n])
            if i < n { samples[bucket]![i] = q }
        }
    }
    func draw(_ rules: ExamRules, locked: [FixedExam.Item] = [], excluding: Set<String> = []) -> [FixedExam.Item] {
        let used = Set(locked.map(\.id)).union(excluding)
        var result = [FixedExam.Item]()
        for kind in ExamRules.kinds {
            let chosen = locked.filter { $0.question.kind == kind }
            result += chosen
            var needed = rules.counts[kind, default: 0] - chosen.count
            guard needed > 0 else { continue }
            var coverage = [String: Int]()
            func topic(_ q: Question) -> String { StudyTopic.names(q.knowledge).first ?? q.chapter }
            for item in chosen { coverage[topic(item.question), default: 0] += 1 }
            let fresh = samples[kind + "/other"] ?? []
            let repeated = samples[kind + "/recent"] ?? []
            for group in rules.preferFresh ? [fresh, repeated] : [fresh + repeated] {
                guard needed > 0 else { break }
                let available = group.filter { !used.contains($0.id) }.shuffled()
                let picked: ArraySlice<Question>
                if rules.diversity && needed < available.count {
                    // Interleave topics by their next coverage count. Preserve random order within a round.
                    let ranked = available.enumerated().map { index, q in
                        let name = topic(q)
                        let rank = coverage[name, default: 0]
                        coverage[name] = rank + 1
                        return (rank, index)
                    }.sorted { $0 < $1 }
                    picked = ranked.prefix(needed).map { available[$0.1] }[...]
                } else {
                    picked = available.prefix(needed)
                    if rules.diversity && needed > available.count {
                        for q in picked { coverage[topic(q), default: 0] += 1 }
                    }
                }
                result += picked.map { q in
                    FixedExam.Item(question: q, points: rules.pointsFor(kind), catalogChapter: chapterNames[q.textbook]?[q.chapter])
                }
                needed -= picked.count
            }
        }
        return result
    }
}
