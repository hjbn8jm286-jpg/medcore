import Foundation

/// Lightweight remote metadata; decoding a catalog never creates a question database.
public struct ChapterResource: Codable, Sendable {
    public let chapterID: UUID
    public let packageID: UUID
    public let title: String
    /// 目录里声明的章节内容版本；缺失时无法判断是否需要升级（只能判断是否已安装）。
    public var version: Int? = nil
    public let questionCount: Int64
    public let downloadBytes: Int64
    public let installedBytes: Int64
    public let manifestURL: URL
    public let signatureURL: URL
    public let databaseURL: URL

    public init(chapterID: UUID, packageID: UUID, title: String, version: Int? = nil,
                questionCount: Int64, downloadBytes: Int64, installedBytes: Int64,
                manifestURL: URL, signatureURL: URL, databaseURL: URL) {
        self.chapterID = chapterID; self.packageID = packageID; self.title = title
        self.version = version; self.questionCount = questionCount
        self.downloadBytes = downloadBytes; self.installedBytes = installedBytes
        self.manifestURL = manifestURL; self.signatureURL = signatureURL; self.databaseURL = databaseURL
    }
}
public struct TextbookCatalog: Codable, Sendable {
    public let textbookID: UUID
    public let title: String
    public let catalogVersion: Int
    public let chapters: [ChapterResource]

    public init(textbookID: UUID, title: String, catalogVersion: Int, chapters: [ChapterResource]) {
        self.textbookID = textbookID; self.title = title
        self.catalogVersion = catalogVersion; self.chapters = chapters
    }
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
