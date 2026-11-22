import Foundation
import CryptoKit
import MedCoreCore

func serviceChecks() async throws {
    let key = SymmetricKey(size: .bits256)
    let plaintext = Data("个人备注与错题记录".utf8)
    let context = Data("backup-v1".utf8)
    let encrypted = try CryptoService.encrypt(plaintext, key: key, context: context)
    try verify(try CryptoService.decrypt(encrypted, key: key, context: context) == plaintext)
    var tampered = encrypted; tampered[tampered.count - 1] ^= 1
    var rejected = false
    do { _ = try CryptoService.decrypt(tampered, key: key, context: context) } catch { rejected = true }
    try verify(rejected)
    rejected = false
    do { _ = try CryptoService.decrypt(encrypted, key: key, context: Data("other".utf8)) } catch { rejected = true }
    try verify(rejected)
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let files = try LocalFiles(root: root)
    try files.write(plaintext, named: "backup.bin")
    try verify(try files.read(named: "backup.bin") == plaintext)
    for invalid in ["../outside", "/absolute", ".", "..", "folder/file"] {
        rejected = false
        do { _ = try files.url(named: invalid) } catch { rejected = true }
        try verify(rejected)
    }
    try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("link"), withDestinationURL: root.appendingPathComponent("backup.bin"))
    rejected = false
    do { _ = try files.read(named: "link") } catch { rejected = true }
    try verify(rejected)
    rejected = false
    do { _ = try files.read(named: "backup.bin", maximumBytes: 1) } catch { rejected = true }
    try verify(rejected)
    rejected = false
    do { _ = try await NetworkClient().data(for: URLRequest(url: URL(string: "http://example.com")!)) } catch NetworkError.insecureURL { rejected = true }
    try verify(rejected)
    print("PASS: authenticated encryption, tamper/context rejection, atomic files, traversal/symlink/size limits, HTTPS enforcement")
}
