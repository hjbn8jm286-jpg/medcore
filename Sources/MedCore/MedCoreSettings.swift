import SwiftUI
import AppKit
import UniformTypeIdentifiers
import MedCoreCore

enum SearchHistory {
    static let key = "search.recentTerms"
    static let revision = "search.historyRevision"
    static func remove(_ term: String? = nil) {
        let defaults = UserDefaults.standard
        let data = defaults.data(forKey: key) ?? Data()
        let recent = (try? JSONDecoder().decode([String].self, from: data)) ?? []
        let remaining = term.map { value in recent.filter { $0 != value } } ?? []
        defaults.set(try? JSONEncoder().encode(remaining), forKey: key)
        defaults.set(UUID().uuidString, forKey: revision)
    }
}

private enum SettingsPage: String, CaseIterable {
    case study = "学习偏好"
    case intelligence = "全智能模式"
    case appearance = "语言与外观"
    case account = "账号与同步"
    case permissions = "通知与权限"
    case about = "关于 MedCore"

    var icon: String {
        switch self {
        case .study: "book"
        case .intelligence: "sparkles"
        case .appearance: "paintpalette"
        case .account: "person.crop.circle"
        case .permissions: "bell"
        case .about: "info.circle"
        }
    }
}

struct MedCoreSettings: View {
    @AppStorage(StudyLanguage.preference) private var language = "zh-Hans"
    private func t(_ key: String) -> String { InterfaceLanguage.text(key, language) }
    @AppStorage(RubricReview.enabledKey) private var smartEnabled = true
    static let showHome = Notification.Name("MedCoreSettings.showHome")
    @AppStorage("sync.endpoint") private var endpoint = MedCoreRuntimeProfile.defaultEndpoint
    @AppStorage(SearchHistory.key) private var history = Data()
    @AppStorage("search.remember") private var remember = true
    @AppStorage("knowledge.overview.separators") private var separators = false
    @AppStorage("packages.publisherKey") private var publisherKey = ""
    @SceneStorage("settings.page") private var page = SettingsPage.study
    @State private var confirmClear = false
    @State private var connection = Connectivity.shared.interface
    @AppStorage("packages.updateStatus") private var updateStatus = ""
    @State private var shortcutsOpen = false
    @State private var exportingDiagnostics = false
    @State private var diagnosticsNote = ""
    @State private var testing = false
    @State private var address = ""
    @State private var feedback: CloudInterfaceMessage = .key("")

    @State private var archives: [(id:String,prompt:String)] = []
    @AppStorage(DriveQuestionSync.preference) private var driveFolder = Data()
    @State private var driveStatus = ""
    @State private var archiveStore: Store?
    @State private var archiveError: String?
    private func readArchive() async {
        do {
            if archiveStore == nil { archiveStore = try await PrivateSyncRuntime.currentLibrary() }
            archives = try await archiveStore?.archivedQuestions() ?? []
        } catch { archiveError = error.localizedDescription }
    }
    var body: some View {
        GeometryReader { geometry in
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(t("设置"))
                        .font(.headline)
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Color.accentColor.opacity(0.16), in: RoundedRectangle(cornerRadius: 7))
                        .padding(.leading, 12)
                        .accessibilityAddTraits(.isHeader)
                    List(selection: $page) {
                        ForEach(SettingsPage.allCases, id: \.self) { item in
                            Label(t(item.rawValue), systemImage: item.icon)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.vertical, 3)
                                .contentShape(Rectangle())
                                .modifier(ButtonFeedback(pressed: false))
                                .tag(item)
                        }
                    }
                    .listStyle(.sidebar)
                }
                .padding(.top, 8)
                .background(.bar)
                .frame(width: geometry.size.width < 720 ? 160 : 195)
                Divider()
                pageForm.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(minWidth: 640, idealWidth: 800, minHeight: 460, idealHeight: 640)
        .onAppear { address = endpoint }
        .onReceive(NotificationCenter.default.publisher(for: Self.showHome)) { _ in
            shortcutsOpen = false
            page = .study
        }
        .onReceive(NotificationCenter.default.publisher(for:Connectivity.changed)) { _ in connection=Connectivity.shared.interface }
        .onReceive(NotificationCenter.default.publisher(for: DriveQuestionSync.changed)) { _ in Task { driveStatus = await DriveQuestionSync.shared.status } }
        .task { await readArchive(); driveStatus = await DriveQuestionSync.shared.status }
        .onReceive(NotificationCenter.default.publisher(for: Store.archiveChanged)) { _ in Task { await readArchive() } }
    }

    private var pageForm: some View {
        Form {
            switch page {
            case .about: aboutSection
            case .study:
                studySections
                searchSection
            case .intelligence:
                Section {
                    Toggle(isOn: $smartEnabled) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(t("全智能模式"))
                            Text(t("讲解与追问由你主动开启。")).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                if smartEnabled { PersonalAISettings(); AIReviewSettings() }
            case .appearance:
                Section { if #available(macOS 15.0, *) { LanguageDownloads() } else { FixedLanguagePicker() } }
                OfflineTranslationPacksSection()
                EditorSizeSetting(title: t("输入字号"))
                AppIconSettings()
            case .permissions:
                StudyNotificationSettings()
                SystemPermissions()
            case .account:
                MembershipPurchaseView()
                Section(t("本机学习账户")) {
                    EmailAccountView()
                    AccountMethodsView()
                    DisclosureGroup("私人教材与图片") { DocumentLibraryView().frame(minHeight:230) }
                    GoogleAccountView()
                }
                serverSection
                AccountDataControls()
                SyncProtocolUpgradeControls()
                driveSection
            }
        }.formStyle(.grouped).controlSize(.regular).id(page)
    }

    private var aboutSection: some View {
        Section(t("关于 MedCore")) {
            LabeledContent(t("应用版本")) {
                if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String {
                    Text(verbatim: version)
                } else { Text(t("开发构建")) }
            }
            if let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String {
                LabeledContent(t("构建号")) { Text(verbatim: build) }
                AppUpdateControl(installedBuild: Int(build) ?? 0, language: language)
            }
            Button(t("导出诊断报告…")) { Task { await exportDiagnostics() } }
                .disabled(exportingDiagnostics)
            if !diagnosticsNote.isEmpty {
                Text(verbatim: diagnosticsNote).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    /// 导出诊断报告：只含版本、系统、计数与固定事件名，不含题目/笔记/账号/令牌。
    @MainActor private func exportDiagnostics() async {
        guard !exportingDiagnostics else { return }
        exportingDiagnostics = true
        defer { exportingDiagnostics = false }
        do {
            let store = try await PrivateSyncRuntime.currentLibrary()
            let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
            let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
            let report = try await store.diagnosticsReport(
                appVersion: version, build: build,
                macOS: ProcessInfo.processInfo.operatingSystemVersionString,
                locale: language)
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.json]
            panel.nameFieldStringValue = "MedCore-诊断报告-\(version).json"
            guard panel.runModal() == .OK, let url = panel.url else { return }
            try report.text.write(to: url, atomically: true, encoding: .utf8)
            diagnosticsNote = "已导出：\(url.lastPathComponent)"
        } catch {
            diagnosticsNote = "导出失败，请稍后重试。"
        }
    }

    @ViewBuilder private var studySections: some View {
        Section(t("键盘与触摸板")) {
            Button(t("自定义快捷键…")) { shortcutsOpen = true }
                .sheet(isPresented: $shortcutsOpen) { ShortcutSettings() }
            Text(t("答题区三指左扫进入下一题，右扫返回上一题。")).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
        }
        Section {
            DisclosureGroup(InterfaceLanguage.format("已归档题目（%@）", language, String(archives.count))) {
                ForEach(archives, id: \.id) { item in
                    HStack {
                        Text(verbatim:item.prompt).fixedSize(horizontal:false,vertical:true)
                        Spacer()
                        Button(t("恢复")) { Task {
                            do { try await archiveStore?.setArchive(item.id, prompt: nil) }
                            catch { archiveError = error.localizedDescription }
                        } }
                    }
                }
            }
            if let archiveError { Text(CloudInterfaceMessage.diagnostic(archiveError).rendered(language)).foregroundStyle(.red) }
        }
    }

    private var driveSection: some View {
        Section(t("iCloud Drive · 私人题库")) {
            Button(t(driveFolder.isEmpty ? "选择 iCloud Drive 同步文件夹…" : "更改同步文件夹…")) {
                let panel = NSOpenPanel()
                panel.canChooseDirectories = true; panel.canChooseFiles = false
                panel.allowsMultipleSelection = false
                guard panel.runModal() == .OK, let url = panel.url else { return }
                do {
                    guard FileManager.default.isUbiquitousItem(at: url) else { throw ExchangeError.invalid("请选择 iCloud Drive 内的文件夹。") }
                    driveFolder = try url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
                    if let archiveStore { Task { await DriveQuestionSync.shared.synchronize(store: archiveStore) } }
                } catch { driveStatus = error.localizedDescription }
            }
            if !driveFolder.isEmpty {
                Button(t("停用私人题库同步")) { driveFolder = Data(); driveStatus = "" }
            }
            Group { if driveStatus.isEmpty { Text(t("在两台 Mac 上选择同一个私人文件夹，自动合并新导入的题目。")) } else { Text(CloudInterfaceMessage.syncStatus(driveStatus, language: language)) } }.font(.caption)
        }
    }

    private var searchSection: some View {
            Section(t("搜索与阅读")) {
                Toggle(t("记录最近搜索"), isOn: $remember)
                LabeledContent(t("最近搜索")) {
                    Button(t("清空历史记录"), role: .destructive) { confirmClear = true }
                        .disabled(((try? JSONDecoder().decode([String].self, from: history)) ?? []).isEmpty)
                }
                Toggle(t("显示知识点总览分隔线"), isOn: $separators)
            }
            .alert(t("清空历史记录"), isPresented: $confirmClear) {
                Button(t("取消"), role: .cancel) {}
                Button(t("清空历史记录"), role: .destructive) { SearchHistory.remove() }
            }
    }

    private var serverSection: some View {
        Section {
            LabeledContent(t("网络连接"), value: t(connection))
            TextField(t("服务器地址"), text: $address, prompt: Text(MedCoreRuntimeProfile.defaultEndpoint))
                .onSubmit { if address != endpoint { saveAddress() } }
                .onChange(of: address) { if address != endpoint { feedback = .key("") } }
            ViewThatFits(in: .horizontal) {
                HStack { serverActions }
                VStack(alignment: .leading) { serverActions }
            }
            if !feedback.rendered(language).isEmpty {
                Text(feedback.rendered(language)).font(.caption).foregroundStyle(.secondary)
            }
            TextField(t("教材发布公钥（Base64）"),text:$publisherKey)
            if !updateStatus.isEmpty { LabeledContent(t("题库更新"), value: CloudInterfaceMessage.syncStatus(updateStatus, language: language)) }
        } header: { Text(t("服务器地址")) } footer: {
            Text(t("默认服务器为 https://api.getmedcore.com，可在此改为你的 HTTPS 地址。未登录时使用本机数据库。"))
        }
    }

    @ViewBuilder private var serverActions: some View {
        Button(t(testing ? "正在测试…" : "测试教材 API")) {
            guard let url = URL(string:address), HTTPSyncTransport.accepts(endpoint:url) else { feedback = .key("请输入有效的 HTTPS 地址"); return }
            let testedAddress = address
            testing = true
            Task {
                defer { testing = false }
                do {
                    let catalog = try await NetworkClient().decode(TextbookCatalog.self, request: URLRequest(url:url.appendingPathComponent("v1/textbooks/anatomy/catalog")))
                    try catalog.validate()
                    guard catalog.title == "人体解剖学" else { throw PackageError.identityConflict }
                    guard address == testedAddress else { return }
                    feedback = .formatted("教材 API 连接成功 · %@ 个章节包", [String(catalog.chapters.count)])
                } catch { if address == testedAddress { feedback = .diagnostic(error.localizedDescription) } }
            }
        }.disabled(testing || address.isEmpty || !Connectivity.shared.online)
        Button(t("保存地址")) { saveAddress() }
            .buttonStyle(PointerButtonStyle(.borderedProminent)).disabled(address == endpoint)
    }

    private func saveAddress() {
        let value = address.trimmingCharacters(in: .whitespacesAndNewlines)
        if !value.isEmpty {
            guard let url = URL(string:value), HTTPSyncTransport.accepts(endpoint: url) else {
                feedback = .key("请输入 HTTPS 地址，地址中不可包含账号、密码或查询参数。")
                return
            }
        }
        endpoint = value; address = value
        feedback = .key(value.isEmpty ? "地址已移除" : "地址已保存")
    }
}
