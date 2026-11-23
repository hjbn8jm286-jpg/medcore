import Foundation
import MedCoreCore

/// 翻译缓存容量巡检的回归检查。
///
/// 回归的真实事故：缓存目录到 100,001 个文件时，旧实现让**每一次写入**都触发一次
/// 10 万文件的目录全量枚举（先删一个降到 100,000，下一次写入又顶回 100,001），
/// CPU 长期占满 100%。这里把"什么时候该扫盘"钉成可执行的断言。
func cacheCapacityPolicyChecks() throws {
    let limits = CacheCapacityPolicy.Limits(maximumEntries: 100_000, maximumBytes: 268_435_456)
    let now = Date()

    // 1. 从未巡检过：必须先建立一次基线。
    try verify(CacheCapacityPolicy.shouldAudit(
        snapshot: .init(entries: 10, bytes: 10, writesSinceAudit: 1),
        limits: limits, lastAudit: nil, now: now
    ))

    // 2. 清理目标的头寸：80% 上限，而不是压着上限删。
    let targets = CacheCapacityPolicy.trimTargets(limits: limits)
    try verify(targets.entries == 80_000)
    try verify(targets.bytes == 214_748_364)

    // 3. 清理完成后（80,000 条）不需要再删。
    try verify(!CacheCapacityPolicy.needsTrim(entries: 80_000, bytes: 1, limits: limits))
    // 4. 稍微超出清理目标就要继续删，直到回到目标以内。
    try verify(CacheCapacityPolicy.needsTrim(entries: 80_001, bytes: 1, limits: limits))
    try verify(CacheCapacityPolicy.needsTrim(entries: 1, bytes: 214_748_365, limits: limits))

    // 5. 核心回归：基线 80,000 条 + 20,000 次写入回到 100,000 上限，
    //    距上次巡检仅 1 秒 —— 不得扫盘（旧实现会在这里开始每次写入都扫描）。
    try verify(!CacheCapacityPolicy.shouldAudit(
        snapshot: .init(entries: 100_000, bytes: 1, writesSinceAudit: 20_000),
        limits: limits, lastAudit: now, now: now.addingTimeInterval(1)
    ))

    // 6. 越过上限（100,001）但仍在超限节流窗口内：不得扫盘。
    try verify(!CacheCapacityPolicy.shouldAudit(
        snapshot: .init(entries: 100_001, bytes: 1, writesSinceAudit: 1),
        limits: limits, lastAudit: now, now: now.addingTimeInterval(1)
    ))

    // 7. 越过上限且超过 overheadInterval：必须扫盘。
    try verify(CacheCapacityPolicy.shouldAudit(
        snapshot: .init(entries: 100_001, bytes: 1, writesSinceAudit: 1),
        limits: limits, lastAudit: now, now: now.addingTimeInterval(6)
    ))

    // 8. 常规巡检也要节流：写入量够了但不到 routineInterval，不扫。
    try verify(!CacheCapacityPolicy.shouldAudit(
        snapshot: .init(entries: 1_000, bytes: 1, writesSinceAudit: 4_096),
        limits: limits, lastAudit: now, now: now.addingTimeInterval(1)
    ))

    // 9. 写入量够 + 时间够：扫。
    try verify(CacheCapacityPolicy.shouldAudit(
        snapshot: .init(entries: 1_000, bytes: 1, writesSinceAudit: 4_096),
        limits: limits, lastAudit: now, now: now.addingTimeInterval(61)
    ))

    // 10. 时间够但写入量不够：不扫，避免空闲时反复扫盘。
    try verify(!CacheCapacityPolicy.shouldAudit(
        snapshot: .init(entries: 1_000, bytes: 1, writesSinceAudit: 100),
        limits: limits, lastAudit: now, now: now.addingTimeInterval(61)
    ))

    // 11. trimFraction 越界时夹紧到 0.1，绝不能清理到 0 或负值。
    let clamped = CacheCapacityPolicy.Limits(maximumEntries: 100, maximumBytes: 1_000, trimFraction: 0)
    let clampedTargets = CacheCapacityPolicy.trimTargets(limits: clamped)
    try verify(clampedTargets.entries == 10 && clampedTargets.bytes == 100)

    print("PASS: cache capacity policy (hysteresis, overload/routine throttling, trim targets)")
}

/// 分桶布局的回归检查。
///
/// 10 万条缓存平铺在单目录时，任何一次枚举都要走 10 万个目录项；
/// 分桶后单目录条目数降到 1/256。这里锁定映射规则与旧版路径兼容性。
func translationCacheLayoutChecks() throws {
    let key = String(repeating: "ab", count: 32)   // 64 位小写十六进制
    try verify(TranslationCacheLayout.isKey(key))
    try verify(!TranslationCacheLayout.isKey(String(key.dropLast())))
    try verify(!TranslationCacheLayout.isKey(key.uppercased()))
    try verify(!TranslationCacheLayout.isKey(key.replacingOccurrences(of: "ab", with: "zz", options: [], range: key.startIndex..<key.index(key.startIndex, offsetBy: 2))))

    // 分桶名 = key 前两位。
    try verify(TranslationCacheLayout.shard(for: key) == "ab")
    try verify(TranslationCacheLayout.relativePath(for: key) == "ab/\(key).json")
    try verify(TranslationCacheLayout.legacyRelativePath(for: key) == "\(key).json")

    // 非法 key 不得生成路径，避免写到缓存根目录之外。
    try verify(TranslationCacheLayout.relativePath(for: "../../etc/passwd") == nil)
    try verify(TranslationCacheLayout.legacyRelativePath(for: "not-a-key") == nil)
    try verify(TranslationCacheLayout.shard(for: "") == nil)

    // 256 个分桶互不重复，且各自是两位十六进制。
    let shards = TranslationCacheLayout.allShards
    try verify(shards.count == TranslationCacheLayout.shardCount)
    try verify(Set(shards).count == 256)
    try verify(shards.allSatisfy { $0.count == 2 && Int($0, radix: 16) != nil })

    print("PASS: translation cache layout (256 shards, path mapping, legacy fallback, invalid key rejection)")
}

/// 分桶存储的端到端检查（真实临时目录，不是桩）。
///
/// 覆盖三件事：新写入落到分桶目录、旧版平铺文件仍能读且会被巡检搬迁、
/// 超限时按最旧优先清理到 trim 目标。
func translationCacheStorageChecks() throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent("medcore-cache-\(UUID().uuidString)", isDirectory: true)
    try fm.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }
    let storage = TranslationCacheStorage(root: root)
    let limits = CacheCapacityPolicy.Limits(maximumEntries: 1_000, maximumBytes: 10_000_000)

    // 1. 新写入落到分桶目录，且不再在根目录留平铺副本。
    let key = String(repeating: "cd", count: 32)
    let written = try storage.write(output: "翻译结果", key: key, method: "machine")
    try verify(written > 0)
    let sharded = root.appendingPathComponent("cd/\(key).json")
    try verify(fm.fileExists(atPath: sharded.path))
    try verify(!fm.fileExists(atPath: root.appendingPathComponent("\(key).json").path))
    try verify(storage.read(key: key) == "翻译结果")
    try verify(storage.read(key: String(repeating: "cd", count: 31)) == nil)

    // 2. 旧版平铺文件仍可读取（向后兼容），巡检时搬进分桶目录。
    let legacyKey = String(repeating: "ef", count: 32)
    let legacyURL = root.appendingPathComponent("\(legacyKey).json")
    let legacyEntry = TranslationCacheStorage.Entry(version: 1, key: legacyKey, output: "旧版缓存", completed: true, method: "machine")
    try JSONEncoder().encode(legacyEntry).write(to: legacyURL)
    try verify(storage.read(key: legacyKey) == "旧版缓存")
    let migrated = storage.audit(limits: limits)
    try verify(migrated.migrated == 1)
    try verify(!fm.fileExists(atPath: legacyURL.path))
    try verify(fm.fileExists(atPath: root.appendingPathComponent("ef/\(legacyKey).json").path))
    try verify(storage.read(key: legacyKey) == "旧版缓存")

    // 3. 超限时清理到 80%，且保留最新的条目。
    let tight = CacheCapacityPolicy.Limits(maximumEntries: 10, maximumBytes: 10_000_000)
    var keys: [String] = []
    for index in 0..<14 {
        let k = String(format: "%064x", index + 0x1000)
        keys.append(k)
        _ = try storage.write(output: "内容\(index)", key: k, method: "script")
        let url = storage.fileURL(key: k)!
        try fm.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_700_000_000 + Double(index))],
                             ofItemAtPath: url.path)
    }
    let trimmed = storage.audit(limits: tight)
    try verify(trimmed.entries == 8)                    // 10 * 0.8
    try verify(storage.read(key: keys.last!) == "内容13") // 最新保留
    try verify(storage.read(key: keys.first!) == nil)     // 最旧被清理
    for shard in TranslationCacheLayout.allShards {
        let count = (try? fm.contentsOfDirectory(atPath: root.appendingPathComponent(shard).path).count) ?? 0
        try verify(count <= 8)
    }

    // 4. 非法 key / 非法 method 一律拒绝写入。
    var rejectedKey = false
    do { _ = try storage.write(output: "x", key: "../../etc/passwd", method: "machine") } catch { rejectedKey = true }
    try verify(rejectedKey)
    var rejectedMethod = false
    do { _ = try storage.write(output: "x", key: String(repeating: "ab", count: 32), method: "user") } catch { rejectedMethod = true }
    try verify(rejectedMethod)

    // 5. 损坏或 key 不匹配的记录不得被当成命中。
    let goodKey = String(repeating: "12", count: 32)
    let wrongKey = String(repeating: "34", count: 32)
    let wrongEntry = TranslationCacheStorage.Entry(version: 1, key: wrongKey, output: "冒名", completed: true, method: "machine")
    let goodURL = storage.fileURL(key: goodKey)!
    try fm.createDirectory(at: goodURL.deletingLastPathComponent(), withIntermediateDirectories: true)
    try JSONEncoder().encode(wrongEntry).write(to: goodURL)
    try verify(storage.read(key: goodKey) == nil)

    print("PASS: translation cache storage (sharding, legacy migration, trim to 80%, invalid input rejection)")
}
