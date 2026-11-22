import SwiftUI
import MedCoreCore

struct PersonalAIChoice: DynamicProperty {
    let owner: String
    @AppStorage var saved: Data
    @AppStorage var enabled: Bool

    init() {
        let owner = PersonalAIProfile.accountScope()
        self.owner = owner
        _saved = AppStorage(wrappedValue: Data(), "study.personalAI.profile." + owner)
        _enabled = AppStorage(wrappedValue: false, "study.personalAI.enabled." + owner)
    }

    var profile: PersonalAIProfile? {
        guard let fields = try? JSONDecoder().decode([String].self, from: saved), fields.count == 2 else { return nil }
        return try? PersonalAIProfile(address: fields[0], model: fields[1], owner: owner)
    }
    var active: PersonalAIProfile? { enabled ? profile : nil }
}

struct PersonalAISettings: View {
    @AppStorage(StudyLanguage.preference) private var language = "zh-Hans"
    private func t(_ key: String) -> String { InterfaceLanguage.text(key, language) }
    private var choice = PersonalAIChoice()
    @State private var address = ""
    @State private var model = ""
    @State private var secret = ""
    @State private var models = [String]()
    @State private var busy = false
    @State private var status: CloudInterfaceMessage = .key("")

    var body: some View {
        Section(t("个人模型")) {
            DisclosureGroup(t("配置兼容 Chat Completions 的接口")) {
                TextField(t("HTTPS 接口地址"), text: $address).textFieldStyle(.roundedBorder)
                TextField(t("模型 ID"), text: $model).textFieldStyle(.roundedBorder)
                SecureField(t("个人 API Key"), text: $secret).textFieldStyle(.roundedBorder)
                Button(t("查询可用模型")) { perform {
                    try RubricReview.checkEnabled()
                    let endpoint = try PersonalAIProfile(address: address, model: "catalog", owner: choice.owner)
                    let key = secret.trimmingCharacters(in: .whitespacesAndNewlines)
                    let token: Data
                    if !key.isEmpty { token = Data(key.utf8) }
                    else if let saved = choice.profile, saved.endpoint == endpoint.endpoint,
                            let stored = try await RubricReview.keys.read(saved.credential) { token = stored }
                    else { throw ExchangeError.invalid("请填写个人 API Key。") }
                    guard choice.owner == PersonalAIProfile.accountScope() else { throw CancellationError() }
                    models = []
                    let data: Data
                    do { data = try await NetworkClient().data(for: endpoint.catalogRequest(key: token), maximumBytes: 1_000_000) }
                    catch NetworkError.status(let code) {
                        status = .formatted("模型列表请求返回 HTTP %@。请检查地址与密钥，或手动填写模型 ID。", [String(code)])
                        return
                    }
                    models = try PersonalAIProfile.modelIDs(data)
                    status = .key(models.isEmpty ? "服务商未返回模型，可手动填写模型 ID。" : "")
                } }
                if !models.isEmpty {
                    Menu(t("选择模型")) {
                        ForEach(models, id: \.self) { id in Button(id) { model = id } }
                    }
                }
                HStack {
                    Button(t("保存并使用")) { perform {
                        let profile = try PersonalAIProfile(address: address, model: model, owner: choice.owner)
                        let key = secret.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !key.isEmpty {
                            try await RubricReview.keys.write(Data(key.utf8), name: profile.credential)
                        } else if try await !RubricReview.keys.contains(profile.credential) {
                            if let old = choice.profile, old.endpoint == profile.endpoint,
                                  old.model != profile.model, let stored = try await RubricReview.keys.read(old.credential) {
                                try await RubricReview.keys.write(stored, name: profile.credential)
                            } else { throw ExchangeError.invalid("请填写个人 API Key。") }
                        }
                        choice.saved = try JSONEncoder().encode([profile.endpoint.absoluteString, profile.model])
                        choice.enabled = true
                        secret = ""
                        status = .key("模型配置已保存")
                    } }
                    if let saved = choice.profile {
                        Button(t("测试已保存配置")) { perform {
                            _ = try await saved.complete(instruction: "Reply OK.", input: "ping")
                            status = .key("模型已响应")
                        } }
                        Button(t("删除配置"), role: .destructive) { perform {
                            try await RubricReview.keys.remove(saved.credential)
                            choice.enabled = false
                            choice.saved = Data()
                            address = ""; model = ""; secret = ""; status = .key("已删除")
                        } }
                    }
                }
                if !status.isEmpty { Text(verbatim: status.rendered(language)).font(.caption) }
            }.disabled(busy)
            if let profile = choice.profile {
                Toggle(isOn: Binding(get: { choice.enabled }, set: { choice.enabled = $0 })) {
                    Text(verbatim: profile.model + " · " + (profile.endpoint.host ?? ""))
                }
            }
        }.onChange(of: address) { models = [] }.onChange(of: secret) { models = [] }
        .onAppear {
            address = choice.profile?.endpoint.absoluteString ?? ""
            model = choice.profile?.model ?? ""
        }
    }

    static func present(_ message: String) -> CloudInterfaceMessage {
        let prefix = "个人模型返回 HTTP "
        let suffix = "，请检查地址、密钥和模型 ID。"
        if message.hasPrefix(prefix), message.hasSuffix(suffix),
           let code = Int(message.dropFirst(prefix.count).dropLast(suffix.count)), (100...599).contains(code) {
            return .formatted("个人模型返回 HTTP %@，请检查地址、密钥和模型 ID。", [String(code)])
        }
        return InterfaceLanguage.entries[message] != nil ? .key(message) : .diagnostic(message)
    }

    private func perform(_ operation: @escaping @MainActor () async throws -> Void) {
        busy = true; status = .key("")
        Task { @MainActor in
            defer { busy = false }
            do { try await operation() } catch {
                status = Self.present(error.localizedDescription)
            }
        }
    }
}
