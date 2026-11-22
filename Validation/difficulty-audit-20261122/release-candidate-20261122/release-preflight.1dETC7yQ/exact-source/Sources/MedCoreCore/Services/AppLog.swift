import Foundation
import OSLog

/// Fixed event names only; no question text, notes, tokens, paths or raw server errors.
public enum AppLog {
    public enum Event: String, Sendable { case storageOpened, importCompleted, packageInstalled, requestFailed }
    private static let logger = Logger(subsystem: "app.medcore.mac", category: "application")
    public static func event(_ event: Event) { logger.info("event=\(event.rawValue, privacy: .public)") }
    public static func failure(_ event: Event, correlationID: UUID) { logger.error("event=\(event.rawValue, privacy: .public) correlation=\(correlationID.uuidString, privacy: .public)") }
}
