import Foundation

/// 本地缓存容量巡检的决策逻辑（纯计算，无 I/O，可独立测试）。
///
/// 背景问题：翻译缓存目录曾涨到 100,001 个文件，恰好卡在 100,000 条目上限。
/// 旧实现每写一条就判断 `count > maximum`，于是：
/// 1. 写入 → 超限 → 全量枚举 10 万个文件（约 0.5 秒）；
/// 2. 删掉最旧的一个 → 回到 100,000；
/// 3. 下一次写入又变成 100,001 → 再次全量枚举。
/// 结果每次写入都触发一次 O(n) 目录扫描，形成自持的扫描风暴，CPU 长期 100%。
///
/// 现在把策略固化为三条规则：
/// - **留头寸**：清理到上限的 `trimFraction`（默认 80%），而不是压着上限删一个；
/// - **节流**：常规巡检至少间隔 `routineInterval` 秒，已超限时也至少间隔 `overloadInterval` 秒；
/// - **按写入量累计**：未超限时，累计 `periodicWriteThreshold` 次写入才考虑巡检。
public struct CacheCapacityPolicy: Sendable {

    public struct Limits: Sendable {
        /// 条目数硬上限。
        public var maximumEntries: Int
        /// 字节数硬上限。
        public var maximumBytes: Int
        /// 清理目标占硬上限的比例，留出抖动空间（0 < trimFraction <= 1）。
        public var trimFraction: Double
        /// 常规巡检的最小间隔（秒）。
        public var routineInterval: TimeInterval
        /// 已超上限时的最小间隔（秒），防止持续超限导致扫描风暴。
        public var overloadInterval: TimeInterval
        /// 未超上限时，累计多少次写入才考虑巡检。
        public var periodicWriteThreshold: Int

        public init(
            maximumEntries: Int,
            maximumBytes: Int,
            trimFraction: Double = 0.8,
            routineInterval: TimeInterval = 60,
            overloadInterval: TimeInterval = 5,
            periodicWriteThreshold: Int = 4096
        ) {
            self.maximumEntries = maximumEntries
            self.maximumBytes = maximumBytes
            self.trimFraction = trimFraction
            self.routineInterval = routineInterval
            self.overloadInterval = overloadInterval
            self.periodicWriteThreshold = periodicWriteThreshold
        }
    }

    /// 当前缓存状态的快照。`writesSinceAudit` 自上次巡检后重新计数。
    public struct Snapshot: Sendable {
        public var entries: Int
        public var bytes: Int
        public var writesSinceAudit: Int

        public init(entries: Int, bytes: Int, writesSinceAudit: Int) {
            self.entries = entries
            self.bytes = bytes
            self.writesSinceAudit = writesSinceAudit
        }
    }

    /// 是否已经超出硬上限。
    public static func isOverLimit(snapshot: Snapshot, limits: Limits) -> Bool {
        snapshot.entries > limits.maximumEntries || snapshot.bytes > limits.maximumBytes
    }

    /// 清理目标（条目数与字节数）。低于此值意味着本次清理已完成。
    public static func trimTargets(limits: Limits) -> (entries: Int, bytes: Int) {
        let fraction = min(max(limits.trimFraction, 0.1), 1.0)
        return (
            entries: Int(Double(limits.maximumEntries) * fraction),
            bytes: Int(Double(limits.maximumBytes) * fraction)
        )
    }

    /// 扫描出真实用量后，是否还需要继续删除。
    public static func needsTrim(entries: Int, bytes: Int, limits: Limits) -> Bool {
        let targets = trimTargets(limits: limits)
        return entries > targets.entries || bytes > targets.bytes
    }

    /// 现在是否应该做一次全量目录巡检。
    ///
    /// - 从未巡检过：建立基线（每次启动至多一次）。
    /// - 已超上限：至少间隔 `overloadInterval`，避免临界抖动时每个写入都扫盘。
    /// - 未超上限：写入累计达到阈值，且距上次巡检超过 `routineInterval`。
    public static func shouldAudit(
        snapshot: Snapshot,
        limits: Limits,
        lastAudit: Date?,
        now: Date
    ) -> Bool {
        guard let lastAudit else { return true }
        let elapsed = now.timeIntervalSince(lastAudit)
        if isOverLimit(snapshot: snapshot, limits: limits) {
            return elapsed >= limits.overloadInterval
        }
        guard snapshot.writesSinceAudit >= limits.periodicWriteThreshold else { return false }
        return elapsed >= limits.routineInterval
    }
}
