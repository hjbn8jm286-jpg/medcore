import Foundation
import CSQLite

public struct FocusLesson: Sendable {
    public let book, topic, edition, material: String
    public let diagnosticQuestion: String
    public let attempts, errors: Int
    public let questions: [Question]
    let reserve: [String]
}

public struct FocusCheckpoint: Codable, Sendable, Identifiable {
    public let id: UUID
    public let book, topic, edition: String
    public let completed: Date
    public let correct, count: Int
    let reserve: [String]
    public var due: Date { completed.addingTimeInterval(3 * 86400) }
    public var end: Date { completed.addingTimeInterval(7 * 86400) }
}

public struct FocusFollowUp: Sendable {
    public let checkpoint: FocusCheckpoint
    public let correct, answered: Int
    public let available: [Question]
}

extension Store {
    private func firstFocusAttempt(_ ref: String) throws -> (Date, Bool)? {
        var s: OpaquePointer?
        defer { sqlite3_finalize(s) }
        guard sqlite3_prepare_v2(db, "SELECT created,correct FROM attempts WHERE question_id=? ORDER BY created,id LIMIT 1", -1, &s,nil) == SQLITE_OK else { throw StoreError.invalidInput }
        return try ref.withCString {
            sqlite3_bind_text(s,1,$0,-1,nil)
            switch sqlite3_step(s) {
            case SQLITE_ROW: return (Date(timeIntervalSince1970: sqlite3_column_double(s,0)),sqlite3_column_int(s,1) != 0)
            case SQLITE_DONE: return nil
            default: throw StoreError.invalidInput
            }
        }
    }

    public func focusLesson(book: String, edition: String = "") throws -> FocusLesson? {
        guard !book.isEmpty else { return nil }
        struct GroupKey: Hashable { let topic, edition: String }
        typealias Entry = (q: Question, attempt: AttemptRecord)
        var groups: [GroupKey:[Entry]] = [:]
        let archived = Set(try archivedQuestions().map(\.id))
        let packEdition = try installedResources().first { $0.displayTitle == book }?.catalogEditionID ?? ""
        for attempt in try recentAttempts().prefix(20) {
            guard let q = try resolveQuestion(attempt.questionReference), q.textbook == book,
                  ["单选","多选","判断"].contains(q.kind), !q.needsAnswerKey, !archived.contains(q.id) else { continue }
            let topic = PracticeTopic.name(q)
            let version = q.catalogEditionID ?? packEdition
            guard !topic.isEmpty, edition.isEmpty || version == edition else { continue }
            groups[GroupKey(topic: topic, edition: version), default: []].append((q,attempt))
        }
        func distinctMisses(_ rows: [Entry]) -> Int {
            Set(rows.filter { !$0.attempt.correct }.map { ExchangeQuestion(question:$0.q).contentHash }).count
        }
        let ranked = groups.filter { distinctMisses($0.value) >= 2 }.sorted {
            let a = distinctMisses($0.value), b = distinctMisses($1.value)
            return a == b ? $0.value[0].attempt.created > $1.value[0].attempt.created : a > b
        }
        guard let (key, entries) = ranked.first else { return nil }
        let misses = entries.filter { !$0.attempt.correct }
        let pending = try focusFollowUps(book: book).filter { $0.checkpoint.end >= Date() }
        let held = Set(pending.flatMap { $0.checkpoint.reserve })
        var pool: [Question] = [], seen = Set<String>()
        var aliases: [String: Set<String>] = [:]
        func append(_ q: Question) {
            guard (q.catalogEditionID ?? packEdition) == key.edition, PracticeTopic.name(q) == key.topic,
                  ["单选","多选","判断"].contains(q.kind), !q.needsAnswerKey, !archived.contains(q.id) else { return }
            let hash = ExchangeQuestion(question: q).contentHash
            aliases[hash, default: []].insert(q.id)
            guard seen.insert(hash).inserted else { return }
            pool.append(q)
        }
        for row in misses { append(row.q) }
        // Page through the bank so a relevant item beyond the first browse page is eligible.
        var cursor: Int64 = 0
        repeat {
            try Task.checkCancellation()
            let page = try browse(textbook:book, after:cursor, hideArchived:true)
            guard let next = page.last?.localID, next > cursor else { break }
            for q in page { append(q) }
            cursor = next
        } while true
        pool.sort { $0.medicallyReviewed == $1.medicallyReviewed ? $0.localID < $1.localID : $0.medicallyReviewed }
        let comparisonTerms = ["组成", "主治", "功效", "结构", "位置", "走行"]
        let recurring = comparisonTerms.first { term in
            Set(misses.filter { $0.q.prompt.contains(term) }.map { $0.q.id }).count >= 2
        }
        let diagnostic: String
        if let term = recurring {
            diagnostic = "这几道错题都问到了“" + term + "”。选答案时，你用的是哪条线索？它能排除你选的那个选项吗？"
        } else {
            diagnostic = "回看最近一道错题，你是根据题干里的哪个词选了这个答案？"
        }
        var fresh = [Question](), familiar = [Question]()
        for q in pool {
            let refs = aliases[ExchangeQuestion(question: q).contentHash] ?? [q.id]
            guard held.isDisjoint(with: refs) else { continue }
            if try refs.contains(where: { try firstFocusAttempt($0) != nil }) { familiar.append(q) }
            else if refs.count == 1 { fresh.append(q) }
            else { familiar.append(q) }

        }
        // Use a new diagnostic first when possible. Keep some unseen material for delayed recall.
        if let term = recurring, let index = fresh.firstIndex(where: { $0.prompt.contains(term) }) {
            fresh.insert(fresh.remove(at: index), at: 0)
        }
        let minimumForPractice = min(5, fresh.count + familiar.count)
        let reservedCount = min(5, fresh.count / 2, fresh.count + familiar.count - minimumForPractice)
        let reserve = fresh.suffix(reservedCount)
        let questions = Array((Array(fresh.dropLast(reservedCount)) + familiar).prefix(5))
        guard !questions.isEmpty else { return nil }
        let evidence = try mistakeMaterial(book:book, topic:key.topic, references:Set(misses.map { $0.attempt.id }))
        return FocusLesson(book:book,topic:key.topic,edition:key.edition,material:evidence,diagnosticQuestion:diagnostic,attempts:entries.count,
                           errors:misses.count,questions:questions,reserve:reserve.map(\.id))
    }

    func ensureFocusHistory() throws {
        try DatabaseMigrations.execute(db, "CREATE TABLE IF NOT EXISTS focus_reviews(id TEXT PRIMARY KEY, completed REAL NOT NULL, record BLOB NOT NULL)")
    }
    public func finishFocus(_ lesson: FocusLesson, id: UUID, answers: [String:Bool], now: Date = Date()) throws {
        let ids = Set(lesson.questions.map(\.id))
        guard !ids.isEmpty, ids == Set(answers.keys) else { throw StoreError.invalidInput }
        let cp = FocusCheckpoint(id:id, book:lesson.book, topic:lesson.topic, edition:lesson.edition, completed:now,
                                 correct:answers.values.filter { $0 }.count,count:ids.count,reserve:lesson.reserve)
        try ensureFocusHistory()
        var s: OpaquePointer?
        defer { sqlite3_finalize(s) }
        guard sqlite3_prepare_v2(db,"INSERT INTO focus_reviews VALUES(?,?,?) ON CONFLICT(id) DO NOTHING",-1,&s,nil) == SQLITE_OK else { throw StoreError.invalidInput }
        let data = try JSONEncoder().encode(cp)
        try cp.id.uuidString.withCString { key in
            sqlite3_bind_text(s,1,key,-1,nil)
            sqlite3_bind_double(s,2,now.timeIntervalSince1970)
            try data.withUnsafeBytes {
                sqlite3_bind_blob(s,3,$0.baseAddress,Int32($0.count),nil)
                guard sqlite3_step(s) == SQLITE_DONE else { throw StoreError.invalidInput }
            }
        }
    }
    public func focusFollowUps(book: String? = nil, now: Date = Date()) throws -> [FocusFollowUp] {
        try ensureFocusHistory()
        var s: OpaquePointer?
        defer { sqlite3_finalize(s) }
        guard sqlite3_prepare_v2(db,"SELECT record FROM focus_reviews ORDER BY completed DESC",-1,&s,nil) == SQLITE_OK else { throw StoreError.invalidInput }
        let archived = Set(try archivedQuestions().map(\.id))
        var results = [FocusFollowUp]()
        while true {
            switch sqlite3_step(s) {
            case SQLITE_DONE: return results
            case SQLITE_ROW: break
            default: throw StoreError.invalidInput
            }
            guard let bytes = sqlite3_column_blob(s,0) else { throw StoreError.invalidInput }
            let cp = try JSONDecoder().decode(FocusCheckpoint.self,from:Data(bytes:bytes,count:Int(sqlite3_column_bytes(s,0))))
            guard book == nil || cp.book == book else { continue }
            var available = [Question](), correct = 0, answered = 0
            for ref in cp.reserve {
                if let (date, hit) = try firstFocusAttempt(ref) {
                    if date >= cp.due && date <= min(now,cp.end) { answered += 1; if hit { correct += 1 } }
                } else if now <= cp.end, !archived.contains(ref), let q = try resolveQuestion(ref), !q.needsAnswerKey {
                    available.append(q)
                }
            }
            results.append(FocusFollowUp(checkpoint:cp, correct:correct, answered:answered, available:available))
        }
    }
}
