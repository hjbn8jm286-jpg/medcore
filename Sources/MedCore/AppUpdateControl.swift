import Foundation
import SwiftUI
import MedCoreCore

struct AppUpdateControl: View {
    let installedBuild: Int
    let language: String
    private static let channel = URL(string: "https://api.getmedcore.com/releases/macos/")!
    private struct Release: Decodable {
        let version: String
        let build: Int
    }
    @State private var checking = false
    @State private var message = ""
    @State private var available: Release?
    /// 配置了受信公钥时走签名清单校验；未配置则保持原有的 latest.json 轻量检查。
    @AppStorage("update.publicKey") private var updatePublicKey = ""
    @AppStorage("update.manifestURL") private var updateManifestURL = ""
    @State private var downloadURL: URL?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button(InterfaceLanguage.text("检查版本更新", language)) {
                Task { await check() }
            }
            .disabled(checking)
            if checking { ProgressView().controlSize(.small) }
            else if let available {
                Link(destination: downloadURL ?? Self.channel.appendingPathComponent("MedCore-\(available.build)-arm64.zip")) {
                    Text(InterfaceLanguage.text("下载新版", language) + " · " + available.version)
                }
            } else if !message.isEmpty {
                Text(InterfaceLanguage.text(message, language)).foregroundStyle(.secondary)
            }
        }
    }

    @MainActor private func check() async {
        guard !checking else { return }
        checking = true
        available = nil
        downloadURL = nil
        defer { checking = false }
        do {
            let manifestURL = URL(string: updateManifestURL)
                ?? Self.channel.appendingPathComponent("latest.json")
            let request = URLRequest(url: manifestURL,
                                     cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, http.url == request.url else { throw URLError(.badServerResponse) }
            if http.statusCode == 404 { message = "暂无公开更新包"; return }
            guard http.statusCode == 200 else { throw URLError(.badServerResponse) }
            // 配置了 Ed25519 公钥：要求清单带签名的同一份字节，先验签再采信。
            if let key = Data(base64Encoded: updatePublicKey), key.count == 32 {
                let signatureURL = manifestURL.appendingPathExtension("sig")
                let (signature, signatureResponse) = try await URLSession.shared.data(from: signatureURL)
                guard let signatureHTTP = signatureResponse as? HTTPURLResponse,
                      signatureHTTP.statusCode == 200, signature.count <= 1024 else {
                    throw URLError(.cannotParseResponse)
                }
                let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0"
                let system = ProcessInfo.processInfo.operatingSystemVersionString
                switch try AppUpdateChecker(trustedKey: key).check(
                    manifestData: data, signature: signature, currentVersion: version, systemVersion: system) {
                case .available(let newVersion, let url, _):
                    let manifest = try JSONDecoder().decode(Release.self, from: data)
                    available = manifest
                    downloadURL = url
                    message = newVersion
                case .upToDate:
                    message = "当前版本已是最新"
                case .unsupportedSystem(let minimum):
                    message = "新版需要 macOS \(minimum) 或更高版本"
                }
                return
            }
            let release = try JSONDecoder().decode(Release.self, from: data)
            guard release.build > 0, release.version.wholeMatch(of: /[0-9]+\.[0-9]+\.[0-9]+/) != nil
            else { throw URLError(.cannotParseResponse) }
            if release.build > installedBuild { available = release }
            else { message = "当前版本已是最新" }
        } catch {
            message = "暂时无法检查更新，请稍后重试"
        }
    }
}
