import Foundation

actor ObjectiveExplanationCache {
    static let shared = ObjectiveExplanationCache()
    private var cached: [String: (text: String, expires: ContinuousClock.Instant)] = [:]
    private var pending: [String: Task<String, Error>] = [:]
    private var nextStart: ContinuousClock.Instant = .now

    func value(for key: String, load: @escaping @Sendable () async throws -> String) async throws -> String {
        let now = ContinuousClock.now
        cached = cached.filter { $0.value.expires > now }
        if let entry = cached[key] { return entry.text }
        if let task = pending[key] { return try await task.value }
        guard now >= nextStart else { throw ExchangeError.invalid("请求较频繁，请稍后再试。") }
        nextStart = now.advanced(by: .seconds(2))
        let task = Task { try await load() }
        pending[key] = task
        defer { pending[key] = nil }
        do {
            let text = try await task.value
            if cached.count >= 64, let oldest = cached.min(by: { $0.value.expires < $1.value.expires }) {
                cached.removeValue(forKey: oldest.key)
            }
            cached[key] = (text, .now.advanced(by: .seconds(600)))
            return text
        } catch NetworkError.status(429) {
            nextStart = .now.advanced(by: .seconds(30))
            throw ExchangeError.invalid("DeepSeek 请求已限流，请在 30 秒后重试。")
        }
    }
}
