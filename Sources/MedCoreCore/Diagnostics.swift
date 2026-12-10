import Foundation
import CSQLite

/// 可导出的诊断报告（D4）。
///
/// 设计约束：**只含计数与环境信息，绝不含用户内容**。
/// 不出现题干、选项、解析、笔记、收藏名、账号、邮箱、令牌、服务器地址或文件路径——
/// 用户把这份报告贴到问题反馈里应当是安全的。
public struct DiagnosticsReport: Codable, Sendable {
    public struct Environment: Codable, Sendable {
        public var appVersion: String
        public var build: String
        public var macOS: String
        public var locale: String
        public var schemaVersion: Int
    }
    public struct Counts: Codable, Sendable {
        public var privateQuestions: Int
        public var privateKnowledge: Int
        public var attempts: Int
        public var mistakes: Int
        public var favorites: Int
        public var notes: Int
        /// 待同步事件数：只暴露数量，不暴露内容。
        public var pendingSyncEvents: Int
    }
    public var generatedAt: Date
    public var environment: Environment
    public var counts: Counts
    /// 最近事件：固定事件名 + 时间，无参数。
    public var recentEvents: [String]
    public var disclosure: String

    public var text: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(self) else { return "" }
        return String(decoding: data, as: UTF8.self)
    }
}

extension Store {
    /// 生成诊断报告。参数由调用方从 Bundle 读取，避免 Core 依赖 AppKit。
    public func diagnosticsReport(appVersion: String, build: String, macOS: String,
                                  locale: String, eventLimit: Int = 40) throws -> DiagnosticsReport {
        let summary = try personalSummary()
        var pending = 0
        var statement: OpaquePointer?
        if sqlite3_prepare_v2(db, "SELECT count(*) FROM outbox", -1, &statement, nil) == SQLITE_OK {
            if sqlite3_step(statement) == SQLITE_ROW { pending = Int(sqlite3_column_int64(statement, 0)) }
            sqlite3_finalize(statement)
        }
        return DiagnosticsReport(
            generatedAt: Date(),
            environment: .init(appVersion: appVersion, build: build, macOS: macOS,
                               locale: locale, schemaVersion: DatabaseMigrations.currentVersion),
            counts: .init(privateQuestions: summary.privateQuestions,
                          privateKnowledge: summary.privateKnowledge,
                          attempts: summary.attempts,
                          mistakes: summary.mistakes,
                          favorites: summary.favorites,
                          notes: summary.notes,
                          pendingSyncEvents: pending),
            recentEvents: AppLog.recentEvents(limit: eventLimit),
            disclosure: "本报告仅含版本、系统、计数与固定事件名；不含题目、笔记、账号、令牌或服务器地址。")
    }
}
