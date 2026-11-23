import Foundation

/// 翻译缓存的分桶文件存储。
///
/// 与 `ContentTranslationCache`（actor，负责并发、任务队列与翻译器）分离：
/// 这里只做文件落盘、读取校验、旧版平铺文件搬迁与容量清理，不依赖 AppKit，
/// 因此可以脱离界面在 `MedCoreChecks` 里用临时目录直接验证。
public struct TranslationCacheStorage: Sendable {

    /// 单条缓存记录。
    public struct Entry: Codable, Sendable {
        public let version: Int
        public let key: String
        public let output: String
        public let completed: Bool
        public let method: String

        public init(version: Int, key: String, output: String, completed: Bool, method: String) {
            self.version = version
            self.key = key
            self.output = output
            self.completed = completed
            self.method = method
        }
    }

    /// 巡检结果：清理后仍保留的条目数与逻辑字节数。
    public struct AuditResult: Sendable, Equatable {
        public var entries: Int
        public var bytes: Int
        /// 本次从旧版平铺目录搬进分桶目录的文件数。
        public var migrated: Int

        public init(entries: Int, bytes: Int, migrated: Int) {
            self.entries = entries
            self.bytes = bytes
            self.migrated = migrated
        }
    }

    /// 单条记录的上限：与读取校验保持一致，避免写入后自己读不出来。
    public static let maximumEntryBytes = 128_000
    public static let maximumOutputBytes = 96_000
    public static let allowedMethods: Set<String> = ["script", "machine"]
    /// 单次巡检最多搬迁的文件数，避免长时间占用 I/O。
    public static let maximumMigrationsPerAudit = 10_000
    /// 连续删除失败多少次后放弃本轮巡检。
    public static let maximumDeletionFailures = 32

    public let root: URL

    public init(root: URL) {
        self.root = root
    }

    // MARK: - 路径

    /// 分桶布局下的落盘路径。
    public func fileURL(key: String) -> URL? {
        guard let relative = TranslationCacheLayout.relativePath(for: key) else { return nil }
        return root.appendingPathComponent(relative)
    }

    /// 旧版平铺布局的路径；只为读取历史缓存与搬迁而保留。
    public func legacyURL(key: String) -> URL? {
        guard let relative = TranslationCacheLayout.legacyRelativePath(for: key) else { return nil }
        return root.appendingPathComponent(relative)
    }

    // MARK: - 读

    /// 先查分桶路径，再回落旧版平铺路径。读取不产生任何写操作。
    public func read(key: String) -> String? {
        if let value = decode(at: fileURL(key: key), key: key) { return value }
        return decode(at: legacyURL(key: key), key: key)
    }

    private func decode(at url: URL?, key: String) -> String? {
        guard let url,
              let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              attrs[.type] as? FileAttributeType == .typeRegular,
              let size = attrs[.size] as? NSNumber, size.intValue <= Self.maximumEntryBytes,
              let data = try? Data(contentsOf: url),
              let value = try? JSONDecoder().decode(Entry.self, from: data),
              value.version == 1, value.key == key, value.completed,
              Self.allowedMethods.contains(value.method),
              !value.output.isEmpty, value.output.utf8.count <= Self.maximumOutputBytes else { return nil }
        return value.output
    }

    // MARK: - 写

    /// 写入一条缓存记录，返回写入的字节数；失败抛错。
    @discardableResult
    public func write(output: String, key: String, method: String) throws -> Int {
        guard Self.allowedMethods.contains(method),
              let url = fileURL(key: key) else { throw StorageError.invalidInput }
        let entry = Entry(version: 1, key: key, output: output, completed: true, method: method)
        let data = try JSONEncoder().encode(entry)
        // 自己的校验规则要先满足，否则写进去也读不出来。
        guard data.count <= Self.maximumEntryBytes, output.utf8.count <= Self.maximumOutputBytes else {
            throw StorageError.invalidInput
        }
        let fm = FileManager.default
        if let attrs = try? fm.attributesOfItem(atPath: url.path), attrs[.type] as? FileAttributeType != .typeRegular {
            throw StorageError.invalidInput
        }
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
                               attributes: [.posixPermissions: 0o700])
        try data.write(to: url, options: .atomic)
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        // 同一 key 的旧版平铺文件留着只会被重复计数，顺手清掉。
        if let legacy = legacyURL(key: key) { try? fm.removeItem(at: legacy) }
        return data.count
    }

    // MARK: - 巡检

    /// 扫描分桶目录与旧版平铺目录，搬迁旧文件，超限时按最旧优先删除。
    public func audit(limits: CacheCapacityPolicy.Limits) -> AuditResult {
        let fm = FileManager.default
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey]

        func entries(in directory: URL) -> [AuditRecord] {
            guard let files = try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(keys),
                                                          options: [.skipsHiddenFiles]) else { return [] }
            return files.compactMap { file in
                let name = file.deletingPathExtension().lastPathComponent
                guard file.pathExtension == "json", TranslationCacheLayout.isKey(name),
                      let info = try? file.resourceValues(forKeys: keys),
                      info.isRegularFile == true, info.isSymbolicLink != true else { return nil }
                return AuditRecord(url: file, bytes: info.fileSize ?? 0,
                                   modified: info.contentModificationDate ?? .distantPast)
            }
        }

        let legacyFiles = entries(in: root)
        var records: [AuditRecord] = []
        for shard in TranslationCacheLayout.allShards {
            records.append(contentsOf: entries(in: root.appendingPathComponent(shard)))
        }

        // 旧版平铺文件逐批搬进分桶目录。
        var migrated = 0
        var pending: [AuditRecord] = []
        for record in legacyFiles {
            let key = record.url.deletingPathExtension().lastPathComponent
            guard migrated < Self.maximumMigrationsPerAudit, let target = fileURL(key: key) else {
                pending.append(record); continue
            }
            do {
                try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                try fm.moveItem(at: record.url, to: target)
                records.append(AuditRecord(url: target, bytes: record.bytes, modified: record.modified))
                migrated += 1
            } catch {
                // 搬迁失败的文件仍计入用量，下次巡检再试。
                pending.append(record)
            }
        }
        records.append(contentsOf: pending)

        var entryCount = records.count
        var byteCount = records.reduce(0) { $0 + $1.bytes }
        guard CacheCapacityPolicy.needsTrim(entries: entryCount, bytes: byteCount, limits: limits) else {
            return AuditResult(entries: entryCount, bytes: byteCount, migrated: migrated)
        }
        let targets = CacheCapacityPolicy.trimTargets(limits: limits)
        var failures = 0
        for record in records.sorted(by: { $0.modified < $1.modified }) {
            guard entryCount > targets.entries || byteCount > targets.bytes else { break }
            do {
                try fm.removeItem(at: record.url)
                entryCount -= 1; byteCount -= record.bytes
            } catch {
                failures += 1
                if failures >= Self.maximumDeletionFailures { break }
            }
        }
        return AuditResult(entries: entryCount, bytes: byteCount, migrated: migrated)
    }

    private struct AuditRecord {
        let url: URL
        let bytes: Int
        let modified: Date
    }

    public enum StorageError: Error {
        case invalidInput
    }
}
