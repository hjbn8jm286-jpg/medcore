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
        ProcessInfo.processInfo.arguments.contains("-uiPreview")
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
            let titles = try await local.textbooks()
            try Task.checkCancellation()
            store = local; token = secret; books = titles; ready = true
            if UserDefaults.standard.string(forKey:"mobile.device") == nil { UserDefaults.standard.set(UUID().uuidString,forKey:"mobile.device") }
            let device = UserDefaults.standard.string(forKey:"mobile.device")!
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
        } catch { if !Task.isCancelled { status = "无法打开账号学习空间。"; ready = true } }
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

    @State private var section: IPadSection? = .bank
    @State private var book: String?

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
        .task { if books.isEmpty { books = (try? await store.textbooks()) ?? [] } }
    }
}

struct IPadReaderBody: View {
    let store: Store
    let book: String
    @State private var rows: [Question] = []
    @State private var loaded = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if !loaded {
                    ProgressView()
                } else if rows.isEmpty {
                    Text("该教材暂无可显示内容。").foregroundStyle(.secondary)
                } else {
                    Text(book).font(.largeTitle.bold())
                    Text("按章节组织的题目与考点原文。完整教材正文阅读将在后续版本接入。")
                        .font(.callout).foregroundStyle(.secondary)
                    ForEach(Array(rows.enumerated()), id: \.offset) { _, q in
                        VStack(alignment: .leading, spacing: 6) {
                            if !q.chapter.isEmpty {
                                Text(q.chapter).font(.caption).foregroundStyle(.secondary)
                            }
                            Text(q.prompt)
                            if !q.explanation.isEmpty {
                                Text(q.explanation).font(.callout).foregroundStyle(.secondary)
                            }
                        }
                        .padding(.bottom, 10)
                    }
                }
            }
            .frame(maxWidth: 760, alignment: .leading)
            .frame(maxWidth: .infinity)
            .padding(28)
        }
        .task(id: book) {
            rows = (try? await store.browse(textbook: book)) ?? []
            loaded = true
        }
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
        guard let pf = profile else { return }
        Task {
            try? await RubricReview.keys.write(Data(key.utf8), name: pf.credential)
            await MainActor.run { saved = true }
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






