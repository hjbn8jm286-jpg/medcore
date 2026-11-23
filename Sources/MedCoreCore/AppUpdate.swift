import Foundation
import CryptoKit

/// 应用更新清单（D3）。只做"检查"，不自动安装。
///
/// 1.0 的取舍：自动下载并替换自身会把发布签名、回滚与失败恢复都绑进应用，
/// 风险远高于收益。这里只判断"是否有新版本"，然后交由用户去官网下载——
/// 下载得到的包仍要过 Gatekeeper 与 Developer ID 校验，等于多一道人工确认。
///
/// 清单必须带 Ed25519 签名并用编译期信任的公钥验证，否则攻击者只要控制
/// manifest 地址就能让客户端显示任意版本。
public struct AppUpdateManifest: Codable, Sendable, Equatable {
    public var version: String
    public var build: Int
    public var minimumOS: String
    public var url: String
    public var sha256: String
    public var bytes: Int
    public var notes: String?

    public init(version: String, build: Int, minimumOS: String, url: String, sha256: String, bytes: Int, notes: String? = nil) {
        self.version = version
        self.build = build
        self.minimumOS = minimumOS
        self.url = url
        self.sha256 = sha256
        self.bytes = bytes
        self.notes = notes
    }
}

public enum AppUpdateCheck: Sendable, Equatable {
    case upToDate(current: String)
    case available(version: String, url: URL, notes: String?)
    case unsupportedSystem(minimumOS: String)
}

public enum AppUpdateError: Error, Equatable {
    case invalidManifest
    case missingTrustAnchor
    case invalidSignature
    case insecureURL
    case invalidChecksum
}

public struct AppUpdateChecker: Sendable {
    /// Ed25519 公钥（raw 32 字节）。为 nil 时拒绝任何清单——没有信任锚就不该相信内容。
    public let trustedKey: Data?

    public init(trustedKey: Data?) {
        self.trustedKey = trustedKey
    }

    /// 校验并解读清单。
    ///
    /// - Parameters:
    ///   - manifestData: 清单原始字节。**签名对象就是这段字节本身**，
    ///     先验签再解析，避免"解析后重新序列化导致签名对不上"。
    ///   - signature: Ed25519 detached 签名。
    public func check(manifestData: Data, signature: Data,
                      currentVersion: String, systemVersion: String) throws -> AppUpdateCheck {
        guard let trustedKey, trustedKey.count == 32 else { throw AppUpdateError.missingTrustAnchor }
        let publicKey: Curve25519.Signing.PublicKey
        do { publicKey = try Curve25519.Signing.PublicKey(rawRepresentation: trustedKey) }
        catch { throw AppUpdateError.missingTrustAnchor }
        guard publicKey.isValidSignature(signature, for: manifestData) else { throw AppUpdateError.invalidSignature }

        guard let manifest = try? JSONDecoder().decode(AppUpdateManifest.self, from: manifestData) else {
            throw AppUpdateError.invalidManifest
        }
        guard Self.isVersion(manifest.version) else { throw AppUpdateError.invalidManifest }
        guard manifest.sha256.count == 64, manifest.sha256.allSatisfy({ $0.isHexDigit }) else {
            throw AppUpdateError.invalidChecksum
        }
        guard let url = URL(string: manifest.url), url.scheme?.lowercased() == "https" else {
            throw AppUpdateError.insecureURL
        }

        guard VersionOrdering.compare(manifest.version, currentVersion) > 0 else {
            return .upToDate(current: currentVersion)
        }
        guard VersionOrdering.compare(systemVersion, manifest.minimumOS) >= 0 else {
            return .unsupportedSystem(minimumOS: manifest.minimumOS)
        }
        return .available(version: manifest.version, url: url, notes: manifest.notes)
    }

    public static func isVersion(_ value: String) -> Bool {
        // 更新清单强制三段式（与 scripts/release.sh 的版本校验一致）。
        let parts = value.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3 else { return false }
        return parts.allSatisfy { !$0.isEmpty && $0.allSatisfy(\.isNumber) }
    }
}

/// 纯数字版本比较：逐段比大小，缺失段按 0 处理。
/// 特意不引入语义化版本的预发布标记——本项目不发 alpha/beta 通道。
public enum VersionOrdering {
    public static func compare(_ lhs: String, _ rhs: String) -> Int {
        func parts(_ value: String) -> [Int] {
            value.split(separator: ".").map { Int($0) ?? 0 }
        }
        let left = parts(lhs), right = parts(rhs)
        for index in 0..<max(left.count, right.count) {
            let a = index < left.count ? left[index] : 0
            let b = index < right.count ? right[index] : 0
            if a != b { return a < b ? -1 : 1 }
        }
        return 0
    }
}
