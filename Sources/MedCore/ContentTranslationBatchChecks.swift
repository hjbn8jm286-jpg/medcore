#if DEBUG
import Foundation
import Translation
import MedCoreCore

/// Offline coverage/pilot verification only. Nothing here runs during ordinary reading.
@MainActor enum ContentTranslationBatchChecks {
    struct Book { let edition: String; let pages: [Int: String] }
    enum Failure: Error { case invalid(String) }
    typealias Translate = ([String], String) async throws -> [String]
    static let maxItems = 24
    static let maxItemBytes = 24_000
    static let maxChunkBytes = 48_000

    /// Share exact reader field boundaries. Never silently truncate a source field.
    static func chunks(_ fields: [String]) throws -> [[String]] {
        var chunks = [[String]](), current = [String](), bytes = 0
        for (index, field) in fields.enumerated() {
            let size = field.utf8.count
            guard size <= maxItemBytes else { throw Failure.invalid("oversized field at index \(index)") }
            if current.count == maxItems || bytes + size > maxChunkBytes {
                chunks.append(current)
                current = []; bytes = 0
            }
            current.append(field)
            bytes += size
        }
        if !current.isEmpty { chunks.append(current) }
        return chunks
    }

    /// Supply the exact audited bank (not a legacy fixture), with each identifier and its distinct display strings.
    static func audit(books: [Book], questions: [(id: String, fields: [String])]?, translate: Translate) async throws {
        guard books.count == 2, Set(books.map(\.edition)).count == 2,
              Dictionary(uniqueKeysWithValues: books.map { ($0.edition, $0.pages.count) }) == ["9787524700302":244,"9787524703235":194]
        else { throw Failure.invalid("edition/page coverage") }
        if let questions {
            guard questions.count == 312, Set(questions.map(\.id)).count == questions.count,
                  questions.allSatisfy({ !$0.fields.isEmpty })
            else { throw Failure.invalid("distinct question coverage") }
        }
        var pageRequests = 0, pageChunks = 0, questionFields = 0, questionChunks = 0
        var changedHant = 0, checkedPages = 0, totalHantBytes = 0
        var sample = [String]()
        let clock = ContinuousClock()
        let started = clock.now
        for book in books {
            var bookSample: String?
            for page in book.pages.keys.sorted() {
                try Task.checkCancellation()
                guard let original = book.pages[page], !original.isEmpty else { throw Failure.invalid("empty page") }
                let plan = ReaderContentSegments.plan(original)
                let pageGroups = try chunks(plan.requests)
                pageRequests += plan.requests.count; pageChunks += pageGroups.count
                if bookSample == nil { bookSample = plan.requests.first(where: { (45...120).contains($0.count) }) }
                let variants = try await translate([original], "zh-Hant")
                guard variants.count == 1, let result = variants.first,
                      original.filter({$0 == "\n"}).count == result.filter({$0 == "\n"}).count,
                      original.filter({$0 == "|"}).count == result.filter({$0 == "|"}).count
                else { throw Failure.invalid("Hant page structure mismatch") }
                changedHant += result != original ? 1 : 0
                totalHantBytes += result.utf8.count; checkedPages += 1
            }
            if let bookSample { sample.append(bookSample) }
        }
        let hanTime = started.duration(to: clock.now)
        for q in questions ?? [] {
            let visible = q.fields.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            questionFields += visible.count
            questionChunks += try chunks(visible).count
        }
        print("readerPages=\(checkedPages) pageRequests=\(pageRequests) pageChunks=\(pageChunks) questionCount=\(questions?.count.description ?? "not checked") questionFields=\(questionFields) questionChunks=\(questionChunks)")
        print("hantPagesChecked=\(checkedPages) hantPagesChanged=\(changedHant) hantOutputBytes=\(totalHantBytes) duration=\(hanTime)")
        try await pilot(sample: sample, translate: translate)
    }

    static func pilot(sample: [String], translate: Translate) async throws {
        guard sample.count == 2,
              sample.allSatisfy({ (1...150).contains($0.count) })
        else { throw Failure.invalid("pilot must use two short sections only") }
        guard #available(macOS 26.0, *) else { return }
        let availability = LanguageAvailability()
        for target in ["en","fr","ar"] {
            guard await availability.status(from: .init(identifier:"zh-Hans"), to: .init(identifier:target)) == .installed else {
                print("pilot \(target): not installed; skipped")
                continue
            }
            let clock = ContinuousClock()
            let start = clock.now
            do {
                let output = try await translate(sample, target)
                guard output.count == 2, zip(output, sample).allSatisfy({ !$0.0.isEmpty && $0.0 != $0.1 })
                else { throw Failure.invalid("unexpected pilot result shape") }
                print("pilot \(target): parts=\(output.count) inputBytes=\(sample.reduce(0){$0+$1.utf8.count}) outputBytes=\(output.reduce(0){$0+$1.utf8.count}) duration=\(start.duration(to:clock.now))")
            } catch is CancellationError { throw CancellationError() }
            catch { print("pilot \(target): local output failed; duration=\(start.duration(to:clock.now)); no excerpt logged") }
        }
    }

    static func synthetic() throws {
        let input = (0..<60).map { "field-\($0)" }
        let groups = try chunks(input)
        guard groups.map(\.count) == [24,24,12], groups.flatMap({$0}) == input,
              try chunks([String(repeating:"x",count:24_000),String(repeating:"y",count:24_000),"z"]).map(\.count) == [2,1],
              try chunks([]).isEmpty
        else { throw Failure.invalid("batch loss, ordering, or limit") }
        do {
            _ = try chunks([String(repeating:"x",count:24_001)])
            throw Failure.invalid("oversized field accepted")
        } catch Failure.invalid(let why) where why.hasPrefix("oversized field") {}
        print("synthetic count, ordering, byte ceilings, and oversized field rejection passed")
    }
}


@MainActor func checkContentTranslationBatchPilot() async throws {
    try ContentTranslationBatchChecks.synthetic()
    let tcm = try LocalIllustratedTextbook.load()
    let root = try LocalTextbookOriginal.root()
    let bytes = try Data(contentsOf: LocalTextbookOriginal.versionFile(in: root, latest: true))
    guard LocalIllustratedTextbook.digest(bytes) == LocalTextbookOriginal.cleanReadingSHA else {
        throw ContentTranslationBatchChecks.Failure.invalid("unexpected anatomy source revision")
    }
    let anatomy = try LocalTextbookOriginal.parse(bytes)
    let books = [
        ContentTranslationBatchChecks.Book(edition: LocalTextbookOriginal.edition, pages: anatomy.pages),
        ContentTranslationBatchChecks.Book(edition: LocalIllustratedTextbook.edition, pages: tcm.document.pages)
    ]
    try await ContentTranslationBatchChecks.audit(books:books, questions: nil) { texts,target in
        try await OnDeviceContentTranslation.translate(texts:texts,target:target)
    }
}

// Explicit diagnostics entrypoint; production startup never reads an external fixture.
@MainActor func checkContentTranslationCorpus(data: Data, language: String = "zh-Hant") async throws {
    struct Inventory: Decodable { let questions: [Question] }
    struct Unit {
        let identity: String
        let group: String?
        let fields: [String]
    }
    guard ["zh-Hant", "en", "fr", "ar"].contains(language), data.count <= 10_000_000 else {
        throw ContentTranslationBatchChecks.Failure.invalid("unsupported corpus language or inventory size")
    }
    let inventory = try JSONDecoder().decode(Inventory.self, from: data)
    let questions = inventory.questions
    guard questions.count == 312, Set(questions.map(\.id)).count == 312 else {
        throw ContentTranslationBatchChecks.Failure.invalid("expected 312 unique question IDs")
    }
    let questionFingerprints = questions.map { VerifiedTextbookLinks.fingerprint($0) }
    guard Set(questionFingerprints).count == 312 else {
        throw ContentTranslationBatchChecks.Failure.invalid("expected 312 distinct question fingerprints")
    }
    let root = try LocalTextbookOriginal.root()
    let originalFile = LocalTextbookOriginal.versionFile(in: root, latest: true)
    let bytes = try Data(contentsOf: originalFile)
    guard LocalIllustratedTextbook.digest(bytes) == LocalTextbookOriginal.cleanReadingSHA else {
        throw ContentTranslationBatchChecks.Failure.invalid("unexpected anatomy original revision")
    }
    let anatomy = try LocalTextbookOriginal.parse(bytes)
    let tcm = try LocalIllustratedTextbook.load().document
    guard Set(anatomy.pages.keys) == Set(1...244), Set(tcm.pages.keys) == Set(1...194) else {
        throw ContentTranslationBatchChecks.Failure.invalid("edition page inventory incomplete")
    }
    let books = [(LocalTextbookOriginal.edition, anatomy), (LocalIllustratedTextbook.edition, tcm)]
    let pages = books.flatMap { edition, doc in
        doc.pages.keys.sorted().map { number in
            Unit(identity: "edition:\(edition):page:\(number)", group: nil,
                 fields: ReaderContentSegments.plan(doc.pages[number] ?? "").requests)
        }
    }
    let questionUnits = zip(questions, questionFingerprints).map { q, fingerprint in
        Unit(identity: "question:" + q.id, group: "question-content:" + fingerprint,
             fields: ContentAdaptationCoordinator.fields(q))
    }
    let units = pages + questionUnits
    let queue = ContentAdaptationCoordinator.shared
    queue.beginInventory(language)
    queue.resume()
    let generation = queue.scanID
    defer {
        if queue.scanID == generation {
            queue.isScanning = false
            if Task.isCancelled { queue.cancel() }
        }
    }
    for unit in units {
        try await queue.enqueueWaiting(identity: unit.identity, texts: unit.fields, language: language, group: unit.group, generation: generation)
    }
    queue.isScanning = false
    try await ContentAdaptationCoordinator.drain()
    guard !queue.persistenceFailed, queue.physicalRecordCount == units.count else {
        throw ContentTranslationBatchChecks.Failure.invalid("ledger persistence or physical record count")
    }
    func coverage(_ units: [Unit]) throws -> (complete: Int, fields: Int, cached: Int) {
        var complete = 0, fields = 0, cached = 0
        for unit in units {
            try Task.checkCancellation()
            let expected = unit.fields.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.count
            let available = ContentTranslationCache.shared.cachedFieldCount(texts: unit.fields, target: language)
            let hash = ContentAdaptationCoordinator.Queue.sourceHash(unit.fields + [unit.group ?? unit.identity])
            guard let record = queue.record(identity: unit.identity, language: language), record.sourceHash == hash else {
                throw ContentTranslationBatchChecks.Failure.invalid("missing or mismatched persisted ledger record")
            }
            if record.status == .complete {
                guard expected == available else {
                    throw ContentTranslationBatchChecks.Failure.invalid("ledger completion disagrees with verified cache")
                }
                complete += 1
            }
            fields += expected; cached += available
        }
        return (complete, fields, cached)
    }
    let pageCoverage = try coverage(pages)
    let questionCoverage = try coverage(questionUnits)
    let summary = queue.summary
    guard try Data(contentsOf: originalFile) == bytes,
          try LocalIllustratedTextbook.load().document.pages == tcm.pages,
          try JSONDecoder().decode(Inventory.self, from: data).questions.map({ VerifiedTextbookLinks.fingerprint($0) }) == questionFingerprints
    else { throw ContentTranslationBatchChecks.Failure.invalid("source or key fingerprint changed") }
    print("Corpus \(language): pages=\(pageCoverage.complete)/438 (\(pageCoverage.cached)/\(pageCoverage.fields) fields), questions=\(questionCoverage.complete)/312 (\(questionCoverage.cached)/\(questionCoverage.fields) fields), records=\(queue.physicalRecordCount), pending=\(summary.pending), unavailable=\(summary.unavailable), failed=\(summary.failed)")
    if language == "zh-Hant", pageCoverage.complete != 438 || questionCoverage.complete != 312 {
        throw ContentTranslationBatchChecks.Failure.invalid("traditional corpus incomplete")
    }
}

@MainActor func checkContentTranslationFieldStatus(data:Data) throws {
    struct Inventory:Decodable {let questions:[Question]}
    let rows=try JSONDecoder().decode(Inventory.self,from:data).questions
    guard rows.count==312 else {throw ContentTranslationBatchChecks.Failure.invalid("expected312")}
    let groups:[(String,[String])]=[("prompts",rows.map(\.prompt)),("options",rows.flatMap(\.options)),("explanations",rows.map(\.explanation)),("referenceText",rows.compactMap(\.answerText)),("scoringPoints",rows.flatMap{$0.scoringPoints ?? []})]
    for language in ["zh-Hant","en","fr","ar"] {
        let counts=groups.map {name,fields in
            let values=fields.filter{!$0.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty}
            return "\(name)=\(ContentTranslationCache.shared.cachedFieldCount(texts:values,target:language))/\(values.count)"
        }
        print("Question cache \(language): \(counts.joined(separator:", "))")
    }
}
#endif
