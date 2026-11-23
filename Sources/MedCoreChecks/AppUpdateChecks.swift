import CryptoKit
import Foundation
import MedCoreCore

/// 应用更新检查（D3）的回归检查。
///
/// 重点不是"能解析 JSON"，而是**没有有效签名就绝不放行**，
/// 以及版本比较不会把降级或同版本误判为可更新。
func appUpdateChecks() throws {
    let key = Curve25519.Signing.PrivateKey()
    let checker = AppUpdateChecker(trustedKey: key.publicKey.rawRepresentation)

    func signed(_ manifest: AppUpdateManifest) throws -> (Data, Data) {
        let data = try JSONEncoder().encode(manifest)
        return (data, try key.signature(for: data))
    }
    let base = AppUpdateManifest(version: "1.0.0", build: 200, minimumOS: "14.0",
                                 url: "https://example.com/MedCore-1.0.0.zip",
                                 sha256: String(repeating: "a", count: 64), bytes: 1_000, notes: "首个 1.0")

    // 1. 新版本可用。
    let (data, signature) = try signed(base)
    guard case .available(let version, let url, _) = try checker.check(manifestData: data, signature: signature,
                                                                     currentVersion: "0.2.100", systemVersion: "26.7.3") else {
        throw NSError(domain: "AppUpdateCheck", code: 1, userInfo: [NSLocalizedDescriptionKey: "应判定为可更新"])
    }
    try verify(version == "1.0.0" && url.absoluteString.hasPrefix("https://"))

    // 2. 同版本或更高版本 → 已是最新，不得提示更新（防降级）。
    for current in ["1.0.0", "1.0.1"] {
        guard case .upToDate = try checker.check(manifestData: data, signature: signature,
                                                 currentVersion: current, systemVersion: "26.7.3") else {
            throw NSError(domain: "AppUpdateCheck", code: 2, userInfo: [NSLocalizedDescriptionKey: "\(current) 不应提示更新"])
        }
    }

    // 3. 系统版本不足。
    guard case .unsupportedSystem = try checker.check(manifestData: data, signature: signature,
                                                      currentVersion: "0.2.100", systemVersion: "13.6") else {
        throw NSError(domain: "AppUpdateCheck", code: 3, userInfo: [NSLocalizedDescriptionKey: "低系统版本应被拒"])
    }

    // 4. 篡改清单 / 错误签名 / 没有信任锚 → 一律拒绝。
    var tampered = data
    tampered.append(0x20)
    var rejectedTamper = false
    do { _ = try checker.check(manifestData: tampered, signature: signature, currentVersion: "0.2.100", systemVersion: "26.7.3") }
    catch { rejectedTamper = true }
    try verify(rejectedTamper)

    let other = Curve25519.Signing.PrivateKey()
    var rejectedKey = false
    do { _ = try checker.check(manifestData: data, signature: try other.signature(for: data),
                               currentVersion: "0.2.100", systemVersion: "26.7.3") }
    catch { rejectedKey = true }
    try verify(rejectedKey)

    var rejectedNoAnchor = false
    do { _ = try AppUpdateChecker(trustedKey: nil).check(manifestData: data, signature: signature,
                                                         currentVersion: "0.2.100", systemVersion: "26.7.3") }
    catch { rejectedNoAnchor = true }
    try verify(rejectedNoAnchor)

    // 5. 清单内容自身的合法性：http 下载地址、坏摘要、坏版本号。
    for broken in [
        AppUpdateManifest(version: "1.0.0", build: 200, minimumOS: "14.0", url: "http://example.com/a.zip", sha256: String(repeating: "a", count: 64), bytes: 1),
        AppUpdateManifest(version: "1.0.0", build: 200, minimumOS: "14.0", url: "https://example.com/a.zip", sha256: "xyz", bytes: 1),
        AppUpdateManifest(version: "1.0", build: 200, minimumOS: "14.0", url: "https://example.com/a.zip", sha256: String(repeating: "a", count: 64), bytes: 1)
    ] {
        let (payload, sig) = try signed(broken)
        var rejected = false
        do { _ = try checker.check(manifestData: payload, signature: sig, currentVersion: "0.2.100", systemVersion: "26.7.3") }
        catch { rejected = true }
        try verify(rejected)
    }

    // 6. 版本比较本身的边界。
    try verify(VersionOrdering.compare("0.2.100", "1.0.0") < 0)
    try verify(VersionOrdering.compare("1.0", "1.0.0") == 0)
    try verify(VersionOrdering.compare("1.0.10", "1.0.9") > 0)
    try verify(VersionOrdering.compare("26.7.3", "14.0") > 0)

    print("PASS: app update (signature-trusted manifest, downgrade refusal, OS gate, tamper rejection)")
}
