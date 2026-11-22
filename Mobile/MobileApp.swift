import AuthenticationServices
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
    var body: some View {
        Group {
            if let store, token != nil, ready, !account.isEmpty, endpoint == origin {
                TabView {
                    NavigationStack { List(books,id:\.self) { book in NavigationLink(book) { MobilePractice(store:store,book:book) } }.navigationTitle("题库") }.tabItem { Label("题库",systemImage:"books.vertical") }
                    NavigationStack { DocumentLibraryView().navigationTitle("私人云空间") }.tabItem { Label("私人云空间",systemImage:"icloud") }
                    NavigationStack { Form {
                        LabeledContent("用户 ID",value:account)
                        AccountMethodsView()
                        Text(syncMessage)
                        Button("退出登录",role:.destructive) { Task { await logout() } }
                    }.navigationTitle("账号") }.tabItem { Label("账号",systemImage:"person") }
                }
            } else if !account.isEmpty && !ready { ProgressView("正在打开学习空间") }
            else { NavigationStack { Form {
                Section("邮箱登录") {
                    TextField("邮箱",text:$email).textContentType(.emailAddress).textInputAutocapitalization(.never)
                    Picker("验证方式",selection:$useCode) { Text("密码").tag(false); Text("验证码").tag(true) }.pickerStyle(.segmented)
                    if useCode {
                        TextField("六位验证码",text:$code).keyboardType(.numberPad).textContentType(.oneTimeCode)
                        Button("发送验证码") { Task { await login("email/code/request") } }
                    } else { SecureField("密码",text:$password).textContentType(.password) }
                    Button(useCode ? "验证并登录" : "登录") { Task { await login(useCode ? "email/code" : "email/password") } }
                }
                AppleAccountView()
                if !status.isEmpty { Text(status) }
            }.disabled(busy).navigationTitle("MedCore") } }
        }.modifier(AppleAuthorizationMonitor()).onReceive(NotificationCenter.default.publisher(for: Notification.Name("MedCore.syncProtocolChanged"))) { _ in sessionGeneration += 1 }.task(id: account+"|"+endpoint+String(sessionGeneration)) { await connect() }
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

struct MobilePractice: View {
    let store: Store, book: String
    @State private var rows: [Question] = []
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
                    Button("提交答案") { Task { await submit(q) } }.disabled(choices.isEmpty || graded || busy || q.needsAnswerKey)
                } else {
                    TextField("我的作答", text:$response, axis:.vertical).disabled(graded || busy)
                    if !response.isEmpty {
                        Text(q.answerText ?? q.explanation)
                        Button("自评正确") { Task { await submit(q, review:true) } }
                            .disabled(graded || busy)
                        Button("自评错误") { Task { await submit(q, review:false) } }
                            .disabled(graded || busy)
                    }
                }
                if !feedback.isEmpty { Text(feedback) }
                if graded { Text(q.explanation) }
                Button("下一题") { Task {
                    busy = true
                    defer { busy = false }
                    do {
                        if index+1 >= rows.count { rows += try await store.page(textbook:book,after:q.localID) }
                        guard index+1 < rows.count else { feedback = "已到最后一题"; return }
                        index += 1; choices = []; response = ""; feedback = ""; graded = false; started = Date()
                    } catch { feedback = "题目读取失败，请重试。" }
                } }.disabled(busy)
            } else { Text(feedback.isEmpty ? "当前教材暂无题目" : feedback) }
        }.navigationTitle(book).task { do { rows = try await store.page(textbook:book) } catch { feedback = "题目读取失败" } }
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
