import Foundation
import Security
import MedCoreCore

private final class FixtureTrust: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    let ca: SecCertificate
    init(_ data: Data) throws {
        guard let certificate = SecCertificateCreateWithData(nil,data as CFData) else { throw URLError(.badServerResponse) }
        ca = certificate
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        self.urlSession(session,didReceive:challenge,completionHandler:completionHandler)
    }
    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        var reason: CFError?
        guard challenge.protectionSpace.host == "localhost",
              let trust = challenge.protectionSpace.serverTrust,
              SecTrustSetAnchorCertificates(trust,[ca] as CFArray) == errSecSuccess,
              SecTrustSetAnchorCertificatesOnly(trust,true) == errSecSuccess,
              SecTrustEvaluateWithError(trust,&reason) else { if let reason { FileHandle.standardError.write(Data(("\(reason)\n").utf8)) }; completionHandler(.cancelAuthenticationChallenge,nil); return }
        completionHandler(.useCredential,URLCredential(trust:trust))
    }
}

private final class OfflineTransport: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() { client?.urlProtocol(self,didFailWithError:URLError(.notConnectedToInternet)) }
    override func stopLoading() {}
}

@main enum MacRestore {
    static func main() async throws {
        let url = URL(string:"https://localhost:54381")!
        let ca = try Data(contentsOf:URL(fileURLWithPath:CommandLine.arguments[1]))
        let config = URLSessionConfiguration.ephemeral
        config.connectionProxyDictionary = ["ExceptionsList":["localhost"],"HTTPEnable":0,"HTTPSEnable":0,"SOCKSEnable":0]
        let session = URLSession(configuration:config,delegate:try FixtureTrust(ca),delegateQueue:nil)
        var req = URLRequest(url:url.appendingPathComponent("v1/auth/email/password"))
        req.httpMethod = "POST"; req.setValue("application/json",forHTTPHeaderField:"Content-Type")
        req.httpBody = try JSONEncoder().encode(["email":"simulator@example.com","password":"DisposableSimPassword1"])
        let (data,resp) = try await session.data(for:req)
        guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.userAuthenticationRequired) }
        struct Login: Decodable { let userID, accessToken: String }
        let login = try JSONDecoder().decode(Login.self,from:data)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:directory) }
        let library = try PrivateDocumentLibrary(endpoint:url,user:login.userID,token:login.accessToken,directory:directory,session:session)
        try await library.synchronize()
        let rows = try await library.entries()
        guard let pdf = rows.first(where:{$0.kind == "pdf"}), pdf.value == 3,
              let image = rows.first(where:{$0.kind == "image"}),
              rows.first(where:{$0.id == "reader-font"})?.value == 22,
              rows.first(where:{$0.id == "library-sort"})?.value == 1,
              rows.first(where:{$0.id == "reader-appearance"})?.value == 2 else { throw CocoaError(.fileReadCorruptFile) }
        for entry in [pdf,image] {
            let file = try await library.localFile(entry)
            guard CryptoService.sha256(try Data(contentsOf:file)) == entry.digest else { throw CocoaError(.fileReadCorruptFile) }
        }
        print("PASS Mac empty local library restored PDF, PNG, page 3, font 22, dark appearance and descending sort. Both file hashes matched.")
        let offlineConfig = URLSessionConfiguration.ephemeral
        offlineConfig.protocolClasses = [OfflineTransport.self]
        let offline = try PrivateDocumentLibrary(endpoint:url,user:login.userID,token:login.accessToken,directory:directory,session:URLSession(configuration:offlineConfig))
        var edited = pdf
        edited.value = 1
        try await offline.edit(edited)
        do { try await offline.synchronize(); throw CocoaError(.fileWriteUnknown) }
        catch let error as URLError where error.code == .notConnectedToInternet { }
        let retained = try await offline.entries()
        guard retained.contains(where:{$0.id == pdf.id && $0.value == 1 && $0.operation != nil}) else { throw CocoaError(.fileReadCorruptFile) }
        let second = try PrivateDocumentLibrary(endpoint:url,user:login.userID,token:login.accessToken,directory:directory.appendingPathComponent("second"),session:session)
        try await second.synchronize()
        guard var parallel = try await second.entries().first(where:{$0.id == pdf.id}) else { throw CocoaError(.fileReadCorruptFile) }
        parallel.value = 2
        try await second.edit(parallel); try await second.synchronize()
        do { try await library.synchronize(); throw CocoaError(.fileWriteUnknown) }
        catch NetworkError.status(409) { }
        guard let conflict = await library.conflictedEntries().first, conflict.value == 2 else { throw CocoaError(.fileReadCorruptFile) }
        try await library.resolve(conflict,keepLocal:true); try await library.synchronize()
        try await second.synchronize()
        guard var final = try await second.entries().first(where:{$0.id == pdf.id}), final.value == 1 else { throw CocoaError(.fileReadCorruptFile) }
        final.value = 3; try await second.edit(final); try await second.synchronize()
        print("PASS offline edit persisted after a simulated network failure, concurrent page conflict was shown, explicit resolution reached the other client.")

    }
}
