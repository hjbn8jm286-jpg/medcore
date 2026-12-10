import SwiftUI
import MedCoreCore

private let reviewLabels = ["pending":"待人工审核","published":"已发布","rejected":"未通过审核","changes_requested":"待补充"]

private func reviewRequest(_ path: String, endpoint: String, user: String, origin: String) async throws -> URLRequest {
    guard !user.isEmpty, origin == endpoint, let url = URL(string: endpoint), HTTPSyncTransport.accepts(endpoint: url),
          let token = try await KeychainStore().read("sync-token:" + user) else { throw ExchangeError.invalid("请先登录投稿服务器。") }
    var request = URLRequest(url: url.appendingPathComponent(path))
    request.setValue("Bearer " + String(decoding: token, as: UTF8.self), forHTTPHeaderField: "Authorization")
    return request
}

@MainActor private func reviewCapability(endpoint: String, user: String, origin: String) async -> Bool {
    do {
        let request = try await reviewRequest("v1/contributions/ai-review-capability", endpoint: endpoint, user: user, origin: origin)
        return try await NetworkClient().decode(ContributionAIReview.Capability.self, request: request).enabled
    } catch { return false }
}

struct CommunitySubmission: View {
    let kind: String
    var saveDraft: ((String) async throws -> Void)?
    let payload: () async throws -> Data
    init(kind: String, source: String = "", saveDraft: ((String) async throws -> Void)? = nil, payload: @escaping () async throws -> Data) {
        self.kind = kind
        self.payload = payload
        self.saveDraft = saveDraft
        _source = State(initialValue: source)
    }
    @AppStorage("sync.endpoint") private var endpoint = MedCoreRuntimeProfile.defaultEndpoint
    @AppStorage("account.apple.userID") private var user = ""
    @AppStorage("account.apple.origin") private var origin = ""
    @State private var source = ""
    @State private var consent = false
    @State private var sending = false
    @State private var preview: ExchangeQuestion?
    @State private var aiAvailable = false
    @State private var aiConsent = false
    @State private var chapter = ""
    @State private var edition = ""
    @State private var explanation = ""
    @State private var saved = false
    @State private var status = ""

    var body: some View {
        DisclosureGroup("向公共库投稿") {
            VStack(alignment: .leading) {
                TextField("来源与授权说明", text: $source)
                Toggle("我有权公开共享本条内容", isOn: $consent)
                if let saveDraft {
                    Button(saved ? "草稿已保存" : "保存本地草稿") {
                        sending = true
                        Task {
                            defer { sending = false }
                            do { try await saveDraft(source); saved = true }
                            catch { status = error.localizedDescription }
                        }
                    }.disabled(saved || sending || !consent || source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                Button(kind == "question" ? "预览投稿" : "提交人工审核") {
                    Task {
                        if kind == "question" {
                            do {
                                let item = try JSONDecoder().decode(ExchangeQuestion.self, from: await payload())
                                try item.validate()
                                chapter = item.chapter ?? ""
                                edition = item.catalogEditionID ?? ""
                                explanation = item.explanation
                                status = ""
                                preview = item
                            } catch { status = error.localizedDescription }
                        } else { await submit() }
                    }
                }
                    .disabled(sending || !consent || source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                if !status.isEmpty { Text(verbatim: status).font(.caption).textSelection(.enabled) }
            }
        }
        .onChange(of: [user, origin, endpoint]) { preview = nil; consent = false; aiConsent = false; aiAvailable = false; status = "" }
        .sheet(isPresented: Binding(get: { preview != nil }, set: { if !$0 { preview = nil; aiConsent = false; aiAvailable = false } })) {
            if let item = preview {
                let matchingEditions = QuestionEditionContext.editions.filter { $0.subject == item.textbook }
                let selectedEdition = matchingEditions.first { $0.editionID == edition }
                let hasExactContext = selectedEdition?.chapters.contains(where: { $0.title == chapter }) == true
                VStack(alignment: .leading, spacing: 12) {
                    Text("确认公开投稿内容").font(.title2.bold())
                    ScrollView {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(verbatim: [item.textbook, item.kind].compactMap { $0 }.joined(separator: " · "))
                            if !matchingEditions.isEmpty {
                                Picker("教材版次", selection: $edition) {
                                    Text("未绑定版次 · 仅人工审核").tag("")
                                    if !edition.isEmpty && selectedEdition == nil {
                                        Text(verbatim: edition + " · 待人工核验").tag(edition)
                                    }
                                    ForEach(matchingEditions, id: \.editionID) { book in
                                        Text(verbatim: book.editionLabel + " · ISBN " + book.isbn).tag(book.editionID)
                                    }
                                }
                            }
                            if let selectedEdition, !selectedEdition.chapters.isEmpty {
                                Picker("投稿章节", selection: $chapter) {
                                    if !hasExactContext { Text(chapter.isEmpty ? "请选择教材章节" : chapter).tag(chapter) }
                                    ForEach(selectedEdition.chapters, id: \.title) { item in
                                        Text(verbatim: item.title).tag(item.title)
                                    }
                                }
                            } else { TextField("投稿章节", text: $chapter).textFieldStyle(.roundedBorder) }
                            Text(verbatim: item.prompt).font(.headline)
                            ForEach(item.options.indices, id: \.self) { i in Text(verbatim: String(UnicodeScalar(65+i)!) + ". " + item.options[i]) }
                            Text(verbatim: "参考答案：" + item.displayAnswer)
                            Text("答案解析")
                            TextField("填写解析", text: $explanation, axis: .vertical).textFieldStyle(.roundedBorder)
                            if let points = item.scoringPoints { Text(verbatim: points.joined(separator: "；")) }
                            if let topic = item.knowledge { Text(verbatim: "考点：" + topic) }
                            if let difficulty = item.difficulty { Text("难度：\(difficulty)") }
                            Text(verbatim: "来源与授权：" + source)
                            ContributionAIChoice(available: aiAvailable && hasExactContext, optedIn: $aiConsent).disabled(sending)
                        }.frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
                    }
                    if !status.isEmpty { Text(verbatim: status).font(.caption) }
                    HStack {
                        Button("返回") { preview = nil; aiConsent = false; aiAvailable = false }
                        Spacer()
                        Button(aiConsent && aiAvailable && hasExactContext ? "确认提交（含 DeepSeek 初审）" : "确认提交人工审核") {
                            var snapshot = item
                            snapshot.catalogEditionID = edition.isEmpty ? nil : edition
                            snapshot.chapter = chapter.trimmingCharacters(in: .whitespacesAndNewlines)
                            snapshot.explanation = explanation.trimmingCharacters(in: .whitespacesAndNewlines)
                            let useAI = aiAvailable && aiConsent && hasExactContext
                            Task { await submit(snapshot, requestAI: useAI) }
                        }.buttonStyle(.borderedProminent)
                            .disabled(chapter.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || explanation.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }.disabled(sending)
                }.padding(20).frame(width: 510, height: 475).interactiveDismissDisabled(sending)
                    .onChange(of: [edition, chapter]) { aiConsent = false }
                    .task(id: [user, endpoint, origin]) {
                        let identity = [user, endpoint, origin]
                        let supported = await reviewCapability(endpoint: endpoint, user: user, origin: origin)
                        guard !Task.isCancelled, identity == [user, endpoint, origin], preview != nil else { return }
                        aiAvailable = supported
                    }
            }
        }
    }

    @MainActor private func submit(_ snapshot: ExchangeQuestion? = nil, requestAI: Bool = false) async {
        guard !sending, consent else { return }
        sending = true
        defer { sending = false }
        do {
            let identity = [user, endpoint, origin]
            var request = try await reviewRequest("v1/contributions", endpoint: endpoint, user: user, origin: origin)
            let bytes: Data
            if let snapshot { bytes = try JSONEncoder().encode(snapshot) } else { bytes = try await payload() }
            let content = try JSONSerialization.jsonObject(with: bytes)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            var body: [String: Any] = ["kind":kind,"source":source,"rights":true,"content":content]
            let flags = ContributionAIReview.sendFlag(kind: kind, capable: aiAvailable, optedIn: requestAI && aiConsent)
            for (key, value) in flags { body[key] = value }
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            struct Receipt: Decodable { let id: String; let state: String; let aiReview: ContributionAIReview.Result? }
            guard identity == [user, endpoint, origin], consent else { return }
            let receipt = try await NetworkClient().decode(Receipt.self, request: request)
            guard identity == [user, endpoint, origin] else { return }
            let preliminary = receipt.aiReview?.caption ?? (requestAI ? "未启用 DeepSeek 初审，仍走人工审核" : "")
            status = [reviewLabels[receipt.state] ?? receipt.state, preliminary, receipt.id].filter { !$0.isEmpty }.joined(separator: " · ")
            preview = nil
            aiConsent = false
            aiAvailable = false
        } catch NetworkError.status(409) { status = "已有相同内容，未重复投稿。" }
        catch NetworkError.status(400) { status = "请核对教材、章节、正文与答案解析，并补充来源说明。" }
        catch NetworkError.status(401) { status = "账号登录已过期，请重新登录。" }
        catch { status = error.localizedDescription }
    }
}

struct MySubmissions: View {
    @AppStorage("sync.endpoint") private var endpoint = MedCoreRuntimeProfile.defaultEndpoint
    @AppStorage("account.apple.userID") private var user = ""
    @AppStorage("account.apple.origin") private var origin = ""
    var body: some View {
        SubmissionList(endpoint: endpoint, user: user, origin: origin).id([endpoint, user, origin])
    }
}

private struct SubmissionList: View {
    struct Receipt: Decodable, Identifiable { let id, state, title: String; let reason: String?; let aiReview: ContributionAIReview.Result? }
    let endpoint, user, origin: String
    @State private var results: [Receipt] = []
    @State private var status = ""
    @State private var busy = false
    @State private var selection: Receipt?
    var body: some View {
        Section("已提交的投稿") {
            Button("刷新审核进度") { Task { await refresh() } }.disabled(busy)
            if !status.isEmpty { Text(verbatim: status).font(.caption) }
            ForEach(results) { receipt in
                VStack(alignment: .leading) {
                    Text(verbatim: receipt.title).lineLimit(2)
                    Text(verbatim: [reviewLabels[receipt.state] ?? receipt.state, receipt.reason].compactMap { $0 }.joined(separator: " · ")).font(.caption)
                    if let review = receipt.aiReview { ContributionAIResultView(review: review) }
                    if receipt.state == "changes_requested" {
                        Button("补充材料并重新送审") { selection = receipt }
                    }
                }
            }
        }.task { if !user.isEmpty { await refresh() } }
        .sheet(item: $selection, onDismiss: { Task { await refresh() } }) { receipt in
            ContributionRevision(endpoint: endpoint, user: user, origin: origin, receipt: receipt)
        }
    }

    @MainActor private func refresh() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            let request = try await reviewRequest("v1/contributions/mine", endpoint: endpoint, user: user, origin: origin)
            results = try await NetworkClient().decode([Receipt].self, request: request)
            status = results.isEmpty ? "暂无已提交的投稿" : ""
        } catch { if !Task.isCancelled { status = error.localizedDescription } }
    }
}

private struct ContributionRevision: View {
    struct Detail: Decodable { let state, source: String; let revision: Int; let content: ExchangeQuestion }
    let endpoint, user, origin: String
    let receipt: SubmissionList.Receipt
    @Environment(\.dismiss) private var dismiss
    @State private var detail: Detail?
    @State private var source = ""
    @State private var explanation = ""
    @State private var consent = false
    @State private var busy = false
    @State private var error = ""
    @State private var aiAvailable = false
    @State private var aiConsent = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("补充投稿材料").font(.title2.bold())
            Text(verbatim: receipt.title)
            if let reason = receipt.reason { Text(verbatim: "审核意见：" + reason) }
            TextField("来源与授权说明", text: $source, axis: .vertical)
            Text("答案解析")
            TextEditor(text: $explanation)
            Toggle("我确认有权公开本次修改的内容", isOn: $consent)
            ContributionAIChoice(available: aiAvailable, optedIn: $aiConsent)
            if !error.isEmpty { Text(verbatim: error).foregroundStyle(.secondary) }
            HStack {
                Button("关闭") { dismiss() }
                Spacer()
                Button(aiConsent && aiAvailable ? "重新送审（含 DeepSeek 初审）" : "重新送审") { Task { await submit() } }
                    .disabled(!consent || detail?.state != "changes_requested" || source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || explanation.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || (source == detail?.source && explanation == detail?.content.explanation))
            }
        }.padding(20).frame(width: 500, height: 430).disabled(busy).interactiveDismissDisabled(busy)
        .task {
            do {
                let request = try await revisionRequest()
                let data = try await NetworkClient().decode(Detail.self, request: request)
                detail = data
                source = data.source
                explanation = data.content.explanation
                let supported = await reviewCapability(endpoint: endpoint, user: user, origin: origin)
                if !Task.isCancelled { aiAvailable = supported }
            } catch { self.error = error.localizedDescription }
        }
    }

    private func revisionRequest() async throws -> URLRequest {
        try await reviewRequest("v1/contributions/" + receipt.id + "/revision", endpoint: endpoint, user: user, origin: origin)
    }

    @MainActor private func submit() async {
        guard !busy, consent, let detail else { return }
        busy = true
        defer { busy = false }
        do {
            var request = try await revisionRequest()
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            var body: [String: Any] = ["source":source,"explanation":explanation,"rights":true,"revision":detail.revision]
            for (key, value) in ContributionAIReview.sendFlag(kind: "question", capable: aiAvailable, optedIn: aiConsent) { body[key] = value }
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            _ = try await NetworkClient().data(for: request)
            dismiss()
        } catch NetworkError.status(409) { error = "投稿状态已更新，请关闭后刷新进度。" }
        catch NetworkError.status(400) { error = "请修改来源或解析，再重新送审。" }
        catch { self.error = error.localizedDescription }
    }
}
