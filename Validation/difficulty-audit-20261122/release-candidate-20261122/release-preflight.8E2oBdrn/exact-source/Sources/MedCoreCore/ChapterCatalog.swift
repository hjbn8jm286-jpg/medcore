import Foundation

/// Lightweight remote metadata; decoding a catalog never creates a question database.
public struct ChapterResource: Codable, Sendable {
    public let chapterID: UUID
    public let packageID: UUID
    public let title: String
    public let questionCount: Int64
    public let downloadBytes: Int64
    public let installedBytes: Int64
    public let manifestURL: URL
    public let signatureURL: URL
    public let databaseURL: URL
}
public struct TextbookCatalog: Codable, Sendable {
    public let textbookID: UUID
    public let title: String
    public let catalogVersion: Int
    public let chapters: [ChapterResource]
    public var totalQuestionCount: Int64 { chapters.reduce(0) { $0 + $1.questionCount } }
    public var meetsContentCapacityTarget: Bool { totalQuestionCount >= SubjectResourcePlan.editionMinimum }
    public func validate() throws {
        guard catalogVersion > 0, !title.isEmpty, chapters.count <= 10_000,
              Set(chapters.map(\.chapterID)).count == chapters.count,
              Set(chapters.map(\.packageID)).count == chapters.count else { throw PackageError.invalidManifest }
        for chapter in chapters {
            guard !chapter.title.isEmpty, (0...100_000_000).contains(chapter.questionCount), chapter.downloadBytes > 0, chapter.installedBytes > 0,
                  [chapter.manifestURL,chapter.signatureURL,chapter.databaseURL].allSatisfy({ $0.scheme == "https" && $0.host != nil }) else { throw PackageError.invalidManifest }
        }
    }
}
