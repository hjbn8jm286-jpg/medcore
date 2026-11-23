import Foundation

/// IntelliLevel 1.0：五级智能难度评估。
///
/// 设计约束（对应需求 2）：
/// - 不单独依据题干长度、术语数量或选项数量评级；
/// - 长度只作为 ±0.1 的微调，且在理由里标注；
/// - 每条判定都记录触发信号，便于人工复核。
///
/// 分级依据（认知层次）：
/// L1 识记：定义、组成、位置等直接回忆
/// L2 理解：概念区分、正误判断
/// L3 应用：把知识用于具体结构/病例的单一推理
/// L4 综合：多知识点整合、鉴别
/// L5 高级：复杂情境、多条件决策
public enum IntelliLevel {
    public static let version = "intellilevel-1.0-rules-20261123"

    public struct Assessment: Sendable, Equatable {
        public let level: Int           // 1...5
        public let score: Double        // 1.0...5.0
        public let confidence: Double   // 0...1
        public let reasons: [String]
        public let provisional: Bool    // 信号不足时标记暂定
        public var reasonText: String { reasons.joined(separator: "；") }
    }

    struct Features {
        var clinical = false
        var reasoning = 0
        var negation = false
        var application = false
        var multiCondition = false
        var span = 0
        var distractor = 0
        var recallOnly = false
        var kindWeight = 0.0
        var length = 0
    }

    static func features(prompt: String, options: [String], kind: String) -> Features {
        var f = Features()
        let text = prompt
        f.length = prompt.count

        let clinicalMarkers = ["患者", "患儿", "男，", "女，", "岁", "主诉", "查体", "就诊", "诊断", "病史", "术后"]
        f.clinical = clinicalMarkers.contains { text.contains($0) }

        let reasoningMarkers = ["最可能", "首先", "其次", "因此", "结合", "提示", "依据", "若", "考虑", "推断"]
        f.reasoning = reasoningMarkers.filter { text.contains($0) }.count

        f.application = ["简述", "论述", "试述", "分析", "比较", "鉴别", "叙述", "说明理由"].contains { text.contains($0) }
        f.negation = ["错误的是", "不正确的是", "不属于", "不包括", "除外", "除了"].contains { text.contains($0) }
        f.multiCondition = ["①", "②", "同时", "并伴", "合并", "分别"].contains { text.contains($0) }

        // 知识点跨度：选项里出现不同系统的结构名，说明要做跨章节鉴别
        let systems = ["骨", "关节", "肌", "胃", "肠", "肝", "肺", "气管", "肾", "膀胱", "子宫", "卵巢",
                       "心", "动脉", "静脉", "淋巴", "垂体", "甲状腺", "眼球", "耳", "脊髓", "脑", "神经"]
        f.span = systems.filter { name in options.contains { $0.contains(name) } }.count

        // 干扰项质量：选项之间越"同质"（长度接近、共享结构词），越需要鉴别
        if options.count >= 3 {
            let lengths = options.map(\.count)
            let spread = (lengths.max() ?? 0) - (lengths.min() ?? 0)
            if spread <= 3 { f.distractor += 1 }
            let shared = options.map { Set($0.prefix(2)) }
            if shared.count == options.count, shared.allSatisfy({ $0 == shared[0] }) { f.distractor += 1 }
        }

        let recallMarkers = ["属于", "称为", "是指", "组成", "位置", "定义", "由什么", "包括"]
        f.recallOnly = recallMarkers.contains { text.contains($0) } && !f.clinical && f.reasoning == 0
            && !f.application && ["单选", "多选", "填空", "判断"].contains(kind)

        switch kind {
        case "多选": f.kindWeight = 0.4
        case "填空": f.kindWeight = 0.2
        case "名词解释": f.kindWeight = 0.1
        case "简答": f.kindWeight = 0.9
        case "论述": f.kindWeight = 1.2
        default: f.kindWeight = 0
        }
        return f
    }

    public static func assess(prompt: String, options: [String], kind: String) -> Assessment {
        let f = features(prompt: prompt, options: options, kind: kind)
        var score = 1.7
        var reasons: [String] = []
        var signals = 0

        if f.clinical { score += 0.7; reasons.append("临床情境"); signals += 1 }
        if f.reasoning > 0 { let d = min(0.9, Double(f.reasoning) * 0.45); score += d; reasons.append("推理连接词×\(f.reasoning)"); signals += 1 }
        if f.negation { score += 0.3; reasons.append("否定/排除条件"); signals += 1 }
        if f.application { score += 0.5; reasons.append("应用类设问"); signals += 1 }
        if f.multiCondition { score += 0.5; reasons.append("多条件并列"); signals += 1 }
        if f.span >= 2 { score += 0.6; reasons.append("跨知识点鉴别（\(f.span) 类结构）"); signals += 1 }
        if f.distractor > 0 { score += 0.3; reasons.append("干扰项同质"); signals += 1 }
        if f.recallOnly { score -= 0.8; reasons.append("直接识记"); signals += 1 }
        if f.kindWeight != 0 { score += f.kindWeight; reasons.append("题型：\(kind)"); signals += 1 }

        // 组合信号：单看某一项都不足以进综合级，组合出现才提升
        if f.clinical && f.multiCondition { score += 0.5; reasons.append("病例+多条件（组合）") }
        if f.clinical && f.negation && f.span >= 2 { score += 0.4; reasons.append("病例+鉴别+否定（组合）") }

        // 长度只做微调，且明确标注，不单独决定等级
        if f.length > 160 { score += 0.1; reasons.append("长题干（仅微调）") }
        else if f.length < 20 { score -= 0.1; reasons.append("短题干（仅微调）") }

        let clamped = min(5.0, max(1.0, score))
        let level = Int((clamped).rounded())
        let confidence = min(1.0, 0.35 + Double(signals) * 0.15)
        return Assessment(level: level, score: (clamped * 10).rounded() / 10, confidence: confidence,
                          reasons: reasons.isEmpty ? ["无显著特征，按默认理解级"] : reasons,
                          provisional: signals < 2)
    }
}
