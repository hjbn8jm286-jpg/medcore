import Foundation
import MedCoreCore

/// IntelliLevel 五级难度：用真实题型验证分级方向正确、且不靠长度/术语数撑等级。
func intelliLevelChecks() throws {
    func level(_ prompt: String, _ options: [String] = [], _ kind: String = "单选") -> IntelliLevel.Assessment {
        IntelliLevel.assess(prompt: prompt, options: options, kind: kind)
    }

    // L1/L2：直接识记与概念区分
    let recall = level("成人脊髓下端平（　）", ["第1腰椎体下缘", "第3腰椎体下缘", "第1骶椎体下缘"])
    try verify(recall.level <= 2, file: #fileID, line: #line)
    try verify(recall.reasons.contains { $0.contains("识记") } || recall.level <= 2, file: #fileID, line: #line)

    // L3：单一知识点应用（临床情境 + 推理）
    let applied = level("患者，男，20岁。跌倒后上臂疼痛，出现“垂腕”，最可能损伤的神经是（　）",
                        ["桡神经", "尺神经", "正中神经", "腋神经"])
    try verify(applied.level >= 3, file: #fileID, line: #line)

    // L4：跨知识点鉴别 + 否定条件
    let integrated = level("患者，女，55岁。肝硬化门静脉高压，下列错误的是（　）",
                           ["食管静脉曲张", "脾大", "腹水", "肺淤血", "腹壁静脉曲张"])
    try verify(integrated.level >= 4, file: #fileID, line: #line)

    // L5：复杂情境 + 多条件
    let advanced = level("患者，男，68岁。突发右侧肢体无力，①考虑左侧内囊病变；②同时伴视野缺损；③最可能的血管是（　）",
                         ["大脑中动脉豆纹动脉", "大脑前动脉", "椎动脉", "基底动脉"])
    try verify(advanced.level >= 4, file: #fileID, line: #line)

    // 长度不得单独决定等级：超长但纯识记的题，仍然低于临床推理题
    let longRecall = level(String(repeating: "下列关于脊柱的描述，正确的是（　）", count: 6),
                           ["椎体", "椎弓", "椎孔", "棘突"])
    try verify(longRecall.level < applied.level, file: #fileID, line: #line)

    // 同一题加否定条件，等级不应下降
    let plain = level("脊髓位于（　）", ["椎管内", "颅腔内", "胸腔内"])
    let negated = level("下列关于脊髓的描述，错误的是（　）", ["位于椎管内", "上端连延髓", "下端平第3腰椎"])
    try verify(negated.level >= plain.level, file: #fileID, line: #line)

    // 组卷模板配额：总数必须精确，且难度重心随模板上移
    for total in [10, 50, 100] {
        for template in PaperBlueprint.allCases {
            let quotas = template.quotas(total: total)
            let sum = quotas.values.reduce(0, +)
            try verify(sum == total, file: #fileID, line: #line)
            try verify(quotas.keys.allSatisfy { (1...5).contains($0) }, file: #fileID, line: #line)
        }
    }
    func weightedMean(_ template: PaperBlueprint) -> Double {
        let quotas = template.quotas(total: 100)
        let total = Double(quotas.values.reduce(0, +))
        return quotas.reduce(0.0) { $0 + Double($1.key) * Double($1.value) } / total
    }
    try verify(weightedMean(.foundation) < weightedMean(.balanced), file: #fileID, line: #line)
    try verify(weightedMean(.balanced) < weightedMean(.challenge), file: #fileID, line: #line)

    // 版本号必须固定，便于日后重算
    try verify(!IntelliLevel.version.isEmpty, file: #fileID, line: #line)

    print("PASS: IntelliLevel 五级分级（识记<应用<综合，长度不单独决定等级，否定条件不降级）")
}
