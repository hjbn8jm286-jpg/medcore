import Foundation

public enum LocalFileError: Error { case invalidName, outsideRoot, symbolicLink, tooLarge }

/// All relative names are one component. UI document URLs use a separate security-scoped adapter.
public struct LocalFiles: Sendable {
    public let root: URL
    public init(root: URL) throws {
        let normalized = root.standardizedFileURL
        try FileManager.default.createDirectory(at: normalized, withIntermediateDirectories: true)
        self.root = normalized.resolvingSymlinksInPath()
    }
    public func url(named name: String) throws -> URL {
        guard !name.isEmpty, name != ".", name != "..", !name.contains("/"), !name.contains("\\"), !name.contains("\0") else { throw LocalFileError.invalidName }
        let url = root.appendingPathComponent(name).standardizedFileURL
        guard url.deletingLastPathComponent().standardizedFileURL.path == root.path else { throw LocalFileError.outsideRoot }
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        guard attributes?[.type] as? FileAttributeType != .typeSymbolicLink else { throw LocalFileError.symbolicLink }
        return url
    }
    public func write(_ data: Data, named name: String) throws {
        try data.write(to: url(named: name), options: [.atomic, .completeFileProtectionUnlessOpen])
    }
    public func read(named name: String, maximumBytes: Int = 10_000_000) throws -> Data {
        guard maximumBytes >= 0 else { throw LocalFileError.tooLarge }
        let handle = try FileHandle(forReadingFrom: url(named: name)); defer { try? handle.close() }
        var result = Data()
        while let chunk = try handle.read(upToCount: min(65536, maximumBytes - result.count + 1)), !chunk.isEmpty {
            guard chunk.count <= maximumBytes - result.count else { throw LocalFileError.tooLarge }
            result.append(chunk)
        }
        return result
    }
}
