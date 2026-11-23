import Foundation

/// 传输层安全策略。
///
/// 生产只允许 HTTPS。唯一的例外是**本地端到端联测**：部署机上的服务端往往没有可信证书，
/// 因此提供 `MEDCORE_SYNC_ALLOW_INSECURE_LOOPBACK=1` 这一显式开关，
/// 且仅对回环地址生效。两个条件同时满足才放行，环境变量缺失时行为与线上完全一致。
public enum TransportPolicy {
    public static var allowsInsecureLoopback: Bool {
        ProcessInfo.processInfo.environment["MEDCORE_SYNC_ALLOW_INSECURE_LOOPBACK"] == "1"
    }

    public static func isLoopback(_ host: String?) -> Bool {
        switch host?.lowercased() {
        case "127.0.0.1", "localhost", "::1", "[::1]": return true
        default: return false
        }
    }

    /// 该 URL 是否可被传输层接受。
    public static func accepts(_ url: URL?) -> Bool {
        guard let url, let scheme = url.scheme?.lowercased() else { return false }
        if scheme == "https" { return true }
        guard scheme == "http", allowsInsecureLoopback, isLoopback(url.host) else { return false }
        return true
    }
}
