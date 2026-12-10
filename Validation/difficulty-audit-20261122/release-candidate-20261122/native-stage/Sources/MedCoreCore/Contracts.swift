import Foundation

/// Shared platform-independent boundary. No AppKit/SwiftUI types cross this API.
public protocol StudyRepository: Sendable {
    func textbooks() async throws -> [String]
    func page(textbook: String, after: Int64, mistakes: Bool) async throws -> [Question]
    func paper(textbook: String, count: Int, mistakes: Bool) async throws -> [Question]
    func answer(_ question: Question, choice: Int) async throws
    func annotation(_ id: String) async throws -> Store.Annotation
    func saveAnnotation(_ id: String, value: Store.Annotation) async throws
    func addMistake(_ id: String) async throws
}
extension Store: StudyRepository {}

/// Contract for future downloaded packages; installing remote packages is not implemented yet.
public struct PackageManifest: Codable, Sendable {
    public var developmentOnly: Bool? = nil
    public var medicallyReviewed: Bool? = nil
    public var knowledgeCount: Int64? = nil
    /// Edition key from the textbook catalogue (normally the ISBN), covered by the publisher signature.
    public var catalogEditionID: String? = nil
    public let packageID: UUID
    public let textbookID: UUID
    public let chapterID: UUID?
    public let chapterTitle: String?
    public let title: String
    public let contentVersion: Int
    public let schemaVersion: Int
    public let questionCount: Int64
    public let sha256: String
    public init(packageID: UUID, textbookID: UUID, title: String, contentVersion: Int, chapterID: UUID? = nil, chapterTitle: String? = nil, schemaVersion: Int = 1, questionCount: Int64, sha256: String) {
        self.packageID = packageID; self.textbookID = textbookID; self.title = title
        self.chapterID = chapterID; self.chapterTitle = chapterTitle
        self.contentVersion = contentVersion; self.schemaVersion = schemaVersion
        self.questionCount = questionCount; self.sha256 = sha256
    }
}
