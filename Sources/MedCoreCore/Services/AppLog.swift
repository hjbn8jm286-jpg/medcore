import Foundation
import OSLog

/// Fixed event names only; no question text, notes, tokens, paths or raw server errors.
///
/// 除写系统日志外，还在内存里保留一小段最近事件（固定枚举名 + 时间），
/// 供"导出诊断"使用：用户反馈问题时能带上上下文，且天然不含任何用户内容。
public enum AppLog {
    public enum Event: String, Sendable, CaseIterable {
        case storageOpened, importCompleted, packageInstalled, requestFailed
        case syncCompleted, syncFailed, searchIndexBuilt, vectorPrewarmCompleted
    }
    private static let logger = Logger(subsystem: "app.medcore.mac", category: "application")

    private static let lock = NSLock()
    // 由 lock 保护，Swift 6 无法自动证明，显式标注。
    nonisolated(unsafe) private static var ring: [(at: Date, event: String)] = []
    private static let ringLimit = 200

    public static func event(_ event: Event) { record(event) }
    public static func failure(_ event: Event, correlationID: UUID) {
        logger.error("event=\(event.rawValue, privacy: .public) correlation=\(correlationID.uuidString, privacy: .public)")
        record(event)
    }

    /// 最近事件（最多 `limit` 条，按时间正序）。只含固定事件名，不含任何参数。
    public static func recentEvents(limit: Int = 50) -> [String] {
        lock.lock(); defer { lock.unlock() }
        let formatter = Self.timestamp
        return ring.suffix(max(0, limit)).map { "\(formatter.string(from: $0.at)) \($0.event)" }
    }

    public static func clearRecentEvents() {
        lock.lock(); ring.removeAll(keepingCapacity: true); lock.unlock()
    }

    private static func record(_ event: Event) {
        logger.info("event=\(event.rawValue, privacy: .public)")
        lock.lock()
        ring.append((Date(), event.rawValue))
        if ring.count > ringLimit { ring.removeFirst(ring.count - ringLimit) }
        lock.unlock()
    }

    /// ISO8601DateFormatter 不是 Sendable；只在持锁路径里使用。
    nonisolated(unsafe) private static let timestamp: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()
}
