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
