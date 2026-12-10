import Foundation
import Translation

/// An opt-in display aid. Never stores, mutates, or sends canonical study content.
enum OnDeviceContentTranslation {
    enum Failure: LocalizedError {
        case modelUnavailable
        case unsupportedSystem
        case output(String)

        var uiKey: String {
            switch self {
            case .modelUnavailable: "本机尚无所需翻译模型，显示原文（未下载）"
            case .unsupportedSystem: "系统版本不支持免下载翻译"
            case .output: "翻译未完成：%@"
            }
        }

        var diagnostic: String? {
            if case let .output(detail) = self { return detail }
            return nil
        }

        var errorDescription: String? { diagnostic ?? uiKey }
    }

    private static let allowed: Set<String> = ["zh-Hans", "zh-Hant", "en", "fr", "ar", "ru", "es", "pt", "ja", "ko", "de"]
    private static let han: Set<String> = ["zh-Hans", "zh-Hant"]
    private static let maxParts = 400
    private static let maxPartBytes = 24_000
    private static let maxBytes = 120_000

    static func translate(texts: [String], target: String, source: String = "zh-Hans") async throws -> [String] {
        try Task.checkCancellation()
        guard allowed.contains(source), allowed.contains(target) else { throw Failure.modelUnavailable }
        if source == target || texts.isEmpty { return texts }
        guard texts.count <= maxParts else { throw Failure.output("Too many text sections") }
        var total = 0
        for text in texts {
            try Task.checkCancellation()
            let count = text.utf8.count
            guard count <= maxPartBytes, total <= maxBytes - count else { throw Failure.output("Text exceeds translation size limit") }
            total += count
        }
        if han.contains(source), han.contains(target) {
            let transform = StringTransform(rawValue: "Simplified-Traditional")
            return try texts.map { text in
                try Task.checkCancellation()
                if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return text }
                guard let result = text.applyingTransform(transform, reverse: source == "zh-Hant") else {
                    throw Failure.output("Chinese script conversion failed")
                }
                return result
            }
        }
        if texts.allSatisfy({ $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) { return texts }

        guard #available(macOS 26.0, *) else { throw Failure.unsupportedSystem }
        let from = Locale.Language(identifier: source)
        let to = Locale.Language(identifier: target)
        guard await LanguageAvailability().status(from: from, to: to) == .installed else {
            try Task.checkCancellation()
            throw Failure.modelUnavailable
        }
        try Task.checkCancellation()
        let session = TranslationSession(installedSource: from, target: to)
        guard !session.canRequestDownloads else {
            try Task.checkCancellation()
            throw Failure.modelUnavailable
        }
        var output = [String]()
        output.reserveCapacity(texts.count)
        do {
            for text in texts {
                try Task.checkCancellation()
                if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { output.append(text); continue }
                let result = try await session.translate(text).targetText
                try Task.checkCancellation()
                guard !result.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    throw Failure.output("Empty translation result")
                }
                output.append(result)
            }
        } catch is CancellationError {
            session.cancel()
            throw CancellationError()
        } catch let error as Failure {
            throw error
        } catch {
            if Task.isCancelled {
                session.cancel()
                throw CancellationError()
            }
            throw Failure.output((error as NSError).localizedDescription)
        }
        return output
    }
}
