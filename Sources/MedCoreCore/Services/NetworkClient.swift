import Foundation

public enum NetworkError: Error, Sendable {
    case insecureURL, invalidResponse, status(Int), responseTooLarge, invalidLimit
}

/// Retries are explicit at the caller: mutations must never be silently replayed.
public struct NetworkClient: Sendable {
    private static let sharedEphemeralSession: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 60
        configuration.timeoutIntervalForResource = 120
        return URLSession(configuration: configuration, delegate: SecureRedirectPolicy(), delegateQueue: nil)
    }()

    private static let sharedCachedSession: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.urlCache = URLCache(memoryCapacity: 2_000_000, diskCapacity: 20_000_000, diskPath: "MedCorePublicHTTP")
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForRequest = 60
        configuration.timeoutIntervalForResource = 120
        return URLSession(configuration: configuration, delegate: SecureRedirectPolicy(), delegateQueue: nil)
    }()

    private let session: URLSession
    package init(session: URLSession) { self.session = session }
    public init(cachePublicResponses: Bool = false) {
        self.session = cachePublicResponses ? Self.sharedCachedSession : Self.sharedEphemeralSession
    }

    public func data(for request: URLRequest, maximumBytes: Int = 10_000_000) async throws -> Data {
        guard maximumBytes > 0 else { throw NetworkError.invalidLimit }
        guard TransportPolicy.accepts(request.url) else { throw NetworkError.insecureURL }
        await Connectivity.shared.waitForInitialPath()
        try Task.checkCancellation()
        try Connectivity.shared.requireOnline()
        var request = request
        if request.timeoutInterval <= 0 || request.timeoutInterval > 60 { request.timeoutInterval = 60 }
        let collector = ChunkedResponseDelegate(maximumBytes: maximumBytes)
        let task = session.dataTask(with: request)
        task.delegate = collector
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                collector.start(task: task, continuation: continuation)
            }
        } onCancel: {
            collector.cancel()
        }
    }

    public func decode<Value: Decodable & Sendable>(_ type: Value.Type, request: URLRequest, maximumBytes: Int = 10_000_000) async throws -> Value {
        try JSONDecoder().decode(type, from: await data(for: request, maximumBytes: maximumBytes))
    }
}

private final class ChunkedResponseDelegate: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let maximumBytes: Int
    private let lock = NSLock()
    private var buffer = Data()
    private var task: URLSessionDataTask?
    private var continuation: CheckedContinuation<Data, Error>?
    private var finished = false
    private var cancelledBeforeStart = false

    init(maximumBytes: Int) {
        self.maximumBytes = maximumBytes
    }

    func start(task: URLSessionDataTask, continuation: CheckedContinuation<Data, Error>) {
        lock.lock()
        if cancelledBeforeStart || finished {
            finished = true
            lock.unlock()
            task.cancel()
            continuation.resume(throwing: CancellationError())
            return
        }
        self.task = task
        self.continuation = continuation
        lock.unlock()
        task.resume()
    }

    func cancel() {
        lock.lock()
        cancelledBeforeStart = true
        let activeTask = task
        let cont: CheckedContinuation<Data, Error>?
        if !finished, let existing = continuation {
            finished = true
            continuation = nil
            cont = existing
        } else {
            cont = nil
        }
        lock.unlock()
        activeTask?.cancel()
        cont?.resume(throwing: CancellationError())
    }

    private func finish(_ result: Result<Data, Error>) {
        lock.lock()
        guard !finished else { lock.unlock(); return }
        finished = true
        let cont = continuation
        continuation = nil
        task = nil
        lock.unlock()
        cont?.resume(with: result)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        // Never forward credential-bearing requests to another origin or plaintext transport.
        guard let original = task.originalRequest?.url, let target = request.url,
              target.scheme?.lowercased() == "https", original.host == target.host,
              (original.port ?? 443) == (target.port ?? 443) else { completionHandler(nil); return }
        completionHandler(request)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse, completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void) {
        guard let http = response as? HTTPURLResponse else {
            completionHandler(.cancel)
            finish(.failure(NetworkError.invalidResponse))
            return
        }
        guard TransportPolicy.accepts(http.url) else {
            completionHandler(.cancel)
            finish(.failure(NetworkError.insecureURL))
            return
        }
        guard (200..<300).contains(http.statusCode) else {
            completionHandler(.cancel)
            finish(.failure(NetworkError.status(http.statusCode)))
            return
        }
        guard http.expectedContentLength <= Int64(maximumBytes) else {
            completionHandler(.cancel)
            finish(.failure(NetworkError.responseTooLarge))
            return
        }
        if http.expectedContentLength > 0 {
            lock.lock()
            buffer.reserveCapacity(min(Int(http.expectedContentLength), maximumBytes))
            lock.unlock()
        }
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        lock.lock()
        guard !finished else { lock.unlock(); return }
        if buffer.count + data.count > maximumBytes {
            finished = true
            let cont = continuation
            continuation = nil
            task = nil
            lock.unlock()
            dataTask.cancel()
            cont?.resume(throwing: NetworkError.responseTooLarge)
            return
        }
        buffer.append(data)
        lock.unlock()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error {
            if let urlError = error as? URLError, urlError.code == .cancelled {
                finish(.failure(CancellationError()))
            } else {
                finish(.failure(error))
            }
            return
        }
        lock.lock()
        let result = buffer
        lock.unlock()
        finish(.success(result))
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
