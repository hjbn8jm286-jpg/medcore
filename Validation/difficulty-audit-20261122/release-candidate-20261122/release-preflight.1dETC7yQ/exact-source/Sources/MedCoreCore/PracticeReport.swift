import Foundation
import CSQLite

public struct PracticeReport: Sendable {
    public struct TopicResult: Sendable {
        public let book, topic: String
        public let errors, attempts: Int
    }
    public let distribution: [TopicResult]
    public let totalErrors: Int
    public let book, topic: String
    public let errors, attempts: Int
    public var share: Double { totalErrors == 0 ? 0 : Double(errors) / Double(totalErrors) }
}

public struct FocusedPractice: Sendable {
    public let book, topic: String
    public let questions: [Question]
}

enum PracticeTopic {
    // Fangjixue teaching syllabus, Beijing University of Chinese Medicine, section 1_23d.
    static let family = "脾胃气虚类方剂"
    static let formulas = ["四君子汤", "六君子汤", "异功散", "参苓白术散"]
    static func name(_ q: Question) -> String {
        let terms = StudyTopic.names(q.knowledge)
        let answer = q.options.indices.contains(q.answer) ? q.options[q.answer] : ""
        let primary = [q.knowledge, q.prompt, answer].joined(separator: " ")
        if formulas.contains(where: primary.contains) { return family }
        return terms.first ?? q.chapter
    }
}

extension Store {
    private func attemptCount() throws -> Int {
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, "SELECT count(*) FROM attempts", -1, &stmt, nil) == SQLITE_OK,
              sqlite3_step(stmt) == SQLITE_ROW else { throw StoreError.invalidInput }
        return Int(sqlite3_column_int64(stmt, 0))
    }

    public static let practiceRecorded = Notification.Name("MedCore.practiceRecorded")
    func schedulePracticeReport() {
        NotificationCenter.default.post(name: Self.practiceRecorded, object: folder)
        if let n = reviewMilestoneCount { reviewMilestoneCount = n + 1 }
        else { reviewMilestoneCount = try? attemptCount() }
        guard let n = reviewMilestoneCount, n.isMultiple(of: 100) else { return }
        Task(priority: .background) { _ = try? self.practiceReport() }
    }

    /// Most recently completed block of 100, including uninstalled questions in the denominator.
    public func practiceReport() throws -> PracticeReport? {
        let total = try attemptCount()
        reviewMilestoneCount = total
        guard total >= 100 else { return nil }
        let block = try recentAttempts(skipping: total % 100)
        guard block.count == 100, let end = block.first?.id else { return nil }
        if let cache = reviewBlock, cache.end == end { return cache.report }
        struct Topic: Hashable { let book, name: String }
        let totalErrors = block.filter { !$0.correct }.count
        var groups: [Topic: (errors: Int, attempts: Int)] = [:]
        for (ref, attempts) in Dictionary(grouping: block, by: \.questionReference) {
            guard let q = try resolveQuestion(ref) else { continue }
            let topic = PracticeTopic.name(q)
            guard !topic.isEmpty else { continue }
            let key = Topic(book:q.textbook,name:topic)
            groups[key, default:(0,0)].errors += attempts.filter { !$0.correct }.count
            groups[key, default:(0,0)].attempts += attempts.count
        }
        let ranked = groups.filter { $0.value.errors > 0 }.sorted {
            if $0.value.errors != $1.value.errors { return $0.value.errors > $1.value.errors }
            return ($0.key.book, $0.key.name) < ($1.key.book, $1.key.name)
        }
        let weakest = ranked.first
        let distribution = ranked.map { PracticeReport.TopicResult(book: $0.key.book, topic: $0.key.name,
                                                                     errors: $0.value.errors, attempts: $0.value.attempts) }
        let report = PracticeReport(distribution: distribution, totalErrors:totalErrors, book:weakest?.key.book ?? "",topic:weakest?.key.name ?? "",
                                    errors:weakest?.value.errors ?? 0,attempts:weakest?.value.attempts ?? 0)
        reviewBlock = (end, report)
        return report
    }

    /// Prepare a local drill after repeated errors on distinct questions. A student's
    /// distractor choice alone must never assign an unrelated question to a topic.
    public func focusedPractice() throws -> FocusedPractice? {
        struct Focus: Hashable { let book, topic: String }
        let resources = try installedResources().filter { $0.fileAvailable && $0.questionCount > 0 }
        func identity(_ pack: InstalledResource) -> String { pack.subjectTitle + "/" + (pack.catalogEditionID ?? pack.textbookID.uuidString) }
        var missed = [Focus: Set<String>](), missedRows = [Question]()
        var chosen: Focus?
        for record in try recentAttempts().prefix(20) where !record.correct {
            guard let q = try resolveQuestion(record.questionReference) else { continue }
            let book = resources.first { $0.displayTitle == q.textbook }.map(identity) ?? q.textbook
            let focus = Focus(book: book, topic: PracticeTopic.name(q))
            guard !focus.topic.isEmpty else { continue }
            missed[focus, default: []].insert(q.id)
            missedRows.append(q)
            if missed[focus, default: []].count >= 2 { chosen = focus; break }
        }
        guard let focus = chosen else { return nil }
        let packs = resources.filter { identity($0) == focus.book }
        let books = packs.isEmpty ? [focus.book] : packs.map(\.displayTitle)
        let terms = focus.topic == PracticeTopic.family ? PracticeTopic.formulas : [focus.topic]
        var candidates = [Question](), seen = Set<String>()
        func append(_ q: Question) {
            guard PracticeTopic.name(q) == focus.topic, !q.needsAnswerKey,
                  seen.insert(ExchangeQuestion(question: q).contentHash).inserted else { return }
            candidates.append(q)
        }
        let archived = Set(try archivedQuestions().map(\.id))
        for q in missedRows where books.contains(q.textbook) && !archived.contains(q.id) { append(q) }
        for book in books {
            for term in terms {
                for q in try browse(textbook: book, search: term, hideArchived: true) { append(q) }
            }
            let points = try topics(textbook: book).filter { terms.contains($0.name) }
            if !points.isEmpty {
                for q in try browse(textbook: book, topicID: points.map(\.id).joined(separator: ","), hideArchived: true) { append(q) }
            }
        }
        guard !candidates.isEmpty else { return nil }
        let errors = missed[focus] ?? []
        let sorted = candidates.sorted { lhs, rhs in
            if errors.contains(lhs.id) != errors.contains(rhs.id) { return errors.contains(lhs.id) }
            return (lhs.textbook, lhs.localID) < (rhs.textbook, rhs.localID)
        }
        return FocusedPractice(book: packs.first?.subjectTitle ?? focus.book, topic: focus.topic, questions: Array(sorted.prefix(10)))
    }

    public func mistakeMaterial(book: String, topic: String = "", references: Set<String>? = nil) throws -> String {
        var evidence: [String] = []
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT response FROM attempts WHERE id=?", -1, &statement, nil) == SQLITE_OK else { throw StoreError.invalidInput }
        defer { sqlite3_finalize(statement) }
        for attempt in try recentAttempts() where !attempt.correct && (references?.contains(attempt.id) ?? true) {
            guard let q = try resolveQuestion(attempt.questionReference), q.textbook == book,
                  topic.isEmpty || PracticeTopic.name(q) == topic || StudyTopic.names(q.knowledge).contains(topic) || q.chapter == topic else { continue }
            let actual: String
            if q.kind == "单选" {
                actual = q.options.indices.contains(attempt.choice) ? q.options[attempt.choice] : "未答"
            } else {
                sqlite3_reset(statement)
                _ = attempt.id.withCString { sqlite3_bind_text(statement,1,$0,-1,unsafeBitCast(-1,to:sqlite3_destructor_type.self)) }
                guard sqlite3_step(statement) == SQLITE_ROW, let raw = sqlite3_column_text(statement, 0),
                      let record = try? JSONDecoder().decode(RecordedResponse.self, from: Data(String(cString:raw).utf8)) else { continue }
                if ["判断","多选"].contains(q.kind) {
                    let choices = record.selectedIndices.filter(q.options.indices.contains).map { q.options[$0] }
                    actual = choices.isEmpty ? "未答" : choices.joined(separator: "、")
                } else { actual = record.text.isEmpty ? "未答" : record.text }
            }
            let key = ["单选","多选","判断"].contains(q.kind)
                ? (q.answerIndices ?? [q.answer]).filter(q.options.indices.contains).map { q.options[$0] }.joined(separator: "、")
                : q.answerText ?? ""
            evidence.append(["记录 " + String(evidence.count + 1), q.prompt, "实际作答：" + actual,
                             "题库参考答案：" + key, "原解析：" + q.explanation].joined(separator:"\n"))
            if evidence.count == 6 { break }
        }
        return evidence.joined(separator:"\n\n")
    }
}
