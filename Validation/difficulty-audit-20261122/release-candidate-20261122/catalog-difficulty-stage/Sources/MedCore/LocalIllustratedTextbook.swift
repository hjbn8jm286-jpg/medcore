import Foundation
import CryptoKit
import ImageIO
import Darwin

/// Read-only, pinned local sidecar. Never imports, updates, or substitutes another edition.
enum LocalIllustratedTextbook {
    static let edition = "9787524703235"
    // Fail closed until the reviewed delivery hashes are supplied.
    static let manifestSHA256 = "7907b6f6f49db61dc99351877b5bfa158f1f0960a31a5db222a224e0b8070c89"
    static let textSHA256 = "eb9eba35b0755847801fb94ac69cf1fb7a8e81537cd3b782f95344bd6b1e1925"
    struct Figure: Identifiable {
        let page: Int
        let caption: String
        let url: URL
        var id: String { url.lastPathComponent }
    }
    struct Loaded { let document: TextbookOriginalPages; let figures: [Figure]; let canonicalTextSHA256: String }
    struct Manifest: Codable {
        let editionID: String
        let textFile: String
        let textSHA256: String
        let firstPage: Int
        let lastPage: Int
        let figures: [ImageRecord]
    }
    struct ImageRecord: Codable { let page: Int; let caption: String; let file: String; let sha256: String }
    static func load(root: URL? = nil) throws -> Loaded {
        let directory = try root ?? LocalTextbookOriginal.root().appendingPathComponent(edition + "-illustrated", isDirectory: true)
        return try validatedLoad(root: directory, manifestPin: manifestSHA256, textPin: textSHA256)
    }
    private static func invalid(_ message: String) -> OriginalTextError { .invalid("插图教材：" + message) }
    static func digest(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }
    private static func validHash(_ value: String) -> Bool { value.count == 64 && value.allSatisfy { "0123456789abcdef".contains($0) } }
    private static func child(_ path: String, root: URL) throws -> URL {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        guard !parts.isEmpty, !path.contains("\\"), !path.contains("\0"), parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else { throw invalid("资源路径不安全。") }
        var current = root
        for part in parts {
            current.appendPathComponent(String(part))
            let values = try current.resourceValues(forKeys: [.isSymbolicLinkKey])
            guard values.isSymbolicLink != true else { throw invalid("不读取符号链接资源。") }
        }
        guard current.standardizedFileURL.path.hasPrefix(root.standardizedFileURL.path + "/") else { throw invalid("资源超出教材目录。") }
        return current
    }
    private static func read(_ url: URL, limit: Int) throws -> Data {
        let fd = Darwin.open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { throw invalid("资源缺失或不可读取。") }
        // closeOnDealloc owns the descriptor; a second close can reuse and close the wrong fd.
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var info = stat()
        guard fstat(fd, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG, info.st_size > 0, info.st_size <= limit else { throw invalid("资源类型或大小不符合要求。") }
        let data = try handle.read(upToCount: limit + 1) ?? Data()
        guard data.count == Int(info.st_size), data.count <= limit else { throw invalid("资源读取期间发生变化。") }
        return data
    }
    /// Internal pin injection is only for isolated fixtures; production uses load(root:).
    static func validatedLoad(root: URL, manifestPin: String, textPin: String) throws -> Loaded {
        guard validHash(manifestPin), validHash(textPin) else { throw invalid("该版本尚未完成内容校验配置。") }
        let rv = try root.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey])
        guard rv.isSymbolicLink != true, rv.isDirectory == true else { throw invalid("教材目录无效。") }
        let directory = root.resolvingSymlinksInPath().standardizedFileURL
        let manifestData = try read(child("manifest.json", root: directory), limit: 1_000_000)
        guard digest(manifestData) == manifestPin else { throw invalid("目录清单已改变。") }
        let manifest = try JSONDecoder().decode(Manifest.self, from: manifestData)
        guard manifest.editionID == edition, manifest.firstPage == 1, manifest.lastPage == 194,
              manifest.textSHA256 == textPin, manifest.figures.count == 28,
              manifest.textFile.hasSuffix(".txt") else { throw invalid("教材版本或资源清单不符。") }
        let text = try read(child(manifest.textFile, root: directory), limit: 10_000_000)
        let actualTextSHA256 = digest(text)
        guard actualTextSHA256 == textPin else { throw invalid("教材正文已改变。") }
        let document = try LocalTextbookOriginal.parse(text)
        guard Set(document.pages.keys) == Set(1...194) else { throw invalid("教材页码不完整。") }
        var seen = Set<String>(); var result: [Figure] = []; var total = 0
        for item in manifest.figures {
            guard (1...194).contains(item.page), !item.caption.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  item.caption.count <= 200, item.file.hasPrefix("figures/"), item.file.hasSuffix(".png"),
                  item.file.split(separator: "/").count == 2, seen.insert(item.file).inserted,
                  validHash(item.sha256) else { throw invalid("插图条目无效或重复。") }
            let url = try child(item.file, root: directory)
            let data = try read(url, limit: 20_000_000); total += data.count
            guard total <= 200_000_000, digest(data) == item.sha256,
                  data.starts(with: [137,80,78,71,13,10,26,10]),
                  let image = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(image) == 1,
                  let props = CGImageSourceCopyPropertiesAtIndex(image, 0, nil) as? [CFString: Any],
                  let width = props[kCGImagePropertyPixelWidth] as? Int,
                  let height = props[kCGImagePropertyPixelHeight] as? Int,
                  width > 0, height > 0, width <= 12000, height <= 12000, width * height <= 40_000_000,
                  CGImageSourceCreateImageAtIndex(image, 0, nil) != nil else { throw invalid("插图内容、格式或尺寸校验失败。") }
            result.append(Figure(page: item.page, caption: item.caption, url: url))
        }
        return Loaded(document: document, figures: result, canonicalTextSHA256: actualTextSHA256)
    }
}
