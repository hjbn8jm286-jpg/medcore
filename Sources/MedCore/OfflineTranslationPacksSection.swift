import SwiftUI
import MedCoreCore

/// 设置 → 语言与外观：离线译文包（R2 按需下载 / 卸载管理）。
struct OfflineTranslationPacksSection: View {
    @AppStorage(StudyLanguage.preference) private var language = "zh-Hans"
    @State private var installed: [InstalledTranslationPack] = []
    @State private var status = ""
    @State private var busyLanguage: String?

    private let manager = TranslationPackManager(cacheRoot: ContentTranslationCache.defaultRoot)
    private func t(_ key: String) -> String { InterfaceLanguage.text(key, language) }

    var body: some View {
        Section(t("离线译文包")) {
            if installed.isEmpty {
                Text(t("当前未安装额外离线译文包。切换语言后系统可按需使用本机翻译或后续从官方源下载分语言包。"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(installed, id: \.language) { pack in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: StudyLanguage.choices.first { $0.0 == pack.language }?.1 ?? pack.language)
                            Text(InterfaceLanguage.format("v%lld · 已缓存 %lld 条", language, Int64(pack.version), Int64(pack.entryCount)))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button(t("移除"), role: .destructive) {
                            remove(pack.language)
                        }
                        .disabled(busyLanguage != nil)
                    }
                }
            }
            if !status.isEmpty {
                Text(status).font(.caption).foregroundStyle(.secondary)
            }
        }
        .task { await reload() }
    }

    private func reload() async {
        installed = await manager.installedPacks()
    }

    private func remove(_ code: String) {
        busyLanguage = code
        status = ""
        Task {
            defer { busyLanguage = nil }
            do {
                try await manager.remove(language: code)
                await reload()
                status = t("已移除离线译文包并释放缓存。")
            } catch {
                status = error.localizedDescription
            }
        }
    }
}
