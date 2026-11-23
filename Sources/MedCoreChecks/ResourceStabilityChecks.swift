import Darwin
import Foundation
import MedCoreCore

/// 常驻内存采样（mach_task_basic_info.resident_size）。
private func residentBytes() -> UInt64 {
    var info = mach_task_basic_info()
    var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size / MemoryLayout<natural_t>.size)
    let result = withUnsafeMutablePointer(to: &info) { pointer in
        pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { rebound in
            task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), rebound, &count)
        }
    }
    return result == KERN_SUCCESS ? UInt64(info.resident_size) : 0
}

private func formatted(_ bytes: UInt64) -> String {
    String(format: "%.1fMB", Double(bytes) / 1_048_576)
}

/// 资源稳定性检查：重复创建/销毁存储与缓存读写，观察常驻内存是否无界增长。
///
/// 这不是 Instruments 级别的泄漏检测（抓不到单次小泄漏），
/// 但能拦住"每次操作都留下东西"这类数量级缺陷：历史上翻译缓存巡检就是这么
/// 把 CPU 打满的。阈值取 96MB，高于正常波动、低于任何真实泄漏的量级。
func resourceStabilityChecks() async throws {
    let baselineBeforeWarmup = residentBytes()

    // 预热：让首次加载的 Foundation/SQLite 一次性开销先发生。
    let warmupRoot = FileManager.default.temporaryDirectory.appendingPathComponent("medcore-warmup-\(UUID().uuidString)")
    _ = try? Store(directory: warmupRoot)
    try? FileManager.default.removeItem(at: warmupRoot)

    let baseline = residentBytes()
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("medcore-leak-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }

    // 1) 反复打开/关闭题库存储，验证 SQLite 句柄与会话没有累积。
    var storeCycles = 0
    for index in 0..<40 {
        let directory = root.appendingPathComponent("store-\(index)", isDirectory: true)
        let store = try Store(directory: directory)
        _ = try await store.textbooks()
        storeCycles += 1
    }
    try verify(storeCycles == 40)
    try await Task.yield()

    // 2) 缓存读写压力：3000 次写入 + 3000 次读取，验证分桶存储与校验不驻留内存。
    let cacheRoot = root.appendingPathComponent("cache", isDirectory: true)
    let storage = TranslationCacheStorage(root: cacheRoot)
    var keys: [String] = []
    keys.reserveCapacity(3_000)
    for index in 0..<3_000 {
        let key = String(format: "%064x", index + 0x20_000)
        keys.append(key)
        _ = try storage.write(output: "译文 \(index) 用于内存稳定性检查", key: key, method: "machine")
    }
    var hits = 0
    for key in keys where storage.read(key: key) != nil { hits += 1 }
    try verify(hits == keys.count)

    // 3) 巡检本身不得把所有记录无限堆积（结果只保留统计值）。
    let limits = CacheCapacityPolicy.Limits(maximumEntries: 5_000, maximumBytes: 268_435_456)
    let result = storage.audit(limits: limits)
    try verify(result.entries == 3_000)
    try verify(result.migrated == 0)

    try await Task.yield()
    let after = residentBytes()
    let growth = after > baseline ? after - baseline : 0
    try verify(growth < 96 * 1_048_576)

    print("PASS: resource stability (40 store cycles + 3000 cache writes/reads; RSS "
          + formatted(baseline) + " → " + formatted(after) + ", growth " + formatted(growth) + ")")
    if baselineBeforeWarmup > 0 {
        print("      warmup baseline " + formatted(baselineBeforeWarmup))
    }
}
