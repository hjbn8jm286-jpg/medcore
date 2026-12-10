import Foundation

/// A Chat Completions endpoint. Only the address and model ID are preferences.
public struct PersonalAIProfile: Equatable, Sendable {
    public let endpoint: URL
    public let owner: String
    public static func accountScope(_ defaults: UserDefaults = .standard) -> String {
        let account = defaults.string(forKey: "account.apple.userID") ?? ""
        let origin = defaults.string(forKey: "account.apple.origin") ?? ""
        return CryptoService.sha256(Data((origin + "\u{0}" + account).utf8))
    }
    public let model: String

    public init(address: String, model: String, owner: String = Self.accountScope()) throws {
        let address = address.trimmingCharacters(in: .whitespacesAndNewlines)
        let model = model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var parts = URLComponents(string: address), parts.scheme?.lowercased() == "https",
              parts.host?.isEmpty == false, parts.user == nil, parts.password == nil,
              parts.query == nil, parts.fragment == nil, !model.isEmpty, model.utf8.count <= 256,
              !model.contains(where: { $0.isNewline }) else {
            throw ExchangeError.invalid("请填写 HTTPS 接口地址和模型 ID，密钥单独填写。")
        }
        parts.scheme = "https"
        var path = parts.percentEncodedPath
        while path.hasSuffix("/") { path.removeLast() }
        if !path.hasSuffix("/chat/completions") { path += "/chat/completions" }
        parts.percentEncodedPath = path
        guard let endpoint = parts.url else { throw ExchangeError.invalid("接口地址无效。") }
        self.owner = owner
        self.endpoint = endpoint
        self.model = model
    }

    public var credential: String {
        "personal." + owner + "." + CryptoService.sha256(Data((endpoint.absoluteString + "\n" + model).utf8))
    }

    public func catalogRequest(key: Data) -> URLRequest {
        let url = endpoint.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("models")
        var request = URLRequest(url: url)
        request.setValue("Bearer " + String(decoding: key, as: UTF8.self), forHTTPHeaderField: "Authorization")
        return request
    }

    public static func modelIDs(_ data: Data) throws -> [String] {
        struct Catalog: Decodable {
            struct Item: Decodable { let id: String }
            let data: [Item]
        }
        let ids = try JSONDecoder().decode(Catalog.self, from: data).data.map(\.id)
        return Set(ids.filter { !$0.isEmpty && $0.utf8.count <= 256 && !$0.contains(where: { $0.isNewline }) }).sorted()
    }

    public func request(key: String, instruction: String, input: String) throws -> URLRequest {
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "model": model, "messages": [["role":"system","content":instruction], ["role":"user","content":input]]
        ])
        return request
    }

    public func complete(instruction: String, input: String) async throws -> String {
        try RubricReview.checkEnabled()
        guard let secret = try await RubricReview.keys.read(credential), !secret.isEmpty else {
            throw ExchangeError.invalid("请在设置中保存个人模型的 API Key。")
        }
        try RubricReview.checkEnabled()
        guard owner == Self.accountScope() else { throw CancellationError() }
        let request = try request(key: String(decoding: secret, as: UTF8.self), instruction: instruction, input: input)
        do {
            let data = try await NetworkClient().data(for: request, maximumBytes: 512_000)
            return try ReviewProvider.qwen.replyText(data)
        } catch NetworkError.status(let code) {
            throw ExchangeError.invalid("个人模型返回 HTTP \(code)，请检查地址、密钥和模型 ID。")
        }
    }
}
