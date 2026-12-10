import Foundation

/// 与 aos_omniverse_gateway 对齐的最小客户端协议（环回/私网）。
public struct VeltrixGatewayClient: Sendable {
    public var baseURL: URL

    public init(baseURL: URL) {
        self.baseURL = baseURL
    }

    public struct HostPresence: Codable, Sendable {
        public var online: Bool?
        public var note: String?
    }

    public func hostPresenceURL() -> URL {
        baseURL.appendingPathComponent("v1/host/presence")
    }

    /// 解析网关 JSON 中的 online 字段；缺失则视为未知（不得当成功）。
    public static func parseOnline(from data: Data) -> Bool? {
        guard
            let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return nil }
        if let host = obj["host"] as? [String: Any], let online = host["online"] as? Bool {
            return online
        }
        return obj["online"] as? Bool
    }
}
