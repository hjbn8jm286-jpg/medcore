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
    @State private var selectedBook: String?
    @State private var importing = false
    @State private var importNote = ""
    var body: some View {
        Group {
            if let store, token != nil, ready, !account.isEmpty, endpoint == origin {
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
            } else if !account.isEmpty && !ready { ProgressView("正在打开学习空间") }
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
