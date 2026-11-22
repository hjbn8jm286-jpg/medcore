import SwiftUI
import MedCoreCore

struct AIReviewSettings: View {
    @AppStorage("review.provider") private var provider = ReviewProvider.gemini
    @AppStorage(RubricReview.modelPreference) private var deepSeekModel = RubricReview.flash
    @State private var model = ""
    @AppStorage("study.language") private var language = "zh-Hans"
    private func t(_ key: String) -> String { InterfaceLanguage.text(key, language) }

    var body: some View {
        Section(t("服务商")) {
            Picker(t("服务商"),selection:$provider) { ForEach(ReviewProvider.allCases,id:\.self) { Text(verbatim: $0.displayName).tag($0) } }
            if provider == .deepSeek { DeepSeekModelPicker(manage: true) }
            else { TextField(t("账户可用的模型 ID"),text:$model) }
        }
        Section(t("个人 API Key")) {
            let account = RubricReview.credentialName(provider, model: deepSeekModel)
            ReviewCredentialEditor(account: account, provider: provider, model: model).id(account)
            Text(t("密钥保存在本机钥匙串。点击评阅时，题干、采分点和本次作答直接发送至所选服务商，使用你账户的额度。Qwen 使用中国内地端点。")).font(.caption)
        }.onChange(of: provider, initial: true) {
            model = UserDefaults.standard.string(forKey: "review.model." + provider.rawValue) ?? ""
        }
    }
}

private struct ReviewCredentialEditor: View {
    let account: String
    let provider: ReviewProvider
    let model: String
    @State private var secret = ""
    @State private var status = ""
    @State private var statusIsDiagnostic = false
    @State private var busy = false

    @AppStorage("study.language") private var language = "zh-Hans"
    private func t(_ key: String) -> String { InterfaceLanguage.text(key, language) }

    var body: some View {
        SecureField(t("个人 API Key"), text: $secret).textFieldStyle(.roundedBorder)
        HStack {
            Text(verbatim: statusIsDiagnostic ? status : t(status)).font(.caption).foregroundStyle(.secondary)
            Spacer()
            Button(t("保存配置")) {
                let value = secret.trimmingCharacters(in: .whitespacesAndNewlines)
                busy = true
                Task {
                    defer { busy = false }
                    do {
                        if !value.isEmpty { try await RubricReview.keys.write(Data(value.utf8), name: account) }
                        if provider != .deepSeek {
                            UserDefaults.standard.set(model.trimmingCharacters(in: .whitespacesAndNewlines), forKey: "review.model." + provider.rawValue)
                        }
                        secret = ""; statusIsDiagnostic = false; status = "配置已保存"
                    } catch { statusIsDiagnostic = true; status = error.localizedDescription }
                }
            }.disabled(busy || (provider == .deepSeek && secret.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
            Button(t("删除密钥")) {
                busy = true
                Task {
                    defer { busy = false }
                    do { try await RubricReview.keys.remove(account); secret = ""; statusIsDiagnostic = false; status = "已删除" }
                    catch { statusIsDiagnostic = true; status = error.localizedDescription }
                }
            }.disabled(busy)
        }.task {
            do {
                let present = try await RubricReview.keys.contains(account)
                if !Task.isCancelled { statusIsDiagnostic = false; status = present ? "已配置密钥" : "尚未配置密钥" }
            } catch { if !Task.isCancelled { statusIsDiagnostic = true; status = error.localizedDescription } }
        }
    }
}

struct WrittenReview: View {
    var personal = PersonalAIChoice()
    let question: Question
    let answer: String
    @AppStorage("review.provider") private var provider = ReviewProvider.gemini
    @AppStorage(RubricReview.modelPreference) private var deepSeekModel = RubricReview.flash
    @State private var rows = [RubricVerdict]()
    @State private var error = ""
    @State private var task: Task<Void,Never>?
    @AppStorage("study.language") private var language = "zh-Hans"
    private func t(_ key: String) -> String { InterfaceLanguage.text(key, language) }

    var body: some View {
        let points = RubricReview.criteria(for:question)
        let model = provider == .deepSeek ? deepSeekModel : UserDefaults.standard.string(forKey: "review.model." + provider.rawValue) ?? ""
        VStack(alignment:.leading,spacing:8) {
            Button(InterfaceLanguage.format("用 %@ 按采分点评阅", language, personal.active?.model ?? provider.displayName)) {
                rows = []; error = ""
                task = Task { [provider, selectedProfile = personal.active] in
                    defer { if !Task.isCancelled { task = nil } }
                    do {
                        let result = try await RubricReview.grade(prompt:question.prompt,criteria:points,answer:answer,provider:provider,model:model,personal:selectedProfile)
                        if !Task.isCancelled { rows = result }
                    } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
                }
            }.disabled(answer.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || points.isEmpty || task != nil)
            if task != nil { ProgressView().controlSize(.small) }
            if !rows.isEmpty { Text(verbatim: InterfaceLanguage.format("命中 %lld / %lld 个采分点", language, Int64(rows.filter { $0.status == .hit }.count), Int64(points.count))).bold() }
            ForEach(rows,id:\.index) { row in
                let label = switch row.status { case .hit: t("✅ 命中"); case .missing:t("❌ 缺失"); case .error:t("⚠️ 术语或概念错误"); case .uncertain:t("⚠️ 待复核") }
                Text(label + " · " + points[row.index])
                Text([row.evidence,row.feedback].filter { !$0.isEmpty }.joined(separator:" — ")).font(.caption).textSelection(.enabled)
            }
            if !error.isEmpty { Text(verbatim: error).foregroundStyle(.secondary) }
        }.onChange(of:answer) { reset() }.onChange(of:provider) { reset() }
        .onChange(of: model) { reset() }.onChange(of: personal.active) { reset() }.onDisappear { reset() }
    }
    private func reset() { task?.cancel(); task = nil; rows = []; error = "" }
}

struct ObjectiveExplanation: View {
    let question: Question
    let selected: [Int]
    @Environment(\.locale) private var locale
    @AppStorage("account.apple.userID") private var userID = ""
    @AppStorage("account.apple.origin") private var origin = ""
    var personal = PersonalAIChoice()
    @AppStorage(RubricReview.modelPreference) private var model = RubricReview.flash
    @State private var task: Task<Void, Never>?
    @AppStorage(RubricReview.thinkingPreference) private var thinking = "default"
    @State private var explanation: ObjectiveFeedback?
    @State private var followUp = false
    @State private var error = ""

    @AppStorage("study.language") private var language = "zh-Hans"
    private func t(_ key: String) -> String { InterfaceLanguage.text(key, language) }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if explanation == nil {
                Button(t("讲解本题")) {
                    guard task == nil else { return }
                    error = ""
                    task = Task { [model, selectedProfile = personal.active] in
                        defer { if !Task.isCancelled { task = nil } }
                        do {
                            let result = try await RubricReview.explain(question, selected: selected, model: model, language: locale.identifier, userID: userID, origin: origin, personal: selectedProfile)
                            if !Task.isCancelled { explanation = result }
                        } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
                    }
                }.disabled(task != nil)
            }
            if task != nil {
                HStack {
                    ProgressView().controlSize(.small)
                    Button("取消") { reset() }
                }
            }
            if !error.isEmpty { Text(verbatim: error).font(.caption).foregroundStyle(.secondary) }
            if let explanation {
                HStack {
                    Text(verbatim: personal.active?.model ?? (model == RubricReview.pro ? "DeepSeek Pro" : model == RubricReview.flash ? "DeepSeek Flash" : model))
                    if explanation.source == "answerKey" { Text(t("补充解析")) }
                }.font(.caption.bold())
                Text(verbatim: explanation.explanation).textSelection(.enabled)
                HStack(alignment: .firstTextBaseline) {
                    if explanation.source == "explanation" { Text(t("原解析")) } else { Text(t("参考答案")) }
                    Text(verbatim: explanation.quote).textSelection(.enabled)
                }.font(.callout).foregroundStyle(.secondary)
                if !explanation.hypothesis.isEmpty {
                    Text(t("可能的错因")).font(.caption.bold())
                    Text(verbatim: explanation.hypothesis).textSelection(.enabled)
                }
                if !explanation.question.isEmpty {
                    Text(verbatim: explanation.question).textSelection(.enabled)
                }
                Button(t(explanation.question.isEmpty ? "继续追问" : "回答这个问题")) { followUp = true }
                    .sheet(isPresented: $followUp) {
                        let choices = selected.filter(question.options.indices.contains).map { question.options[$0] }.joined(separator: "、")
                        let material = ([question.prompt] + question.options + ["参考依据：" + explanation.quote,
                            "本轮讲解：" + explanation.explanation, "实际作答：" + choices,
                            "待验证：" + explanation.hypothesis, explanation.question]).joined(separator: "\n")
                        DeepSeekDesk(material: material, attach: true, openingQuestion: explanation.question)
                    }
                if !selected.isEmpty && Set(selected) != Set(question.answerIndices ?? [question.answer]) {
                    ExplanationPractice(question: question, selected: selected, model: model, personal: personal.active,
                        language: locale.identifier)
                }
                DisclosureGroup(t("查看本题依据")) { VStack(alignment:.leading) { Text(verbatim:question.prompt); if let original = ObjectiveFeedback.originalExplanation(for: question) { Text(verbatim: original) }; if let source=question.sourceReference { Text(verbatim:source) } }.textSelection(.enabled) }
            }
        }.onChange(of: [userID, origin, model, personal.active?.credential ?? "", thinking, locale.identifier, question.id]) { reset() }
        .onChange(of: selected) { reset() }
        .onDisappear { task?.cancel(); task = nil }
    }
    private func reset() {
        task?.cancel()
        task = nil
        followUp = false
        explanation = nil
        error = ""
    }
}
