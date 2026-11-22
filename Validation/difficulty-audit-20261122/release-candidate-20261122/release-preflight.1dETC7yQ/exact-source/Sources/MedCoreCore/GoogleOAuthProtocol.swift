import Foundation

/// Shared, deterministic validation; the backend remains the identity authority.
public enum GoogleOAuthProtocol {
    public enum Failure: Error, Sendable { case invalidResponse, denied }

    private static func query(_ components: URLComponents) throws -> [String: String] {
        var result: [String: String] = [:]
        for item in components.queryItems ?? [] {
            guard let value = item.value, result[item.name] == nil else { throw Failure.invalidResponse }
            result[item.name] = value
        }
        return result
    }

    public static func validateAuthorization(_ url: URL, clientID: String, redirect: URL,
                                             state: String, challenge: String) throws {
        guard let c = URLComponents(url: url, resolvingAgainstBaseURL: false),
              c.scheme == "https", c.host == "accounts.google.com", c.port == nil,
              c.user == nil, c.password == nil, c.fragment == nil,
              c.path == "/o/oauth2/v2/auth", state.count >= 32 else { throw Failure.invalidResponse }
        let q = try query(c)
        guard Set(q.keys) == Set(["client_id", "redirect_uri", "response_type", "scope", "state", "nonce",
                                 "code_challenge", "code_challenge_method", "prompt"]),
              q["client_id"] == clientID, q["redirect_uri"] == redirect.absoluteString,
              q["response_type"] == "code", q["scope"] == "openid", q["state"] == state,
              (q["nonce"]?.count ?? 0) >= 32, q["code_challenge"] == challenge,
              q["code_challenge_method"] == "S256", q["prompt"] == "select_account" else { throw Failure.invalidResponse }
    }

    public static func authorizationCode(callback: URL, redirect: URL, state: String) throws -> String {
        guard let c = URLComponents(url: callback, resolvingAgainstBaseURL: false),
              c.scheme == "http", c.host == "127.0.0.1", c.port == redirect.port,
              c.path == "/", c.user == nil, c.password == nil, c.fragment == nil else { throw Failure.invalidResponse }
        let q = try query(c)
        guard q["state"] == state else { throw Failure.invalidResponse }
        if q["error"] != nil {
            guard q["code"] == nil else { throw Failure.invalidResponse }
            throw Failure.denied
        }
        guard let code = q["code"], !code.isEmpty, code.utf8.count <= 4096 else { throw Failure.invalidResponse }
        return code
    }
}
