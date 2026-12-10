import Foundation

/// Each sign-out has its own Keychain item. Retrying an old logout can never revoke a later session.
public actor PendingLogout {
    public static let shared = PendingLogout()
    private let keys: KeychainStore
    private var running = false

    public init(service: String = MedCoreRuntimeProfile.keychainService + ".pending-logout") {
        keys = KeychainStore(service: service)
    }

    private struct Entry: Codable {
        let endpoint: URL
        let token: Data
    }

    public func enqueue(endpoint: URL, token: Data) async throws {
        guard HTTPSyncTransport.accepts(endpoint: endpoint), !token.isEmpty else { throw SyncFailure.invalidAccount }
        let entry = Entry(endpoint: endpoint, token: token)
        let bytes = try JSONEncoder().encode(entry)
        try await keys.write(bytes, name: UUID().uuidString)
    }

    public func retry(send: @Sendable (URLRequest) async throws -> Void = { request in
        _ = try await NetworkClient().data(for: request, maximumBytes: 32768)
    }) async {
        guard !running else { return }
        running = true
        defer { running = false }
        guard let names = try? await keys.itemNames() else { return }
        for name in names {
            if Task.isCancelled { return }
            do {
                guard let bytes = try await keys.read(name) else { continue }
                let entry = try JSONDecoder().decode(Entry.self, from: bytes)
                guard HTTPSyncTransport.accepts(endpoint: entry.endpoint),
                      let token = String(data: entry.token, encoding: .utf8),
                      !token.contains("\r"), !token.contains("\n") else { continue }
                var request = URLRequest(url: entry.endpoint.appendingPathComponent("v1/auth/logout"))
                request.httpMethod = "POST"
                request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
                do { try await send(request) }
                catch NetworkError.status(401) { /* Already expired or revoked. */ }
                try await keys.remove(name)
            } catch { continue }
        }
    }
}
