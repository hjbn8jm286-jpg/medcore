import SwiftUI
import MedCoreCore

struct ExamBlueprint: Decodable {
    struct Allocation: Decodable {
        let kind: String
        let count, points: Int
    }
    let allocation: [Allocation]

    static func read(_ answer: String, available: [String: Int]) throws -> Self {
        var json = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        if json.hasPrefix("```"), json.hasSuffix("```"), let line = json.firstIndex(of: "\n") {
            json = String(json[json.index(after: line)...].dropLast(3))
        }
        let proposal = try JSONDecoder().decode(Self.self, from: Data(json.utf8))
        var seen = Set<String>()
        guard !proposal.allocation.isEmpty, proposal.allocation.allSatisfy({ row in
            ExamRules.kinds.contains(row.kind) && seen.insert(row.kind).inserted &&
            row.count > 0 && row.count <= min(200, available[row.kind, default: 0]) && (1...100).contains(row.points)
        }) else { throw ExchangeError.invalid("建议超出当前范围的可用题量或分值。") }
        return proposal
    }
}

struct ExamBlueprintSuggestion: View {
    let counts: [String: Int]
    let minutes: Int
    let mistakes: Bool
    let apply: (ExamBlueprint) -> Void
    var personal = PersonalAIChoice()
    @AppStorage("review.model.DeepSeek") private var model = ""
    @AppStorage("account.apple.userID") private var userID = ""
    @AppStorage("account.apple.origin") private var origin = ""
    @Environment(\.locale) private var locale
    @State private var proposal: ExamBlueprint?
    @State private var task: Task<Void, Never>?
    @State private var error = ""

    var body: some View {
        DisclosureGroup("智能配卷建议") {
            VStack(alignment: .leading, spacing: 6) {
                DeepSeekModelPicker().disabled(task != nil)
                Text("发送所选范围的题型数量、考试时长和错题筛选状态。").font(.caption)
                Button("生成配卷建议", action: suggest).disabled(counts.isEmpty || task != nil)
                if task != nil { ProgressView().controlSize(.small) }
                if let proposal {
                    ForEach(proposal.allocation, id: \.kind) { row in
                        HStack { CatalogLabel(row.kind); Text("\(row.count) × \(row.points)") }
                    }
                    Button("采用配卷建议") { apply(proposal); self.proposal = nil }
                }
                if !error.isEmpty { CatalogLabel(error).font(.caption) }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
        .onChange(of: model) { _, _ in proposal = nil; error = "" }
        .onDisappear { task?.cancel() }
    }
    private func suggest() {
        guard task == nil else { return }
        proposal = nil; error = ""
        let instruction = "请按考试时长和各题型可用量建议一张做得完的练习卷。错题专项宜短。使用材料中题型的中文名称，数量不能超过可用量或200，每题分值1至100。仅返回 JSON 对象，结构为 {\"allocation\":[{\"kind\":\"单选\",\"count\":1,\"points\":1}]}。"
        let selectedProfile = personal.active
        task = Task {
            defer { task = nil }
            do {
                let data = try JSONSerialization.data(withJSONObject: ["minutes": minutes, "mistakesOnly": mistakes, "available": counts], options: .sortedKeys)
                let output = try await RubricReview.assist(prompt: instruction, context: String(decoding: data, as: UTF8.self), model: model, language: locale.identifier, userID: userID, origin: origin, personal: selectedProfile)
                try Task.checkCancellation()
                proposal = try ExamBlueprint.read(output, available: counts)
            } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
        }
    }
}
