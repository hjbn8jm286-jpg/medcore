import Foundation
import CryptoKit
import Observation
import MedCoreCore

/// Automatic display preparation only. No canonical content, answers, sync state or
/// exports are written. Re-enumeration supplies live source after a restart; a ledger
/// entry never resurrects deleted content or a stale source revision.
@MainActor enum ContentAdaptationCoordinator {
    enum Priority { case background, visible }
    enum PersistenceFailure: Error { case cacheReadbackMissing }
    static let shared = makeShared()
    private static func makeShared() -> Queue {
        Queue(root: ContentTranslationCache.defaultRoot.deletingLastPathComponent().appendingPathComponent("MedCoreContentAdaptation", isDirectory: true), cached: { texts, language in
            ContentTranslationCache.shared.cachedFieldCount(texts: texts, target: language) == texts.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.count
        }) { texts, language in
            _ = try await ContentTranslationCache.shared.translate(texts: texts, target: language)
            let expected = texts.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.count
            guard ContentTranslationCache.shared.cachedFieldCount(texts: texts, target: language) == expected else {
                throw PersistenceFailure.cacheReadbackMissing
            }
        }
    }
    @discardableResult static func prewarm(identity: String, texts: [String], language: String, priority: Priority = .background) -> Bool {
        shared.enqueue(identity: identity, texts: texts, language: language, priority: priority)
    }
    @discardableResult static func prewarm(question: Question, language: String, priority: Priority = .visible) -> Bool {
        shared.enqueue(identity: "question:" + question.id, texts: fields(question), language: language, priority: priority, group: "question-content:" + VerifiedTextbookLinks.fingerprint(question))
    }
    nonisolated static func fields(_ q: Question) -> [String] {
        // Source fields, never a generated answer or a numeric answer-key rewrite.
        [q.prompt] + q.options + [q.explanation, q.answerText ?? ""] + (q.scoringPoints ?? [])
    }
    /// Locally supplied scope receipt; no exclusion data is embedded in the app or shared.
    private final class ExclusionCache: @unchecked Sendable {
        static let shared = ExclusionCache()
        private let lock = NSLock()
        private var mtime: Date?
        private var items: [(id: String, fingerprint: String)] = []
        func contains(id: String, fingerprint: String) -> Bool {
            let url = ContentTranslationCache.defaultRoot.deletingLastPathComponent().appendingPathComponent("MedCoreContentScope/exclusions.json")
            let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
            let current = attributes?[.modificationDate] as? Date
            lock.lock()
            if current != mtime {
                mtime = current
                items = []
                if let attributes, attributes[.type] as? FileAttributeType == .typeRegular,
                   let size = attributes[.size] as? NSNumber, size.intValue <= 100_000,
                   let data = try? Data(contentsOf: url) {
                    struct Receipt: Decodable { struct Item: Decodable { let id: String; let fingerprint: String }; let excluded: [Item] }
                    if let receipt = try? JSONDecoder().decode(Receipt.self, from: data) {
                        items = receipt.excluded.map { ($0.id, $0.fingerprint) }
                    }
                }
            }
            let found = items.contains { $0.id == id && $0.fingerprint == fingerprint }
            lock.unlock()
            return found
        }
    }
    nonisolated static func excludedExisting(_ question: Question) -> Bool {
        ExclusionCache.shared.contains(id: question.id, fingerprint: VerifiedTextbookLinks.fingerprint(question))
    }
    static func cancel() { shared.cancel() }
    static func pause() { shared.pause() }
    static func resume() { shared.resume() }
    static func drain() async throws {
        while shared.pendingCount > 0 || shared.isScanning { try Task.checkCancellation(); try await Task.sleep(for: .milliseconds(50)) }
    }
    static func retryUnavailable() { shared.blockedLanguages.removeAll() }

    /// Caller must supply a document already validated by its edition importer.
    /// Uses the reader's exact line/table-cell segmentation for cache reuse.
    static func prewarm(document: TextbookOriginalPages?, editionID: String, language: String) async throws {
        guard let document, !editionID.isEmpty else { return }
        try Task.checkCancellation()
        shared.select(language)
        let generation = shared.scanID
        for number in document.pages.keys.sorted() {
            try Task.checkCancellation()
            let page = document.pages[number] ?? ""
            let (texts, cached) = await Task.detached(priority: .utility) {
                let texts = ReaderContentSegments.plan(page).requests
                let count = texts.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.count
                return (texts, ContentTranslationCache.shared.cachedFieldCount(texts: texts, target: language) == count)
            }.value
            try await shared.enqueueWaiting(identity: "edition:\(editionID):page:\(number)", texts: texts, language: language, generation: generation, alreadyCached: cached)
        }
    }

    /// One bounded producer, cancellable by the caller on import/locale changes.
    /// Store returns cursor pages; no raw database access and no million-row array.
    static func rescan(store: Store, language: String) async throws {
        guard language != "zh-Hans", InterfaceLanguage.codes.contains(language) else { shared.cancel(); return }
        shared.beginInventory(language)
        let scanID = shared.scanID
        defer { if shared.scanID == scanID { shared.isScanning = false } }
        for book in try await store.textbooks() {
            var cursor: Int64 = 0
            while true {
                try Task.checkCancellation()
                let rows = try await store.page(textbook: book, after: cursor)
                guard !rows.isEmpty else { break }
                let prepared = await Task.detached(priority: .utility) {
                    rows.map { question in
                        let texts = fields(question)
                        let nonblank = texts.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.count
                        return (
                            identity: "question:" + question.id,
                            texts: texts,
                            group: "question-content:" + VerifiedTextbookLinks.fingerprint(question),
                            excluded: excludedExisting(question),
                            cached: ContentTranslationCache.countCachedFields(texts: texts, target: language) == nonblank
                        )
                    }
                }.value
                for item in prepared {
                    try Task.checkCancellation()
                    if item.excluded { continue }
                    try await shared.enqueueWaiting(identity: item.identity, texts: item.texts, language: language, group: item.group, generation: scanID, alreadyCached: item.cached)
                }
                guard let next = rows.last?.localID, next > cursor else { break }
                cursor = next
                await Task.yield()
            }
        }
        try Task.checkCancellation()
        guard shared.language == language, shared.scanID == scanID else { throw CancellationError() }
        // Only the two existing pinned loaders. Other edition importers can call
        // prewarm(document:editionID:language:) once their own validation succeeds.
        if let root = try? LocalTextbookOriginal.root() {
            let file = LocalTextbookOriginal.file(in: root)
            if let size = try? file.resourceValues(forKeys: [.fileSizeKey, .isSymbolicLinkKey]), size.isSymbolicLink != true,
               let count = size.fileSize, count <= 10_000_000,
               let data = try? Data(contentsOf: file),
               let range = LocalTextbookOriginal.acceptedPages(hash: Queue.digest(data)),
               let document = try? LocalTextbookOriginal.parse(data), Set(document.pages.keys) == Set(range) {
                try await prewarm(document: document, editionID: LocalTextbookOriginal.edition, language: language)
            }
        }
        try Task.checkCancellation()
        guard shared.language == language, shared.scanID == scanID else { throw CancellationError() }
        if let loaded = try? LocalIllustratedTextbook.load() {
            try await prewarm(document: loaded.document, editionID: LocalIllustratedTextbook.edition, language: language)
        }
    }

    @MainActor @Observable final class Queue {
        enum Status: String, Codable { case pending, complete, unavailable, failed }
        struct Record: Codable {
            let version: Int
            let identity, sourceHash, language: String
            var group: String? = nil
            var status: Status
        }
        private struct Job {
            let token: UUID
            let record: Record
            let texts: [String]
            let priority: Priority
        }
        typealias Translate = @MainActor ([String], String) async throws -> Void
        let root: URL
        private let translate: Translate
        private let cached: @MainActor ([String], String) -> Bool
        private var jobs: [String: Job] = [:]
        private var order: [String] = []
        private var worker: Task<Void, Never>?
        private var active: (key: String, token: UUID)?
        private(set) var language = ""
        var blockedLanguages = Set<String>()
        private(set) var persistenceFailed = false
        private var statuses: [String: Status] = [:]
        private var groups: [String: String] = [:]
        private(set) var paused = false
        var isScanning = false
        var scanID = UUID()
        struct Summary { let language: String; let complete, pending, unavailable, failed: Int; let scanning, paused: Bool }
        var summary: Summary {
            let grouped = Dictionary(grouping: statuses.keys, by: { groups[$0] ?? $0 })
            let unique = grouped.values.map { keys -> Status in
                let values = keys.compactMap { statuses[$0] }
                if values.contains(.failed) { return .failed }
                if values.contains(.unavailable) { return .unavailable }
                if values.contains(.pending) { return .pending }
                return .complete
            }
            return Summary(language: language, complete: unique.filter { $0 == .complete }.count,
                    pending: unique.filter { $0 == .pending }.count,
                    unavailable: unique.filter { $0 == .unavailable }.count,
                    failed: unique.filter { $0 == .failed }.count, scanning: isScanning, paused: paused)
        }
        var physicalRecordCount: Int { statuses.count }
        var pendingCount: Int { jobs.count }
        private let maximumQueued = 128
        init(root: URL, cached: @escaping @MainActor ([String], String) -> Bool = { _, _ in false }, translator: @escaping Translate) { self.root = root; self.cached = cached; self.translate = translator }
        static func digest(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }
        static func sourceHash(_ texts: [String]) -> String { digest((try? JSONEncoder().encode(texts)) ?? Data()) }
        private func key(_ identity: String, _ language: String) -> String { Self.digest(Data((identity + "\u{1e}" + language).utf8)) }
        func record(identity: String, language: String) -> Record? {
            let file = root.appendingPathComponent(key(identity, language)).appendingPathExtension("json")
            guard let data = try? Data(contentsOf: file), data.count < 16_384,
                  let value = try? JSONDecoder().decode(Record.self, from: data), value.version == 1,
                  value.identity == identity, value.language == language else { return nil }
            return value
        }
        private func save(_ record: Record) {
            statuses[key(record.identity, record.language)] = record.status
            groups[key(record.identity, record.language)] = record.group ?? record.identity
            do {
                try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                var directory = root; var values = URLResourceValues(); values.isExcludedFromBackup = true; try directory.setResourceValues(values)
                let file = root.appendingPathComponent(key(record.identity, record.language)).appendingPathExtension("json")
                try JSONEncoder().encode(record).write(to: file, options: .atomic)
                try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
            } catch { persistenceFailed = true }
        }
        func select(_ newLanguage: String) {
            guard language != newLanguage else { return }
            cancel(); language = newLanguage; statuses.removeAll(); groups.removeAll()
        }
        func beginInventory(_ language: String) {
            select(language); cancel(); statuses.removeAll(); groups.removeAll(); scanID = UUID(); isScanning = true
        }
        func pause() {
            paused = true
            if let active { order.removeAll { $0 == active.key }; order.insert(active.key, at: 0) }
            worker?.cancel(); worker = nil; active = nil
        }
        func resume() { paused = false; pump() }
        func cancel() {
            worker?.cancel(); worker = nil; active = nil
            jobs.removeAll(); order.removeAll()
        }
        @discardableResult func enqueue(identity: String, texts: [String], language target: String, priority: Priority = .background, group: String? = nil, alreadyCached: Bool? = nil) -> Bool {
            guard !identity.isEmpty, identity.utf8.count < 4000, InterfaceLanguage.codes.contains(target) else { return true }
            select(target)
            guard target != "zh-Hans" else { return true }
            let k = key(identity, target), hash = Self.sourceHash(texts + [group ?? identity])
            if let existing = jobs[k], existing.record.sourceHash == hash {
                if priority == .visible { order.removeAll { $0 == k }; order.insert(k, at: 0) }
                return true
            }
            if jobs[k] == nil, jobs.count >= maximumQueued { return false }
            // Invalidate a superseded job before even a cached/blocked fast path.
            // Otherwise its late completion could overwrite the newer checkpoint.
            if jobs[k] != nil {
                jobs.removeValue(forKey: k); order.removeAll { $0 == k }
                if active?.key == k { worker?.cancel(); worker = nil; active = nil }
            }
            defer { pump() }
            var record = Record(version: 1, identity: identity, sourceHash: hash, language: target, group: group, status: .pending)
            guard texts.count <= 4000, texts.allSatisfy({ $0.utf8.count <= 24_000 }), texts.reduce(0, { $0 + $1.utf8.count }) <= 120_000 else {
                record.status = .failed; save(record); return true
            }
            if alreadyCached ?? cached(texts, target) {
                let k = key(identity, target)
                if statuses[k] == .complete { return true }
                record.status = .complete
                statuses[k] = .complete
                groups[k] = group ?? identity
                return true
            }
            if blockedLanguages.contains(target) { record.status = .unavailable; save(record); return true }
            if priority == .visible, let active, jobs[active.key]?.priority == .background {
                order.removeAll { $0 == active.key }; order.insert(active.key, at: 0)
                worker?.cancel(); worker = nil; self.active = nil
            }
            let job = Job(token: UUID(), record: record, texts: texts, priority: priority)
            jobs[k] = job; order.removeAll { $0 == k }
            if priority == .visible { order.insert(k, at: 0) } else { order.append(k) }
            save(record)
            // A changed live source invalidates the suspended old job. The cache
            // may keep its old hash, but no old completion can update this ledger.
            if active?.key == k { worker?.cancel(); worker = nil; active = nil }
            pump()
            return true
        }
        func enqueueWaiting(identity: String, texts: [String], language: String, group: String? = nil, generation: UUID? = nil, alreadyCached: Bool? = nil) async throws {
            while true {
                try Task.checkCancellation()
                guard self.language == language, generation == nil || generation == scanID else { throw CancellationError() }
                if enqueue(identity: identity, texts: texts, language: language, group: group, alreadyCached: alreadyCached) { return }
                try await Task.sleep(for: .milliseconds(40))
            }
        }
        private func pump() {
            guard !paused, worker == nil, !order.isEmpty else { return }
            let k = order.removeFirst()
            guard let job = jobs[k] else { pump(); return }
            active = (k, job.token)
            worker = Task(priority: .background) { [weak self] in
                guard let self else { return }
                var status = Status.complete
                do {
                    // Short batches yield to visible cache requests between fields.
                    for start in stride(from: 0, to: job.texts.count, by: 8) {
                        try Task.checkCancellation()
                        try await self.translate(Array(job.texts[start..<min(start + 8, job.texts.count)]), job.record.language)
                        await Task.yield()
                    }
                    try Task.checkCancellation()
                } catch is CancellationError { status = .pending }
                catch let failure as OnDeviceContentTranslation.Failure {
                    switch failure { case .modelUnavailable, .unsupportedSystem: status = .unavailable; default: status = .failed }
                } catch { status = .failed }
                guard self.active?.token == job.token, self.jobs[k]?.token == job.token else { return }
                var record = job.record; record.status = status; self.save(record)
                self.jobs.removeValue(forKey: k); self.active = nil; self.worker = nil
                
                if status == .unavailable {
                    self.blockedLanguages.insert(job.record.language)
                    for queued in self.jobs.values { var item = queued.record; item.status = .unavailable; self.save(item) }
                    self.jobs.removeAll(); self.order.removeAll()
                }
                self.pump()
            }
        }
    }
}
