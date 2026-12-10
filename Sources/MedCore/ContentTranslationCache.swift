import Foundation
import CryptoKit
import Darwin
import MedCoreCore

/// Device-local display cache. Never part of a book, question store, export or sync payload.
actor ContentTranslationCache {
    typealias Translator = @MainActor ([String], String, String) async throws -> [String]
    nonisolated static var defaultRoot: URL {
        // getpwuid identifies the actual account home even when raw CLI is outside the app sandbox.
        let home = getpwuid(getuid()).flatMap { $0.pointee.pw_dir }.map { String(cString: $0) } ?? NSHomeDirectory()
        return URL(fileURLWithPath: home, isDirectory: true)
            .appendingPathComponent("Library/Containers/app.medcore.mac/Data/Library/Caches/MedCoreContentTranslations", isDirectory: true)
    }
    private final class RootSafety: @unchecked Sendable {
        static let shared = RootSafety()
        private let lock = NSLock()
        private var cache: [String: Bool] = [:]
        func cached(_ path: String) -> Bool? { lock.lock(); defer { lock.unlock() }; return cache[path] }
        func store(_ path: String, _ ok: Bool) { lock.lock(); cache[path] = ok; lock.unlock() }
    }
    static let shared = makeShared()
    private static func makeShared() -> ContentTranslationCache {
        ContentTranslationCache(root: defaultRoot, translator: { texts, target, source in
            try await OnDeviceContentTranslation.translate(texts: texts, target: target, source: source)
        })
    }
    enum Failure: Error { case invalidInput, invalidOutput, queueFull }
    private final class Job {
        let key: String, text: String, target: String, source: String
        var waiters: [UUID: CheckedContinuation<String, Error>] = [:]
        init(key: String, text: String, target: String, source: String) {
            self.key = key; self.text = text; self.target = target; self.source = source
        }
    }
    nonisolated private let root: URL
    nonisolated private let storage: TranslationCacheStorage
    private let translator: Translator
    private var jobs: [String: Job] = [:]
    private var queue: [Job] = []
    private var active: Job?
    private var worker: Task<Void, Never>?
    private var writesSinceAudit = 0
    private var auditedBytes = 0
    private var auditedCount = 0
    private var lastAudit: Date?
    private var auditTask: Task<Void, Never>?
    private let capacity = CacheCapacityPolicy.Limits(maximumEntries: 100_000, maximumBytes: 268_435_456)
    private let languages: Set<String> = ["zh-Hans","zh-Hant","en","fr","ar","ru","es","pt","ja","ko","de"]
    init(root: URL, translator: @escaping Translator) {
        self.root = root
        self.storage = TranslationCacheStorage(root: root)
        self.translator = translator
    }

    func translate(texts: [String], target: String, source: String = "zh-Hans") async throws -> [String] {
        try Task.checkCancellation()
        guard languages.contains(source), languages.contains(target), texts.count <= 400,
              texts.allSatisfy({ $0.utf8.count <= 24_000 }), texts.reduce(0, { $0 + $1.utf8.count }) <= 120_000 else { throw Failure.invalidInput }
        if source == target { return texts }
        var output: [String] = []
        for text in texts {
            try Task.checkCancellation()
            if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { output.append(text); continue }
            output.append(try await field(text, target: target, source: source))
        }
        try Task.checkCancellation()
        return output
    }
    /// Counts supplied nonblank fields with validated completed records; does not translate or write.
    nonisolated func cachedFieldCount(texts: [String], target: String, source: String = "zh-Hans") -> Int {
        let allowed: Set<String> = ["zh-Hans","zh-Hant","en","fr","ar","ru","es","pt","ja","ko","de"]
        guard allowed.contains(source), allowed.contains(target) else { return 0 }
        return texts.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && read(Self.cacheKey($0, target, source)) != nil }.count
    }
    /// Disk lookup that does not hop to the main actor, for background inventory.
    nonisolated static func countCachedFields(texts: [String], target: String, source: String = "zh-Hans") -> Int {
        let allowed: Set<String> = ["zh-Hans","zh-Hant","en","fr","ar","ru","es","pt","ja","ko","de"]
        guard allowed.contains(source), allowed.contains(target) else { return 0 }
        let root = defaultRoot
        if let ok = RootSafety.shared.cached(root.path), !ok { return 0 }
        return texts.filter { text in
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
            let key = cacheKey(text, target, source)
            return TranslationCacheStorage(root: root).read(key: key) != nil
        }.count
    }
    private nonisolated static let hexDigits = Array("0123456789abcdef".utf8)

    private nonisolated static func digest(_ text: String) -> String {
        var bytes: [UInt8] = []
        bytes.reserveCapacity(64)
        for byte in SHA256.hash(data: Data(text.utf8)) {
            bytes.append(hexDigits[Int(byte >> 4)])
            bytes.append(hexDigits[Int(byte & 15)])
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    private nonisolated static func cacheKey(_ text: String, _ target: String, _ source: String) -> String {
        digest(["v1", source, target, digest(text)].joined(separator: "\u{1e}"))
    }
    private func field(_ text: String, target: String, source: String) async throws -> String {
        let key = Self.cacheKey(text, target, source), waiter = UUID()
        if let saved = read(key) { try Task.checkCancellation(); return saved }
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { continuation in
                let job: Job
                if let existing = jobs[key] { job = existing }
                else {
                    guard jobs.count < 128 else { continuation.resume(throwing: Failure.queueFull); return }
                    job = Job(key: key, text: text, target: target, source: source)
                    jobs[key] = job; queue.append(job)
                }
                job.waiters[waiter] = continuation
                pump()
            }
        } onCancel: {
            Task { [weak self] in await self?.cancel(key, waiter: waiter) }
        }
    }
    private func cancel(_ key: String, waiter: UUID) {
        guard let job = jobs[key], let continuation = job.waiters.removeValue(forKey: waiter) else { return }
        continuation.resume(throwing: CancellationError())
        if job.waiters.isEmpty {
            jobs[key] = nil
            if active === job { worker?.cancel() }
            else { queue.removeAll { $0 === job } }
        }
    }
    private func pump() {
        guard worker == nil else { return }
        while !queue.isEmpty {
            let job = queue.removeFirst()
            guard !job.waiters.isEmpty, jobs[job.key] === job else { continue }
            active = job
            worker = Task { [self] in
                let result: Result<String, Error>
                do {
                    let values = try await translator([job.text], job.target, job.source)
                    try Task.checkCancellation()
                    guard values.count == 1, let value = values.first,
                          !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                          value.utf8.count <= 96_000 else { throw Failure.invalidOutput }
                    // Identity output is valid only after a successful provider result (e.g. Latin terms).
                    if !job.waiters.isEmpty { write(value, key: job.key, method: ["zh-Hans", "zh-Hant"].contains(job.source) && ["zh-Hans", "zh-Hant"].contains(job.target) ? "script" : "machine") }
                    result = .success(value)
                } catch { result = .failure(error) }
                if jobs[job.key] === job { jobs[job.key] = nil }
                let waiters = job.waiters.values; job.waiters.removeAll()
                for waiter in waiters { waiter.resume(with: result) }
                active = nil; worker = nil; pump()
            }
            return
        }
    }
    nonisolated private func safeRoot(create: Bool) -> Bool {
        if !create, let ok = RootSafety.shared.cached(root.path) { return ok }
        let fm = FileManager.default
        var ancestor = root
        while ancestor.path != "/" {
            if let attributes = try? fm.attributesOfItem(atPath: ancestor.path), attributes[.type] as? FileAttributeType == .typeSymbolicLink {
                RootSafety.shared.store(root.path, false)
                return false
            }
            ancestor.deleteLastPathComponent()
        }
        if create {
            try? fm.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            var location = root; var values = URLResourceValues(); values.isExcludedFromBackup = true
            try? location.setResourceValues(values)
        }
        let ok = (try? root.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
        RootSafety.shared.store(root.path, ok)
        return ok
    }
    nonisolated private func read(_ key: String) -> String? {
        guard safeRoot(create: false) else { return nil }
        return storage.read(key: key)
    }
    private func write(_ output: String, key: String, method: String) {
        guard safeRoot(create: true) else { return }
        do {
            // 分桶目录创建、旧版平铺副本清理、校验规则都在 Core 的存储层里。
            let bytes = try storage.write(output: output, key: key, method: method)
            writesSinceAudit += 1
            auditedBytes += bytes
            auditedCount += 1
            let snapshot = CacheCapacityPolicy.Snapshot(entries: auditedCount, bytes: auditedBytes, writesSinceAudit: writesSinceAudit)
            if CacheCapacityPolicy.shouldAudit(snapshot: snapshot, limits: capacity, lastAudit: lastAudit, now: Date()) {
                scheduleAudit()
            }
        } catch { /* Display remains usable if the optional local cache cannot be written. */ }
    }
    // MARK: - 容量巡检

    /// 巡检放到 detached 任务执行：写入路径不再被 10 万文件的目录枚举阻塞。
    private func scheduleAudit() {
        guard auditTask == nil else { return }
        let storage = self.storage, limits = self.capacity
        auditTask = Task.detached(priority: .utility) { [weak self] in
            let result = storage.audit(limits: limits)
            await self?.applyAudit(result)
        }
    }
    private func applyAudit(_ result: TranslationCacheStorage.AuditResult) {
        auditedCount = result.entries
        auditedBytes = result.bytes
        writesSinceAudit = 0
        lastAudit = Date()
        auditTask = nil
    }
}
