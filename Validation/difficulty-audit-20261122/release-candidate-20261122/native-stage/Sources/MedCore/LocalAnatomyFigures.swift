import Foundation
import CryptoKit
import ImageIO
import Darwin

enum LocalAnatomyFigures {
    static let edition = "9787524700302"
    // No production overlay is admitted before its reviewed package hash arrives.
    static let approvedManifestHashes: Set<String> = ["68220f0e563a96ff5834ac40bb4dfb0d6ad177da0350133cd6f82c45c1c708cc"]
    struct Approval: Codable {
        let version: Int
        let editionID: String
        let textSHA256: String
        let manifestSHA256: [String]
    }
    // Written only by an explicitly approved local import, never copied from ZIP.
    // This file is outside the replaceable figure package and cannot grant access
    // to another edition or changed text. It contains hashes, never book bytes.
    static let approvalFilename = "9787524700302-figures-approved.json"
    static func approved(in parent: URL) throws -> Set<String> {
        let url = parent.appendingPathComponent(approvalFilename)
        guard FileManager.default.fileExists(atPath: url.path) else { return approvedManifestHashes }
        let bytes = try read(url, limit: 32_000)
        let value = try JSONDecoder().decode(Approval.self, from: bytes)
        guard value.version == 1, value.editionID == edition,
              value.textSHA256 == LocalTextbookOriginal.cleanReadingSHA,
              !value.manifestSHA256.isEmpty, value.manifestSHA256.count <= 256,
              value.manifestSHA256.allSatisfy(validHash) else { throw invalid("本机批准收据与本版不符。") }
        return approvedManifestHashes.union(value.manifestSHA256)
    }
    typealias Figure = LocalIllustratedTextbook.Figure
    struct Manifest: Codable {
        let editionID: String
        let textSHA256: String
        let figures: [LocalIllustratedTextbook.ImageRecord]
    }
    static func load(bookData: Data, root: URL? = nil) throws -> [Figure] {
        let directory = try root ?? LocalTextbookOriginal.root().appendingPathComponent(edition + "-figures", isDirectory: true)
        guard FileManager.default.fileExists(atPath: directory.path) else {return []}
        return try validatedLoad(root: directory, bookData: bookData, accepted: approved(in: directory.deletingLastPathComponent()), textPin: LocalTextbookOriginal.cleanReadingSHA)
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
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG, info.st_size > 0, info.st_size <= limit else { throw invalid("资源类型或大小不符合要求。") }
        let data = try handle.read(upToCount: limit + 1) ?? Data()
        guard data.count == Int(info.st_size), data.count <= limit else { throw invalid("资源读取期间发生变化。") }
        return data
    }
    static func validatedLoad(root: URL, bookData: Data, accepted: Set<String>, textPin: String) throws -> [Figure] {
        guard digest(bookData) == textPin else {throw invalid("对应原文版本不符；不影响纯文本阅读。")}
        let document = try LocalTextbookOriginal.parse(bookData)
        let rv = try root.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey])
        guard rv.isSymbolicLink != true, rv.isDirectory == true else {throw invalid("图层目录无效。")}
        let directory=root.resolvingSymlinksInPath().standardizedFileURL
        let bytes=try read(child("manifest.json",root:directory),limit:1_000_000)
        guard accepted.contains(digest(bytes)) else {throw invalid("图层尚未通过本版审核或已变化。")}
        let manifest=try JSONDecoder().decode(Manifest.self,from:bytes)
        guard manifest.editionID == edition,manifest.textSHA256 == textPin,!manifest.figures.isEmpty,manifest.figures.count <= 1000 else {throw invalid("图层教材版本或数量不符。")}
        var seen=Set<String>();var result:[Figure]=[];var total=0
        for item in manifest.figures {
            guard (1...244).contains(item.page),document.pages[item.page] != nil,
                  !item.caption.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,item.caption.count<=200,
                  item.file.hasPrefix("figures/"),item.file.hasSuffix(".png"),item.file.split(separator:"/").count==2,
                  seen.insert(item.file).inserted,validHash(item.sha256) else {throw invalid("插图条目无效。")}
            let url=try child(item.file,root:directory);let data=try read(url,limit:20_000_000);total += data.count
            guard total<=500_000_000,digest(data)==item.sha256,data.starts(with:[137,80,78,71,13,10,26,10]),
                  let source=CGImageSourceCreateWithData(data as CFData,nil),CGImageSourceGetCount(source)==1,
                  let props=CGImageSourceCopyPropertiesAtIndex(source,0,nil) as? [CFString:Any],
                  let w=props[kCGImagePropertyPixelWidth] as? Int,let h=props[kCGImagePropertyPixelHeight] as? Int,
                  w>0,h>0,w<=12000,h<=12000,w*h<=40_000_000,
                  CGImageSourceCreateImageAtIndex(source,0,nil) != nil else {throw invalid("插图校验失败。")}
            result.append(Figure(page:item.page,caption:item.caption,url:url))
        }
        return result
    }
}
