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

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button(InterfaceLanguage.text("检查版本更新", language)) {
                Task { await check() }
            }
            .disabled(checking)
            if checking { ProgressView().controlSize(.small) }
            else if let available {
                Link(destination: Self.channel.appendingPathComponent("MedCore-\(available.build)-arm64.zip")) {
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
        defer { checking = false }
        do {
            let request = URLRequest(url: Self.channel.appendingPathComponent("latest.json"),
                                     cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, http.url == request.url else { throw URLError(.badServerResponse) }
            if http.statusCode == 404 { message = "暂无公开更新包"; return }
            guard http.statusCode == 200 else { throw URLError(.badServerResponse) }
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
