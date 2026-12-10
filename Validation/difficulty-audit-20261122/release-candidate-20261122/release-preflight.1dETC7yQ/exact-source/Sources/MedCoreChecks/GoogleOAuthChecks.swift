import Foundation
import MedCoreCore

func googleOAuthChecks() throws {
    let redirect = URL(string: "http://127.0.0.1:54321/")!
    let state = String(repeating: "s", count: 43)
    var authorization = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
    authorization.queryItems = [
        URLQueryItem(name: "client_id", value: "test-client"),
        URLQueryItem(name: "redirect_uri", value: redirect.absoluteString),
        URLQueryItem(name: "response_type", value: "code"), URLQueryItem(name: "scope", value: "openid"),
        URLQueryItem(name: "state", value: state), URLQueryItem(name: "nonce", value: String(repeating: "n", count: 43)),
        URLQueryItem(name: "code_challenge", value: "test-challenge"), URLQueryItem(name: "code_challenge_method", value: "S256"),
        URLQueryItem(name: "prompt", value: "select_account")]
    func valid(_ url: URL) throws {
        try GoogleOAuthProtocol.validateAuthorization(url, clientID: "test-client", redirect: redirect, state: state, challenge: "test-challenge")
    }
    func reject(_ check: () throws -> Void) throws {
        var rejected = false
        do { try check() } catch { rejected = true }
        try verify(rejected)
    }
    try valid(authorization.url!)
    for (name, value) in [("response_type", "id_token"), ("scope", "openid email"), ("client_id", "wrong"),
                          ("state", "wrong"), ("redirect_uri", "http://127.0.0.1:54322/"),
                          ("code_challenge", "wrong"), ("code_challenge_method", "plain") ] {
        var changed = authorization
        changed.queryItems = authorization.queryItems!.map { $0.name == name ? URLQueryItem(name: name, value: value) : $0 }
        try reject { try valid(changed.url!) }
    }
    var changed = authorization
    changed.host = "accounts.google.com.evil.example"
    try reject { try valid(changed.url!) }
    changed = authorization; changed.scheme = "http"
    try reject { try valid(changed.url!) }
    changed = authorization; changed.queryItems!.append(URLQueryItem(name: "state", value: state))
    try reject { try valid(changed.url!) }
    let code = try GoogleOAuthProtocol.authorizationCode(callback: URL(string: redirect.absoluteString + "?state=\(state)&code=abc%2B123&authuser=0")!, redirect: redirect, state: state)
    try verify(code == "abc+123")
    for suffix in ["?state=wrong&code=abc", "?state=\(state)&code=abc&state=\(state)",
                   "?state=\(state)&code=a&code=b", "?state=\(state)&code=", "?code=abc",
                   "?state=\(state)&error=access_denied", "?state=\(state)&error=access_denied&code=abc"] {
        try reject { _ = try GoogleOAuthProtocol.authorizationCode(callback: URL(string: redirect.absoluteString + suffix)!, redirect: redirect, state: state) }
    }
    for prefix in ["http://127.0.0.1:54322/", "http://localhost:54321/", "https://127.0.0.1:54321/", "http://127.0.0.1:54321/other"] {
        try reject { _ = try GoogleOAuthProtocol.authorizationCode(callback: URL(string: prefix + "?state=\(state)&code=abc")!, redirect: redirect, state: state) }
    }
    print("PASS: Google authorization URL and loopback state/duplicate/host/path/port validation")
}
