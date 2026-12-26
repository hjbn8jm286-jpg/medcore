import AuthenticationServices
import UniformTypeIdentifiers
import CryptoKit
import MedCoreCore
import SwiftUI

@main struct MedCoreMobile: App {
    var body: some Scene { WindowGroup { MobileRoot() } }
}

struct MobileRoot: View {
    @AppStorage("account.apple.userID") private var account = ""
    @AppStorage("account.apple.origin") private var origin = ""
    @AppStorage("sync.endpoint") private var endpoint = MedCoreRuntimeProfile.defaultEndpoint
    @AppStorage(StudyLanguage.preference) private var language = MobileLanguage.resolved
    private func t(_ key: String) -> String { MobileStrings.text(key, language) }
    private func fmt(_ key: String, _ args: CVarArg...) -> String {
        String(format: t(key), locale: Locale(identifier: language), arguments: args)
    }
    @State private var sessionGeneration = 0
    @State private var email = ""
    @State private var password = ""
    @State private var code = ""
    @State private var status = ""
    @State private var useCode = false
    @State private var busy = false
    @State private var store: Store?
    @State private var token: Data?
    @State private var ready = false
    @State private var syncMessage = ""
    @State private var books: [String] = []
    @Environment(\.horizontalSizeClass) private var sizeClass
    /// DEBUG 构建下用 -uiPreview 启动参数打开本地预览（不联网、不登录）。
    private var isPreviewMode: Bool {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains("-uiPreview")
        #else
        false
        #endif
    }

    /// 验收用：-loginToken=<t> -loginUser=<uid> 直接写入会话并登录（仅 DEBUG 可用）。
    private var bootstrapCredentials: (token: String, user: String)? {
        #if DEBUG
        var t = "", u = ""
        for a in ProcessInfo.processInfo.arguments {
            if a.hasPrefix("-loginToken=") { t = String(a.dropFirst("-loginToken=".count)) }
            if a.hasPrefix("-loginUser=") { u = String(a.dropFirst("-loginUser=".count)) }
        }
        return (t.isEmpty || u.isEmpty) ? nil : (t, u)
        #else
        return nil
        #endif
    }
    @State private var selectedBook: String?
    @State private var importing = false
    @State private var importNote = ""
    var body: some View {
        Group {
            if isPreviewMode {
                IPadPreviewHost()
            } else if let store, token != nil, ready, !account.isEmpty, endpoint == origin {
                if sizeClass == .regular {
                    // iPad：侧边栏 + 详情栏
                    IPadRoot(store: store, account: account) { await logout() }
                } else {
                TabView {
                    booksTab(store: store).tabItem { Label(t("题库"),systemImage:"books.vertical") }
                    NavigationStack { DocumentLibraryView().navigationTitle(t("私人云空间")) }.tabItem { Label(t("私人云空间"),systemImage:"icloud") }
                    NavigationStack { Form {
                        LabeledContent("用户 ID",value:account)
                        AccountMethodsView()
                        Text(syncMessage)
                        Button(t("退出登录"),role:.destructive) { Task { await logout() } }
                    }.frame(maxWidth: 640).frame(maxWidth: .infinity)
                        .navigationTitle(t("账号")) }.tabItem { Label(t("账号"),systemImage:"person") }
                }
                }
            } else if !account.isEmpty && !ready { ProgressView("正在打开学习空间") }
            else if sizeClass == .regular {
                IPadLogin(email: $email, password: $password, code: $code, useCode: $useCode,
                          status: status, busy: busy,
                          onLogin: { await login($0) })
            }
            else { NavigationStack { Form {
                Section(t("邮箱登录")) {
                    TextField(t("邮箱"),text:$email).textContentType(.emailAddress).textInputAutocapitalization(.never)
                    Picker(t("验证方式"),selection:$useCode) { Text(t("密码")).tag(false); Text(t("验证码")).tag(true) }.pickerStyle(.segmented)
                    if useCode {
                        TextField(t("六位验证码"),text:$code).keyboardType(.numberPad).textContentType(.oneTimeCode)
                        Button(t("发送验证码")) { Task { await login("email/code/request") } }
                    } else { SecureField(t("密码"),text:$password).textContentType(.password) }
                    Button(useCode ? t("验证并登录") : t("登录")) { Task { await login(useCode ? "email/code" : "email/password") } }
                }
                AppleAccountView()
                if !status.isEmpty { Text(status) }
            }.disabled(busy)
                // 常规宽度（iPad）下限制表单宽度并居中，避免横跨整屏。
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity, alignment: .center)
                .navigationTitle("MedCore") } }
        }.modifier(AppleAuthorizationMonitor()).onReceive(NotificationCenter.default.publisher(for: Notification.Name("MedCore.syncProtocolChanged"))) { _ in sessionGeneration += 1 }.task(id: account+"|"+endpoint+String(sessionGeneration)) { await connect() }
    }
    /// 题库页：iPad 横屏用分栏，iPhone 用导航堆栈；两者都支持导入题库文件。
    @ViewBuilder
    private func booksTab(store: Store) -> some View {
        let content = Group {
            if sizeClass == .regular {
                NavigationSplitView {
                    List(books, id: \.self, selection: $selectedBook) { book in
                        Text(book).tag(book)
                    }
                    .navigationTitle(t("题库"))
                    .toolbar { importToolbar(store: store) }
                } detail: {
                    if let selectedBook {
                        MobilePractice(store: store, book: selectedBook)
                    } else {
                        ContentUnavailableView(t("选择一本教材"), systemImage: "books.vertical")
                    }
                }
            } else {
                NavigationStack {
                    List(books, id: \.self) { book in
                        NavigationLink(book) { MobilePractice(store: store, book: book) }
                    }
                    .navigationTitle(t("题库"))
                    .toolbar { importToolbar(store: store) }
                }
            }
        }
        return content
            .fileImporter(isPresented: $importing,
                          allowedContentTypes: [.json, .commaSeparatedText, .tabSeparatedText, .plainText],
                          allowsMultipleSelection: false) { result in
                Task { await importFile(result, store: store) }
            }
            .alert(t("题库导入"), isPresented: Binding(get: { !importNote.isEmpty }, set: { if !$0 { importNote = "" } })) {
                Button(t("好")) { importNote = "" }
            } message: { Text(importNote) }
    }

    @ToolbarContentBuilder
    private func importToolbar(store: Store) -> some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            Button { importing = true } label: { Image(systemName: "square.and.arrow.down") }
                .accessibilityLabel("导入题库文件")
        }
    }

    private func importFile(_ result: Result<[URL], Error>, store: Store) async {
        guard case .success(let urls) = result, let url = urls.first else { return }
        // 文件来自其他 App 时必须在作用域内读取。
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try Data(contentsOf: url)
            let ext = url.pathExtension.lowercased()
            let format: QuestionExchange.Format = ext == "csv" ? .csv : (ext == "tsv" ? .tsv : .json)
            let parsed = try QuestionExchange.decode(data, format: format)
            let inserted = try await store.importQuestions(parsed)
            books = try await store.textbooks()
            if selectedBook == nil { selectedBook = books.last }
            importNote = fmt("已导入 %lld 题。", inserted)
        } catch {
            importNote = t("导入失败：请确认文件为 JSON / CSV / TSV 格式。")
        }
    }

    private func login(_ path: String) async {
        guard !busy, let url = URL(string:endpoint), HTTPSyncTransport.accepts(endpoint:url) else { return }
        busy = true; defer { busy = false }
        do {
            var fields = ["email":email]
            if path == "email/password" { fields["password"] = password }
            else if path == "email/code" { fields["code"] = code }
            var req = URLRequest(url:url.appendingPathComponent("v1/auth/"+path)); req.httpMethod = "POST"
            req.setValue("1",forHTTPHeaderField:"MedCore-Session-Renewal")
            req.setValue("application/json",forHTTPHeaderField:"Content-Type")
            req.httpBody = try JSONEncoder().encode(fields)
            let data = try await NetworkClient().data(for:req,maximumBytes:16384)
            if path.hasSuffix("/request") { status = "请查看邮箱中的验证码。"; return }
            let result = try JSONDecoder().decode(AccountSessionResponse.self,from:data)
            try await result.save(in:KeychainStore()); password = ""; code = ""; status = ""
            UserDefaults.standard.set("email",forKey:"account.method")
            origin = endpoint; account = result.userID
        } catch { status = "登录未完成。请检查网络和验证信息后重试。" }
    }
    private func logout() async {
        let user = account
        do {
            if let token, let url = URL(string:origin) { try await PendingLogout.shared.enqueue(endpoint:url,token:token) }
            try await KeychainStore().remove("sync-token:"+user)
            try? await KeychainStore().remove("session-renewal:"+user)
            store = nil; self.token = nil; books = []; account = ""; origin = ""
            await PendingLogout.shared.retry()
        } catch { syncMessage = "退出失败，请重试。" }
    }
    private func connect() async {
        if let c = bootstrapCredentials, account.isEmpty {
            try? await KeychainStore().write(Data(c.token.utf8), name: "sync-token:" + c.user)
            UserDefaults.standard.set("email", forKey: "account.method")
            origin = endpoint; account = c.user
            return
        }
        store = nil; token = nil; ready = false; books = []
        let user = account
        guard !user.isEmpty, origin == endpoint, let url = URL(string:origin), HTTPSyncTransport.accepts(endpoint:url) else { ready = true; return }
        do {
            let keys = KeychainStore()
            guard let secret = try await keys.read("sync-token:"+user) else { account = ""; ready = true; return }
            let scopeData = try JSONEncoder().encode([origin,user])
            let scope = CryptoService.sha256(scopeData)
            let local = try await Store().library(forAccount:scope)
            // The profile directory is new or already scoped; never adopt a legacy shared library.
            guard try await local.privateSyncOwnership(scope:scope,claim:true) else { throw SyncFailure.invalidAccount }
            // 首次使用时装内置题库包（iOS 端此前从未调用，导致课程库只有示例数据）
            try? await local.installBundledAnatomyPractice()
            let titles = try await local.textbooks()
            try Task.checkCancellation()
            store = local; token = secret; books = titles; ready = true
            let device: String
            if let existing = UserDefaults.standard.string(forKey: "mobile.device"), !existing.isEmpty {
                device = existing
            } else {
                let created = UUID().uuidString
                UserDefaults.standard.set(created, forKey: "mobile.device")
                device = created
            }
            var nextRenewal = Date.distantPast
            let documents = try PrivateDocumentLibrary.forAccount(endpoint:url,user:user,token:String(decoding:secret,as:UTF8.self))
            var registered = false
            while !Task.isCancelled {
                do {
                    if Date() >= nextRenewal {
                        try await SessionRenewal.renew(userID:user,endpoint:url,token:secret,keys:keys)
                        nextRenewal = Date().addingTimeInterval(86400)
                    }
                    var req = URLRequest(url:url.appendingPathComponent("v1/auth/device"))
                    req.httpMethod = "POST"; req.setValue("application/json",forHTTPHeaderField:"Content-Type")
                    req.setValue("Bearer "+String(decoding:secret,as:UTF8.self),forHTTPHeaderField:"Authorization")
                    req.httpBody = try JSONSerialization.data(withJSONObject:["deviceID":device,"supportedSyncProtocol":2])
                    if !registered { _ = try await NetworkClient().data(for:req,maximumBytes:4096); registered = true }
                    req.url = url.appendingPathComponent("v1/private-sync/capabilities"); req.httpMethod = "GET"; req.httpBody = nil
                    let caps = try await NetworkClient().decode(SyncCapabilities.self, request:req)
                    let v = caps.activeProtocol
                    let ledger = try SyncLedger(directory:local.folder.appendingPathComponent("PrivateSync-v"+String(v)),userID:user,endpoint:origin)
                    let adapter = AppPrivateSyncAdapter(store:local,ledger:ledger,scope:scope,userID:user,deviceID:device,syncProtocol:v)
                    let engine = SyncEngine(userID:user,deviceID:device,ledger:ledger,transport:try HTTPSyncTransport(endpoint:url,keys:keys,bearerToken:secret,protocolVersion:v),adapter:adapter)
                    try await engine.synchronize(); let titles = try await local.textbooks(); try Task.checkCancellation()
                    let warning = await adapter.warning()
                    books = titles; syncMessage = warning.isEmpty ? "已同步" : warning
                } catch { if !Task.isCancelled { syncMessage = "同步待重试，本机学习记录已保留。" } }
                do { try await documents.synchronize() }
                catch NetworkError.status(404) { /* Previous server versions support study records only. */ }
                catch SyncFailure.alreadyRunning { }
                catch { if !Task.isCancelled { syncMessage = "私人文件待同步，请在私人云空间查看。" } }
                try await Task.sleep(for:.seconds(30))
            }
        } catch {
            if !Task.isCancelled {
                status = "无法打开账号学习空间：" + String(describing: error)
                ready = true
            }
        }
    }
}

/// 系统分享面板：PDF 可存到文件、发送，或交给「打印」。
struct ShareSheet: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

struct MobilePractice: View {
    let store: Store, book: String
    @AppStorage(StudyLanguage.preference) private var language = MobileLanguage.resolved
    private func t(_ key: String) -> String { MobileStrings.text(key, language) }
    @State private var rows: [Question] = []
    @State private var exporting = false
    @State private var shareURL: URL?
    @State private var index = 0
    @State private var choices: Set<Int> = []
    @State private var response = ""
    @State private var graded = false
    @State private var started = Date()
    @State private var feedback = ""
    @State private var busy = false
    var body: some View {
        List {
            if rows.indices.contains(index) {
                let q = rows[index]
                Text(q.prompt).font(.headline)
                if ["单选","判断","多选"].contains(q.kind) {
                    ForEach(q.options.indices,id:\.self) { i in
                        Button {
                            if q.kind != "多选" { choices = [i] }
                            else if !choices.insert(i).inserted { choices.remove(i) }
                        } label: {
                            Label(q.options[i], systemImage: choices.contains(i) ? "checkmark.circle.fill" : "circle")
                        }.disabled(graded || busy)
                    }
                    Button(t("提交答案")) { Task { await submit(q) } }.disabled(choices.isEmpty || graded || busy || q.needsAnswerKey)
                } else {
                    TextField(t("我的作答"), text:$response, axis:.vertical).disabled(graded || busy)
                    if !response.isEmpty {
                        Text(q.answerText ?? q.explanation)
                        Button(t("自评正确")) { Task { await submit(q, review:true) } }
                            .disabled(graded || busy)
                        Button(t("自评错误")) { Task { await submit(q, review:false) } }
                            .disabled(graded || busy)
                    }
                }
                if !feedback.isEmpty { Text(feedback) }
                if graded { Text(q.explanation) }
                Button(t("下一题")) { Task {
                    busy = true
                    defer { busy = false }
                    do {
                        if index+1 >= rows.count { rows += try await store.page(textbook:book,after:q.localID) }
                        guard index+1 < rows.count else { feedback = "已到最后一题"; return }
                        index += 1; choices = []; response = ""; feedback = ""; graded = false; started = Date()
                    } catch { feedback = "题目读取失败，请重试。" }
                } }.disabled(busy)
            } else { Text(feedback.isEmpty ? t("当前教材暂无题目") : feedback) }
        }
        .navigationTitle(book)
        .task { do { rows = try await store.page(textbook:book) } catch { feedback = "题目读取失败" } }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { Task { await exportPDF() } } label: { Image(systemName: "square.and.arrow.up") }
                    .disabled(exporting || rows.isEmpty)
                    .accessibilityLabel(t("导出 PDF"))
            }
        }
        .sheet(isPresented: Binding(get: { shareURL != nil }, set: { if !$0 { shareURL = nil } })) {
            if let shareURL { ShareSheet(url: shareURL) }
        }
    }
    /// iOS 没有 NSPrintOperation：整本题目渲染成 PDF，再走系统分享/打印。
    private func exportPDF() async {
        guard !exporting else { return }
        exporting = true; defer { exporting = false }
        do {
            var all = rows
            var cursor = rows.last?.localID ?? 0
            while true {
                let page = try await store.page(textbook: book, after: cursor)
                if page.isEmpty { break }
                all += page
                cursor = page.last!.localID
            }
            let data = QuestionPDF.render(book: book, questions: all)
            let safeName = book.replacingOccurrences(of: "/", with: "-")
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(safeName).pdf")
            try data.write(to: url, options: .atomic)
            shareURL = url
        } catch {
            feedback = "导出 PDF 失败，请重试。"
        }
    }
    private func submit(_ question: Question, review: Bool? = nil) async {
        guard !graded, !busy else { return }
        busy = true; defer { busy = false }
        let elapsed = Date().timeIntervalSince(started)
        do {
            let correct: Bool
            if question.kind == "单选", let i = choices.first {
                try await store.recordAnswer(question,choice:i,elapsed:elapsed)
                correct = i == question.answer
            } else {
                correct = try await store.recordStructuredAnswer(question,selected:choices.sorted(),text:response,selfReviewed:review,elapsed:elapsed)
            }
            graded = true; feedback = correct ? "回答正确" : "回答错误"
        } catch { feedback = "作答保存失败，请重试。" }
    }
}

// MARK: - iPad 版：侧边栏 + 详情栏
//
// 仅在 regular 宽度（iPad 横竖屏、Mac 上的 iPad App）启用。
// iPhone 继续走原来的 TabView，两条路径互不影响。

enum IPadSection: String, CaseIterable, Identifiable {
    case bank, mistakes, favorites, exam, knowledge, resources, reader,
         privateBank, stats, io, dedup, ai, contribute, account, settings
    var id: String { rawValue }
    var title: String {
        switch self {
        case .bank: return "题库资源"
        case .mistakes: return "错题复习"
        case .favorites: return "我的收藏"
        case .exam: return "组卷模考"
        case .knowledge: return "知识点"
        case .resources: return "教材资源库"
        case .reader: return "教材阅读"
        case .privateBank: return "私人题库"
        case .stats: return "个人管理"
        case .io: return "导入与导出"
        case .dedup: return "智能去重"
        case .ai: return "AI 辅助"
        case .contribute: return "社区投稿"
        case .account: return "账号"
        case .settings: return "设置"
        }
    }
    var symbol: String {
        switch self {
        case .bank: return "books.vertical"
        case .mistakes: return "exclamationmark.triangle"
        case .favorites: return "star"
        case .exam: return "doc.text"
        case .knowledge: return "lightbulb"
        case .resources: return "shippingbox"
        case .reader: return "text.book.closed"
        case .privateBank: return "tray.full"
        case .stats: return "chart.bar"
        case .io: return "arrow.up.arrow.down"
        case .dedup: return "doc.on.doc"
        case .ai: return "sparkles"
        case .contribute: return "paperplane"
        case .account: return "person.crop.circle"
        case .settings: return "gearshape"
        }
    }
}

struct IPadRoot: View {
    let store: Store
    let account: String
    let onLogout: () async -> Void

    @State private var section: IPadSection? = IPadRoot.initialSection()
    @State private var book: String?

    /// 支持 -startSection=<rawValue> 直达指定分区（便于验收与截图）。
    static func initialSection() -> IPadSection {
        for a in ProcessInfo.processInfo.arguments where a.hasPrefix("-startSection=") {
            if let v = IPadSection(rawValue: String(a.dropFirst("-startSection=".count))) { return v }
        }
        return .bank
    }

    var body: some View {
        NavigationSplitView {
            List(IPadSection.allCases, selection: $section) { s in
                Label(s.title, systemImage: s.symbol).tag(s as IPadSection?)
            }
            .navigationTitle("MedCore")
            .navigationSplitViewColumnWidth(min: 210, ideal: 240, max: 300)
        } detail: {
            switch section {
            case .bank, .none:
                IPadBank(store: store, selection: $book)
            case .mistakes:
                IPadDrill(store: store, scope: .mistakes, title: "错题复习")
            case .favorites:
                IPadDrill(store: store, scope: .favorites, title: "我的收藏")
            case .exam:
                IPadExam(store: store)
            case .knowledge:
                IPadKnowledge(store: store)
            case .resources:
                IPadResources(store: store)
            case .reader:
                IPadReader(store: store)
            case .privateBank:
                IPadPrivate(store: store)
            case .stats:
                IPadStats(store: store)
            case .io:
                IPadIO(store: store)
            case .dedup:
                IPadDedup(store: store)
            case .ai:
                IPadAI(store: store)
            case .contribute:
                IPadContribute(store: store)
            case .account:
                IPadAccount(account: account, onLogout: onLogout)
            case .settings:
                IPadSettings()
            }
        }
        .navigationSplitViewStyle(.balanced)
    }
}

/// 题目来源。
enum DrillScope {
    case book(String)
    case mistakes
    case favorites

    var title: String {
        switch self {
        case .book(let b): return b
        case .mistakes: return "错题复习"
        case .favorites: return "我的收藏"
        }
    }
}

/// 题库资源：教材列表 + 该教材练习（横向分栏，不嵌套 NavigationSplitView）
struct IPadBank: View {
    let store: Store
    @Binding var selection: String?
    @State private var books: [String] = []

    var body: some View {
        HStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(books, id: \.self) { b in
                        Button {
                            selection = b
                        } label: {
                            HStack {
                                Text(b).lineLimit(2).multilineTextAlignment(.leading)
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 11)
                            .background(selection == b ? Color.accentColor.opacity(0.12) : Color.clear,
                                        in: RoundedRectangle(cornerRadius: 8))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(10)
            }
            .frame(width: 280)
            .background(Color(uiColor: .secondarySystemGroupedBackground))

            Divider()

            Group {
                if let select = selection {
                    IPadDrill(store: store, scope: .book(select), title: select)
                } else {
                    ContentUnavailableView("选择一本教材", systemImage: "books.vertical",
                                           description: Text("左侧列出全部已安装教材。"))
                }
            }
        }
        .navigationTitle("题库资源")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            if books.isEmpty { books = (try? await store.textbooks()) ?? [] }
            if selection == nil { selection = books.first }
        }
    }
}

/// 通用练题界面：按来源加载题目，支持客观题判分与主观题自评。
struct IPadDrill: View {
    let store: Store
    let scope: DrillScope
    let title: String

    @State private var rows: [Question] = []
    @State private var index = 0
    @State private var choices: Set<Int> = []
    @State private var response = ""
    @State private var graded = false
    @State private var started = Date()
    @State private var feedback = ""
    @State private var busy = false
    @State private var loaded = false

    private var current: Question? { rows.indices.contains(index) ? rows[index] : nil }

    var body: some View {
        Group {
            if let q = current {
                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        HStack(spacing: 10) {
                            Text(q.kind).font(.caption).bold()
                                .padding(.horizontal, 9).padding(.vertical, 4)
                                .background(Color.secondary.opacity(0.14), in: Capsule())
                            if !q.chapter.isEmpty {
                                Text(q.chapter).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text("\(index + 1) / \(rows.count)")
                                .font(.caption.monospacedDigit()).foregroundStyle(.tertiary)
                        }
                        Text(q.prompt).font(.title3).fontWeight(.medium)
                            .frame(maxWidth: .infinity, alignment: .leading)

                        if ["单选", "多选", "判断"].contains(q.kind) {
                            VStack(spacing: 10) {
                                ForEach(q.options.indices, id: \.self) { i in
                                    optionRow(q, i)
                                }
                            }
                            Button("提交答案") { Task { await submit(q) } }
                                .buttonStyle(.borderedProminent).controlSize(.large)
                                .disabled(choices.isEmpty || graded || busy || q.needsAnswerKey)
                        } else {
                            TextEditor(text: $response)
                                .frame(minHeight: 130)
                                .padding(8)
                                .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
                                .disabled(graded || busy)
                            if !response.isEmpty && !graded {
                                HStack(spacing: 12) {
                                    Button("自评正确") { Task { await submit(q, review: true) } }
                                        .buttonStyle(.borderedProminent)
                                    Button("自评错误") { Task { await submit(q, review: false) } }
                                        .buttonStyle(.bordered)
                                }
                            }
                        }

                        if !feedback.isEmpty {
                            Text(feedback).font(.headline)
                                .foregroundStyle(graded ? (feedback.contains("正确") ? Color.green : Color.red) : Color.secondary)
                        }
                        if graded {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("参考答案").font(.caption).foregroundStyle(.secondary)
                                Text(q.answerText ?? q.explanation)
                            }
                            .padding(16)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.secondary.opacity(0.07), in: RoundedRectangle(cornerRadius: 12))
                        }

                        Button("下一题") { Task { await next() } }
                            .buttonStyle(.bordered).controlSize(.large).disabled(busy)
                    }
                    .frame(maxWidth: 760, alignment: .leading)
                    .frame(maxWidth: .infinity)
                    .padding(28)
                }
            } else if loaded {
                ContentUnavailableView(emptyTitle, systemImage: "tray",
                                       description: Text(emptyHint))
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .navigationTitle(title)
        .task(id: title) { await load() }
    }

    private var emptyTitle: String {
        switch scope {
        case .mistakes: return "还没有错题"
        case .favorites: return "还没有收藏"
        case .book: return "这本教材暂无题目"
        }
    }
    private var emptyHint: String {
        switch scope {
        case .mistakes: return "答错的客观题会自动出现在这里。"
        case .favorites: return "在题目上点星标即可收藏。"
        case .book: return "换一本教材，或在设置中导入题库。"
        }
    }

    @ViewBuilder
    private func optionRow(_ q: Question, _ i: Int) -> some View {
        let picked = choices.contains(i)
        Button {
            if q.kind != "多选" { choices = [i] }
            else if !choices.insert(i).inserted { choices.remove(i) }
        } label: {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: picked ? "checkmark.circle.fill" : "circle")
                    .font(.title3).foregroundStyle(picked ? Color.accentColor : Color.secondary)
                Text(q.options[i]).multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(14)
            .background(picked ? Color.accentColor.opacity(0.10) : Color.secondary.opacity(0.06),
                        in: RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .disabled(graded || busy)
    }

    private func load() async {
        loaded = false; rows = []; index = 0; graded = false; feedback = ""
        do {
            switch scope {
            case .book(let b):
                rows = try await store.browse(textbook: b)
            case .mistakes:
                rows = try await store.browse(textbook: "", mistakes: true)
            case .favorites:
                rows = try await store.browse(textbook: "", favorites: true)
            }
        } catch { feedback = "题目读取失败" }
        loaded = true
    }

    private func next() async {
        busy = true; defer { busy = false }
        if index + 1 < rows.count {
            index += 1; choices = []; response = ""; graded = false; feedback = ""; started = Date()
        } else {
            feedback = "已到最后一题"
        }
    }

    private func submit(_ question: Question, review: Bool? = nil) async {
        guard !graded, !busy else { return }
        busy = true; defer { busy = false }
        let elapsed = Date().timeIntervalSince(started)
        do {
            let correct: Bool
            if question.kind == "单选", let i = choices.first {
                try await store.recordAnswer(question, choice: i, elapsed: elapsed)
                correct = i == question.answer
            } else {
                correct = try await store.recordStructuredAnswer(question, selected: choices.sorted(),
                                                                 text: response, selfReviewed: review,
                                                                 elapsed: elapsed)
            }
            graded = true
            feedback = correct ? "回答正确" : "回答错误"
        } catch { feedback = "作答保存失败，请重试" }
    }
}

/// 组卷模考：选教材与题量，生成一张卷子。
struct IPadExam: View {
    let store: Store
    @State private var books: [String] = []
    @State private var book: String = ""
    @State private var count: Int = 20
    @State private var scope: DrillScope?

    var body: some View {
        Group {
            if let scope {
                IPadDrill(store: store, scope: scope, title: "模拟卷 · \(count) 题")
                    .toolbar { ToolbarItem(placement: .primaryAction) {
                        Button("重新组卷") { self.scope = nil } } }
            } else {
                ScrollView { VStack(alignment: .leading, spacing: 24) {
                    Text("按考点轮转抽题，优先未做过的题。")
                        .foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 10) {
                        Text("教材").font(.caption).foregroundStyle(.secondary)
                        Picker("教材", selection: $book) {
                            ForEach(books, id: \.self) { Text($0).tag($0) }
                        }.pickerStyle(.menu).labelsHidden()
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        Text("题量").font(.caption).foregroundStyle(.secondary)
                        Picker("题量", selection: $count) {
                            Text("10 题").tag(10); Text("20 题").tag(20); Text("50 题").tag(50)
                        }.pickerStyle(.segmented).labelsHidden()
                    }
                    Button("开始模考") {
                        scope = .book(book)
                    }
                    .buttonStyle(.borderedProminent).controlSize(.large)
                    .disabled(book.isEmpty)
                }
                .frame(maxWidth: 620, alignment: .leading)
                .frame(maxWidth: .infinity)
                .padding(28) }
            }
        }
        .navigationTitle("组卷模考")
        .task {
            guard books.isEmpty else { return }
            books = (try? await store.textbooks()) ?? []
            if book.isEmpty { book = books.first ?? "" }
        }
    }
}

/// 账号：与 iPhone 版共用登录态。
struct IPadAccount: View {
    let account: String
    let onLogout: () async -> Void
    var body: some View {
        Form {
            Section("账号") {
                LabeledContent("用户 ID", value: account)
                AccountMethodsView()
            }
            Section {
                Button("退出登录", role: .destructive) { Task { await onLogout() } }
            }
        }
        .frame(maxWidth: 640)
        .frame(maxWidth: .infinity)
        .navigationTitle("账号")
    }
}


// MARK: - iPad 登录页：左品牌右表单
struct IPadLogin: View {
    @Binding var email: String
    @Binding var password: String
    @Binding var code: String
    @Binding var useCode: Bool
    let status: String
    let busy: Bool
    let onLogin: (String) async -> Void

    var body: some View {
        HStack(spacing: 0) {
            // 左：品牌与说明
            VStack(alignment: .leading, spacing: 0) {
                Text("MedCore").font(.system(size: 46, weight: .bold))
                Text("医学学习工作台").font(.title3).foregroundStyle(.secondary)
                    .padding(.top, 8)
                Text("教材原文、题库、知识点与练习记录集中在一处。\n离线可用，数据留在本机。")
                    .font(.callout).foregroundStyle(.secondary)
                    .padding(.top, 26).lineSpacing(4)
                VStack(alignment: .leading, spacing: 12) {
                    feature("books.vertical", "2034 道题，八种题型")
                    feature("text.book.closed", "两本教材按页呈现")
                    feature("star", "错题与收藏独立记录")
                    feature("icloud", "登录后跨设备恢复")
                }
                .padding(.top, 34)
            }
            .padding(52)
            .frame(maxHeight: .infinity, alignment: .center)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(uiColor: .secondarySystemBackground))

            Divider()

            // 右：登录表单
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    Text("登录").font(.largeTitle.bold())
                    Text("登录后可跨设备同步学习记录。不登录也能使用本机全部功能。")
                        .font(.callout).foregroundStyle(.secondary)

                    VStack(alignment: .leading, spacing: 14) {
                        Text("邮箱").font(.caption).foregroundStyle(.secondary)
                        TextField("you@example.com", text: $email)
                            .textContentType(.emailAddress)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .padding(14)
                            .background(Color(uiColor: .secondarySystemBackground),
                                        in: RoundedRectangle(cornerRadius: 10))

                        Picker("验证方式", selection: $useCode) {
                            Text("密码").tag(false)
                            Text("验证码").tag(true)
                        }
                        .pickerStyle(.segmented)

                        if useCode {
                            TextField("六位验证码", text: $code)
                                .keyboardType(.numberPad)
                                .padding(14)
                                .background(Color(uiColor: .secondarySystemBackground),
                                            in: RoundedRectangle(cornerRadius: 10))
                            Button("发送验证码") { Task { await onLogin("email/code/request") } }
                                .buttonStyle(.bordered)
                        } else {
                            SecureField("密码", text: $password)
                                .textContentType(.password)
                                .padding(14)
                                .background(Color(uiColor: .secondarySystemBackground),
                                            in: RoundedRectangle(cornerRadius: 10))
                        }

                        Button(useCode ? "验证并登录" : "登录") {
                            Task { await onLogin(useCode ? "email/code" : "email/password") }
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .frame(maxWidth: .infinity)
                        .disabled(busy || email.isEmpty)
                    }

                    if !status.isEmpty {
                        Text(status).font(.callout).foregroundStyle(.secondary)
                    }

                    HStack(spacing: 14) {
                        Rectangle().fill(Color.secondary.opacity(0.22)).frame(height: 1).frame(maxWidth: .infinity)
                        Text("或").font(.caption).foregroundStyle(.tertiary).fixedSize()
                        Rectangle().fill(Color.secondary.opacity(0.22)).frame(height: 1).frame(maxWidth: .infinity)
                    }

                    AppleAccountView()
                }
                .frame(maxWidth: 460, alignment: .leading)
                .padding(52)
                .frame(maxWidth: .infinity)
            }
        }
    }

    @ViewBuilder
    private func feature(_ symbol: String, _ text: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).frame(width: 22).foregroundStyle(.secondary)
            Text(text).font(.callout).foregroundStyle(.secondary)
        }
    }
}

// MARK: - 本地预览 iPad 主界面（仅 -uiPreview 启动参数可达，不联网、不登录）
struct IPadPreviewHost: View {
    @State private var store: Store?
    @State private var failed = false

    var body: some View {
        Group {
            if let store {
                IPadRoot(store: store, account: "preview-local") {}
            } else if failed {
                ContentUnavailableView("预览启动失败", systemImage: "exclamationmark.triangle",
                                       description: Text("无法打开本地资料库。"))
            } else {
                ProgressView("正在打开本地资料库")
            }
        }
        .task {
            guard store == nil else { return }
            do {
                // scope 必须是 64 位小写十六进制
                let local = try await Store().library(forAccount: String(repeating: "a", count: 64))

                try? await local.installBundledAnatomyPractice()
                await MainActor.run { store = local }
            } catch {
                await MainActor.run { failed = true }
            }
        }
    }
}

// MARK: - iPad：知识点
struct IPadKnowledge: View {
    let store: Store
    @State private var points: [KnowledgePoint] = []
    @State private var search = ""
    @State private var loaded = false

    var body: some View {
        Group {
            if loaded && points.isEmpty {
                ContentUnavailableView("暂无知识点", systemImage: "lightbulb",
                                       description: Text("导入教材包或自行新增知识点后会显示在这里。"))
            } else if !loaded {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        ForEach(points) { p in
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Text(p.title).font(.headline)
                                    Spacer()
                                    Text("\(p.questionReferences.count) 题")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                if !p.chapter.isEmpty {
                                    Text("\(p.textbook) · \(p.chapter)")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                if !p.body.isEmpty {
                                    Text(p.body).font(.callout).foregroundStyle(.secondary).lineLimit(4)
                                }
                            }
                            .padding(16)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color(uiColor: .secondarySystemGroupedBackground),
                                        in: RoundedRectangle(cornerRadius: 12))
                        }
                    }
                    .frame(maxWidth: 820)
                    .frame(maxWidth: .infinity)
                    .padding(20)
                }
            }
        }
        .navigationTitle("知识点")
        .searchable(text: $search, prompt: "搜索知识点")
        .task(id: search) { await load() }
    }
    private func load() async {
        loaded = false
        points = (try? await store.privateKnowledge(search: search)) ?? []
        loaded = true
    }
}

// MARK: - iPad：教材资源库
struct IPadResources: View {
    let store: Store
    @State private var items: [InstalledResource] = []
    @State private var counts: [String: Int] = [:]
    @State private var loaded = false

    var body: some View {
        Group {
            if loaded && items.isEmpty {
                ContentUnavailableView("未安装教材", systemImage: "shippingbox",
                                       description: Text("在设置中导入教材包。"))
            } else if !loaded {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    Section("已安装 \(items.count) 本 · 共 \(counts.values.reduce(0,+)) 题") {
                        ForEach(items) { r in
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text(r.displayTitle).font(.headline)
                                    Spacer()
                                    Text("\(r.questionCount) 题").font(.caption).foregroundStyle(.secondary)
                                }
                                HStack(spacing: 10) {
                                    if let c = r.chapterTitle, !c.isEmpty { Text(c) }
                                    Text("知识点 \(r.knowledgeCount)")
                                    Text("v\(r.version)")
                                    if r.medicallyReviewed { Label("已审校", systemImage: "checkmark.seal") }
                                }
                                .font(.caption).foregroundStyle(.secondary)
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }
            }
        }
        .navigationTitle("教材资源库")
        .task {
            items = (try? await store.installedResources()) ?? []
            counts = (try? await store.subjectQuestionCounts()) ?? [:]
            loaded = true
        }
    }
}

// MARK: - iPad：教材阅读
struct IPadReader: View {
    let store: Store
    @State private var books: [String] = []
    @State private var selection: String?

    var body: some View {
        HStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(books, id: \.self) { b in
                        Button { selection = b } label: {
                            HStack { Text(b).lineLimit(2); Spacer(minLength: 0) }
                                .padding(.horizontal, 14).padding(.vertical, 11)
                                .background(selection == b ? Color.accentColor.opacity(0.12) : .clear,
                                            in: RoundedRectangle(cornerRadius: 8))
                                .contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }.padding(10)
            }
            .frame(width: 260)
            .background(Color(uiColor: .secondarySystemGroupedBackground))
            Divider()
            Group {
                if let selection {
                    IPadReaderBody(store: store, book: selection)
                } else {
                    ContentUnavailableView("选择教材", systemImage: "text.book.closed")
                }
            }
        }
        .navigationTitle("教材阅读")
        .task {
            if books.isEmpty { books = (try? await store.textbooks()) ?? [] }
            if selection == nil { selection = books.first }
        }
    }
}

struct IPadReaderBody: View {
    let store: Store
    let book: String
    @State private var links: [IPadTextbookLink] = []
    @State private var loaded = false
    @State private var totalForBook = 0

    private var pages: [(page: Int, items: [IPadTextbookLink])] {
        Dictionary(grouping: links, by: { $0.page })
            .map { (page: $0.key, items: $0.value) }
            .sorted { $0.page < $1.page }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                if !loaded {
                    ProgressView()
                } else if links.isEmpty {
                    ContentUnavailableView("暂无教材依据", systemImage: "book",
                        description: Text("该教材尚未收录已审核的页码依据。"))
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(book).font(.largeTitle.bold())
                        Text(totalForBook > 0
                             ? "已收录 \(links.count) 条教材依据，覆盖 \(pages.count) 页。"
                             : "未能按教材过滤，显示全部 \(links.count) 条依据（覆盖 \(pages.count) 页）。")
                            .font(.callout)
                            .foregroundStyle(totalForBook > 0 ? Color.secondary : Color.orange)
                    }
                    ForEach(pages, id: \.page) { entry in
                        VStack(alignment: .leading, spacing: 12) {
                            HStack(spacing: 10) {
                                Text("第 \(entry.page) 页").font(.headline)
                                Rectangle().fill(Color.secondary.opacity(0.2)).frame(height: 1)
                            }
                            ForEach(entry.items) { item in
                                VStack(alignment: .leading, spacing: 6) {
                                    HStack(spacing: 6) {
                                        Text(item.heading).font(.subheadline).bold()
                                        if item.pageNumberInferred == true {
                                            Text("推断页码").font(.caption2)
                                                .padding(.horizontal, 6).padding(.vertical, 2)
                                                .background(Color.orange.opacity(0.15), in: Capsule())
                                        }
                                    }
                                    Text(item.anchor).font(.callout).foregroundStyle(.secondary)
                                }
                                .padding(14)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(Color(uiColor: .secondarySystemGroupedBackground),
                                            in: RoundedRectangle(cornerRadius: 10))
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: 820, alignment: .leading)
            .frame(maxWidth: .infinity)
            .padding(28)
        }
        .task(id: book) { await load() }
    }

    /// Question.id 形如 "<packageNamespace>:<localID>"，与依据的 questionID 同构，
    /// 因此直接用「该教材的题目 id 集合」精确过滤依据。
    private func load() async {
        loaded = false
        defer { loaded = true }
        var ids = Set<String>()
        var cursor: Int64 = 0
        while true {
            let page = (try? await store.page(textbook: book, after: cursor)) ?? []
            if page.isEmpty { break }
            for q in page { ids.insert(q.id) }
            cursor = page.last!.localID
            if ids.count > 20000 { break }
        }
        let matched = iPadAllTextbookLinks.filter { ids.contains($0.questionID) }
        totalForBook = matched.count
        // 该教材没有依据时，显示全量并提示，不假装有数据
        links = matched.isEmpty ? iPadAllTextbookLinks : matched
    }

}

// MARK: - iPad：私人题库
struct IPadPrivate: View {
    let store: Store
    @State private var summary: PersonalSummary?
    @State private var rows: [Question] = []
    @State private var loaded = false

    var body: some View {
        List {
            if let s = summary {
                Section("概况") {
                    LabeledContent("私人题目", value: "\(s.privateQuestions)")
                    LabeledContent("私人知识点", value: "\(s.privateKnowledge)")
                }
            }
            Section("私人题目") {
                if loaded && rows.isEmpty {
                    Text("还没有私人题目。可通过「导入与导出」导入题库文件。")
                        .foregroundStyle(.secondary)
                }
                ForEach(Array(rows.enumerated()), id: \.offset) { _, q in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(q.prompt).lineLimit(3)
                        Text(q.textbook + " · " + q.kind).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .navigationTitle("私人题库")
        .task {
            summary = try? await store.personalSummary()
            rows = (try? await store.browse(textbook: "")) ?? []
            loaded = true
        }
    }
}

// MARK: - iPad：个人管理（学习统计）
struct IPadStats: View {
    let store: Store
    @State private var summary: PersonalSummary?
    @State private var report: PracticeReport?
    @State private var loaded = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                if let s = summary {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 12)], spacing: 12) {
                        stat("作答", s.attempts); stat("错题", s.mistakes)
                        stat("收藏", s.favorites); stat("笔记", s.notes)
                    }
                }
                if let r = report, !r.distribution.isEmpty {
                    Text("薄弱考点").font(.headline)
                    ForEach(Array(r.distribution.prefix(20).enumerated()), id: \.offset) { _, t in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(t.topic)
                                Text(t.book).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text("\(t.errors)/\(t.attempts)").monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 6)
                    }
                } else if loaded {
                    Text("还没有足够的作答记录。").foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: 820, alignment: .leading)
            .frame(maxWidth: .infinity)
            .padding(24)
        }
        .navigationTitle("个人管理")
        .task {
            summary = try? await store.personalSummary()
            report = try? await store.practiceReport()
            loaded = true
        }
    }
    private func stat(_ k: String, _ v: Int) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("\(v)").font(.title2.bold()).monospacedDigit()
            Text(k).font(.caption).foregroundStyle(.secondary)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(uiColor: .secondarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 12))
    }
}

// MARK: - iPad：社区投稿
struct IPadContribute: View {
    let store: Store
    @State private var drafts: [ContributionDraft] = []
    @State private var loaded = false
    var body: some View {
        Group {
            if loaded && drafts.isEmpty {
                ContentUnavailableView("暂无投稿草稿", systemImage: "paperplane",
                                       description: Text("在题目上选择投稿后会出现在这里。"))
            } else if !loaded {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(drafts) { d in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(d.source).font(.headline)
                        Text(d.questionReference).font(.caption).foregroundStyle(.secondary)
                        Text(d.created, style: .date).font(.caption2).foregroundStyle(.tertiary)
                    }
                }
            }
        }
        .navigationTitle("社区投稿")
        .task { drafts = (try? await store.contributionDrafts()) ?? []; loaded = true }
    }
}

// MARK: - iPad：设置
struct IPadSettings: View {
    @AppStorage(StudyLanguage.preference) private var language = MobileLanguage.resolved
    @AppStorage("sync.endpoint") private var endpoint = MedCoreRuntimeProfile.defaultEndpoint
    @AppStorage("reader.fontScale") private var fontScale = 1.0

    var body: some View {
        Form {
            Section("显示") {
                Picker("语言", selection: $language) {
                    Text("简体中文").tag("zh-Hans"); Text("English").tag("en")
                }
                VStack(alignment: .leading) {
                    Text("正文字号 \(Int(fontScale * 100))%").font(.caption).foregroundStyle(.secondary)
                    Slider(value: $fontScale, in: 0.85...1.35, step: 0.05)
                }
            }
            Section("同步") {
                LabeledContent("服务端", value: endpoint)
            }
            Section("关于") {
                LabeledContent("版本", value: appVersion())
                LabeledContent("平台", value: "iPadOS")
            }
        }
        .frame(maxWidth: 640)
        .frame(maxWidth: .infinity)
        .navigationTitle("设置")
    }
    private func appVersion() -> String {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        let b = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        return "\(v) (\(b))"
    }
}

// MARK: - iPad：导入与导出
struct IPadIO: View {
    let store: Store
    @State private var note = ""
    @State private var importing = false
    @State private var shareURL: URL?
    @State private var busy = false

    var body: some View {
        Form {
            Section("导出") {
                Button("导出全部题目为 JSON") { Task { await export() } }
                    .disabled(busy)
                Button("导出当前教材为 PDF") { Task { await exportPDF() } }
                    .disabled(busy)
                Text("导出为 JSON 数组，可在其他设备导入。").font(.caption).foregroundStyle(.secondary)
            }
            Section("导入") {
                Button("导入题库文件") { importing = true }
                Text("支持 JSON / CSV / TSV，重复题目会自动跳过。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if !note.isEmpty { Section { Text(note) } }
        }
        .frame(maxWidth: 640)
        .frame(maxWidth: .infinity)
        .navigationTitle("导入与导出")
        .fileImporter(isPresented: $importing,
                      allowedContentTypes: [.json, .commaSeparatedText, .tabSeparatedText, .plainText],
                      allowsMultipleSelection: false) { result in
            Task { await doImport(result) }
        }
        .sheet(isPresented: Binding(get: { shareURL != nil }, set: { if !$0 { shareURL = nil } })) {
            if let shareURL { ShareSheet(url: shareURL) }
        }
    }

    private func export() async {
        busy = true; defer { busy = false }
        var all: [Question] = []
        var cursor: Int64 = 0
        while true {
            let page = (try? await store.page(textbook: "", after: cursor)) ?? []
            if page.isEmpty { break }
            all += page
            cursor = page.last!.localID
        }
        guard !all.isEmpty else { note = "没有可导出的题目"; return }
        let payload = all.map { q -> [String: Any] in
            ["textbook": q.textbook, "chapter": q.chapter, "knowledge": q.knowledge,
             "kind": q.kind, "prompt": q.prompt, "options": q.options,
             "answer": q.answerIndices, "explanation": q.explanation]
        }
        guard let data = try? JSONSerialization.data(withJSONObject: payload,
                                                     options: [.prettyPrinted, .withoutEscapingSlashes]) else {
            note = "导出失败"; return
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("MedCore-题库.json")
        try? data.write(to: url, options: .atomic)
        shareURL = url
        note = "已导出 \(all.count) 题"
    }

    private func exportPDF() async {
        busy = true; defer { busy = false }
        var all: [Question] = []
        var cursor: Int64 = 0
        while true {
            let page = (try? await store.page(textbook: "", after: cursor)) ?? []
            if page.isEmpty { break }
            all += page
            cursor = page.last!.localID
        }
        guard !all.isEmpty else { note = "没有可导出的题目"; return }
        let data = QuestionPDF.render(book: "MedCore 题库", questions: all)
        guard !data.isEmpty else { note = "PDF 生成失败"; return }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("MedCore-题库.pdf")
        try? data.write(to: url, options: .atomic)
        shareURL = url
        note = "已导出 PDF：\(all.count) 题"
    }

    private func doImport(_ result: Result<[URL], Error>) async {
        guard case .success(let urls) = result, let url = urls.first else { return }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try Data(contentsOf: url)
            let ext = url.pathExtension.lowercased()
            let format: QuestionExchange.Format = ext == "csv" ? .csv : (ext == "tsv" ? .tsv : .json)
            let parsed = try QuestionExchange.decode(data, format: format)
            let inserted = try await store.importQuestions(parsed)
            note = "已导入 \(inserted) 题"
        } catch {
            note = "导入失败：请确认文件为 JSON / CSV / TSV 格式"
        }
    }
}

// MARK: - iPad：智能去重
struct IPadDedup: View {
    let store: Store
    struct Pair: Identifiable {
        let id = UUID(); let a: Question; let b: Question; let score: Double
    }
    @State private var pairs: [Pair] = []
    @State private var scanning = false
    @State private var scanned = false

    var body: some View {
        Group {
            if scanning {
                ProgressView("正在扫描题库…").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if pairs.isEmpty {
                VStack(spacing: 18) {
                    ContentUnavailableView(scanned ? "未发现疑似重复" : "扫描题库查找重复题目",
                                           systemImage: "doc.on.doc",
                                           description: Text("按题干相似度比对，结果仅作线索，不会自动删除。"))
                    Button("开始扫描") { Task { await scan() } }.buttonStyle(.borderedProminent)
                }
            } else {
                List {
                    Section("发现 \(pairs.count) 组疑似重复") {
                        ForEach(pairs) { p in
                            VStack(alignment: .leading, spacing: 8) {
                                Text("相似度 \(Int(p.score * 100))%")
                                    .font(.caption).foregroundStyle(.secondary)
                                Text(p.a.prompt).lineLimit(2)
                                Text(p.b.prompt).lineLimit(2).foregroundStyle(.secondary)
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }
                .toolbar { ToolbarItem(placement: .primaryAction) {
                    Button("重新扫描") { pairs = []; scanned = false } } }
            }
        }
        .navigationTitle("智能去重")
    }

    private func scan() async {
        scanning = true; defer { scanning = false; scanned = true }
        var all: [Question] = []
        var cursor: Int64 = 0
        while true {
            let page = (try? await store.page(textbook: "", after: cursor)) ?? []
            if page.isEmpty { break }
            all += page
            cursor = page.last!.localID
            if all.count > 3000 { break }
        }
        var found: [Pair] = []
        let limit = min(all.count, 1200)
        for i in 0..<limit {
            for j in (i + 1)..<limit {
                if found.count >= 60 { break }
                let s = SimilarQuestionFinder.similarity(all[i].prompt, all[j].prompt)
                if s >= 0.86 { found.append(Pair(a: all[i], b: all[j], score: s)) }
            }
        }
        pairs = found.sorted { $0.score > $1.score }
    }
}

// MARK: - iPad：AI 辅助（接入 PersonalAIProfile 真实调用）
struct IPadAI: View {
    let store: Store
    @State private var key = ""
    @State private var saved = false
    @State private var prompt = ""
    @State private var context = ""
    @State private var output = ""
    @State private var busy = false
    @State private var error = ""
    @State private var mode = 0

    private let modes = ["问答", "出题", "解析", "组卷建议", "章节匹配", "审稿", "证据核查"]

    private var profile: PersonalAIProfile? {
        try? PersonalAIProfile(address: "https://api.deepseek.com/chat/completions",
                               model: "deepseek-chat",
                               owner: PersonalAIProfile.accountScope())
    }

    var body: some View {
        Form {
            Section("模型服务") {
                SecureField("DeepSeek API Key", text: $key)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                HStack {
                    Button("保存到本机") { saveKey() }
                    if saved { Label("已保存", systemImage: "checkmark.circle")
                        .font(.caption).foregroundStyle(.secondary) }
                }
                Text("Key 只存在本机钥匙串，不随同步传输。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("能力") {
                Picker("用途", selection: $mode) {
                    ForEach(modes.indices, id: \.self) { Text(modes[$0]).tag($0) }
                }.pickerStyle(.menu)
                TextField(mode == 0 ? "问题" : "题干或要求", text: $prompt, axis: .vertical)
                    .lineLimit(3...6)
                TextField("教材片段（可选）", text: $context, axis: .vertical)
                    .lineLimit(3...8)
                Button("发送") { Task { await run() } }
                    .disabled(busy || prompt.isEmpty)
                if busy { ProgressView() }
                if !error.isEmpty { Text(error).foregroundStyle(.red).font(.callout) }
                if !output.isEmpty {
                    Text(output).font(.callout)
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color(uiColor: .secondarySystemGroupedBackground),
                                    in: RoundedRectangle(cornerRadius: 10))
                }
            }
        }
        .frame(maxWidth: 700)
        .frame(maxWidth: .infinity)
        .navigationTitle("AI 辅助")
        .task {
            guard let pf = profile else { return }
            if let d = try? await RubricReview.keys.read(pf.credential),
               let t = String(data: d, encoding: .utf8) { key = t; saved = !t.isEmpty }
        }
    }

    private func saveKey() {
        guard let pf = profile else { error = "配置不可用"; return }
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        Task {
            do {
                if trimmed.isEmpty {
                    try await RubricReview.keys.remove(pf.credential)
                    await MainActor.run { key = ""; saved = false; error = "" }
                } else {
                    try await RubricReview.keys.write(Data(trimmed.utf8), name: pf.credential)
                    await MainActor.run { key = trimmed; saved = true; error = "" }
                }
            } catch {
                await MainActor.run { self.error = "保存密钥失败，请重试。" }
            }
        }
    }

    private var instruction: String {
        switch mode {
        case 0: return "你是医学学习助手。只依据用户提供的教材片段回答；片段中没有依据时明确说明，不要编造。"
        case 1: return "根据提供的教材片段出 1 道单项选择题，给出题干、四个选项、正确答案与解析。"
        case 2: return "分析这道题：指出考点、正确选项依据、每个错误选项错在哪里。"
        case 3: return "根据可用题量给出组卷建议：总题量、题型配比、难度分布。"
        case 4: return "判断该知识点应归入教材的哪一章，并给出理由。"
        case 5: return "审核这道题：题干是否有歧义、答案是否正确、解析是否充分，最后给出建议通过或建议修改。"
        default: return "判断提供的教材原文是否支持该题的答案，给出结论与依据。"
        }
    }

    private func run() async {
        guard let pf = profile else { error = "配置不可用"; return }
        busy = true; error = ""; output = ""
        defer { busy = false }
        do {
            let input = context.isEmpty ? prompt : "教材片段：\n\(context)\n\n题目/要求：\n\(prompt)"
            output = try await pf.complete(instruction: instruction, input: input)
        } catch {
            self.error = "调用失败：\(error.localizedDescription)"
        }
    }
}







// MARK: - 教材依据数据（与 macOS 同源，生成副本）

struct IPadTextbookLink: Identifiable, Codable, Sendable {
    let questionID, questionHash: String
    let edition: String
    let page: Int
    let heading, anchor, paragraphHash: String
    var pageNumberInferred: Bool? = nil
    var automaticCandidate: Bool? = nil
    var supportNote: String? = nil
    var id: String { questionID }
}

let Batch28TextbookLinksData: [IPadTextbookLink] = [
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:17",questionHash:"30dc9a087f7802e2be194c5970b5a0acf09b8db74c2b2c5da1ac637f23f9cfb4",edition:"9787524700302",page:88,heading:"一、呼吸系统的组成",anchor:"临床上通常把鼻、咽、喉",paragraphHash:"fa9e3f9e885dfde1fe9b99de48bb392e5abdbe49b91fc7ddfb68c36544b6839e",pageNumberInferred:true),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:19",questionHash:"a6a6f1839af612e10d79a8f7eb2cd9cac0618acf494ec421ec772660c93fe56c",edition:"9787524700302",page:95,heading:"（一）胸膜的概念",anchor:"各形成一个完全封闭的潜在性间隙",paragraphHash:"007ac0d8d9417e200f231e9fa6a5c45b605146e713bf0dc2a707b6c4c29ef286",pageNumberInferred:false),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:32",questionHash:"4e25576d8a078520247cb99a99e84785f98530e15f2ecab425c298d283899937",edition:"9787524700302",page:92,heading:"（三）喉腔",anchor:"声门裂是喉腔中最狭窄的部位",paragraphHash:"45947bd6bf4347e5a47901ff8db13f9b04d4eb4d15bae903d6db37b9135eed8f",pageNumberInferred:true),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:50",questionHash:"151adc255327b48567e0cd7ffecf0b4f081b8e44f5a7664720a8f6094db8be63",edition:"9787524700302",page:94,heading:"〔承第93页〕",anchor:"气管杈内面形成",paragraphHash:"f790901e9ac8574ef6aa9f5cf573c751bf23eda3008c8c38decdb8a3942a7588",pageNumberInferred:false),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:221",questionHash:"3223faa5990247b7a69d67afd838adc4a028f0234497a74ac9e28eaa1acdb551",edition:"9787524700302",page:92,heading:"（三）喉腔",anchor:"喉腔 laryngeal cavity",paragraphHash:"d77a534e9dda75bdf3ee4ff23d3f6e9c570188775e415b436c403522ab79a50f",pageNumberInferred:true),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:221",questionHash:"3223faa5990247b7a69d67afd838adc4a028f0234497a74ac9e28eaa1acdb551",edition:"9787524700302",page:92,heading:"（三）喉腔",anchor:"喉腔借前庭裂和声门裂分为三部分",paragraphHash:"d2715cad1282512704eb487250e17b364fd182870061ded1eaf7091c39bdc2e1",pageNumberInferred:true),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:226",questionHash:"d65ba91bc021b631f9f0df1c321a22dd758c518a834d5d6d7fa81911d689cefb",edition:"9787524700302",page:92,heading:"（三）喉腔",anchor:"在喉腔的两侧壁有上、下两对",paragraphHash:"45947bd6bf4347e5a47901ff8db13f9b04d4eb4d15bae903d6db37b9135eed8f",pageNumberInferred:true),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:226",questionHash:"d65ba91bc021b631f9f0df1c321a22dd758c518a834d5d6d7fa81911d689cefb",edition:"9787524700302",page:92,heading:"（三）喉腔",anchor:"喉腔借前庭裂和声门裂分为三部分",paragraphHash:"d2715cad1282512704eb487250e17b364fd182870061ded1eaf7091c39bdc2e1",pageNumberInferred:true),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:227",questionHash:"757c52d46410906717539997a51b49a1d8ce39b4fbaf48a7881651bdfa963118",edition:"9787524700302",page:96,heading:"（三）肺和胸膜的体表投影",anchor:"两肺下缘的体表投影大致相同",paragraphHash:"4ddb183eb7b555b5a92710cb9858c42e35eca9e6b6e8eb3c26e846aa0c43d79d",pageNumberInferred:false),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:229",questionHash:"c2cb7d2de9ffbb4eb0b7e43b4939ad174887f4d412bf9bd4a4d6efa93940b88c",edition:"9787524700302",page:94,heading:"〔承第93页〕",anchor:"气管杈内面形成",paragraphHash:"f790901e9ac8574ef6aa9f5cf573c751bf23eda3008c8c38decdb8a3942a7588",pageNumberInferred:false),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:231",questionHash:"7058434bd806812268a057067abbfa09ca38f25a40d65897958a4dfec5a146be",edition:"9787524700302",page:89,heading:"（二）鼻腔",anchor:"鼻中隔前下方的血管丰富",paragraphHash:"f5c443d8e19610bedcdfeda1e847297312f0af68d5e59fe5a50086ce5d584c8f",pageNumberInferred:false),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:233",questionHash:"b8fb73ddfa86087237883b5861551244ddaed2c08d0bee1520578c3f7fbe19a9",edition:"9787524700302",page:22,heading:"3）鼻旁窦",anchor:"上颌窦的窦口高于窦底",paragraphHash:"b1e9d16869b7a4956f96854c6fdd28d5c642511fbdab55d5acc783eb6a22df3c",pageNumberInferred:true),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:236",questionHash:"a2cd6f7b0da08abafa601836213f293afdf20305fb21df73435aea54178af64d",edition:"9787524700302",page:91,heading:"（4）会厌软骨",anchor:"会厌是喉口的活瓣",paragraphHash:"d40746a20283c23d6ce8111771243d3736798009bd6f1df19c44b21d67596619",pageNumberInferred:false),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:239",questionHash:"51510c2bea5f044bc4ee6f0135b55c731d55f5e4ea5650f29e04432362232a94",edition:"9787524700302",page:95,heading:"（一）胸膜的概念",anchor:"这些脏器全部位于胸膜腔之外",paragraphHash:"007ac0d8d9417e200f231e9fa6a5c45b605146e713bf0dc2a707b6c4c29ef286",pageNumberInferred:false),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:109",questionHash:"116f8b5eaac72d13d45250f5abc17ada462a12a88cd27bc7164a7553fe476ad8",edition:"9787524700302",page:120,heading:"1. 体循环 systemic circulation",anchor:"左心室收缩时，动脉血由左心室射入主动脉",paragraphHash:"89a333a0c5489958dc4f1d9567a66d7af21118fbec3494f57bfd37b36f69eaaf",pageNumberInferred:false),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:109",questionHash:"116f8b5eaac72d13d45250f5abc17ada462a12a88cd27bc7164a7553fe476ad8",edition:"9787524700302",page:120,heading:"2. 肺循环 pulmonary circulation",anchor:"静脉血由右心室射出",paragraphHash:"8473407b8d50530e56fa20ba9856643da9449027d6c31ac12452ed3cb5aa841f",pageNumberInferred:false),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:107",questionHash:"6abdc15e87ca28d9bbaee640f1f0e225644a10a0af4bbd4c0afcfc693fffbae1",edition:"9787524700302",page:146,heading:"2）下肢的浅静脉",anchor:"2）下肢的浅静脉",paragraphHash:"ea32ebb1ae6c51ccd30dea0a434776355ca2f9120cf61362ad08bf9004bdab26",pageNumberInferred:true),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:107",questionHash:"6abdc15e87ca28d9bbaee640f1f0e225644a10a0af4bbd4c0afcfc693fffbae1",edition:"9787524700302",page:146,heading:"①大隐静脉",anchor:"①大隐静脉 great saphenous vein",paragraphHash:"0757695bbc2867b3ec7951affd1d4e5686b704f2bd2961263796600e7f249343",pageNumberInferred:true),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:110",questionHash:"f7aa0235bce74ac58a47df596d515ed672a176bcea3f197e29f31ca8fbbcd913",edition:"9787524700302",page:146,heading:"2）下肢的浅静脉",anchor:"2）下肢的浅静脉",paragraphHash:"ea32ebb1ae6c51ccd30dea0a434776355ca2f9120cf61362ad08bf9004bdab26",pageNumberInferred:true),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:131",questionHash:"2549f213e5b05d9e4303723ec7421def0adb90c5ac9b31aa2468c73331118710",edition:"9787524700302",page:143,heading:"（二）体循环的静脉",anchor:"1. 上腔静脉系",paragraphHash:"01a70d8c234ed5018a87525e35ff04b87ab4d8444e208318c703498b412e9114",pageNumberInferred:false),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:131",questionHash:"2549f213e5b05d9e4303723ec7421def0adb90c5ac9b31aa2468c73331118710",edition:"9787524700302",page:143,heading:"（二）体循环的静脉",anchor:"上腔静脉 superior vena cava",paragraphHash:"4b2865a430ea078968fdcc231a762bb2cb12a2139f4e3657d2d54dfc1ce4790d",pageNumberInferred:false),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:132",questionHash:"e202b4a3cfcc17c91cab955f5dc5e8f880c04d9fe55333a1ffc31a3b2c2ec358",edition:"9787524700302",page:148,heading:"②不成对的静脉",anchor:"②不成对的静脉",paragraphHash:"3f61cd730f4b31bf980e4a720f7808ac12a3a74833172d75e6b66bbbc97e0910",pageNumberInferred:true),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:132",questionHash:"e202b4a3cfcc17c91cab955f5dc5e8f880c04d9fe55333a1ffc31a3b2c2ec358",edition:"9787524700302",page:148,heading:"2）肝门静脉的主要属支",anchor:"①肠系膜上静脉 superior mesenteric vein",paragraphHash:"f286c19900aed97124cf0eb77f9a154bc391b67bea3478e798fd6bb7e0af6cd6",pageNumberInferred:true),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:132",questionHash:"e202b4a3cfcc17c91cab955f5dc5e8f880c04d9fe55333a1ffc31a3b2c2ec358",edition:"9787524700302",page:148,heading:"2）肝门静脉的主要属支",anchor:"②脾静脉 splenic vein",paragraphHash:"a56a24fa47252fa0ea70f51022d6064b3f03d9b39266d47eb468902a62e36e8e",pageNumberInferred:true),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:132",questionHash:"e202b4a3cfcc17c91cab955f5dc5e8f880c04d9fe55333a1ffc31a3b2c2ec358",edition:"9787524700302",page:148,heading:"2）肝门静脉的主要属支",anchor:"③肠系膜下静脉 inferior mesenteric vein",paragraphHash:"5d6804a3fd0f21b44355c2bd7be3a81863e0441021f5c0e528251219af6ab389",pageNumberInferred:true),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:133",questionHash:"0b012bb411234b21b0527a31e6e1f834827c1ce2ebfc5b8e5010654f6af04060",edition:"9787524700302",page:147,heading:"2）腹腔脏器的静脉",anchor:"①成对的静脉",paragraphHash:"89a4ee1e26b3d0dac8ee5d9dbbdeb11df1e850713ed7048a411dfe8a861e71dd",pageNumberInferred:false),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:133",questionHash:"0b012bb411234b21b0527a31e6e1f834827c1ce2ebfc5b8e5010654f6af04060",edition:"9787524700302",page:148,heading:"〔承第147页〕",anchor:"〔承第147页〕以直角注入左肾静脉",paragraphHash:"cff35d2a304faa2a10bff3684db5b11d2f38107c54e602ff8242a07dac790c0b",pageNumberInferred:true),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:160",questionHash:"89f92a44f12bd85ce1f037cdc55f3d2504658b7ddf24ca16861e275e0723ec5a",edition:"9787524700302",page:128,heading:"（八）心包",anchor:"心包 pericardium",paragraphHash:"c45057fca81255bfa98acf93f80279b47d8bc28a98b16a5b022a673d07e6e9e1",pageNumberInferred:true),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:160",questionHash:"89f92a44f12bd85ce1f037cdc55f3d2504658b7ddf24ca16861e275e0723ec5a",edition:"9787524700302",page:128,heading:"（八）心包",anchor:"1. 纤维心包 fibrous pericardium",paragraphHash:"06b24120d9c006b9d7ac331b1a55dd2023d705d42da3f6221deb94ebbe23f4b7",pageNumberInferred:true),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:160",questionHash:"89f92a44f12bd85ce1f037cdc55f3d2504658b7ddf24ca16861e275e0723ec5a",edition:"9787524700302",page:128,heading:"（八）心包",anchor:"2. 浆膜心包 serous pericardium",paragraphHash:"dfdcc075e28263204cf210ce44fd0e1f98728c23c0832b2609100f6255510a6f",pageNumberInferred:true),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:166",questionHash:"f82b9327a54b5b529c77e8c0d382bfd8adf718d43650ad5938248c3feb9b93ef",edition:"9787524700302",page:168,heading:"（四）眼球外肌",anchor:"运动眼球的肌有4块直肌和2块斜肌",paragraphHash:"57e11f48a26ee355cbbf23f39dc27e6e03fd4ae8a509ae279613a0a8a07feba9"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:168",questionHash:"7fc6ec711152d6671ce75f22dc1d211146aed897f586fe17c496620e7272d1a4",edition:"9787524700302",page:173,heading:"三、内耳",anchor:"内、外淋巴互不相通",paragraphHash:"a7b10b077caa5520f7a4663f3a7cda48061a3b2876a3795d76356778374adb31",supportNote:"原文明确内、外淋巴互不相通；蜗孔相通的是含外淋巴的前庭阶和鼓阶，因此D项错误。"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:168",questionHash:"7fc6ec711152d6671ce75f22dc1d211146aed897f586fe17c496620e7272d1a4",edition:"9787524700302",page:174,heading:"3. 耳蜗",anchor:"前庭阶和鼓阶内均有外淋巴",paragraphHash:"3107cb17510a9badb1cf9bd7585d2034b57cb862426bdb7de15f9137fe94bf77",supportNote:"原文明确内、外淋巴互不相通；蜗孔相通的是含外淋巴的前庭阶和鼓阶，因此D项错误。"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:169",questionHash:"0583ad1a7b54068a1b63b7464ab2bad8e239eb0f3e240f77f46f73220aefdb25",edition:"9787524700302",page:166,heading:"2. 晶状体",anchor:"若晶状体混浊",paragraphHash:"8314b616aa518198cbdfb7b21d38bf102f5eddaecc048d9c8edb23f3972369bd"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:170",questionHash:"e5f38740047a31c1ed942ffbd6b1702165328298f2b7c430110c7006dcec56fb",edition:"9787524700302",page:175,heading:"蜗管鼓壁又称基底膜",anchor:"又称Corti器，是听觉感受器",paragraphHash:"c2342341b921fd0fc20984a2df0216835b5b01f5353fac585c77e1c065547445"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:171",questionHash:"e60635ab3d0efc2dc2342ecb688e02303b1fc18aae61deb8c752c339853e5243",edition:"9787524700302",page:164,heading:"2. 眼球血管膜",anchor:"由前向后可分为虹膜、睫状体和脉络膜三部分",paragraphHash:"7b968ce4899503e3250f0316fb254161eb448b00cc3bb0d462e1b52cfaf374e3"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:172",questionHash:"b19a07bda54af7bf78bac91a51309bc2066ee8af055d271f62bf1107de2959e9",edition:"9787524700302",page:163,heading:"1. 眼球纤维膜",anchor:"可分为角膜和巩膜两部分",paragraphHash:"479e9c392b3bd530a4e78d22b8d2356bf874a4d234174cfa378d2eddf4e14e55"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:173",questionHash:"6c2625ad258fed668e20f1f8f2b793d18736d602a392a2bd189af1618bf60c84",edition:"9787524700302",page:168,heading:"（四）眼球外肌",anchor:"运动眼球的肌有4块直肌和2块斜肌",paragraphHash:"57e11f48a26ee355cbbf23f39dc27e6e03fd4ae8a509ae279613a0a8a07feba9"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:174",questionHash:"a175d1efb5d0e5be70235c522bdc378b7733bee7514a9ea50496498226fd5a66",edition:"9787524700302",page:166,heading:"2. 晶状体",anchor:"物像落在视网膜之前，称为近视",paragraphHash:"8314b616aa518198cbdfb7b21d38bf102f5eddaecc048d9c8edb23f3972369bd"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:175",questionHash:"e6cb530965ae3d7a10c5ae21ef55221b7f459b0757b19634630bc6bd529b66cc",edition:"9787524700302",page:173,heading:"（一）骨迷路",anchor:"可分为耳蜗、前庭和骨半规管三部分",paragraphHash:"897ec5c09c0b4c99abe46e7737641cb5104418fd5ac05f66062e564f68680d50"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:176",questionHash:"43f5afcde0614739c9dcaccdb2da3a068d04ca93b149ecc92c138e0cc9d88f07",edition:"9787524700302",page:174,heading:"2. 膜半规管",anchor:"椭圆囊斑、球囊斑和壶腹嵴是位觉感受器",paragraphHash:"fca5b0fc029f91f1f30aa0d38cc23a0bade716d070b597445ebba74af9a7d1b6"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:177",questionHash:"657d2fe88380e54658f47d377e8d12faf376e24a7dccdc0f7d5650f0b8fb5791",edition:"9787524700302",page:166,heading:"1. 房水",anchor:"由睫状体产生，充满于眼房内",paragraphHash:"69a64e749d078850b84a54088798ba1eb44274a70c1d4c4e51ea6c664b115d7a"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:178",questionHash:"1b4c3a6f2a0a11dacf496c4024e3c8450f8cf957c7138d7a62b1eb2d1e09276e",edition:"9787524700302",page:172,heading:"2. 鼓室的内容物",anchor:"由外侧至内侧依次为锤骨、砧骨和镫骨",paragraphHash:"e6289a687691ceecc5e75e25214e74a02903062ad982e18aee35c68b90d14eda"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:179",questionHash:"82408cadaf1d778d069670f4d6417b18af22eaabdff20056ad379871adcaea57",edition:"9787524700302",page:166,heading:"2. 晶状体",anchor:"当视近物时，睫状肌收缩",paragraphHash:"19cc75d54c296e4483616ed4acceef697a5031b67befcffe23d993904f2e697a"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:180",questionHash:"70586359387ded82744c1b53bf30aea9f9edfc7432be13bcc2e36074d1c1d302",edition:"9787524700302",page:164,heading:"（1）角膜",anchor:"位于眼球正前方",paragraphHash:"fc72b06e81a1a39a889aea3eada25ddb070aaa16fef7c2849380372c8dbcf0b7",supportNote:"结合角膜在最前方、眼房在角膜与晶状体之间、晶状体在玻璃体之前及屈光装置组成，支持D项顺序。"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:180",questionHash:"70586359387ded82744c1b53bf30aea9f9edfc7432be13bcc2e36074d1c1d302",edition:"9787524700302",page:166,heading:"（二）眼球内容物",anchor:"眼球内容物包括房水、晶状体和玻璃体",paragraphHash:"ef218caf613f31ebc12a20598108d8428be958f3a4377b6ce62ddf93c88e575c",supportNote:"结合角膜在最前方、眼房在角膜与晶状体之间、晶状体在玻璃体之前及屈光装置组成，支持D项顺序。"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:180",questionHash:"70586359387ded82744c1b53bf30aea9f9edfc7432be13bcc2e36074d1c1d302",edition:"9787524700302",page:166,heading:"1. 房水",anchor:"眼球内角膜和晶状体之间的空隙",paragraphHash:"69a64e749d078850b84a54088798ba1eb44274a70c1d4c4e51ea6c664b115d7a",supportNote:"结合角膜在最前方、眼房在角膜与晶状体之间、晶状体在玻璃体之前及屈光装置组成，支持D项顺序。"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:180",questionHash:"70586359387ded82744c1b53bf30aea9f9edfc7432be13bcc2e36074d1c1d302",edition:"9787524700302",page:166,heading:"2. 晶状体",anchor:"位于虹膜和玻璃体之间",paragraphHash:"19cc75d54c296e4483616ed4acceef697a5031b67befcffe23d993904f2e697a",supportNote:"结合角膜在最前方、眼房在角膜与晶状体之间、晶状体在玻璃体之前及屈光装置组成，支持D项顺序。"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:181",questionHash:"b5148ba574568497b3d7912a47c59bb44d5ec683f9bd3242dbe5bda6ae53a9b9",edition:"9787524700302",page:160,heading:"一、甲状腺",anchor:"甲状腺可随喉的活动而上下移动",paragraphHash:"9fd05c94fafb52d3ea80fb8af98f0018d6fa197b9d721917597bf00b2c08f9a3",supportNote:"题目要求错误项：原文写随喉活动上下移动，与E项随食管移动不同。"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:183",questionHash:"a4a90001f3e05be615bffc93abbdce7e0b22f743d4735fa55b2fd31d26852882",edition:"9787524700302",page:159,heading:"第一节　概述",anchor:"直接进入血液或淋巴",paragraphHash:"dc44d959991ac1ed647ed57268ad951a44b22eb87308eb60aadc603b97f27888"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:183",questionHash:"a4a90001f3e05be615bffc93abbdce7e0b22f743d4735fa55b2fd31d26852882",edition:"9787524700302",page:160,heading:"二、内分泌系统的主要功能",anchor:"对机体的新陈代谢、生长发育、生殖功能",paragraphHash:"d51f4d510b7a28a59bcdbfb42f2ac22059262456df3d8cebbca69c26352cdd45"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:184",questionHash:"7157c36face481cd16e9ec3b7a65ad27c1e4ca4531a5308a262c935fd796d7aa",edition:"9787524700302",page:162,heading:"五、松果体",anchor:"具有抑制生殖",paragraphHash:"6a123b1aa8d153b5b3cfa3542eae9a04544f6fc7206f3b2d8239614dd49b207c",supportNote:"题目要求错误项：原文为抑制生殖，而非D项刺激性成熟。"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:186",questionHash:"5c4752433e4da91f75f57b37980d4eb8056a8d3ced78fe9f63b0603b907885fa",edition:"9787524700302",page:174,heading:"2. 膜半规管",anchor:"椭圆囊斑、球囊斑和壶腹嵴是位觉感受器",paragraphHash:"fca5b0fc029f91f1f30aa0d38cc23a0bade716d070b597445ebba74af9a7d1b6",supportNote:"需合读两段：螺旋器为听觉感受器，椭圆囊斑和壶腹嵴为位觉感受器，覆盖B、D、E全部正确项。"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:186",questionHash:"5c4752433e4da91f75f57b37980d4eb8056a8d3ced78fe9f63b0603b907885fa",edition:"9787524700302",page:175,heading:"蜗管鼓壁又称基底膜",anchor:"又称Corti器，是听觉感受器",paragraphHash:"c2342341b921fd0fc20984a2df0216835b5b01f5353fac585c77e1c065547445",supportNote:"需合读两段：螺旋器为听觉感受器，椭圆囊斑和壶腹嵴为位觉感受器，覆盖B、D、E全部正确项。"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:187",questionHash:"a2b7dd89a4d9e7e648639da3a83c2b7869ba799b692276a852f4e94d96e47865",edition:"9787524700302",page:174,heading:"（二）膜迷路",anchor:"膜迷路 membranous labyrinth",paragraphHash:"9c2d5e3f9a2618e12f4fafe74c8974135170d55e333cc9f05cfa96e894bda25f",supportNote:"需合读膜迷路分部和其感觉结构，覆盖蜗管、壶腹嵴、球囊斑全部正确项。"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:187",questionHash:"a2b7dd89a4d9e7e648639da3a83c2b7869ba799b692276a852f4e94d96e47865",edition:"9787524700302",page:174,heading:"1. 椭圆囊",anchor:"球囊的前壁有球囊斑",paragraphHash:"43a7a3b5b671d14189d257b923ea2fadb8c26a0f0777bc0c55ca42501b97d113",supportNote:"需合读膜迷路分部和其感觉结构，覆盖蜗管、壶腹嵴、球囊斑全部正确项。"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:187",questionHash:"a2b7dd89a4d9e7e648639da3a83c2b7869ba799b692276a852f4e94d96e47865",edition:"9787524700302",page:174,heading:"2. 膜半规管",anchor:"称为壶腹嵴",paragraphHash:"378d75ec400e8da08d20b72081f7d56be41d648983dbfc7ea54e61919b433697",supportNote:"需合读膜迷路分部和其感觉结构，覆盖蜗管、壶腹嵴、球囊斑全部正确项。"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:188",questionHash:"f363e0785275de2df4814fb7a7dfcf2457645d4e2379c88f8bc99024e0febee9",edition:"9787524700302",page:167,heading:"二、眼副器",anchor:"包括眼睑、结膜、泪器、眼球外肌",paragraphHash:"b340838107f3817c036ab204602245df41bcdd159e4ebb96516f467d340f932a"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:189",questionHash:"5962661823fe78ba8574002cd31db07f8c2194d2634b1afd1f063c99a0651b27",edition:"9787524700302",page:163,heading:"（一）眼球壁",anchor:"眼球壁由外向内依次为眼球纤维膜",paragraphHash:"6506e19a2e00b74b02508a78e8ad35085488d90df76d528a8436ffb581acca94",supportNote:"需合读眼球壁三层、纤维膜及血管膜组成，覆盖A、B、D、E；结膜属眼副器，不在眼球壁。"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:189",questionHash:"5962661823fe78ba8574002cd31db07f8c2194d2634b1afd1f063c99a0651b27",edition:"9787524700302",page:163,heading:"1. 眼球纤维膜",anchor:"可分为角膜和巩膜两部分",paragraphHash:"479e9c392b3bd530a4e78d22b8d2356bf874a4d234174cfa378d2eddf4e14e55",supportNote:"需合读眼球壁三层、纤维膜及血管膜组成，覆盖A、B、D、E；结膜属眼副器，不在眼球壁。"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:189",questionHash:"5962661823fe78ba8574002cd31db07f8c2194d2634b1afd1f063c99a0651b27",edition:"9787524700302",page:164,heading:"2. 眼球血管膜",anchor:"由前向后可分为虹膜、睫状体和脉络膜三部分",paragraphHash:"7b968ce4899503e3250f0316fb254161eb448b00cc3bb0d462e1b52cfaf374e3",supportNote:"需合读眼球壁三层、纤维膜及血管膜组成，覆盖A、B、D、E；结膜属眼副器，不在眼球壁。"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:189",questionHash:"5962661823fe78ba8574002cd31db07f8c2194d2634b1afd1f063c99a0651b27",edition:"9787524700302",page:167,heading:"二、眼副器",anchor:"包括眼睑、结膜、泪器、眼球外肌",paragraphHash:"b340838107f3817c036ab204602245df41bcdd159e4ebb96516f467d340f932a",supportNote:"需合读眼球壁三层、纤维膜及血管膜组成，覆盖A、B、D、E；结膜属眼副器，不在眼球壁。"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:4",questionHash:"f66eab7a11494386b7586ec9c7856fbec2064d5bd5ecafeaf0e515f6e10dcc89",edition:"9787524700302",page:232,heading:"（2）骶部副交感神经",anchor:"组成盆内脏神经加入盆丛",paragraphHash:"6710a88ed89b06d6e8199d602f3a5a0c116ed8b90863fa2b8e5251ba85f0cdec"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:72",questionHash:"88604a940f70f32eddc9a66d87549c8bc4ae39dd6d03184861aa11ab2e564ec5",edition:"9787524700302",page:86,heading:"（一）网膜",anchor:"肝门连于胃小弯的部分，称为肝胃韧带",paragraphHash:"41a7e3e1f9e8cd831d4a68e2cd70f27c5c828c2d4a7397692c618c83443e467b"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:85",questionHash:"ca3f5fac35361421c43db089575bfe0ed2ca4e8455e543a5c5a80bfbaad22ce3",edition:"9787524700302",page:157,heading:"五、脾",anchor:"是人体内最大的淋巴器官",paragraphHash:"320150ce9a35bb1e4250ce12a724f29b1c744341b99412e36e26685661e60b62"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:202",questionHash:"fb7bb7b4d089f33bf1a4c11f40d4314bfc76025f9d7d42dec069bb07547b868b",edition:"9787524700302",page:69,heading:"一、消化系统的组成",anchor:"空肠到肛门的一段，称为下消化道",paragraphHash:"fff0981caeb2530ca67fab8d223178127fc6e1b8cf37f8b3dffcd4177f6106f3"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:216",questionHash:"32f09d5865a3d6a243ffb99374dfc72ac64aaa00593f4d826a84403ef1a9f64c",edition:"9787524700302",page:69,heading:"2. 消化腺",anchor:"小消化腺则广泛分布于消化管壁内",paragraphHash:"4fd50c150a87ed28a35215ac0eabf4a23e4157cfab8b6e7d5d1a952161efce98"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:276",questionHash:"ccaac01f3caa23486ce028822c6d7cd6564d7aeff9e1b05640fca64cc3f26e40",edition:"9787524700302",page:70,heading:"三、消化管的一般结构",anchor:"依次为：黏膜、黏膜下层、肌层和外膜",paragraphHash:"704b6be6f08f7818568296a87f5776137ab3a3b4040a54b49e670ed21dc85640"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:114",questionHash:"1cc5d195469573248e5a70d9928b348159aec1f16aa7a31d70aa541e80f55a94",edition:"9787524700302",page:137,heading:"③回结肠动脉 ileocolic artery",anchor:"为肠系膜上动脉的右侧壁发出的最下一条分支",paragraphHash:"6eacd671be7fe04f18b3616cb73df6c7eb77818c3b92e25b7874ec85c318ff0e"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:128",questionHash:"541e5e201359cb82b1ea54ac3ad991eb8fd1a860c209ee034eacdc0437ccbac2",edition:"9787524700302",page:138,heading:"6）肠系膜下动脉",anchor:"分支分布于降结肠、乙状结肠和直肠上部",paragraphHash:"3d467a9c79c678c31f029a3dfdf88ab40cf3b5b395063b0f767b0c9319255dd0",pageNumberInferred:true),
IPadTextbookLink(questionID:"3CA2E291-3F60-47B7-9BBF-CA5A47830C66:5",questionHash:"ebf05e07e3cd5ab7175a2397cb2f4d3fb98bb09af2ba67c7dd4141ec9405eea3",edition:"9787524700302",page:102,heading:"二、输尿管的分部和狭窄",anchor:"下狭窄位于膀胱壁内",paragraphHash:"e6d1ff17d1151ef04fe100d048bb013299ef9f1f7ba1065dc1eaeba9b2b9f6f8",pageNumberInferred:true),
IPadTextbookLink(questionID:"3CA2E291-3F60-47B7-9BBF-CA5A47830C66:6",questionHash:"b406b8fca13fa2a701c0e7a1a4ae93d735e1620832d52a0193568d94acdc41f7",edition:"9787524700302",page:110,heading:"（二）输卵管",anchor:"水平向外侧移行为壶腹部",paragraphHash:"25df5d00f43b81c2784374ea40b51d87e18ac89458b521fa1735b2d2589f12ee",pageNumberInferred:true),
IPadTextbookLink(questionID:"3CA2E291-3F60-47B7-9BBF-CA5A47830C66:6",questionHash:"b406b8fca13fa2a701c0e7a1a4ae93d735e1620832d52a0193568d94acdc41f7",edition:"9787524700302",page:110,heading:"（二）输卵管",anchor:"此部通常是卵子与精子结合形成受精卵的部位",paragraphHash:"7ba9689eb1b66e7aef78e408951f988b09a6a4bb313fd4bff7dc6fd9341dd614",pageNumberInferred:true),
IPadTextbookLink(questionID:"3CA2E291-3F60-47B7-9BBF-CA5A47830C66:7",questionHash:"30fa58eb87ae852053e43607bef0b81edc27dd2d7335110d6dcacb053650872d",edition:"9787524700302",page:125,heading:"二尖瓣复合体",anchor:"防止血液从左心室向左心房逆流",paragraphHash:"ac7d4c996341f33ce51e0e13a6b9bb32665c9a3a5f1f985f6039c77e8fd6d1e1"),
IPadTextbookLink(questionID:"3CA2E291-3F60-47B7-9BBF-CA5A47830C66:7",questionHash:"30fa58eb87ae852053e43607bef0b81edc27dd2d7335110d6dcacb053650872d",edition:"9787524700302",page:125,heading:"二尖瓣复合体",anchor:"二尖瓣和三尖瓣关闭，主动脉瓣和肺动脉瓣开放",paragraphHash:"e2673744e072b2cbf0c4a4b43042f30275135c5b671aa9a53b95f27dded62654"),
IPadTextbookLink(questionID:"3CA2E291-3F60-47B7-9BBF-CA5A47830C66:8",questionHash:"11b063c9e7510504faa46aff3e228f9f5d310eb6d0235b8e7e6532188bbfc751",edition:"9787524700302",page:152,heading:"（四）淋巴导管",anchor:"胸导管收集双下肢、盆部、腹部、左胸部、左上肢和左头颈部的淋巴",paragraphHash:"bbe9b0c6f53a332bbb9cf12d1c1a50a03ff1e567ae8e47627a88b214c208d372",pageNumberInferred:true),
IPadTextbookLink(questionID:"3CA2E291-3F60-47B7-9BBF-CA5A47830C66:8",questionHash:"11b063c9e7510504faa46aff3e228f9f5d310eb6d0235b8e7e6532188bbfc751",edition:"9787524700302",page:152,heading:"（四）淋巴导管",anchor:"右淋巴导管收集右头颈部、右上肢、右胸部的淋巴",paragraphHash:"c34603630c72aa36554b923f890af2f37d0fa8e1015376512adef779477cbea2",pageNumberInferred:true),
IPadTextbookLink(questionID:"3CA2E291-3F60-47B7-9BBF-CA5A47830C66:10",questionHash:"27a4b9a1b869ca246cf1e5766ea295809fe8ddb32954ab4331573a7e0d20f904",edition:"9787524700302",page:148,heading:"2）肝门静脉的主要属支",anchor:"④胃左静脉 left gastric vein",paragraphHash:"9ba1956d6c25c1229692042ba4b926ebc344fd09a1688250243d6cead3db9491",pageNumberInferred:true),
IPadTextbookLink(questionID:"3CA2E291-3F60-47B7-9BBF-CA5A47830C66:10",questionHash:"27a4b9a1b869ca246cf1e5766ea295809fe8ddb32954ab4331573a7e0d20f904",edition:"9787524700302",page:148,heading:"不成对的静脉",anchor:"再汇合成2～3条肝静脉注入下腔静脉",paragraphHash:"3f61cd730f4b31bf980e4a720f7808ac12a3a74833172d75e6b66bbbc97e0910",pageNumberInferred:true),
IPadTextbookLink(questionID:"3CA2E291-3F60-47B7-9BBF-CA5A47830C66:10",questionHash:"27a4b9a1b869ca246cf1e5766ea295809fe8ddb32954ab4331573a7e0d20f904",edition:"9787524700302",page:146,heading:"下腔静脉 inferior vena cava",anchor:"穿过膈肌的腔静脉孔，注入右心房",paragraphHash:"ebf582bb355fc60ac8026866e14ef9c956a750d02f0c82e669f11d63b101ef78",pageNumberInferred:true),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:149",questionHash:"a26801613620da1c9cac396299c0e7ec4c19042e86fbf9982bc196c3b4c7569e",edition:"9787524700302",page:148,heading:"不成对的静脉",anchor:"再汇合成2～3条肝静脉注入下腔静脉",paragraphHash:"3f61cd730f4b31bf980e4a720f7808ac12a3a74833172d75e6b66bbbc97e0910",pageNumberInferred:true),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:149",questionHash:"a26801613620da1c9cac396299c0e7ec4c19042e86fbf9982bc196c3b4c7569e",edition:"9787524700302",page:148,heading:"2）肝门静脉的主要属支",anchor:"①肠系膜上静脉 superior mesenteric vein",paragraphHash:"f286c19900aed97124cf0eb77f9a154bc391b67bea3478e798fd6bb7e0af6cd6",pageNumberInferred:true),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:149",questionHash:"a26801613620da1c9cac396299c0e7ec4c19042e86fbf9982bc196c3b4c7569e",edition:"9787524700302",page:148,heading:"2）肝门静脉的主要属支",anchor:"②脾静脉 splenic vein",paragraphHash:"a56a24fa47252fa0ea70f51022d6064b3f03d9b39266d47eb468902a62e36e8e",pageNumberInferred:true),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:149",questionHash:"a26801613620da1c9cac396299c0e7ec4c19042e86fbf9982bc196c3b4c7569e",edition:"9787524700302",page:148,heading:"2）肝门静脉的主要属支",anchor:"③肠系膜下静脉 inferior mesenteric vein",paragraphHash:"5d6804a3fd0f21b44355c2bd7be3a81863e0441021f5c0e528251219af6ab389",pageNumberInferred:true),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:149",questionHash:"a26801613620da1c9cac396299c0e7ec4c19042e86fbf9982bc196c3b4c7569e",edition:"9787524700302",page:148,heading:"2）肝门静脉的主要属支",anchor:"⑥附脐静脉 paraumbilical vein",paragraphHash:"9eda26103dcb6ded4ca454d233599369fcd7edffd0e4098b030d7743e2f57008",pageNumberInferred:true),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:153",questionHash:"b8d2a30393f148bceaa620a9fdfc95a38dd93cffedadfd2156388c30507d4ccd",edition:"9787524700302",page:148,heading:"2）肝门静脉的主要属支",anchor:"①肠系膜上静脉 superior mesenteric vein",paragraphHash:"f286c19900aed97124cf0eb77f9a154bc391b67bea3478e798fd6bb7e0af6cd6",pageNumberInferred:true),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:153",questionHash:"b8d2a30393f148bceaa620a9fdfc95a38dd93cffedadfd2156388c30507d4ccd",edition:"9787524700302",page:148,heading:"2）肝门静脉的主要属支",anchor:"②脾静脉 splenic vein",paragraphHash:"a56a24fa47252fa0ea70f51022d6064b3f03d9b39266d47eb468902a62e36e8e",pageNumberInferred:true),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:153",questionHash:"b8d2a30393f148bceaa620a9fdfc95a38dd93cffedadfd2156388c30507d4ccd",edition:"9787524700302",page:148,heading:"2）肝门静脉的主要属支",anchor:"③肠系膜下静脉 inferior mesenteric vein",paragraphHash:"5d6804a3fd0f21b44355c2bd7be3a81863e0441021f5c0e528251219af6ab389",pageNumberInferred:true),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:153",questionHash:"b8d2a30393f148bceaa620a9fdfc95a38dd93cffedadfd2156388c30507d4ccd",edition:"9787524700302",page:148,heading:"2）肝门静脉的主要属支",anchor:"④胃左静脉 left gastric vein",paragraphHash:"9ba1956d6c25c1229692042ba4b926ebc344fd09a1688250243d6cead3db9491",pageNumberInferred:true),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:153",questionHash:"b8d2a30393f148bceaa620a9fdfc95a38dd93cffedadfd2156388c30507d4ccd",edition:"9787524700302",page:148,heading:"2）肝门静脉的主要属支",anchor:"⑦胆囊静脉 cystic vein",paragraphHash:"1d9b1b821d9d4b842640570b7832560742c1bd5103631e07cd9890e7787abb31",pageNumberInferred:true),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:158",questionHash:"0a5b00a13f08c190b0d70ee1a7b297e21e20074dadf8e6bff1c5f1c461d516f0",edition:"9787524700302",page:137,heading:"5）肠系膜上动脉",anchor:"分支分布于胰和十二指肠",paragraphHash:"ae9d8e9d9db218b85c53620c2c82209728db6e603f2e4d1af61e4e9200842d9b"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:158",questionHash:"0a5b00a13f08c190b0d70ee1a7b297e21e20074dadf8e6bff1c5f1c461d516f0",edition:"9787524700302",page:137,heading:"5）肠系膜上动脉",anchor:"最后一级弓发出直支进入肠壁",paragraphHash:"bde91bdaa5e858df901daebbaeeaa3726a8d7a98f888a668be7607b4530bd472"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:96",questionHash:"a352484ac90c8a944e7bceed8166c7ece767ab584131b8a8da538f84389776fb",edition:"9787524700302",page:104,heading:"一、生殖系统的组成",anchor:"附属腺包括精囊、前列腺和尿道球腺",paragraphHash:"04aedecbb19d4deef16d198dd1fe23519227a1d627c534380f2fbd6bcfbad50a",pageNumberInferred:true),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:96",questionHash:"a352484ac90c8a944e7bceed8166c7ece767ab584131b8a8da538f84389776fb",edition:"9787524700302",page:106,heading:"（四）精囊",anchor:"其排泄管与输精管壶腹末端汇合成射精管",paragraphHash:"30d7482b1980bc75b8a80edc21e155ab6068cc5b01d1c712a4dab4f5702cd651",pageNumberInferred:true),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:96",questionHash:"a352484ac90c8a944e7bceed8166c7ece767ab584131b8a8da538f84389776fb",edition:"9787524700302",page:106,heading:"2. 射精管",anchor:"向前下穿经前列腺实质",paragraphHash:"ce3df162555787dcc94bc01eeeb0ef61f4d1c0b1616ac88d9decabeb76a3fea0",pageNumberInferred:true),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:96",questionHash:"a352484ac90c8a944e7bceed8166c7ece767ab584131b8a8da538f84389776fb",edition:"9787524700302",page:106,heading:"（五）前列腺",anchor:"前列腺的排泄管开口于尿道前列腺部的后壁",paragraphHash:"ff77dde4a18d161e4e31fcf57d1768b7ba7acbe09285d215a1dc6cf9ba2f35d8",pageNumberInferred:true),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:96",questionHash:"a352484ac90c8a944e7bceed8166c7ece767ab584131b8a8da538f84389776fb",edition:"9787524700302",page:107,heading:"（六）尿道球腺",anchor:"开口于尿道球部",paragraphHash:"6a800fc230de170e5d6a7eef577c373a0ef0c67d6b8f0a4c51bb827fddc8551c",pageNumberInferred:false),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:241",questionHash:"450d30f76b54b0e7d8934ec26b112d5de8ce98e0c39ffcdb25c028e342469630",edition:"9787524700302",page:99,heading:"一、肾的形态",anchor:"是肾动脉、肾静脉、肾盂、淋巴管和神经等出入的部位",paragraphHash:"42f2c9b0cbee7dae7278f1e4fff18a7609e7fdba9d45d592906c3f4ec54ebe5c",pageNumberInferred:false),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:241",questionHash:"450d30f76b54b0e7d8934ec26b112d5de8ce98e0c39ffcdb25c028e342469630",edition:"9787524700302",page:99,heading:"二、肾的结构",anchor:"肾盂出肾门后逐渐变细，移行为输尿管",paragraphHash:"982a21f9a97a0be1d2a6e33d2848bfbf405eafca548b3b9cc737581ffb77b015",pageNumberInferred:false),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:242",questionHash:"f1c2541f2a6f6c5e7367de32ebece4812fbe9b6610e42f83acea0678fd70852a",edition:"9787524700302",page:99,heading:"一、肾的形态",anchor:"窦内容纳肾盂、肾大盏、肾小盏、肾血管及脂肪组织",paragraphHash:"42f2c9b0cbee7dae7278f1e4fff18a7609e7fdba9d45d592906c3f4ec54ebe5c",pageNumberInferred:false),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:242",questionHash:"f1c2541f2a6f6c5e7367de32ebece4812fbe9b6610e42f83acea0678fd70852a",edition:"9787524700302",page:99,heading:"二、肾的结构",anchor:"伸入肾锥体之间的皮质称为肾柱",paragraphHash:"982a21f9a97a0be1d2a6e33d2848bfbf405eafca548b3b9cc737581ffb77b015",pageNumberInferred:false),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:250",questionHash:"6b1326eb90aed7025727a34933d54189f3436de91d25940f448cf9fea548836e",edition:"9787524700302",page:104,heading:"一、生殖系统的组成",anchor:"男性的生殖腺为睾丸",paragraphHash:"04aedecbb19d4deef16d198dd1fe23519227a1d627c534380f2fbd6bcfbad50a",pageNumberInferred:true),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:250",questionHash:"6b1326eb90aed7025727a34933d54189f3436de91d25940f448cf9fea548836e",edition:"9787524700302",page:106,heading:"（五）前列腺",anchor:"包绕尿道起始部",paragraphHash:"ff77dde4a18d161e4e31fcf57d1768b7ba7acbe09285d215a1dc6cf9ba2f35d8",pageNumberInferred:true),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:250",questionHash:"6b1326eb90aed7025727a34933d54189f3436de91d25940f448cf9fea548836e",edition:"9787524700302",page:106,heading:"2. 射精管",anchor:"向前下穿经前列腺实质",paragraphHash:"ce3df162555787dcc94bc01eeeb0ef61f4d1c0b1616ac88d9decabeb76a3fea0",pageNumberInferred:true),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:261",questionHash:"ef0d9d8b0da6e0678517f3515c992dd344cedd308590df215098b740fd3758f6",edition:"9787524700302",page:106,heading:"〔承第105页〕",anchor:"又称皮下部，为结扎输精管的部位",paragraphHash:"21e370b7a282c8da98d323e295c7fb0a1915ab405ce7752e538814fe36124052",pageNumberInferred:true),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:265",questionHash:"a5cb25f56391ab6fcc418cdc3859be16a3d14fefb5f888d2ba4159b5fa4619af",edition:"9787524700302",page:110,heading:"（二）输卵管",anchor:"输卵管由内侧向外侧分为四部分",paragraphHash:"27e5f30c627b5b1bb85bd8fc46358e3238d9a0f8f2d0c422263b00e279636f14",pageNumberInferred:true),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:265",questionHash:"a5cb25f56391ab6fcc418cdc3859be16a3d14fefb5f888d2ba4159b5fa4619af",edition:"9787524700302",page:110,heading:"1. 子宫部",anchor:"内侧端以输卵管子宫口通子宫腔",paragraphHash:"59b50bbd5fe2b0f8c2e5632f536f838d239cb2ff7421f67b4430af9ee4833b6a",pageNumberInferred:true),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:265",questionHash:"a5cb25f56391ab6fcc418cdc3859be16a3d14fefb5f888d2ba4159b5fa4619af",edition:"9787524700302",page:110,heading:"2. 峡部",anchor:"水平向外侧移行为壶腹部",paragraphHash:"25df5d00f43b81c2784374ea40b51d87e18ac89458b521fa1735b2d2589f12ee",pageNumberInferred:true),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:265",questionHash:"a5cb25f56391ab6fcc418cdc3859be16a3d14fefb5f888d2ba4159b5fa4619af",edition:"9787524700302",page:110,heading:"3. 壶腹部",anchor:"向外侧移行为漏斗部",paragraphHash:"7ba9689eb1b66e7aef78e408951f988b09a6a4bb313fd4bff7dc6fd9341dd614",pageNumberInferred:true),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:265",questionHash:"a5cb25f56391ab6fcc418cdc3859be16a3d14fefb5f888d2ba4159b5fa4619af",edition:"9787524700302",page:110,heading:"4. 漏斗部",anchor:"为输卵管的外侧端",paragraphHash:"392616c6c419b8267c9bf85f7300e971d30c8a281f351eb4c75d4a692313b7e3",pageNumberInferred:true),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:267",questionHash:"e6f92083ed63c9f0744212acae01646de090cccadf57afa6f0a8299808aaaf3b",edition:"9787524700302",page:104,heading:"1. 睾丸的位置和形态",anchor:"后缘有血管、神经和淋巴管出入",paragraphHash:"db42ee630e9bbe4fff9733ff92337059750a34276495599872c15afd3103bda8",pageNumberInferred:true),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:285",questionHash:"a510a20a6864fc20ced29ee30bfcbb61f3f585236186cdf911378033a5be8666",edition:"9787524700302",page:102,heading:"二、膀胱的位置",anchor:"男性有精囊、输精管壶腹和直肠",paragraphHash:"42caba8d703fc3cf401cc61f36fa961071dcff7411e3d6dadff9bc5a7139beef",pageNumberInferred:true),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:287",questionHash:"9c52f623ee86a2ec7ea55fda80f5f68eec6c2cc52eb21a6f52e74a22b8e347df",edition:"9787524700302",page:112,heading:"4. 子宫的固定装置",anchor:"盆底肌和周围的结缔组织",paragraphHash:"0f2f8d356c1021439ef07bec1c00176b66b2f2c106eafd8a07587d4356295d09",pageNumberInferred:true),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:287",questionHash:"9c52f623ee86a2ec7ea55fda80f5f68eec6c2cc52eb21a6f52e74a22b8e347df",edition:"9787524700302",page:112,heading:"（1）子宫阔韧带",anchor:"子宫阔韧带可限制子宫向侧方移位",paragraphHash:"1ff36592941738064b5c96e1d5d7d83f4a7ea28a72522d6c87d6d9e6841699c1",pageNumberInferred:true),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:287",questionHash:"9c52f623ee86a2ec7ea55fda80f5f68eec6c2cc52eb21a6f52e74a22b8e347df",edition:"9787524700302",page:112,heading:"（2）子宫圆韧带",anchor:"主要功能是维持子宫的前倾位",paragraphHash:"ff548779f8c26630f46ce6ec71914fa3e96f9ac443cee9562bce44fdeb428d43",pageNumberInferred:true),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:287",questionHash:"9c52f623ee86a2ec7ea55fda80f5f68eec6c2cc52eb21a6f52e74a22b8e347df",edition:"9787524700302",page:112,heading:"（3）子宫主韧带",anchor:"主要作用是固定子宫颈",paragraphHash:"891481b01c47aec66e5849c16c06cf4e2c4ea2392ec71fbf84c465881e0a912f",pageNumberInferred:true),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:287",questionHash:"9c52f623ee86a2ec7ea55fda80f5f68eec6c2cc52eb21a6f52e74a22b8e347df",edition:"9787524700302",page:112,heading:"（4）子宫骶韧带",anchor:"此韧带有牵引子宫颈向后上的作用",paragraphHash:"7ee2c7f3408aab69b19f0c0a2c17b65fc49f45e9c7fff12bd84a283ce221df70",pageNumberInferred:true),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:288",questionHash:"5ec31e40ebc4243f07d395706307a621b392d2e917e7a610f7503498093c6e80",edition:"9787524700302",page:110,heading:"（二）输卵管",anchor:"输卵管由内侧向外侧分为四部分",paragraphHash:"27e5f30c627b5b1bb85bd8fc46358e3238d9a0f8f2d0c422263b00e279636f14",pageNumberInferred:true),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:288",questionHash:"5ec31e40ebc4243f07d395706307a621b392d2e917e7a610f7503498093c6e80",edition:"9787524700302",page:110,heading:"1. 子宫部",anchor:"内侧端以输卵管子宫口通子宫腔",paragraphHash:"59b50bbd5fe2b0f8c2e5632f536f838d239cb2ff7421f67b4430af9ee4833b6a",pageNumberInferred:true),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:288",questionHash:"5ec31e40ebc4243f07d395706307a621b392d2e917e7a610f7503498093c6e80",edition:"9787524700302",page:110,heading:"2. 峡部",anchor:"水平向外侧移行为壶腹部",paragraphHash:"25df5d00f43b81c2784374ea40b51d87e18ac89458b521fa1735b2d2589f12ee",pageNumberInferred:true),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:288",questionHash:"5ec31e40ebc4243f07d395706307a621b392d2e917e7a610f7503498093c6e80",edition:"9787524700302",page:110,heading:"3. 壶腹部",anchor:"向外侧移行为漏斗部",paragraphHash:"7ba9689eb1b66e7aef78e408951f988b09a6a4bb313fd4bff7dc6fd9341dd614",pageNumberInferred:true),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:288",questionHash:"5ec31e40ebc4243f07d395706307a621b392d2e917e7a610f7503498093c6e80",edition:"9787524700302",page:110,heading:"4. 漏斗部",anchor:"为输卵管的外侧端",paragraphHash:"392616c6c419b8267c9bf85f7300e971d30c8a281f351eb4c75d4a692313b7e3",pageNumberInferred:true),]
let Batch29TextbookLinksData: [IPadTextbookLink] = [
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:2",questionHash:"59e1d2a15fb2299982683bed93f5bbde4dda004409ba13b237d53015dda300f4",edition:"9787524700302",page:22,heading:"3）鼻旁窦",anchor:"3）鼻旁窦 paranasal",paragraphHash:"b1e9d16869b7a4956f96854c6fdd28d5c642511fbdab55d5acc783eb6a22df3c",pageNumberInferred:true),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:13",questionHash:"2f36218ad445a8b670c5eb55bdad15db20c52d09cb238ab4e977f7d6b0ce1fb3",edition:"9787524700302",page:22,heading:"3）鼻旁窦",anchor:"3）鼻旁窦 paranasal",paragraphHash:"b1e9d16869b7a4956f96854c6fdd28d5c642511fbdab55d5acc783eb6a22df3c",pageNumberInferred:true),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:119",questionHash:"4383781fcc545b00c87f24995afd2d2800f54bb3ddbe6f5e2ddaf4488c39cca5",edition:"9787524700302",page:135,heading:"（5）掌浅弓",anchor:"（5）掌浅弓 superficial",paragraphHash:"a8173e923751c34f8ae3879c20af91ed0bd88ac2fa4d30fb28ebda07260a6fdd",pageNumberInferred:false),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:124",questionHash:"41c9404f2d8489ba8e227a7156abc825219079606f3c72a8771d393e203a95a6",edition:"9787524700302",page:152,heading:"（四）淋巴导管",anchor:"1. 胸导管 thoracic",paragraphHash:"bbe9b0c6f53a332bbb9cf12d1c1a50a03ff1e567ae8e47627a88b214c208d372",pageNumberInferred:true),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:124",questionHash:"41c9404f2d8489ba8e227a7156abc825219079606f3c72a8771d393e203a95a6",edition:"9787524700302",page:152,heading:"（四）淋巴导管",anchor:"2. 右淋巴导管 right",paragraphHash:"c34603630c72aa36554b923f890af2f37d0fa8e1015376512adef779477cbea2",pageNumberInferred:true),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:118",questionHash:"016be87118d6622a4b9385171c7351c0ea45cb0c1c662600470362d25b0c5b3a",edition:"9787524700302",page:152,heading:"（四）淋巴导管",anchor:"1. 胸导管 thoracic",paragraphHash:"bbe9b0c6f53a332bbb9cf12d1c1a50a03ff1e567ae8e47627a88b214c208d372",pageNumberInferred:true),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:118",questionHash:"016be87118d6622a4b9385171c7351c0ea45cb0c1c662600470362d25b0c5b3a",edition:"9787524700302",page:152,heading:"（四）淋巴导管",anchor:"2. 右淋巴导管 right",paragraphHash:"c34603630c72aa36554b923f890af2f37d0fa8e1015376512adef779477cbea2",pageNumberInferred:true),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:162",questionHash:"6bd5390606aacb01f9f3725f6676ea8d431c95519fd25173ba4f0fc3fd240ee1",edition:"9787524700302",page:152,heading:"（四）淋巴导管",anchor:"1. 胸导管 thoracic",paragraphHash:"bbe9b0c6f53a332bbb9cf12d1c1a50a03ff1e567ae8e47627a88b214c208d372",pageNumberInferred:true),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:162",questionHash:"6bd5390606aacb01f9f3725f6676ea8d431c95519fd25173ba4f0fc3fd240ee1",edition:"9787524700302",page:152,heading:"（四）淋巴导管",anchor:"2. 右淋巴导管 right",paragraphHash:"c34603630c72aa36554b923f890af2f37d0fa8e1015376512adef779477cbea2",pageNumberInferred:true),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:163",questionHash:"4453adc50bc3cc0d4b9941054d051469801d85d5b6f75b9e66cd6644abdcfdd1",edition:"9787524700302",page:152,heading:"（四）淋巴导管",anchor:"1. 胸导管 thoracic",paragraphHash:"bbe9b0c6f53a332bbb9cf12d1c1a50a03ff1e567ae8e47627a88b214c208d372",pageNumberInferred:true),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:163",questionHash:"4453adc50bc3cc0d4b9941054d051469801d85d5b6f75b9e66cd6644abdcfdd1",edition:"9787524700302",page:152,heading:"（四）淋巴导管",anchor:"2. 右淋巴导管 right",paragraphHash:"c34603630c72aa36554b923f890af2f37d0fa8e1015376512adef779477cbea2",pageNumberInferred:true),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:130",questionHash:"bf3f597e3d9ac0c20b2e4c46365ce9993aba12de46725f4bd571e10a525a78bf",edition:"9787524700302",page:143,heading:"（二）体循环的静脉",anchor:"两静脉汇合处形成的夹角",paragraphHash:"4b2865a430ea078968fdcc231a762bb2cb12a2139f4e3657d2d54dfc1ce4790d",pageNumberInferred:false),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:141",questionHash:"0e97bbc70ff3c8f39b79ee3cef68e6522ba46785dfeb30c367aaea65d87d88fa",edition:"9787524700302",page:145,heading:"（2）上肢的静脉",anchor:"2）上肢的浅静脉",paragraphHash:"09cb6639ae9fd9d630691cc3fd0230eb9b89b7f6b37b57e86b1a1d3dcc2d7dd3",pageNumberInferred:false),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:142",questionHash:"334da2438f59854b42b93c789866e26f88537d4255a91d117688e80ae71a2b4f",edition:"9787524700302",page:145,heading:"（3）胸部的静脉",anchor:"2）奇静脉 azygos",paragraphHash:"6e1e9f46f1995a1cbd49198d910952aa46c9ac11209c4804616f41969f4a638d",pageNumberInferred:false),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:144",questionHash:"a3ba5efb218f220c73122be57ec26f03f7705cf407a50e65f14006a4425cce75",edition:"9787524700302",page:132,heading:"5）上颌动脉",anchor:"5）上颌动脉 maxillary",paragraphHash:"3ac944807f4457422b9a735f57a621d2a3c3b139be203e85a57269524afe6fa7",pageNumberInferred:false),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:143",questionHash:"f3872a34c39122e6210a15cdf149a4575489f6ca8af965afe52b2d92e6f12dd6",edition:"9787524700302",page:143,heading:"【附二】体循环的动脉流注表",anchor:"主A弓\n- 头臂干",paragraphHash:"8c892c710d981c0c445bac4c5330f3cdc9d280f311a470c1025c19dcca59ef4f",pageNumberInferred:false),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:164",questionHash:"ef3751ec3eed89003b46adc9d3405aa05c04cd56a0770deaacdae11406fc834e",edition:"9787524700302",page:143,heading:"【附二】体循环的动脉流注表",anchor:"主A弓\n- 头臂干",paragraphHash:"8c892c710d981c0c445bac4c5330f3cdc9d280f311a470c1025c19dcca59ef4f",pageNumberInferred:false),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:151",questionHash:"61a69037fb1b6e9589a4e0102aee7c73c2a92fb3482964965fa48adf6fdd8b89",edition:"9787524700302",page:132,heading:"5）上颌动脉",anchor:"5）上颌动脉 maxillary",paragraphHash:"3ac944807f4457422b9a735f57a621d2a3c3b139be203e85a57269524afe6fa7",pageNumberInferred:false),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:151",questionHash:"61a69037fb1b6e9589a4e0102aee7c73c2a92fb3482964965fa48adf6fdd8b89",edition:"9787524700302",page:132,heading:"（3）颈内动脉",anchor:"（3）颈内动脉 internal",paragraphHash:"b72755109507d2e500a4b2177008b5105e3597c6150c100437b637c77bbc0974",pageNumberInferred:false),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:151",questionHash:"61a69037fb1b6e9589a4e0102aee7c73c2a92fb3482964965fa48adf6fdd8b89",edition:"9787524700302",page:132,heading:"1）椎动脉",anchor:"1）椎动脉 vertebral",paragraphHash:"45bdd917d4a69aca304f334d8307b0955e099651716ac90def03c2a74b624e64",pageNumberInferred:false),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:151",questionHash:"61a69037fb1b6e9589a4e0102aee7c73c2a92fb3482964965fa48adf6fdd8b89",edition:"9787524700302",page:132,heading:"4）颞浅动脉",anchor:"4）颞浅动脉 superficial",paragraphHash:"58ab3252f5c3beca4bc80520475907c3342dfaf37f7b6296f51bd147951080e2",pageNumberInferred:false),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:151",questionHash:"61a69037fb1b6e9589a4e0102aee7c73c2a92fb3482964965fa48adf6fdd8b89",edition:"9787524700302",page:132,heading:"3. 上肢的动脉",anchor:"（1）腋动脉 axillary",paragraphHash:"df3b9f0c4e7a33a47e518f089d590d56166a044ce6391eb45b2115a0464066e1",pageNumberInferred:false),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:155",questionHash:"de8ef3a7ca6eabeccb0a6c67ddedc75ec64b4434cd9c7dd4c2014f060079b6f1",edition:"9787524700302",page:147,heading:"2）腹腔脏器的静脉",anchor:"①成对的静脉：",paragraphHash:"89a4ee1e26b3d0dac8ee5d9dbbdeb11df1e850713ed7048a411dfe8a861e71dd",pageNumberInferred:false),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:155",questionHash:"de8ef3a7ca6eabeccb0a6c67ddedc75ec64b4434cd9c7dd4c2014f060079b6f1",edition:"9787524700302",page:148,heading:"〔承第147页〕",anchor:"〔承第147页〕以直角",paragraphHash:"cff35d2a304faa2a10bff3684db5b11d2f38107c54e602ff8242a07dac790c0b",pageNumberInferred:true),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:156",questionHash:"fedf3205ed30c12bc9bd08fd94edafe7b07aa8f87d615f7994026bfeb4f1b0a1",edition:"9787524700302",page:145,heading:"（2）上肢的静脉",anchor:"2）上肢的浅静脉",paragraphHash:"09cb6639ae9fd9d630691cc3fd0230eb9b89b7f6b37b57e86b1a1d3dcc2d7dd3",pageNumberInferred:false),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:156",questionHash:"fedf3205ed30c12bc9bd08fd94edafe7b07aa8f87d615f7994026bfeb4f1b0a1",edition:"9787524700302",page:145,heading:"（2）上肢的静脉",anchor:"1）上肢的深静脉",paragraphHash:"67868385cfaec70d931834c652de27420c213cbd346f06e2e438cfb1f89080fd",pageNumberInferred:false),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:156",questionHash:"fedf3205ed30c12bc9bd08fd94edafe7b07aa8f87d615f7994026bfeb4f1b0a1",edition:"9787524700302",page:146,heading:"（1）下肢的静脉",anchor:"2）下肢的浅静脉",paragraphHash:"ea32ebb1ae6c51ccd30dea0a434776355ca2f9120cf61362ad08bf9004bdab26",pageNumberInferred:true),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:228",questionHash:"2f9877eedc50fbd5238fa50fcd775ab12ab5e52eea814705aaa1eaa2c8247828",edition:"9787524700302",page:94,heading:"一、肺的位置",anchor:"肺位于胸腔内",paragraphHash:"183b7c7a8c19d6056ee7e782869d6802b8d52039c71946ca085f982b3a335291",pageNumberInferred:false),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:228",questionHash:"2f9877eedc50fbd5238fa50fcd775ab12ab5e52eea814705aaa1eaa2c8247828",edition:"9787524700302",page:94,heading:"二、肺的形态和结构",anchor:"两肺的外形不同",paragraphHash:"8b51baecefd09cc1bd6844062ceb89a92f5fd4d0a6aa944409b667765530a7ee",pageNumberInferred:false),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:228",questionHash:"2f9877eedc50fbd5238fa50fcd775ab12ab5e52eea814705aaa1eaa2c8247828",edition:"9787524700302",page:94,heading:"二、肺的形态和结构",anchor:"1. 肺尖 apex",paragraphHash:"3b88e3d2b4a21a6087eae8872564bfc1c8a177e8ea872709f483d6616345a1f1",pageNumberInferred:false),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:228",questionHash:"2f9877eedc50fbd5238fa50fcd775ab12ab5e52eea814705aaa1eaa2c8247828",edition:"9787524700302",page:94,heading:"二、肺的形态和结构",anchor:"2. 肺底 base",paragraphHash:"2a972682c263ea0a82dddb6a10ae245b5c0331e34ff19e20504e59c13cdece10",pageNumberInferred:false),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:228",questionHash:"2f9877eedc50fbd5238fa50fcd775ab12ab5e52eea814705aaa1eaa2c8247828",edition:"9787524700302",page:94,heading:"二、肺的形态和结构",anchor:"4. 三缘",paragraphHash:"75ad08c7e0b2bd4af81ac60711928e5522ae3c755b9f1e92e9d96063b9c39938",pageNumberInferred:false),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:230",questionHash:"a96098ab62091fbb77b979307566ff4dd8c8fb7552149c26d80e41f6f0bac109",edition:"9787524700302",page:97,heading:"（一）纵隔的位置",anchor:"纵隔呈矢状位",paragraphHash:"5291f8ec8dc6f4998d0b98f19401658828457d905421ee0e67659ede6a8f8a69",pageNumberInferred:false),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:234",questionHash:"760830ca63746be800e32c433ee0b1b063094fe6a114da5622ec1421e921dbe1",edition:"9787524700302",page:89,heading:"（二）鼻腔",anchor:"1. 鼻前庭",paragraphHash:"d7415734da0fd39fa8cc16819d289f644c8b8a5918b552d9e2d831302b0504f8",pageNumberInferred:false),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:234",questionHash:"760830ca63746be800e32c433ee0b1b063094fe6a114da5622ec1421e921dbe1",edition:"9787524700302",page:89,heading:"（二）鼻腔",anchor:"2. 固有鼻腔",paragraphHash:"f5c443d8e19610bedcdfeda1e847297312f0af68d5e59fe5a50086ce5d584c8f",pageNumberInferred:false),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:234",questionHash:"760830ca63746be800e32c433ee0b1b063094fe6a114da5622ec1421e921dbe1",edition:"9787524700302",page:89,heading:"（二）鼻腔",anchor:"固有鼻腔的黏膜可根据",paragraphHash:"eaa9bd354135f64b4eb891da4fdd74f18b587b5a680cae3536a4fab8dac3120c",pageNumberInferred:false),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:237",questionHash:"6e439e3c7862f77de26c05ee80a0d2af1d1c27317459a5562f6ac2f93d2bbc11",edition:"9787524700302",page:93,heading:"四、气管和主支气管",anchor:"气管和主支气管是连接",paragraphHash:"9265dedb9109e48fdbe383ac7295af6a11c6342ec99da1e22103a11ff7fc6e46",pageNumberInferred:false),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:237",questionHash:"6e439e3c7862f77de26c05ee80a0d2af1d1c27317459a5562f6ac2f93d2bbc11",edition:"9787524700302",page:94,heading:"〔承第93页〕",anchor:"软骨，向下至第4胸椎体",paragraphHash:"f790901e9ac8574ef6aa9f5cf573c751bf23eda3008c8c38decdb8a3942a7588",pageNumberInferred:false),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:237",questionHash:"6e439e3c7862f77de26c05ee80a0d2af1d1c27317459a5562f6ac2f93d2bbc11",edition:"9787524700302",page:94,heading:"（二）主支气管",anchor:"主支气管 principal",paragraphHash:"65a6d3827b0e7c82a2db90854530b894d64ca31de52d252fc18112e0ee094ebd",pageNumberInferred:false),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:123",questionHash:"9d21c6015db4520e4302d1cd81c71066158b246b8fa93f1ec879ebabfc9ae872",edition:"9787524700302",page:137,heading:"①胃左动脉 left gastric artery",anchor:"贲门和胃小弯附近的胃壁",paragraphHash:"1fd2807a6d2170ebb4e7227a9c3cb408bd042a24dd21d9c0b85a1c114a58e87f"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:123",questionHash:"9d21c6015db4520e4302d1cd81c71066158b246b8fa93f1ec879ebabfc9ae872",edition:"9787524700302",page:137,heading:"②肝总动脉 common hepatic artery",anchor:"分为肝固有动脉和胃十二指肠动脉",paragraphHash:"7380799fc6392fa363dccab30fd794e6d90282b2521a482709f94ee859492da0"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:123",questionHash:"9d21c6015db4520e4302d1cd81c71066158b246b8fa93f1ec879ebabfc9ae872",edition:"9787524700302",page:137,heading:"肝固有动脉 proper hepatic artery",anchor:"在肝固有动脉起始部还发出胃右动脉",paragraphHash:"6cc5567824dd5347df65ee92c222151c31ed52c4f44ce61649397074d90cf3d1"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:123",questionHash:"9d21c6015db4520e4302d1cd81c71066158b246b8fa93f1ec879ebabfc9ae872",edition:"9787524700302",page:137,heading:"③脾动脉 splenic artery",anchor:"在进入脾门前还发出胃网膜左动脉和胃短动脉",paragraphHash:"37f6d3f6b2945b7a3edecd488f3ba95b04e2dc758afa52b5f13a09c86a948180"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:123",questionHash:"9d21c6015db4520e4302d1cd81c71066158b246b8fa93f1ec879ebabfc9ae872",edition:"9787524700302",page:138,heading:"6）肠系膜下动脉",anchor:"分支分布于降结肠、乙状结肠和直肠上部",paragraphHash:"3d467a9c79c678c31f029a3dfdf88ab40cf3b5b395063b0f767b0c9319255dd0",pageNumberInferred:true),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:125",questionHash:"bfc0fd4e275272f3f719200105dd4f0cf75dd7aed43ad4cb3878f958424b936f",edition:"9787524700302",page:119,heading:"（二）淋巴系统的组成和主要功能",anchor:"淋巴器官包括淋巴结、脾、胸腺和腭扁桃体",paragraphHash:"20407784d96996c3da1599baa00279461640e994f741b45405abccb5c027ba61"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:125",questionHash:"bfc0fd4e275272f3f719200105dd4f0cf75dd7aed43ad4cb3878f958424b936f",edition:"9787524700302",page:159,heading:"一、内分泌系统的组成",anchor:"如甲状腺、甲状旁腺、肾上腺、垂体、胸腺和松果体",paragraphHash:"c5e255e8bc3393ce61a93794e29b7f77685e46935627f97d353c771562b1aebc"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:126",questionHash:"75dd515401b0be835256297133846de10d83e5cb9cfb17fcafe0ac546fcf4aef",edition:"9787524700302",page:135,heading:"4. 胸部的动脉",anchor:"有9对肋间后动脉 posterior intercostal arteries",paragraphHash:"548e9c0dd9c2e91136e97858ae5d05b71ef150e0af6444bbab1971256b7ef88d"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:126",questionHash:"75dd515401b0be835256297133846de10d83e5cb9cfb17fcafe0ac546fcf4aef",edition:"9787524700302",page:135,heading:"4. 胸部的动脉",anchor:"包括支气管支、食管支和心包支",paragraphHash:"6a9876e7f764b0f7819ba5132ad91443f7ae1df560df3b87117679e60ebeb917"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:126",questionHash:"75dd515401b0be835256297133846de10d83e5cb9cfb17fcafe0ac546fcf4aef",edition:"9787524700302",page:124,heading:"肺动脉瓣 pulmonary valve",anchor:"血流冲开肺动脉瓣，进入肺动脉干",paragraphHash:"3c92157529c131bc05728698f18e05ecec035de36a26c831517dbf4d04ff1003",pageNumberInferred:true),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:127",questionHash:"ac9021d9bc5b1c99985b9265e6183e942869e980a01e7370804e2b9ae5346052",edition:"9787524700302",page:136,heading:"4）腹腔干 celiac trunk",anchor:"分为胃左动脉、肝总动脉和脾动脉三大分支",paragraphHash:"a6e24da2717d6c6ff030521dcaae96e9fa8f7a416dde21aa5128a301b5189966",pageNumberInferred:true),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:127",questionHash:"ac9021d9bc5b1c99985b9265e6183e942869e980a01e7370804e2b9ae5346052",edition:"9787524700302",page:137,heading:"①胃左动脉 left gastric artery",anchor:"贲门和胃小弯附近的胃壁",paragraphHash:"1fd2807a6d2170ebb4e7227a9c3cb408bd042a24dd21d9c0b85a1c114a58e87f"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:127",questionHash:"ac9021d9bc5b1c99985b9265e6183e942869e980a01e7370804e2b9ae5346052",edition:"9787524700302",page:137,heading:"肝固有动脉 proper hepatic artery",anchor:"在肝固有动脉起始部还发出胃右动脉",paragraphHash:"6cc5567824dd5347df65ee92c222151c31ed52c4f44ce61649397074d90cf3d1"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:127",questionHash:"ac9021d9bc5b1c99985b9265e6183e942869e980a01e7370804e2b9ae5346052",edition:"9787524700302",page:137,heading:"③脾动脉 splenic artery",anchor:"在进入脾门前还发出胃网膜左动脉和胃短动脉",paragraphHash:"37f6d3f6b2945b7a3edecd488f3ba95b04e2dc758afa52b5f13a09c86a948180"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:127",questionHash:"ac9021d9bc5b1c99985b9265e6183e942869e980a01e7370804e2b9ae5346052",edition:"9787524700302",page:136,heading:"1）肾上腺中动脉 middle suprarenal artery",anchor:"起自腹主动脉的侧壁，分布于肾上腺",paragraphHash:"5121d6b96ddb6b6235dc9ef3a33bce1e256b47cc9997d7ff8a879f67a39fcd7c",pageNumberInferred:true),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:198",questionHash:"bbae6ec7d9478cf39a8de03a2e810880fa909963b6b094033d10e6c0f891e42a",edition:"9787524700302",page:84,heading:"一、腹膜的概念",anchor:"特别是上腹部腹膜的吸收能力更强",paragraphHash:"b4117475bff5055443a1b304e2641b6b8a51534af5a43e4d48f7fdc3fb34b823"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:198",questionHash:"bbae6ec7d9478cf39a8de03a2e810880fa909963b6b094033d10e6c0f891e42a",edition:"9787524700302",page:85,heading:"〔承第84页〕",anchor:"以减少对毒素的吸收",paragraphHash:"dc7f5a9a01eea2b930139fc6bf5d5cb1aa8b580819ab7f37effd2def0683c011"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:217",questionHash:"81a1efe738ad28dd52eeebc77c9795ccd4343be280bb1a4bf531f129cc1fcb62",edition:"9787524700302",page:79,heading:"空、回肠在结构上不完全一致",anchor:"黏膜环状皱襞疏而低",paragraphHash:"7a6186232555b974904e6d60d249bed0c2d0dd129edee0e7048e147b893a4a9b"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:217",questionHash:"81a1efe738ad28dd52eeebc77c9795ccd4343be280bb1a4bf531f129cc1fcb62",edition:"9787524700302",page:78,heading:"（二）空肠和回肠",anchor:"主要占据腹腔的左上部（左腹外侧区和脐区）",paragraphHash:"ece4ba12a217f11eb387995f08362c21d41e1100088488becbe24b411c3e74cd"),
IPadTextbookLink(questionID:"E1CB0010-0000-4000-8000-000000000011:23",questionHash:"9d21c6015db4520e4302d1cd81c71066158b246b8fa93f1ec879ebabfc9ae872",edition:"9787524700302",page:137,heading:"①胃左动脉 left gastric artery",anchor:"贲门和胃小弯附近的胃壁",paragraphHash:"1fd2807a6d2170ebb4e7227a9c3cb408bd042a24dd21d9c0b85a1c114a58e87f"),
IPadTextbookLink(questionID:"E1CB0010-0000-4000-8000-000000000011:23",questionHash:"9d21c6015db4520e4302d1cd81c71066158b246b8fa93f1ec879ebabfc9ae872",edition:"9787524700302",page:137,heading:"②肝总动脉 common hepatic artery",anchor:"分为肝固有动脉和胃十二指肠动脉",paragraphHash:"7380799fc6392fa363dccab30fd794e6d90282b2521a482709f94ee859492da0"),
IPadTextbookLink(questionID:"E1CB0010-0000-4000-8000-000000000011:23",questionHash:"9d21c6015db4520e4302d1cd81c71066158b246b8fa93f1ec879ebabfc9ae872",edition:"9787524700302",page:137,heading:"肝固有动脉 proper hepatic artery",anchor:"在肝固有动脉起始部还发出胃右动脉",paragraphHash:"6cc5567824dd5347df65ee92c222151c31ed52c4f44ce61649397074d90cf3d1"),
IPadTextbookLink(questionID:"E1CB0010-0000-4000-8000-000000000011:23",questionHash:"9d21c6015db4520e4302d1cd81c71066158b246b8fa93f1ec879ebabfc9ae872",edition:"9787524700302",page:137,heading:"③脾动脉 splenic artery",anchor:"在进入脾门前还发出胃网膜左动脉和胃短动脉",paragraphHash:"37f6d3f6b2945b7a3edecd488f3ba95b04e2dc758afa52b5f13a09c86a948180"),
IPadTextbookLink(questionID:"E1CB0010-0000-4000-8000-000000000011:23",questionHash:"9d21c6015db4520e4302d1cd81c71066158b246b8fa93f1ec879ebabfc9ae872",edition:"9787524700302",page:138,heading:"6）肠系膜下动脉",anchor:"分支分布于降结肠、乙状结肠和直肠上部",paragraphHash:"3d467a9c79c678c31f029a3dfdf88ab40cf3b5b395063b0f767b0c9319255dd0",pageNumberInferred:true),
IPadTextbookLink(questionID:"E1CB0010-0000-4000-8000-000000000011:25",questionHash:"bfc0fd4e275272f3f719200105dd4f0cf75dd7aed43ad4cb3878f958424b936f",edition:"9787524700302",page:119,heading:"（二）淋巴系统的组成和主要功能",anchor:"淋巴器官包括淋巴结、脾、胸腺和腭扁桃体",paragraphHash:"20407784d96996c3da1599baa00279461640e994f741b45405abccb5c027ba61"),
IPadTextbookLink(questionID:"E1CB0010-0000-4000-8000-000000000011:25",questionHash:"bfc0fd4e275272f3f719200105dd4f0cf75dd7aed43ad4cb3878f958424b936f",edition:"9787524700302",page:159,heading:"一、内分泌系统的组成",anchor:"如甲状腺、甲状旁腺、肾上腺、垂体、胸腺和松果体",paragraphHash:"c5e255e8bc3393ce61a93794e29b7f77685e46935627f97d353c771562b1aebc"),
IPadTextbookLink(questionID:"E1CB0010-0000-4000-8000-000000000011:26",questionHash:"75dd515401b0be835256297133846de10d83e5cb9cfb17fcafe0ac546fcf4aef",edition:"9787524700302",page:135,heading:"4. 胸部的动脉",anchor:"有9对肋间后动脉 posterior intercostal arteries",paragraphHash:"548e9c0dd9c2e91136e97858ae5d05b71ef150e0af6444bbab1971256b7ef88d"),
IPadTextbookLink(questionID:"E1CB0010-0000-4000-8000-000000000011:26",questionHash:"75dd515401b0be835256297133846de10d83e5cb9cfb17fcafe0ac546fcf4aef",edition:"9787524700302",page:135,heading:"4. 胸部的动脉",anchor:"包括支气管支、食管支和心包支",paragraphHash:"6a9876e7f764b0f7819ba5132ad91443f7ae1df560df3b87117679e60ebeb917"),
IPadTextbookLink(questionID:"E1CB0010-0000-4000-8000-000000000011:26",questionHash:"75dd515401b0be835256297133846de10d83e5cb9cfb17fcafe0ac546fcf4aef",edition:"9787524700302",page:124,heading:"肺动脉瓣 pulmonary valve",anchor:"血流冲开肺动脉瓣，进入肺动脉干",paragraphHash:"3c92157529c131bc05728698f18e05ecec035de36a26c831517dbf4d04ff1003",pageNumberInferred:true),
IPadTextbookLink(questionID:"E1CB0010-0000-4000-8000-000000000011:27",questionHash:"ac9021d9bc5b1c99985b9265e6183e942869e980a01e7370804e2b9ae5346052",edition:"9787524700302",page:136,heading:"4）腹腔干 celiac trunk",anchor:"分为胃左动脉、肝总动脉和脾动脉三大分支",paragraphHash:"a6e24da2717d6c6ff030521dcaae96e9fa8f7a416dde21aa5128a301b5189966",pageNumberInferred:true),
IPadTextbookLink(questionID:"E1CB0010-0000-4000-8000-000000000011:27",questionHash:"ac9021d9bc5b1c99985b9265e6183e942869e980a01e7370804e2b9ae5346052",edition:"9787524700302",page:137,heading:"①胃左动脉 left gastric artery",anchor:"贲门和胃小弯附近的胃壁",paragraphHash:"1fd2807a6d2170ebb4e7227a9c3cb408bd042a24dd21d9c0b85a1c114a58e87f"),
IPadTextbookLink(questionID:"E1CB0010-0000-4000-8000-000000000011:27",questionHash:"ac9021d9bc5b1c99985b9265e6183e942869e980a01e7370804e2b9ae5346052",edition:"9787524700302",page:137,heading:"肝固有动脉 proper hepatic artery",anchor:"在肝固有动脉起始部还发出胃右动脉",paragraphHash:"6cc5567824dd5347df65ee92c222151c31ed52c4f44ce61649397074d90cf3d1"),
IPadTextbookLink(questionID:"E1CB0010-0000-4000-8000-000000000011:27",questionHash:"ac9021d9bc5b1c99985b9265e6183e942869e980a01e7370804e2b9ae5346052",edition:"9787524700302",page:137,heading:"③脾动脉 splenic artery",anchor:"在进入脾门前还发出胃网膜左动脉和胃短动脉",paragraphHash:"37f6d3f6b2945b7a3edecd488f3ba95b04e2dc758afa52b5f13a09c86a948180"),
IPadTextbookLink(questionID:"E1CB0010-0000-4000-8000-000000000011:27",questionHash:"ac9021d9bc5b1c99985b9265e6183e942869e980a01e7370804e2b9ae5346052",edition:"9787524700302",page:136,heading:"1）肾上腺中动脉 middle suprarenal artery",anchor:"起自腹主动脉的侧壁，分布于肾上腺",paragraphHash:"5121d6b96ddb6b6235dc9ef3a33bce1e256b47cc9997d7ff8a879f67a39fcd7c",pageNumberInferred:true),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:165",questionHash:"bcf100e3148b6f664fddbb85a5794cc44bbedf21648203d5b6abc1a59856eb5a",edition:"9787524700302",page:136,heading:"（2）脏支",anchor:"成对的脏支有肾上腺中动脉、肾动脉、睾丸动脉",paragraphHash:"f9120384b5919d062f3cc3f8305bc3018cd9bf78b97fd990544867a2d047faf4",pageNumberInferred:true),
IPadTextbookLink(questionID:"E1CB0010-0000-4000-8000-000000000011:65",questionHash:"bcf100e3148b6f664fddbb85a5794cc44bbedf21648203d5b6abc1a59856eb5a",edition:"9787524700302",page:136,heading:"（2）脏支",anchor:"成对的脏支有肾上腺中动脉、肾动脉、睾丸动脉",paragraphHash:"f9120384b5919d062f3cc3f8305bc3018cd9bf78b97fd990544867a2d047faf4",pageNumberInferred:true),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:81",questionHash:"1251729fe62962dc7e5b3e8c5d691a4d26426d34b531cd27eb94f0e257cbc238",edition:"9787524700302",page:162,heading:"垂体后叶",anchor:"神经内分泌细胞合成的血管升压素",paragraphHash:"e5698769df2c8fe3f0128f9e09348a13ccf0472116ec7b86849b73dac3ae8aa7",supportNote:"血管升压素即抗利尿激素；对应教材所用同义名称。"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:256",questionHash:"cf74e07c1e10ab756875d42ffe9b063b8cc8a29e4d90d85ed242ccba567404dc",edition:"9787524700302",page:109,heading:"（二）尿道的狭窄和弯曲",anchor:"阴茎根与阴茎体之间",paragraphHash:"3497ad884212bff6445456f66a266f354bb55c4e9e34c071f80a81784c90f81c",supportNote:"教材按凸向描述，题目按凹向描述；两者方向相反，请结合原文。"),]
let Batch30TextbookLinksData: [IPadTextbookLink] = [
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:14",questionHash:"3882d0ce01b22ba7fdf4c13ac09fbde8f6286c2d2a4f8c41c4caa04e539632be",edition:"9787524700302",page:152,heading:"（四）淋巴导管",anchor:"1. 胸导管 thoracic",paragraphHash:"bbe9b0c6f53a332bbb9cf12d1c1a50a03ff1e567ae8e47627a88b214c208d372",pageNumberInferred:true,supportNote:"教材写第5胸椎体高度；题目选项用第4、5胸椎范围，包含教材值，但并非逐字同值。"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:22",questionHash:"d00959ee37d7832341500f0e5252a1567879bb1e5a9ee4aa9a1cb9b78f2fd8bf",edition:"9787524700302",page:120,heading:"2. 肺循环",anchor:"2. 肺循环 pulmonary",paragraphHash:"8473407b8d50530e56fa20ba9856643da9449027d6c31ac12452ed3cb5aa841f",pageNumberInferred:false),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:27",questionHash:"e6ef320cc5cc70ea11d1df8eaeb41dc0e4ab2d96a3e90d63ce14d5cec47f8c1d",edition:"9787524700302",page:94,heading:"二、肺的形态和结构",anchor:"1. 肺尖 apex",paragraphHash:"3b88e3d2b4a21a6087eae8872564bfc1c8a177e8ea872709f483d6616345a1f1",pageNumberInferred:false,supportNote:"肺尖越过胸廓上口至颈根部结合胸廓上口由第1对肋围成，支持题目空间描述。"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:27",questionHash:"e6ef320cc5cc70ea11d1df8eaeb41dc0e4ab2d96a3e90d63ce14d5cec47f8c1d",edition:"9787524700302",page:28,heading:"（2）胸廓的形态",anchor:"胸廓上口由第1胸椎",paragraphHash:"f8dd48d50a8d6729c935a07d6b0b06809d4a032edf28f9d3bc9bae0aca0cb64f",pageNumberInferred:false,supportNote:"肺尖越过胸廓上口至颈根部结合胸廓上口由第1对肋围成，支持题目空间描述。"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:36",questionHash:"4b3fd5b93479003d9bfeae099acb5f6085cb8a096b172ff651970311668f1382",edition:"9787524700302",page:145,heading:"（3）胸部的静脉",anchor:"2）奇静脉 azygos",paragraphHash:"6e1e9f46f1995a1cbd49198d910952aa46c9ac11209c4804616f41969f4a638d",pageNumberInferred:false),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:103",questionHash:"7973907d23957d0d85017a11d790c36e4c2e5eeac1b94f1f9ec53abae6db0673",edition:"9787524700302",page:128,heading:"（七）心的血管",anchor:"1. 动脉　心的动脉",paragraphHash:"4055f45af0fe8eca957e0ff9e187ba2f1a2dcb2c7c1d7c443cb90847af3929c4",pageNumberInferred:true,supportNote:"教材区分冠状动脉与沿室间沟走行的室间支，不将主干和分支混为一谈。"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:103",questionHash:"7973907d23957d0d85017a11d790c36e4c2e5eeac1b94f1f9ec53abae6db0673",edition:"9787524700302",page:128,heading:"（七）心的血管",anchor:"（1）左冠状动脉 left",paragraphHash:"649a459b010d4e0a83903b1440c9464b77858553b5f222fb7627584394b4d1e7",pageNumberInferred:true,supportNote:"教材区分冠状动脉与沿室间沟走行的室间支，不将主干和分支混为一谈。"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:103",questionHash:"7973907d23957d0d85017a11d790c36e4c2e5eeac1b94f1f9ec53abae6db0673",edition:"9787524700302",page:128,heading:"（七）心的血管",anchor:"（2）右冠状动脉 right",paragraphHash:"79b970072343c606ccb5a11f6aec03a40e985757650c494eaa5fc7b018fafcb9",pageNumberInferred:true,supportNote:"教材区分冠状动脉与沿室间沟走行的室间支，不将主干和分支混为一谈。"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:105",questionHash:"29b81039466aa16b98add9383efc803b6808504be3eab872b1324f9f55895815",edition:"9787524700302",page:125,heading:"图6-13　左心室",anchor:"心像一个“血泵”",paragraphHash:"e2673744e072b2cbf0c4a4b43042f30275135c5b671aa9a53b95f27dded62654",pageNumberInferred:false,supportNote:"本段无独立小标题，定位于真实的图6-13所在页后续心瓣膜功能段；heading不作新增章节名。"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:129",questionHash:"5c8705697b16a6497ded58b54aed900282eb838005afcb9a43f46ab1cc040ed7",edition:"9787524700302",page:119,heading:"3. 静脉",anchor:"3. 静脉 vein",paragraphHash:"e26a37c96e2ed87a839595ba8e8918d7f733edc44b13ad9c24daeb8f0c267d50",pageNumberInferred:false),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:129",questionHash:"5c8705697b16a6497ded58b54aed900282eb838005afcb9a43f46ab1cc040ed7",edition:"9787524700302",page:120,heading:"三、血管吻合与侧支循环",anchor:"人体的血管除经动脉",paragraphHash:"9e8f0c3fed2910ba000aeeb9561ea85dedfaa1dbf3f01e15848742afd6982ca4",pageNumberInferred:false),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:134",questionHash:"a7041157a23dbe0ce4c8b02e260439c3b7d0305f7197cf8bfb97786cffdff435",edition:"9787524700302",page:124,heading:"〔承第123页〕",anchor:"〔承第123页〕瓣膜的边缘上",paragraphHash:"01889995fc9bf251f74dc6a604fc7cddb879d6b223ee0c66128fa9c107c0370e",pageNumberInferred:true),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:134",questionHash:"a7041157a23dbe0ce4c8b02e260439c3b7d0305f7197cf8bfb97786cffdff435",edition:"9787524700302",page:124,heading:"〔承第123页〕",anchor:"右心室向左上方延伸",paragraphHash:"3c92157529c131bc05728698f18e05ecec035de36a26c831517dbf4d04ff1003",pageNumberInferred:true),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:135",questionHash:"116c35b34f38846a8be0ade5e71b1644b770217fa2f5d3e17a692348276dd208",edition:"9787524700302",page:124,heading:"〔承第123页〕",anchor:"右心室向左上方延伸",paragraphHash:"3c92157529c131bc05728698f18e05ecec035de36a26c831517dbf4d04ff1003",pageNumberInferred:true),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:135",questionHash:"116c35b34f38846a8be0ade5e71b1644b770217fa2f5d3e17a692348276dd208",edition:"9787524700302",page:124,heading:"4. 左心室",anchor:"4. 左心室 left",paragraphHash:"ba19dcc3a322bc9f12e71842bc1332f9d5ce10cf7f41db1acd85c2f860dafe8f",pageNumberInferred:true),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:135",questionHash:"116c35b34f38846a8be0ade5e71b1644b770217fa2f5d3e17a692348276dd208",edition:"9787524700302",page:125,heading:"〔承第124页〕",anchor:"〔承第124页〕大",paragraphHash:"ac7d4c996341f33ce51e0e13a6b9bb32665c9a3a5f1f985f6039c77e8fd6d1e1",pageNumberInferred:false),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:145",questionHash:"94b038ef1e6a44251d776cba2032edc68eed9fbac223ce643d69cea255d4925e",edition:"9787524700302",page:121,heading:"（一）心的外形",anchor:"心形似倒置",paragraphHash:"5ea37b353ec2ba58f872522d924d49e570e7196ec4cfc74f948fea17ae76ef7e",pageNumberInferred:false),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:145",questionHash:"94b038ef1e6a44251d776cba2032edc68eed9fbac223ce643d69cea255d4925e",edition:"9787524700302",page:121,heading:"（一）心的外形",anchor:"1. 心尖 cardiac",paragraphHash:"2a975d45e4d556a669c91e96d166354e5bfc7122b7765444732867a2278da07a",pageNumberInferred:false),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:145",questionHash:"94b038ef1e6a44251d776cba2032edc68eed9fbac223ce643d69cea255d4925e",edition:"9787524700302",page:122,heading:"2. 心底",anchor:"2. 心底 cardiac",paragraphHash:"27b64bddc8529bf1417aa2b757223ff4a92b0db8adeddca2cad2e2e98e6c141b",pageNumberInferred:false),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:145",questionHash:"94b038ef1e6a44251d776cba2032edc68eed9fbac223ce643d69cea255d4925e",edition:"9787524700302",page:122,heading:"（二）心的位置",anchor:"心位于胸腔纵隔内",paragraphHash:"ea83a24c7a1e7af3a2a85169d2e7f77abbf10642fec0cc1e6ea3c3cb5e1b2147",pageNumberInferred:false),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:161",questionHash:"08d5c4e161703f7fcc4a0f14be5f841d1b23e3cdb31667a4c0cebca62cb875d1",edition:"9787524700302",page:124,heading:"〔承第123页〕",anchor:"〔承第123页〕瓣膜的边缘上",paragraphHash:"01889995fc9bf251f74dc6a604fc7cddb879d6b223ee0c66128fa9c107c0370e",pageNumberInferred:true),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:161",questionHash:"08d5c4e161703f7fcc4a0f14be5f841d1b23e3cdb31667a4c0cebca62cb875d1",edition:"9787524700302",page:125,heading:"〔承第124页〕",anchor:"〔承第124页〕大",paragraphHash:"ac7d4c996341f33ce51e0e13a6b9bb32665c9a3a5f1f985f6039c77e8fd6d1e1",pageNumberInferred:false),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:161",questionHash:"08d5c4e161703f7fcc4a0f14be5f841d1b23e3cdb31667a4c0cebca62cb875d1",edition:"9787524700302",page:123,heading:"（四）心的各腔",anchor:"在房间隔右侧面的下部",paragraphHash:"b61fc8984132f889b3397c5aa23c20e29dc384ac15380d124154466f696cdb6e",pageNumberInferred:false),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:161",questionHash:"08d5c4e161703f7fcc4a0f14be5f841d1b23e3cdb31667a4c0cebca62cb875d1",edition:"9787524700302",page:128,heading:"（七）心的血管",anchor:"2. 静脉　心的静脉大部分",paragraphHash:"a3d7aa33442f4676233c2370266b2a83fd3e00880ae2b742032da30950809b87",pageNumberInferred:true),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:222",questionHash:"70fcb4a1fbc33f615935f6b0df753bf7dfe75e704c7d53efc8fb874f3423ab85",edition:"9787524700302",page:88,heading:"一、呼吸系统的组成",anchor:"呼吸系统 respiratory system",paragraphHash:"fa9e3f9e885dfde1fe9b99de48bb392e5abdbe49b91fc7ddfb68c36544b6839e",pageNumberInferred:true,supportNote:"题目错误选项漏列主支气管；教材明确列全肺外呼吸道组成。"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:205",questionHash:"874ff2476a45f6bc1257ee5ef63a40144d1c17a0cd58614e31e58f07334062d5",edition:"9787524700302",page:74,heading:"1. 腮腺 parotid gland",anchor:"开口于平对上颌第2磨牙的",paragraphHash:"90a0e64f7547ff1439690785eb0ea96d129c443ba02602356fe9b5c09c0878cc"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:205",questionHash:"874ff2476a45f6bc1257ee5ef63a40144d1c17a0cd58614e31e58f07334062d5",edition:"9787524700302",page:75,heading:"〔承第74页〕",anchor:"颊黏膜上。",paragraphHash:"068aa0bf0b6183722b6eeb44accfe81adec4b9bd9940fea3b1060a24c8a1c376"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:207",questionHash:"2df985edeb458bf0abb576c2ac4c222966921875fe78a13eb87bbc27dc9f3a97",edition:"9787524700302",page:72,heading:"咽峡 isthmus of fauces",anchor:"是口腔与咽腔的分界线",paragraphHash:"72fbc769ed6f58be52165df2e9dbf486e3ef68202316013841f32b1415c1dfe2"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:207",questionHash:"2df985edeb458bf0abb576c2ac4c222966921875fe78a13eb87bbc27dc9f3a97",edition:"9787524700302",page:71,heading:"（一）口腔的构造和分部",anchor:"由皮肤、口轮匝肌和黏膜构成",paragraphHash:"470aceaada46ec67caca3e364115454cea7bf4e3ab5d33bac461a4d47fb42808"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:207",questionHash:"2df985edeb458bf0abb576c2ac4c222966921875fe78a13eb87bbc27dc9f3a97",edition:"9787524700302",page:72,heading:"2. 口腔的分部",anchor:"牙弓以内的腔隙为固有口腔",paragraphHash:"256bfb2ce737e15c06acfc4f6e0f93ca79d077faf1ce83c99fa30bce609b0152"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:207",questionHash:"2df985edeb458bf0abb576c2ac4c222966921875fe78a13eb87bbc27dc9f3a97",edition:"9787524700302",page:72,heading:"（1）牙的形态和构造",anchor:"每个牙都可分为牙冠、牙根和牙颈三部分",paragraphHash:"2b5dfa58497785a784b381427e0b72af4b4bad131b6230ef49df20b5a348928d"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:207",questionHash:"2df985edeb458bf0abb576c2ac4c222966921875fe78a13eb87bbc27dc9f3a97",edition:"9787524700302",page:72,heading:"（2）出牙和牙式",anchor:"乳牙共20颗",paragraphHash:"98e92ca1e9fa63acbd1d2e9ea67676f414072ec1e59e4560373e7921bc87da9f"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:200",questionHash:"7a9345284e2bdf51192a916598f9af8e92433510312396ee67c0fdf641a0a9ef",edition:"9787524700302",page:75,heading:"（二）咽的分部和结构",anchor:"在其侧壁上，腭舌弓与腭咽弓之间有一凹窝",paragraphHash:"b1d55c15a1bcc3c22f314917a94412e5c56a2cab68847c2fbabd3ed5c1f221c7"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:208",questionHash:"59d2ebe51fc559b2beb8442dc877eddd0e03e6050fc5835ba37732f2c06fb2cf",edition:"9787524700302",page:75,heading:"3. 喉咽 laryngopharynx",anchor:"称为梨状隐窝",paragraphHash:"3e752f1232232926e81343e23bc54ac3ed3a1b7a689322cc1569f30e6e92cd23"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:214",questionHash:"d1ef691656f53c88b33ae61c0e3c0f724703b1127716fba336c5aa49180959fc",edition:"9787524700302",page:73,heading:"（2）舌黏膜",anchor:"遍布于舌体，具有一般感觉功能",paragraphHash:"ef5104ce251491493b36ea8a445fe6526b12ed22791849e93bdc44d795f30a99"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:253",questionHash:"2f5c723efea5f317b078cfab1110fd03312f42ffa18fb7471578efab5dbe534b",edition:"9787524700302",page:106,heading:"精索 spermatic cord",anchor:"其内主要有输精管、睾丸动脉、蔓状静脉丛、神经和淋巴管等结构",paragraphHash:"a5359af7396d27610b57469bbc6afe75950eb0f72e432abddfa5d95369207b1c",pageNumberInferred:true),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:253",questionHash:"2f5c723efea5f317b078cfab1110fd03312f42ffa18fb7471578efab5dbe534b",edition:"9787524700302",page:106,heading:"2. 射精管",anchor:"向前下穿经前列腺实质",paragraphHash:"ce3df162555787dcc94bc01eeeb0ef61f4d1c0b1616ac88d9decabeb76a3fea0",pageNumberInferred:true),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:263",questionHash:"a4554a50dce49f5a980b2e5f137ab45f8fe1859fa3c1b8f945ef6ce94d361b53",edition:"9787524700302",page:45,heading:"（6）腹股沟管",anchor:"男性有精索、女性有子宫圆韧带通过",paragraphHash:"3526a9e7de6df180145a74afdd4c94404fbdba649a27ad306fd9e38d3aaaf011",pageNumberInferred:false),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:289",questionHash:"90d7975e75935e7f66ec588a6952720c38b053d6d9de832fd57ce11b82146f0d",edition:"9787524700302",page:112,heading:"4. 子宫的固定装置",anchor:"盆底肌和周围的结缔组织",paragraphHash:"0f2f8d356c1021439ef07bec1c00176b66b2f2c106eafd8a07587d4356295d09",pageNumberInferred:true),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:289",questionHash:"90d7975e75935e7f66ec588a6952720c38b053d6d9de832fd57ce11b82146f0d",edition:"9787524700302",page:112,heading:"（1）子宫阔韧带",anchor:"并移行为子宫前、后面的脏腹膜",paragraphHash:"1ff36592941738064b5c96e1d5d7d83f4a7ea28a72522d6c87d6d9e6841699c1",pageNumberInferred:true),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:289",questionHash:"90d7975e75935e7f66ec588a6952720c38b053d6d9de832fd57ce11b82146f0d",edition:"9787524700302",page:112,heading:"（3）子宫主韧带",anchor:"防止子宫向下脱垂",paragraphHash:"891481b01c47aec66e5849c16c06cf4e2c4ea2392ec71fbf84c465881e0a912f",pageNumberInferred:true),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:289",questionHash:"90d7975e75935e7f66ec588a6952720c38b053d6d9de832fd57ce11b82146f0d",edition:"9787524700302",page:112,heading:"（4）子宫骶韧带",anchor:"与子宫圆韧带协同",paragraphHash:"7ee2c7f3408aab69b19f0c0a2c17b65fc49f45e9c7fff12bd84a283ce221df70",pageNumberInferred:true),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:7",questionHash:"906cca91f25ba81dea5a2b86b2a1f60cbf46ce4f9496b84592ad225b47ad56d6",edition:"9787524700302",page:210,heading:"⑤语言中枢",anchor:"通常存在于优势半球",paragraphHash:"449ef6b915541b6c7e4d698c98842fe6a5d0934ce0f10e77ff23deed5ae9dbca"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:7",questionHash:"906cca91f25ba81dea5a2b86b2a1f60cbf46ce4f9496b84592ad225b47ad56d6",edition:"9787524700302",page:210,heading:"运动性语言中枢",anchor:"位于额下回后部（44、45区）",paragraphHash:"72d1a70973ad629ace4d327aa8b89936ae84c17c66d1957cfe4bdd8dc3567878"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:26",questionHash:"26056801b2f48463c1d5cbefaf255fbed9d48bbcb6cdfb26b3e23e0461828995",edition:"9787524700302",page:210,heading:"⑤语言中枢",anchor:"通常存在于优势半球",paragraphHash:"449ef6b915541b6c7e4d698c98842fe6a5d0934ce0f10e77ff23deed5ae9dbca"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:26",questionHash:"26056801b2f48463c1d5cbefaf255fbed9d48bbcb6cdfb26b3e23e0461828995",edition:"9787524700302",page:210,heading:"听觉性语言中枢",anchor:"在颞上回后部（22区）",paragraphHash:"b4d1457d17c74c7d3e184a81fddcd206213836f1099a88591716c44bd6a12523"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:29",questionHash:"199c1e9f05963f38ea72a052145fde63ee33e786547601e3d0360b3931fd7e2e",edition:"9787524700302",page:190,heading:"1）正中神经的分支",anchor:"桡侧3个半指掌面",paragraphHash:"ec89c7b694b1f5dceb3880152999bccac7fc3ead3dd9953ee0a8c5c184e0753d"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:29",questionHash:"199c1e9f05963f38ea72a052145fde63ee33e786547601e3d0360b3931fd7e2e",edition:"9787524700302",page:190,heading:"1）正中神经的分支",anchor:"拇指不能对掌（鱼际肌瘫痪）",paragraphHash:"b4c446bde141865e107f1c47b7985491525e4d5604c27c0235a9779e611e4849"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:76",questionHash:"b79e446a9845f223250dcb1c843f9694d405b4ba83a71c7cc77c418d04dd09d0",edition:"9787524700302",page:231,heading:"（2）交通支 communicating branches",anchor:"只存在于全部胸神经和第1～3腰神经",paragraphHash:"9a1eb010af1c80237988eb41681787fcb9110f80033f5915c3a824949a8a3fda"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:76",questionHash:"b79e446a9845f223250dcb1c843f9694d405b4ba83a71c7cc77c418d04dd09d0",edition:"9787524700302",page:232,heading:"（2）骶部副交感神经",anchor:"组成盆内脏神经加入盆丛",paragraphHash:"6710a88ed89b06d6e8199d602f3a5a0c116ed8b90863fa2b8e5251ba85f0cdec"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:89",questionHash:"8c0b04b5526afee56e6036ecb59fc8c29743404be7da060168307f7a71803aa6",edition:"9787524700302",page:204,heading:"图9-42　脑正中矢状切面",anchor:"〔图内分组关系〕丘脑髓纹",paragraphHash:"cd71752a4c17ba6288c187095eff90fbf7fac5d939b8eb8ee66583918ebe5703",pageNumberInferred:false,supportNote:"依据本机清理文本中的图内分组转录；本次未重新核验原图，不视为原图新复核。"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:6",questionHash:"7dd01a8abbbf8aefca02d73f83b2242e65ab5f9101341a1571c404ef12392ebb",edition:"9787524700302",page:203,heading:"1. 小脑的位置和外形",anchor:"小脑扁桃体可被挤入枕骨大孔内",paragraphHash:"1e404408e3dac6a676145af42ba8b0a8bd5bbce9baefe2a8bee2c5944d2bdb30"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:16",questionHash:"e276e7e054253f60e25dc49ad7da181c7e8e85e22fc061c3857db3a7c2604608",edition:"9787524700302",page:211,heading:"内囊 internal capsule",anchor:"即所谓的“三偏”症状",paragraphHash:"44ae9a4e856521ca2d075966a5763091cc0b53a81bf2f62352b1f4a30562f47c"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:28",questionHash:"48bdc12bfc471317949b7a775877e630b2bc32c2fb1338605215b8f13db12ee4",edition:"9787524700302",page:182,heading:"3. 脊髓节段与椎骨的对应关系",anchor:"腰髓节段约平对第10～12胸椎体",paragraphHash:"4016dae994591151ff641c7be43b9aeedaf4b33f03cb882022bd0d13cf354cf0"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:30",questionHash:"a0c6dbfc745bf067959de11ee874480f8864ecf6fb10caac2c1a9503f26d157a",edition:"9787524700302",page:218,heading:"【附】角膜反射",anchor:"角膜→三叉神经的眼神经",paragraphHash:"e536a233d222d9f5de33b271e871a61dd775da4dc6c75cc078d97e99e071b714"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:31",questionHash:"1094cf189ac50630c12e952d641043d35fc1eed810102b6bf298e329bdafb438",edition:"9787524700302",page:210,heading:"②躯体感觉中枢",anchor:"接受对侧半身的浅、深感觉冲动",paragraphHash:"09ec515a4920fc218e428e24bea6772284887e695b4f603f1b1e1082f04d1ae8"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:39",questionHash:"cd7b89a4330ffe5cdf572fae11c4ff7fdf27a6a7b95abfe9a7c1e313e282dd85",edition:"9787524700302",page:238,heading:"（一）侧脑室",anchor:"左、右侧脑室各自经左、右室间孔与第三脑室相通",paragraphHash:"4e22a049f578bfa905c90679e41f5c98de43502ad2e3b3286ec0c9e0077fa727"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:43",questionHash:"a3eaa5be6eb37c9f7fb0276c7aa94bb76bfacd61d4f4e88572c23b9ace2cc39e",edition:"9787524700302",page:181,heading:"脊髓节段",anchor:"成年人一般在第1腰椎以下已无脊髓",paragraphHash:"0e054d0eb0114bf4c25a301e3b1ad7afcabfdbca39ec2f0daf0510271760b621"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:91",questionHash:"179d58400eb75ef232c3cd33fd75535fd0228344602b969dafd15d4b11f55910",edition:"9787524700302",page:218,heading:"面神经在出茎乳孔之前",anchor:"鼓索内含副交感纤维和味觉纤维",paragraphHash:"1f71c09eb39d6e3755313ca6b8900b736f7bf08ad039c6e9b250750f386102cc"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:82",questionHash:"ba78d7fdb2aed588159b3d3cbc7c9acd0ff2975196aa17bb0f899fc55714a65f",edition:"9787524700302",page:127,heading:"（六）心的传导系统",anchor:"1. 窦房结 sinoatrial",paragraphHash:"8144b29d635737993e2099ab6509220d33ad0c70a17194d1ba44ecc5a5d9b304",pageNumberInferred:false),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:83",questionHash:"468b833eac3b7c42d6d414a09dc1095507e7d98e861933f4d3314f12f05393ab",edition:"9787524700302",page:146,heading:"（1）下肢的静脉",anchor:"①大隐静脉 great",paragraphHash:"0757695bbc2867b3ec7951affd1d4e5686b704f2bd2961263796600e7f249343",pageNumberInferred:true),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:83",questionHash:"468b833eac3b7c42d6d414a09dc1095507e7d98e861933f4d3314f12f05393ab",edition:"9787524700302",page:146,heading:"（1）下肢的静脉",anchor:"②小隐静脉 small",paragraphHash:"a1fac4a83dd13808e0676d841ff47d4982ca6cdde09b0ba57b6b9f43479f8b70",pageNumberInferred:true),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:84",questionHash:"afc3680ac66a909058ad54fc3c85e2c2f872b8fc8aa5cf5210d5131f7c5ff933",edition:"9787524700302",page:120,heading:"2. 肺循环",anchor:"2. 肺循环 pulmonary",paragraphHash:"8473407b8d50530e56fa20ba9856643da9449027d6c31ac12452ed3cb5aa841f",pageNumberInferred:false),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:84",questionHash:"afc3680ac66a909058ad54fc3c85e2c2f872b8fc8aa5cf5210d5131f7c5ff933",edition:"9787524700302",page:119,heading:"2. 动脉",anchor:"2. 动脉 artery",paragraphHash:"26049d0e52f3a691b89a7ea5952187f4b835b27de611af5c0f707e129b989e87",pageNumberInferred:false),
IPadTextbookLink(questionID:"E1CB0010-0000-4000-8000-000000000011:1",questionHash:"ac7469577592293f1681dc1ae90bda48fc4cde700350a83a0d03b90ccfc43736",edition:"9787524700302",page:127,heading:"（六）心的传导系统",anchor:"1. 窦房结 sinoatrial",paragraphHash:"8144b29d635737993e2099ab6509220d33ad0c70a17194d1ba44ecc5a5d9b304",pageNumberInferred:false),]
let CardioRespTextbookLinksData: [IPadTextbookLink] = [
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:101",questionHash:"1134e950c88a4a4d2f809be30d3e6cc9db4e0c7d5ab8aef7b4eef3a4dce5d05d",edition:"9787524700302",page:127,heading:"（六）心的传导系统",anchor:"1. 窦房结 sinoatrial node",paragraphHash:"8144b29d635737993e2099ab6509220d33ad0c70a17194d1ba44ecc5a5d9b304"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:104",questionHash:"9c5bb8883c1f5d6a4755ad6b31d4c7afc3320b8e83a5b2b851b3fb4d5d002017",edition:"9787524700302",page:128,heading:"（七）心的血管",anchor:"（1）左冠状动脉 left coronary artery",paragraphHash:"649a459b010d4e0a83903b1440c9464b77858553b5f222fb7627584394b4d1e7"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:106",questionHash:"3370fcb3caf358e200d6b2f9b1903f6f3f2db52982d8967cf70d02bf509b38d4",edition:"9787524700302",page:97,heading:"（二）纵隔的分部和内容",anchor:"中纵隔内有心包、心",paragraphHash:"461704837117eb4c25429cbbef324d5e223d24689ab58a7d566baf8e0de61989"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:111",questionHash:"249a72ead7dff1a6d48987b45a02f547e4389548769c71cf2a0f1466e9b845ef",edition:"9787524700302",page:123,heading:"（四）心的各腔",anchor:"称为卵圆窝 fossa ovalis",paragraphHash:"b61fc8984132f889b3397c5aa23c20e29dc384ac15380d124154466f696cdb6e"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:113",questionHash:"ccca754ed6e524972e7445abae77d10255b5cebe297397fbf7ccc48be74850b1",edition:"9787524700302",page:121,heading:"（一）心的外形",anchor:"1. 心尖 cardiac apex",paragraphHash:"2a975d45e4d556a669c91e96d166354e5bfc7122b7765444732867a2278da07a",supportNote:"教材给出内侧1–2 cm，题目选项为1 cm；此处支持其侧别与肋间定位，不将范围改写为固定值。"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:116",questionHash:"7a4e67c42f13c0f48c0f279c4baa6b7af6a575eba400c4ac3ff2afe045fe7e96",edition:"9787524700302",page:122,heading:"5. 四条沟",anchor:"是心房与心室在心表面的分界线",paragraphHash:"64d8f8090c6a0c92c0a66860419c11fbfbc7fb25fc3ea7757349a5bdade5f173"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:136",questionHash:"8775b8ab510f0ca88a41678f3e6b40a0839f68c25e20da2653c80570296f4598",edition:"9787524700302",page:128,heading:"（七）心的血管",anchor:"心的静脉大部分都汇集于冠状窦",paragraphHash:"a3d7aa33442f4676233c2370266b2a83fd3e00880ae2b742032da30950809b87"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:137",questionHash:"6a22eb9599562317814ff308e68be5a9824ecc33ae9b27bfe3728de56b22a88f",edition:"9787524700302",page:128,heading:"（八）心包",anchor:"2. 浆膜心包 serous pericardium",paragraphHash:"dfdcc075e28263204cf210ce44fd0e1f98728c23c0832b2609100f6255510a6f"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:138",questionHash:"d9f45751e3ca7e0b56dfd654ae884f3ebc31361d7d5e5163d941d3bef35e5b4c",edition:"9787524700302",page:129,heading:"（一）肺循环的动脉",anchor:"肺动脉干 pulmonary trunk",paragraphHash:"7e3b5f67d86d7fabd9cd684e0649b4ebc73a09823142a673358eaf6f1a90c476"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:139",questionHash:"f6c9c167383fb34878857164c93a8d676617ee070e887a9d4e9f11bf335220ca",edition:"9787524700302",page:131,heading:"〔承第130页〕",anchor:"在主动脉弓的凸侧自右向左依次发出",paragraphHash:"01b4490872a8dcab2656b05ad0c6ed3c1ae2c3ec5779cefef478097598b46087"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:140",questionHash:"5a8aad20f8fac4a3de6983e78fcd454c97570183ee7965c6abf6fdf897ee679a",edition:"9787524700302",page:131,heading:"2. 头颈部的动脉",anchor:"颈动脉小球 carotid glomus",paragraphHash:"478e7b98fa77256d6dbeecb49b8088735de4df180868621a42ef5b17dbbc3517"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:146",questionHash:"6077b01dbcb6f37867c89d8b13dea5e6090cab9ebb97c0749deb37c52a5dc20c",edition:"9787524700302",page:123,heading:"（四）心的各腔",anchor:"右心房有3个入口和1个出口",paragraphHash:"8b9bae6d57a53f8ad20812424036cfe22b51cd9a50b5fd199e85bb5bbe4c075a"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:157",questionHash:"b683528bb4ada420aab4a317b055ec7513c92b75a4071f160d1a9dfd1856fc04",edition:"9787524700302",page:131,heading:"〔承第130页〕",anchor:"在主动脉弓的凸侧自右向左依次发出",paragraphHash:"01b4490872a8dcab2656b05ad0c6ed3c1ae2c3ec5779cefef478097598b46087"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:223",questionHash:"7b66884f6fa8f0934d61638271792d6ad8ebb76f1dceb564b5b21c1723fbe875",edition:"9787524700302",page:91,heading:"（3）杓状软骨",anchor:"（3）杓状软骨 arytenoid cartilage",paragraphHash:"23016ce0e79b9b2ae0f027ecf5a8ab8c1f8cd985b9906f8be8b5bb61307d4d58"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:225",questionHash:"cfaae2fcbfa8ef5ec1528164e5316fe6a271dbbbc16d469c106f845bb8c0a251",edition:"9787524700302",page:90,heading:"（二）喉的构造",anchor:"（2）环状软骨 cricoid cartilage",paragraphHash:"cc7a34e935f5534805bb6be039c0ea6d3f19819e7d6c620077922fde7c10e231"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:232",questionHash:"d331ed2007704497bb9c502922ae2f5fd767a645c36c733f3751076dd20823d0",edition:"9787524700302",page:90,heading:"（二）喉的构造",anchor:"（1）甲状软骨 thyroid cartilage",paragraphHash:"b96b9243cddf4f20e7eecc1d03110195f6c0360befc421c6ad316666791ae65e"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:235",questionHash:"56e11dc1efb2962921857ffdbad009ed0e5b8d2a5feced4f2ae52e99d5bf4393",edition:"9787524700302",page:92,heading:"（三）喉腔",anchor:"声门裂是喉腔中最狭窄的部位",paragraphHash:"45947bd6bf4347e5a47901ff8db13f9b04d4eb4d15bae903d6db37b9135eed8f"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:238",questionHash:"bfa4949a23495f8806f227866d39b98600e6c46606bc32e8200fd6074bfe4f9d",edition:"9787524700302",page:97,heading:"2. 胸膜的体表投影",anchor:"在锁骨中线上与第8肋相交",paragraphHash:"73b99fe474c5db3b37fcb470a992748f7fa8f070f5eeb0085792f067a404ec13"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:280",questionHash:"2fc31f38e5cc81910f4751d270ba15280ff5e44027b415ba30719dd8706004c2",edition:"9787524700302",page:96,heading:"（二）壁胸膜的分部",anchor:"壁胸膜依其所在部位可分为四部分",paragraphHash:"495c703189347e2261b68accdbfa032f53f9ecca7adb679a00abfa22a770f054"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:283",questionHash:"678541119791700ec5f64964cb152a0161ec1f9c95780e35f98b9f27c96ad0fc",edition:"9787524700302",page:90,heading:"（二）喉的构造",anchor:"1. 喉软骨",paragraphHash:"34996e472a5a89c82435409713ee983311e83cbfd78319c5e2f1d5475d733537"),]
let DigestiveTextbookLinksData: [IPadTextbookLink] = [
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:56",questionHash:"395a5c67dc6c9e2cb53f555757142214f48a569670590a8def24441032cb9998",edition:"9787524700302",page:82,heading:"（一）肝的形态",anchor:"横沟即肝门",paragraphHash:"3f2f2d094012b687edf3a5ec1009b84d19ef34e0b78f87806dabcc017122389c"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:192",questionHash:"d89420a8d02bcefbcd4a19714e96a2c068ec683a46e3b22c9937630a33743369",edition:"9787524700302",page:82,heading:"（一）肝的形态",anchor:"横沟即肝门",paragraphHash:"3f2f2d094012b687edf3a5ec1009b84d19ef34e0b78f87806dabcc017122389c"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:273",questionHash:"27d49f613d082feeb0d2cbac6ef33321ff10c7d37f7fbb804883ba5156cb4c7c",edition:"9787524700302",page:82,heading:"（一）肝的形态",anchor:"横沟即肝门",paragraphHash:"3f2f2d094012b687edf3a5ec1009b84d19ef34e0b78f87806dabcc017122389c"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:193",questionHash:"d1b8c377006c6ce2af70919b23e38e87934e12262bc76db1480782dfb1d1fbfc",edition:"9787524700302",page:82,heading:"（一）肝的形态",anchor:"后部为静脉韧带裂",paragraphHash:"3f2f2d094012b687edf3a5ec1009b84d19ef34e0b78f87806dabcc017122389c"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:219",questionHash:"e0002c632d64413f3b7a05c4b5ecc35d3cbcba011be5120a03126fc78591bdb8",edition:"9787524700302",page:82,heading:"（一）肝的形态",anchor:"右纵沟的前部为一浅窝",paragraphHash:"3f2f2d094012b687edf3a5ec1009b84d19ef34e0b78f87806dabcc017122389c"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:275",questionHash:"0dacb42a0d7a02a1a97c69b9114a76190fa6f60bb0ed2e95001896e6eff9759e",edition:"9787524700302",page:82,heading:"（一）肝的形态",anchor:"即左纵沟、右纵沟和横沟",paragraphHash:"3f2f2d094012b687edf3a5ec1009b84d19ef34e0b78f87806dabcc017122389c"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:61",questionHash:"ca2ca1a0448bc9e045b8426cdd623a5747ec360aadb09af6b2c7394a91a5b392",edition:"9787524700302",page:86,heading:"（一）网膜",anchor:"肝十二指肠韧带内有进出肝门的三个重要结构通过",paragraphHash:"41a7e3e1f9e8cd831d4a68e2cd70f27c5c828c2d4a7397692c618c83443e467b"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:194",questionHash:"d3c7c0feac06e9d449ab0de2099cde8f75a02b5c930820a4566f9c62adb2dfb7",edition:"9787524700302",page:76,heading:"（二）食管的分部和狭窄",anchor:"位于食管与左主支气管交叉处",paragraphHash:"228fd2f25df0126ca587fd22e4f029697fb2af33844997710f3b999c026aa7a2"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:199",questionHash:"48e2bbcca42f0188f6eb50e000050a62fa92c9fc9f015698f2a8c877a8a51da2",edition:"9787524700302",page:76,heading:"（二）食管的分部和狭窄",anchor:"距中切牙约15cm",paragraphHash:"5acb3d160ec88a7eec15d7db2b85e041ff0d584e1022b87be794fe601a95bed7"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:215",questionHash:"810cf9aea87266bf9f990c28d8db9a7fc7752206849b3383123534809291bf71",edition:"9787524700302",page:76,heading:"（二）食管的分部和狭窄",anchor:"距中切牙约40cm",paragraphHash:"9e6a4807cdaffd059fa1c5214e4c2754590776386945eaa15d58f11f735680b7"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:190",questionHash:"be069714c2818f14bc1c69f90cbd12abaec145b0c5b418c7a475c307d6a38f01",edition:"9787524700302",page:78,heading:"（一）十二指肠",anchor:"称为十二指肠球",paragraphHash:"d8e1aae001d6a2b5a04254c5b8953910f267afd66bbed6196c5e1bde3f5c79d8"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:203",questionHash:"f9bebc77d17ee6ee67aab8fa62c132c7052701d02533b402d20bc223f3b418a0",edition:"9787524700302",page:78,heading:"（一）十二指肠",anchor:"是腹部手术中确认空肠起始的重要标志",paragraphHash:"aeac8fa21f1189e895fdc289731463c193eb0a5e7787c7e5d4e76ad61595bfea"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:206",questionHash:"d6cd2016b8220d68cfb91dc15d46f70a7e677bebfb67f91e0d8445dd93b4f254",edition:"9787524700302",page:78,heading:"（一）十二指肠",anchor:"为胆总管与胰管的共同开口",paragraphHash:"7e000e2e7f94c95d85d918308c33dc078524b5ab2dcac801bf5fbb25e981615d"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:195",questionHash:"858f96f4d167a9d2ec56e5721198aa50a5a2b9a8d4facecbccc5b02a50c80533",edition:"9787524700302",page:80,heading:"（二）阑尾",anchor:"中、外1/3交界处",paragraphHash:"29731be6dad3e16025837ec372faa86e43b04e3238c3e1b40b483ab1c71b9135"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:197",questionHash:"804d32636ea64c046a4597fa67e4b9c37b20e4e9535ee980aba100cc6e7bc5e7",edition:"9787524700302",page:79,heading:"六、大肠",anchor:"而盲肠和结肠还具有3个特征性结构",paragraphHash:"d959e5fabcab848d48c1061cac31ce5cba7a523119517d93b58ccc4b7dcd9467"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:272",questionHash:"dfe8429d8dbe10ec92019daa1c12607ab0a2d5dc91e3607e500ef52b75cf7597",edition:"9787524700302",page:80,heading:"（一）盲肠",anchor:"回肠末端向盲肠的开口",paragraphHash:"9f543a3cc2e4733d52b6a504f8f2064b925db4fd6f0cbc1be817290054c929a2"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:278",questionHash:"bdd8f46004b7a0bcb6616afe3adcce333b4657eb276fead235f4d81c5776151c",edition:"9787524700302",page:79,heading:"六、大肠",anchor:"可分为盲肠、阑尾、结肠、直肠和肛管五部分",paragraphHash:"5a8fbb85cad54e4fd0e711b8b92b708cd1c36d73386cf1bbe645f46973e6b0ea"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:62",questionHash:"7db5a5ca8ac6a0d93c6f34f3951866c971c24033ee5fbe56d95cbcd717e7bc75",edition:"9787524700302",page:74,heading:"（三）大唾液腺",anchor:"即腮腺、下颌下腺和舌下腺",paragraphHash:"be375942a2b5585d8971c535eea7635c6789b88ef09df133ed3fac3f9dac93b8"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:58",questionHash:"9bda05cb6e4ef0caf15e4bed664620fed277e36cd9e2df29503c8df44e77e935",edition:"9787524700302",page:77,heading:"2. 胃的分部",anchor:"胃可分为四部分",paragraphHash:"e54b86d1bdd45a4b9503478342b57922462f0943d265244b175367c0275f3465"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:211",questionHash:"0bc110fc8b64e27f7b698142248c8588e0ab63bf85887b611432525ef4e1947b",edition:"9787524700302",page:77,heading:"2. 胃的分部",anchor:"胃可分为四部分",paragraphHash:"e54b86d1bdd45a4b9503478342b57922462f0943d265244b175367c0275f3465"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:274",questionHash:"7aaf3888f1643056943fdc342c5957e1143e1e101a7b1d31a42c2e995693badd",edition:"9787524700302",page:77,heading:"2. 胃的分部",anchor:"胃可分为四部分",paragraphHash:"e54b86d1bdd45a4b9503478342b57922462f0943d265244b175367c0275f3465"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:204",questionHash:"414b8b123b484e69df115fda834ecc54210e848b066a51005154590c098f5fef",edition:"9787524700302",page:72,heading:"咽峡 isthmus of fauces",anchor:"左右腭舌弓和舌根共同围成",paragraphHash:"72fbc769ed6f58be52165df2e9dbf486e3ef68202316013841f32b1415c1dfe2"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:277",questionHash:"9e1aa9a3e1b9cb0a66af8782a2e8b16b7a2178342847fb17d71aeb822662b429",edition:"9787524700302",page:72,heading:"咽峡 isthmus of fauces",anchor:"左右腭舌弓和舌根共同围成",paragraphHash:"72fbc769ed6f58be52165df2e9dbf486e3ef68202316013841f32b1415c1dfe2"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:209",questionHash:"2f460fbc9fc3594038e5b1998c52d3538f7a985eae8ff961e760b32ff1731bd6",edition:"9787524700302",page:83,heading:"2. 肝的体表投影",anchor:"至右锁骨中线处平第5肋",paragraphHash:"bc0576ef0536818873fd2410a4c5eaa566ff9dc314ffc57b84648db99ead13c3"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:260",questionHash:"0a211dc8bfb3ac0b7988d669725fd5a4ddce1d5f3f1ef02b08991704bec242e1",edition:"9787524700302",page:87,heading:"腹膜陷凹",anchor:"和女性的直肠子宫陷凹是腹膜腔的最低部位",paragraphHash:"efb6be0d72b34fdde5d48a778d81052684cbfc58e9ec34306d314065797cd53f"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:112",questionHash:"e975c3e58ecca247e2f071f53cd679bc133ec206e25f3a066d366469c709a3ec",edition:"9787524700302",page:148,heading:"（4）肝门静脉系",anchor:"收集腹腔不成对脏器（肝除外）",paragraphHash:"46936f36642912f0a1c9584371ec5ba3e38543cfd19e7968ad051ddb7854c76f",pageNumberInferred:true),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:121",questionHash:"7a4b7de74076ecb2471be7dd863c90dc75fd138b2574a10850ed257bd01cbd4d",edition:"9787524700302",page:148,heading:"1）肝门静脉 hepatic portal vein",anchor:"由肠系膜上静脉和脾静脉在胰头后方汇合而成",paragraphHash:"796b94894dceefe4a7be8af3ce8ecac26902ec85bc7d2edb586ac24b5eb90d9f",pageNumberInferred:true),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:115",questionHash:"c8f7e3b3c4762be0cede19223ebba0d59b36558ca6de9a97c080d51836b97a00",edition:"9787524700302",page:137,heading:"③回结肠动脉",anchor:"其中至阑尾的分支称为阑尾动脉",paragraphHash:"6eacd671be7fe04f18b3616cb73df6c7eb77818c3b92e25b7874ec85c318ff0e"),]
let ExpandedTextbookLinksData: [IPadTextbookLink] = [
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:240",questionHash:"104a7249ed674d1f27f8f91c6ef186ba8bffe4b8482bad4692e9e6e90d2ca85c",edition:"9787524700302",page:102,heading:"二、膀胱的位置",anchor:"膀胱空虚时，膀胱尖不超过",paragraphHash:"42caba8d703fc3cf401cc61f36fa961071dcff7411e3d6dadff9bc5a7139beef"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:243",questionHash:"a8e759f07562b88298cf5ad8c55f49d9b18504898937ba31476da015083a1237",edition:"9787524700302",page:100,heading:"四、肾的被膜",anchor:"肾的表面包有三层被膜",paragraphHash:"a3f6844a2762b80278a2ff2931ff85d5745d890632ada4c494dd5cc7786051a6"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:244",questionHash:"ac7bb2508da2456205e51e91911daa422e7a1b52d246625f44aee134d98ae7ec",edition:"9787524700302",page:102,heading:"二、输尿管的分部和狭窄",anchor:"输尿管全长有三个生理性狭窄",paragraphHash:"e6d1ff17d1151ef04fe100d048bb013299ef9f1f7ba1065dc1eaeba9b2b9f6f8"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:245",questionHash:"da67a82e8a86e4004e9742dfb66e07e5235cc66db0d1e6b4e5a5acaec45c71af",edition:"9787524700302",page:103,heading:"三、膀胱壁的构造",anchor:"两个输尿管口和尿道内口之间",paragraphHash:"c0bfc8befd0f4b568df751cc14d4a41e7e8db650e43ea589a05e2c049827af2c"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:246",questionHash:"02513992425dc02773299ef64fc2196d5a5e2811cc75e0015f4a0824bd4b414a",edition:"9787524700302",page:101,heading:"一、输尿管的位置",anchor:"左输尿管越过左髂总动脉末端",paragraphHash:"863cf152d37f1243f52890b88b1860860ba44858f5f66c2911484263e452d3ee"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:251",questionHash:"ced3384406bb6b7ae8b8b0b91a6ac842e37bb16d598db85e3fa41f77e7f89791",edition:"9787524700302",page:110,heading:"（三）子宫",anchor:"子宫颈与子宫体连接处",paragraphHash:"938b29c32a34de66c8eaf70198dd986a31121b43044782e5d817d58d6179a0f8"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:252",questionHash:"d20d145a84a716436732f6d247fa1dc83e1e92f9d80bfd95e2a6ecaeeac7f753",edition:"9787524700302",page:110,heading:"（二）输卵管",anchor:"3. 壶腹部 ampulla",paragraphHash:"7ba9689eb1b66e7aef78e408951f988b09a6a4bb313fd4bff7dc6fd9341dd614"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:254",questionHash:"95c2a31b248327aa62c8b52fc9c5622ac14c461ed3ab81e44c1327558c127b8f",edition:"9787524700302",page:112,heading:"4. 子宫的固定装置",anchor:"（3）子宫主韧带",paragraphHash:"891481b01c47aec66e5849c16c06cf4e2c4ea2392ec71fbf84c465881e0a912f"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:255",questionHash:"40ef1e0fcbc6541f49a8343504aa9175911ceb8efa2ade16325c5f807eff5fd3",edition:"9787524700302",page:104,heading:"一、生殖系统的组成",anchor:"男性的生殖腺为睾丸",paragraphHash:"04aedecbb19d4deef16d198dd1fe23519227a1d627c534380f2fbd6bcfbad50a"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:257",questionHash:"93904c4731ae4f486eb19edf9a53ad71e7bd64fea3c0c19ce104ad10962b52e6",edition:"9787524700302",page:112,heading:"3. 子宫的位置",anchor:"子宫的后方与直肠相邻",paragraphHash:"421e19613bef16ecb2179532399c339e3ad725a75c2ee473e248db04eb619dc1"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:258",questionHash:"69b7165bf682b4ce20bdbe2409a910f35646f61a705569c99f8103c9e9c5da5d",edition:"9787524700302",page:104,heading:"一、生殖系统的组成",anchor:"男性的生殖腺为睾丸",paragraphHash:"04aedecbb19d4deef16d198dd1fe23519227a1d627c534380f2fbd6bcfbad50a"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:259",questionHash:"a20703375e13288fc06c8f00049b46371ff3dcbc57d0654a36377df026244ffc",edition:"9787524700302",page:112,heading:"4. 子宫的固定装置",anchor:"（2）子宫圆韧带",paragraphHash:"ff548779f8c26630f46ce6ec71914fa3e96f9ac443cee9562bce44fdeb428d43"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:262",questionHash:"613d772d496bfaf6f547740a8696ca79f9ead780d0e736563bf8459f14d9d232",edition:"9787524700302",page:106,heading:"2. 射精管",anchor:"2. 射精管 ejaculatory duct",paragraphHash:"ce3df162555787dcc94bc01eeeb0ef61f4d1c0b1616ac88d9decabeb76a3fea0"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:266",questionHash:"cc496e8f83fcc1e8d0b3e4d3a1a5f8b0ad11d143f4e8b325992b5989ebb9d973",edition:"9787524700302",page:110,heading:"（二）输卵管",anchor:"2. 峡部 isthmus",paragraphHash:"25df5d00f43b81c2784374ea40b51d87e18ac89458b521fa1735b2d2589f12ee"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:268",questionHash:"17bcc02c965807e3a0c6819216ba8443573194a4986adb938b0b38c1c0bfaad4",edition:"9787524700302",page:112,heading:"3. 子宫的位置",anchor:"成年人子宫呈前倾前屈位",paragraphHash:"421e19613bef16ecb2179532399c339e3ad725a75c2ee473e248db04eb619dc1"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:269",questionHash:"36867fea785150da0258b6deca25e79d4549f3afb9d6b819e4fc59317f2c6e14",edition:"9787524700302",page:104,heading:"一、生殖系统的组成",anchor:"男性的生殖腺为睾丸",paragraphHash:"04aedecbb19d4deef16d198dd1fe23519227a1d627c534380f2fbd6bcfbad50a"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:286",questionHash:"6fbb63fa88fe90cb9a79f6b8cd43bd115294697792e52da11da6109a717e725d",edition:"9787524700302",page:106,heading:"精索 spermatic cord",anchor:"精索 spermatic cord",paragraphHash:"a5359af7396d27610b57469bbc6afe75950eb0f72e432abddfa5d95369207b1c"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:77",questionHash:"c24ddbb6d2d5ecba015114f071a97d4375f63cc0f11c640d0fb2d988cd80627e",edition:"9787524700302",page:1,heading:"绪论",anchor:"其结构和功能的基本单位是细胞",paragraphHash:"6a3be21dac465cad14dded58c5e0b62555bbc3bea71e6053aefd3968fab9ee6d"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:79",questionHash:"ccf2ddee917286135669fe9b5bec8d1bd213e54e04aa1a2f4b0e4600585f5e46",edition:"9787524700302",page:10,heading:"第1颈椎又称寰椎",anchor:"没有椎体、棘突和关节突",paragraphHash:"fa7883360eb822ef629d62ed29ad90d6ae06e9914ec1bd632c3599dda8fc0426",pageNumberInferred:true),
IPadTextbookLink(questionID:"3CA2E291-3F60-47B7-9BBF-CA5A47830C66:1",questionHash:"f8585e99dd86afc156afaf58f7e58b705999331e55586aff8dbd83d39327bb80",edition:"9787524700302",page:34,heading:"（2）膝关节 knee joint",anchor:"如果前交叉韧带损伤，胫骨可被动前移",paragraphHash:"d890570f754d39bcf4d0ad82270210e0688281e7d6baea969d9bdf48d6a1547f"),
IPadTextbookLink(questionID:"3CA2E291-3F60-47B7-9BBF-CA5A47830C66:2",questionHash:"841d66cde01db105c15832b0e291e9f84e1059534b1c4a5bd207ab88330960f9",edition:"9787524700302",page:43,heading:"3）前锯肌 serratus anterior",anchor:"前锯肌瘫痪时，肩胛骨内侧缘与下角翘起",paragraphHash:"e2d98235831023e81b36d6831cc0f498a4b119013c20f96df0a84b8fe1652470"),]
let MultiAnchorTextbookLinksData: [IPadTextbookLink] = [
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:55",questionHash:"975a8053781ed1438b9870786cb0fbca755b341a62eca5dc5859765a977e6106",edition:"9787524700302",page:78,heading:"（一）十二指肠",anchor:"按走向可分为上部、降部、水平部和升部四部分",paragraphHash:"56ee6693002ee2a99d3ae4121418706b29feef2f5fb31de98b4673aefd007c4b"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:64",questionHash:"cb7de9cca70ef8f7b036bd3684ff821fd5f23115082c751db253f0f84185dbe5",edition:"9787524700302",page:86,heading:"三、腹膜形成的结构",anchor:"如网膜、系膜、韧带和陷凹等",paragraphHash:"d7fea60c0885ec2797c1b45aae3c1be56fb59968d5605ee03c817d1509a57449"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:75",questionHash:"cfe940ae3f87790ec228240db9a89fbe68b312c75cbf977b0277d96b610b7b22",edition:"9787524700302",page:75,heading:"（二）咽的分部和结构",anchor:"可分为鼻咽、口咽和喉咽三部分",paragraphHash:"a3b1dca4628f76b3064ada32d1193740cf1234d732b2ef512be443de1bfc728a"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:201",questionHash:"9cfe1fdaf77af85d87398b513438f5a4eec6096308aecabdf59f426b6bf87f65",edition:"9787524700302",page:75,heading:"（一）咽的形态和位置",anchor:"上起自颅底，下至第6颈椎体下缘高度移行为食管",paragraphHash:"b6ec5295365093357b797dae792b5fa4ad47148ae6b46f81e28420bb53c12306"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:218",questionHash:"7aa48c2d01362343d3d64f392fc41830d1daff21f78589e353f4ed291aabba58",edition:"9787524700302",page:79,heading:"六、大肠",anchor:"而盲肠和结肠还具有3个特征性结构",paragraphHash:"d959e5fabcab848d48c1061cac31ce5cba7a523119517d93b58ccc4b7dcd9467"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:270",questionHash:"fd66540250384487758d8b7a92feeb8fe3a163d3a25fb45abf4824065dc79f5c",edition:"9787524700302",page:79,heading:"六、大肠",anchor:"而盲肠和结肠还具有3个特征性结构",paragraphHash:"d959e5fabcab848d48c1061cac31ce5cba7a523119517d93b58ccc4b7dcd9467"),
IPadTextbookLink(questionID:"3CA2E291-3F60-47B7-9BBF-CA5A47830C66:3",questionHash:"66f5c2035e9cd38b30bb110b25625dfe7b4b67a7f4ca43044f3fc58fbcfaf4e2",edition:"9787524700302",page:80,heading:"（二）阑尾",anchor:"3条结肠带最后都汇集于阑尾根部",paragraphHash:"29731be6dad3e16025837ec372faa86e43b04e3238c3e1b40b483ab1c71b9135"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:67",questionHash:"025e381c9d9848c89579d82ae7ab1c1e9e153a029241fff05277e1d8943793a2",edition:"9787524700302",page:24,heading:"1. 关节的基本结构",anchor:"关节面上覆盖一层关节软骨",paragraphHash:"7c9fca2dcf38917abb922f01d710f79daa5f46e8ed047f4d4efbe741843f776e",pageNumberInferred:true),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:67",questionHash:"025e381c9d9848c89579d82ae7ab1c1e9e153a029241fff05277e1d8943793a2",edition:"9787524700302",page:24,heading:"（2）关节囊 articular capsule",anchor:"为纤维膜 fibrous membrane",paragraphHash:"0aae10bc9d4eab95bfcc081213ebb565aca00836757607e4b5d60e9c3c550be2",pageNumberInferred:true),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:67",questionHash:"025e381c9d9848c89579d82ae7ab1c1e9e153a029241fff05277e1d8943793a2",edition:"9787524700302",page:25,heading:"2）内层",anchor:"为滑膜 synovial membrane",paragraphHash:"229e10187df67d398214333b30fed775a239a47c0fe8766d74cc2cfe94c86db2"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:67",questionHash:"025e381c9d9848c89579d82ae7ab1c1e9e153a029241fff05277e1d8943793a2",edition:"9787524700302",page:25,heading:"（3）关节腔 articular cavity",anchor:"关节腔内呈负压",paragraphHash:"1e683d45451bef6e6721eebdbdb5b6dd0da8e94f88dd5222299d4ad9eebe82dd"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:69",questionHash:"f3fb13b1015ed13a9069b20a108b7f5a8b630d19131c656d0e4d98bcae4c4b7f",edition:"9787524700302",page:29,heading:"（1）肩关节 shoulder joint",anchor:"由肱骨的肱骨头和肩胛骨的关节盂构成",paragraphHash:"60c8ff8a35649973377a93854102bf530150b4c058a11a60d9cd6187f382a088"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:69",questionHash:"f3fb13b1015ed13a9069b20a108b7f5a8b630d19131c656d0e4d98bcae4c4b7f",edition:"9787524700302",page:29,heading:"（1）肩关节 shoulder joint",anchor:"以前下方",paragraphHash:"fba93b2fe2935b4356c5512afc4b2a38e537b0852b172c9470b7dde52567b179"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:69",questionHash:"f3fb13b1015ed13a9069b20a108b7f5a8b630d19131c656d0e4d98bcae4c4b7f",edition:"9787524700302",page:29,heading:"（1）肩关节 shoulder joint",anchor:"肩关节为人体运动最灵活的关节",paragraphHash:"113fd3fa4e7a89410faf121bb4a49d67d42888377643ff6235166e78d2ac779b"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:78",questionHash:"64d5ccb2a22ac4b8cbd701a672ff6e50208cfc562f6d54b67fea6eb82e5bacc1",edition:"9787524700302",page:52,heading:"2）股四头肌 quadriceps femoris",anchor:"作用：伸膝关节",paragraphHash:"2231e064c552be1f294a191547adad04b9a9c756d3b00165e6a4ca34e965d0cb"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:78",questionHash:"64d5ccb2a22ac4b8cbd701a672ff6e50208cfc562f6d54b67fea6eb82e5bacc1",edition:"9787524700302",page:53,heading:"1）胫骨前肌 tibialis anterior",anchor:"作用：伸踝关节（背屈）",paragraphHash:"57dc20c223f5c30163648cf61fed11e090af1ac71e9faab940359da3674b8606"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:73",questionHash:"cb22fca8f7615f6583714eefc88bac907d5188a6d7a56f1558b1a5a52623ccba",edition:"9787524700302",page:76,heading:"（二）食管的分部和狭窄",anchor:"距中切牙约15cm",paragraphHash:"5acb3d160ec88a7eec15d7db2b85e041ff0d584e1022b87be794fe601a95bed7"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:73",questionHash:"cb22fca8f7615f6583714eefc88bac907d5188a6d7a56f1558b1a5a52623ccba",edition:"9787524700302",page:76,heading:"（二）食管的分部和狭窄",anchor:"位于食管与左主支气管交叉处",paragraphHash:"228fd2f25df0126ca587fd22e4f029697fb2af33844997710f3b999c026aa7a2"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:73",questionHash:"cb22fca8f7615f6583714eefc88bac907d5188a6d7a56f1558b1a5a52623ccba",edition:"9787524700302",page:76,heading:"（二）食管的分部和狭窄",anchor:"位于食管穿过膈肌的食管裂孔处",paragraphHash:"9e6a4807cdaffd059fa1c5214e4c2754590776386945eaa15d58f11f735680b7"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:210",questionHash:"3799e75254dc6bd999b96485b4db0ee91db8110045f390038c696fa638414303",edition:"9787524700302",page:76,heading:"（二）食管的分部和狭窄",anchor:"距中切牙约15cm",paragraphHash:"5acb3d160ec88a7eec15d7db2b85e041ff0d584e1022b87be794fe601a95bed7"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:210",questionHash:"3799e75254dc6bd999b96485b4db0ee91db8110045f390038c696fa638414303",edition:"9787524700302",page:76,heading:"（二）食管的分部和狭窄",anchor:"位于食管与左主支气管交叉处",paragraphHash:"228fd2f25df0126ca587fd22e4f029697fb2af33844997710f3b999c026aa7a2"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:210",questionHash:"3799e75254dc6bd999b96485b4db0ee91db8110045f390038c696fa638414303",edition:"9787524700302",page:76,heading:"（二）食管的分部和狭窄",anchor:"位于食管穿过膈肌的食管裂孔处",paragraphHash:"9e6a4807cdaffd059fa1c5214e4c2754590776386945eaa15d58f11f735680b7"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:196",questionHash:"77523ae70cda05d8fd968e7393de9208021de33dc0406053300a93cbc65c2dc9",edition:"9787524700302",page:79,heading:"六、大肠",anchor:"而盲肠和结肠还具有3个特征性结构",paragraphHash:"d959e5fabcab848d48c1061cac31ce5cba7a523119517d93b58ccc4b7dcd9467"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:196",questionHash:"77523ae70cda05d8fd968e7393de9208021de33dc0406053300a93cbc65c2dc9",edition:"9787524700302",page:78,heading:"五、小肠",anchor:"上起自胃的幽门，下接盲肠",paragraphHash:"c5af4c69a3538a09a1ae838bd242ebfb0fc1319015695507260e3c7bcbf5ad40"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:196",questionHash:"77523ae70cda05d8fd968e7393de9208021de33dc0406053300a93cbc65c2dc9",edition:"9787524700302",page:85,heading:"二、腹膜与腹盆腔脏器的关系",anchor:"如胃、十二指肠上部、空肠、回肠",paragraphHash:"2485c79bfbb19a2808e46427439b15c1a6b5ca2343e37b8e55948889341ca83b"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:196",questionHash:"77523ae70cda05d8fd968e7393de9208021de33dc0406053300a93cbc65c2dc9",edition:"9787524700302",page:70,heading:"三、消化管的一般结构",anchor:"依次为：黏膜、黏膜下层、肌层和外膜",paragraphHash:"704b6be6f08f7818568296a87f5776137ab3a3b4040a54b49e670ed21dc85640"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:212",questionHash:"fec4be94ba5cf444455d6e6d6acd3aa82ffdb9affaf446de76055a234959a837",edition:"9787524700302",page:75,heading:"（二）咽的分部和结构",anchor:"可分为鼻咽、口咽和喉咽三部分",paragraphHash:"a3b1dca4628f76b3064ada32d1193740cf1234d732b2ef512be443de1bfc728a"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:212",questionHash:"fec4be94ba5cf444455d6e6d6acd3aa82ffdb9affaf446de76055a234959a837",edition:"9787524700302",page:75,heading:"（一）咽的形态和位置",anchor:"上起自颅底，下至第6颈椎体下缘高度移行为食管",paragraphHash:"b6ec5295365093357b797dae792b5fa4ad47148ae6b46f81e28420bb53c12306"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:212",questionHash:"fec4be94ba5cf444455d6e6d6acd3aa82ffdb9affaf446de76055a234959a837",edition:"9787524700302",page:75,heading:"（二）咽的分部和结构",anchor:"腭舌弓与腭咽弓之间有一凹窝",paragraphHash:"b1d55c15a1bcc3c22f314917a94412e5c56a2cab68847c2fbabd3ed5c1f221c7"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:212",questionHash:"fec4be94ba5cf444455d6e6d6acd3aa82ffdb9affaf446de76055a234959a837",edition:"9787524700302",page:75,heading:"（二）咽的分部和结构",anchor:"在其两侧壁上，下鼻甲后方约1cm处有咽鼓管咽口",paragraphHash:"b5a6f96f70b4e731faf73ebdbc4c8ea63574c88083fc86da567c6a221fe6271d"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:71",questionHash:"4327d71d2d213c69267d5080991cf90ce0e0c6eb742a33cf3d50bed77b4cb343",edition:"9787524700302",page:84,heading:"二、胰",anchor:"胰由外分泌部和内分泌部组成",paragraphHash:"b99f774510b3032adc8cf79cf91c47dc97e2bfa33efef1b01bce39e8986179f2"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:71",questionHash:"4327d71d2d213c69267d5080991cf90ce0e0c6eb742a33cf3d50bed77b4cb343",edition:"9787524700302",page:84,heading:"（一）胰的形态和分部",anchor:"可分为头、颈、体和尾四部分",paragraphHash:"85cd059f060240f73d46e1900009fbf58ca60d4f94c99e3b1b2acfa71b9eedce"),
IPadTextbookLink(questionID:"E1CB0001-0000-4000-8000-000000000001:71",questionHash:"4327d71d2d213c69267d5080991cf90ce0e0c6eb742a33cf3d50bed77b4cb343",edition:"9787524700302",page:84,heading:"（二）胰的位置",anchor:"在第1～2腰椎体水平横贴于腹后壁，为腹膜外位器官",paragraphHash:"5d3a4a6d3c24e6d5ba4e8f7978c101f3ef83303eacb6a809d5a48826d2c8de47"),]
let iPadAllTextbookLinks: [IPadTextbookLink] = Batch28TextbookLinksData + Batch29TextbookLinksData + Batch30TextbookLinksData + CardioRespTextbookLinksData + DigestiveTextbookLinksData + ExpandedTextbookLinksData + MultiAnchorTextbookLinksData