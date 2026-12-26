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
    // Verify chunked URLSessionDataDelegate path and maximumBytes enforcement.
    let cfg = URLSessionConfiguration.ephemeral
    cfg.protocolClasses = [ChunkedStubProtocol.self]
    let stubClient = NetworkClient(session: URLSession(configuration: cfg))
    let stubURL = URL(string: "https://stub.medcore.invalid/payload")!
    let fetched = try await stubClient.data(for: URLRequest(url: stubURL), maximumBytes: 128_000)
    try verify(fetched == ChunkedStubProtocol.payload)
    rejected = false
    do { _ = try await stubClient.data(for: URLRequest(url: stubURL), maximumBytes: 1024) } catch NetworkError.responseTooLarge { rejected = true }
    try verify(rejected)
    print("PASS: authenticated encryption, tamper/context rejection, atomic files, traversal/symlink/size limits, HTTPS enforcement, chunked NetworkClient")
}

private final class ChunkedStubProtocol: URLProtocol, @unchecked Sendable {
    static let payload = Data((0..<65_536).map { UInt8($0 & 0xFF) })
    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "stub.medcore.invalid" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        let data = Self.payload
        for offset in stride(from: 0, to: data.count, by: 4096) {
            client?.urlProtocol(self, didLoad: data[offset..<min(offset + 4096, data.count)])
        }
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
