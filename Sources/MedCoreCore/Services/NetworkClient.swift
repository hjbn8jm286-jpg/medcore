import Foundation

public enum NetworkError: Error, Sendable {
    case insecureURL, invalidResponse, status(Int), responseTooLarge, invalidLimit
}

/// Retries are explicit at the caller: mutations must never be silently replayed.
public struct NetworkClient: Sendable {
    private let session: URLSession
    package init(session: URLSession) { self.session = session }
    public init(cachePublicResponses: Bool = false) {
        let configuration = cachePublicResponses ? URLSessionConfiguration.default : .ephemeral
        if cachePublicResponses { configuration.urlCache = URLCache(memoryCapacity: 2_000_000, diskCapacity: 20_000_000, diskPath: "MedCorePublicHTTP"); configuration.httpCookieStorage=nil; configuration.urlCredentialStorage=nil }
        configuration.timeoutIntervalForRequest = 60
        configuration.timeoutIntervalForResource = 120
        self.session = URLSession(configuration: configuration, delegate: SecureRedirectPolicy(), delegateQueue: nil)
    }
    public func data(for request: URLRequest, maximumBytes: Int = 10_000_000) async throws -> Data {
        guard maximumBytes > 0 else { throw NetworkError.invalidLimit }
        guard request.url?.scheme?.lowercased() == "https" else { throw NetworkError.insecureURL }
        await Connectivity.shared.waitForInitialPath()
        try Task.checkCancellation()
        try Connectivity.shared.requireOnline()
        var request = request
        if request.timeoutInterval <= 0 || request.timeoutInterval > 60 { request.timeoutInterval = 60 }
        let (bytes, response) = try await session.bytes(for: request, delegate: session.delegate as? URLSessionTaskDelegate)
        guard let response = response as? HTTPURLResponse else { throw NetworkError.invalidResponse }
        // Also reject a redirect that ends on plaintext transport.
        guard response.url?.scheme?.lowercased() == "https" else { throw NetworkError.insecureURL }
        guard (200..<300).contains(response.statusCode) else { throw NetworkError.status(response.statusCode) }
        guard response.expectedContentLength <= Int64(maximumBytes) else { throw NetworkError.responseTooLarge }
        var result = Data()
        for try await byte in bytes {
            try Task.checkCancellation()
            guard result.count < maximumBytes else { throw NetworkError.responseTooLarge }
            result.append(byte)
        }
        return result
    }
    public func decode<Value: Decodable & Sendable>(_ type: Value.Type, request: URLRequest, maximumBytes: Int = 10_000_000) async throws -> Value {
        try JSONDecoder().decode(type, from: await data(for: request, maximumBytes: maximumBytes))
    }
}

private final class SecureRedirectPolicy: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        // Never forward credential-bearing requests to another origin or plaintext transport.
        guard let original = task.originalRequest?.url, let target = request.url,
              target.scheme?.lowercased() == "https", original.host == target.host,
              (original.port ?? 443) == (target.port ?? 443) else { completionHandler(nil); return }
        completionHandler(request)
    }
}
