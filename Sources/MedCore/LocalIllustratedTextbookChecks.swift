#if DEBUG
import Foundation
import AppKit

func checkLocalIllustratedTextbook() throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent("medcore-illustrated-check-" + UUID().uuidString)
    try fm.createDirectory(at: root.appendingPathComponent("figures"), withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }
    let text = (1...194).map { "第\($0)页\n隔离检查正文" }.joined(separator: "\n").data(using: .utf8)!
    try text.write(to: root.appendingPathComponent("book.txt"))
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 2, pixelsHigh: 2, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let png = bitmap.representation(using: .png, properties: [:])!
    let hash = LocalIllustratedTextbook.digest
    let records = (1...28).map { LocalIllustratedTextbook.ImageRecord(page: $0, caption: "图\($0)", file: "figures/\($0).png", sha256: hash(png)) }
    for item in records { try png.write(to: root.appendingPathComponent(item.file)) }
    func manifest(_ records: [LocalIllustratedTextbook.ImageRecord], edition: String = LocalIllustratedTextbook.edition, textFile: String = "book.txt") throws -> Data {
        try JSONEncoder().encode(LocalIllustratedTextbook.Manifest(editionID: edition, textFile: textFile, textSHA256: hash(text), firstPage: 1, lastPage: 194, figures: records))
    }
    func run(_ data: Data) throws -> LocalIllustratedTextbook.Loaded {
        try data.write(to: root.appendingPathComponent("manifest.json"))
        return try LocalIllustratedTextbook.validatedLoad(root: root, manifestPin: hash(data), textPin: hash(text))
    }
    func rejects(_ body: () throws -> Void) throws {
        do { try body() } catch { return }
        throw OriginalTextError.invalid("插图隔离检查未拒绝无效输入。")
    }
    let valid = try manifest(records)
    let loaded = try run(valid)
    guard loaded.figures.count == 28, loaded.document.pages.count == 194 else { throw OriginalTextError.invalid("插图隔离检查数量不符。") }
    try rejects { _ = try run(manifest(records, edition: "other")) }
    try rejects { _ = try run(manifest(records, textFile: "../book.txt")) }
    try rejects { _ = try run(manifest(records + [records[0]])) }
    try rejects { _ = try LocalIllustratedTextbook.validatedLoad(root: root, manifestPin: String(repeating: "0", count: 64), textPin: hash(text)) }
    try Data("changed".utf8).write(to: root.appendingPathComponent("figures/1.png"))
    try rejects { _ = try run(valid) }
    try fm.removeItem(at: root.appendingPathComponent("figures/1.png"))
    try fm.createSymbolicLink(atPath: root.appendingPathComponent("figures/1.png").path, withDestinationPath: root.appendingPathComponent("figures/2.png").path)
    try rejects { _ = try run(valid) }
    try fm.removeItem(at: root.appendingPathComponent("figures/1.png"))
    try png.write(to: root.appendingPathComponent("figures/1.png"))
    try Data("changed".utf8).write(to: root.appendingPathComponent("book.txt"))
    try rejects { _ = try run(valid) }
    print("Local illustrated textbook: 8 isolated checks passed")
}
#endif
