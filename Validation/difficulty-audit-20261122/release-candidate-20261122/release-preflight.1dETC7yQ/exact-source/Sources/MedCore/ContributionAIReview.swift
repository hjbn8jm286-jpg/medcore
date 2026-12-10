import Foundation
import SwiftUI
import MedCoreCore

enum ContributionAIReview {
    struct Capability: Decodable { let enabled: Bool }
    struct Result: Decodable {
        struct Citation: Decodable, Hashable {
            let editionID, chapter, locator: String
            let page: Int?
            var canOpenLocally: Bool {
                guard let page, page > 0 else { return false }
                switch editionID {
                case LocalTextbookOriginal.edition: return page <= 244
                case LocalIllustratedTextbook.edition: return page <= 194
                default: return false
                }
            }
        }
        let state: String
        let verdict, reason: String?
        let citations: [Citation]?
        var caption: String {
            switch (state, verdict) {
            case ("queued", _): "DeepSeek 初审排队中"
            case ("completed", "suggest_approve"): "DeepSeek 初审：建议通过，仍需人工确认"
            case ("completed", "suggest_changes"): "DeepSeek 初审：建议修改，仍需人工确认"
            default: "初审未给出明确结论，待人工核验"
            }
        }
    }

    // Missing capability and unchecked consent are both manual-only paths.
    static func sendFlag(kind: String, capable: Bool, optedIn: Bool) -> [String: Bool] {
        kind == "question" && capable && optedIn ? ["deepseekReview": true] : [:]
    }
}

struct ContributionAIChoice: View {
    let available: Bool
    @Binding var optedIn: Bool
    var body: some View {
        if available {
            VStack(alignment: .leading, spacing: 4) {
                Toggle("同意将本次投稿交 DeepSeek 初审", isOn: $optedIn).toggleStyle(.checkbox)
                Text("仅发送本题的题型、题干、选项、答案、解析、采分点（如有）及核验所需的教材片段，不发送账号、授权说明或其他私人题。请勿在题目中填写真实患者信息。AI 意见不会自动发布。")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        } else {
            Text("本次仅送人工审核，不会发给 DeepSeek。")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct ContributionAIResultView: View {
    let review: ContributionAIReview.Result
    @State private var target: ContributionAIReview.Result.Citation?
    @State private var loadError = false
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(review.caption).font(.caption.bold())
            if let reason = review.reason, !reason.isEmpty {
                Text(verbatim: reason).font(.caption).textSelection(.enabled)
            }
            ForEach(Array((review.citations ?? []).prefix(6).enumerated()), id: \.offset) { _, item in
                let title = [item.editionID, item.chapter, item.locator].joined(separator: " · ")
                Text(verbatim: title).font(.caption)
                if item.canOpenLocally, let page = item.page {
                    Button("打开教材第 \(page) 页") {
                        loadError = false
                        Task {
                            let exists = await Task.detached(priority: .userInitiated) {
                                (try? TextbookChapterNavigation.document(edition: item.editionID))?.pages[page] != nil
                            }.value
                            if exists { target = item } else { loadError = true }
                        }
                    }.font(.caption)
                }
            }
            if loadError { Text("本机缺少对应版次或教材页，未跳转。").font(.caption).foregroundStyle(.secondary) }
        }
        .sheet(isPresented: Binding(get: { target != nil }, set: { if !$0 { target = nil } })) {
            if let target {
                TextbookOriginalView(editionID: target.editionID, initialPage: target.page)
                    .frame(minWidth: 680, minHeight: 480)
            }
        }
    }
}

func checkContributionAIReviewClient() throws {
    let flag = ["deepseekReview":true]
    guard ContributionAIReview.sendFlag(kind:"question", capable:true, optedIn:true) == flag,
          ContributionAIReview.sendFlag(kind:"question", capable:false, optedIn:true).isEmpty,
          ContributionAIReview.sendFlag(kind:"question", capable:true, optedIn:false).isEmpty,
          ContributionAIReview.sendFlag(kind:"knowledge", capable:true, optedIn:true).isEmpty else {
        throw OriginalTextError.invalid("AI review opt-in contract mismatch")
    }
    let decoder = JSONDecoder()
    let result = try decoder.decode(ContributionAIReview.Result.self, from: Data(#"{"state":"completed","verdict":"suggest_approve","citations":[{"editionID":"9787524703235","chapter":"合成章节","locator":"第11页","page":11},{"editionID":"unverified","chapter":"合成章节","locator":"第1页","page":1}]}"#.utf8))
    let queued = try decoder.decode(ContributionAIReview.Result.self, from: Data(#"{"state":"queued"}"#.utf8))
    struct Legacy: Decodable { let state: String; let aiReview: ContributionAIReview.Result? }
    let legacy = try decoder.decode(Legacy.self, from: Data(#"{"state":"pending"}"#.utf8))
    guard result.caption.contains("仍需人工"), result.citations?.map(\.canOpenLocally) == [true,false],
          queued.verdict == nil, legacy.aiReview == nil else {
        throw OriginalTextError.invalid("AI review client displayed misleading state or unverified citation")
    }
    print("Contribution AI client: explicit question-only consent, legacy decoding, advisory state and scoped citation links passed")
}
