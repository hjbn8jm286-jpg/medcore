import SwiftUI
import MedCoreCore

/// Model selection is shared by all DeepSeek entry points and survives relaunch.
struct DeepSeekModelPicker: View {
    @AppStorage(StudyLanguage.preference) private var language = "zh-Hans"
    private func t(_ key: String) -> String { InterfaceLanguage.text(key, language) }
    var manage = false
    var personal = PersonalAIChoice()
    @AppStorage(RubricReview.modelPreference) private var model = RubricReview.flash
    @AppStorage("review.deepSeek.models") private var saved = ""
    @AppStorage(RubricReview.thinkingPreference) private var thinking = "default"
    @State private var custom = ""
    @State private var checking = false
    @State private var feedback = ""
    @State private var feedbackIsError = false
    private var choices: [String] {
        var seen = Set<String>()
        return ([RubricReview.flash, RubricReview.pro, model] + saved.components(separatedBy: "\n"))
            .filter { !$0.isEmpty && seen.insert($0).inserted }
    }
    private func remember(_ ids: [String]) {
        saved = (Set(choices).union(ids)).sorted().joined(separator: "\n")
    }
    static var answerMenu: some View {
        DeepSeekModelPicker()
            .pickerStyle(.menu)
            .labelsHidden()
            .controlSize(.small)
            .fixedSize()
            .help(InterfaceLanguage.text("DeepSeek 模型", UserDefaults.standard.string(forKey: StudyLanguage.preference) ?? "zh-Hans"))
            .accessibilityIdentifier("answer.deepSeekModel")
    }
    var body: some View {
        Picker(t(manage ? "DeepSeek 模型" : "模型"), selection: Binding(get: { manage ? model : (personal.active?.credential ?? model) }, set: { value in
            if !manage {
                personal.enabled = personal.profile?.credential == value
                if personal.enabled { return }
            }
            remember([value]); model = value
        })) {
            if !manage, let profile = personal.profile { Text(verbatim: profile.model + " · " + (profile.endpoint.host ?? "")).tag(profile.credential) }
            if model.isEmpty { Text(t("选择模型")).tag("") }
            ForEach(choices, id: \.self) { Text(verbatim: $0 == RubricReview.flash ? "DeepSeek Flash" : $0 == RubricReview.pro ? "DeepSeek Pro" : $0).tag($0) }
        }
        if manage {
            Picker(t("思考模式"), selection: $thinking) {
                Text(t("跟随模型")).tag("default")
                Text(t("快速回答")).tag("disabled")
                Text(t("深度思考")).tag("enabled")
            }
            DisclosureGroup(t("账户可用的模型 ID")) {
                TextField(t("账户可用的模型 ID"), text: $custom).textFieldStyle(.roundedBorder)
                HStack {
                    Button(t("添加模型")) {
                        let id = custom.trimmingCharacters(in: .whitespacesAndNewlines)
                        remember([id]); model = id; custom = ""
                    }.disabled(custom.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || custom.contains("\n"))
                    Button(t("查询账户模型")) {
                        checking = true; feedback = ""; feedbackIsError = false
                        let requestedModel = model
                        Task {
                            defer { checking = false }
                            do {
                                let ids = try await RubricReview.availableModels(for: requestedModel)
                                remember(ids)
                                if model == requestedModel { feedback = ids.joined(separator: " · ") }
                            } catch { if model == requestedModel { feedbackIsError = true; feedback = error.localizedDescription } }
                        }
                    }.disabled(checking)
                }
                if checking { ProgressView().controlSize(.small) }
                if !feedback.isEmpty { Text(verbatim: feedbackIsError ? CloudInterfaceMessage.diagnostic(feedback).rendered(language) : feedback).font(.caption).textSelection(.enabled) }
                Text(verbatim: model).font(.caption.monospaced()).foregroundStyle(.secondary)
                    .onChange(of: model) { feedback = "" }
            }
        }
    }
}
