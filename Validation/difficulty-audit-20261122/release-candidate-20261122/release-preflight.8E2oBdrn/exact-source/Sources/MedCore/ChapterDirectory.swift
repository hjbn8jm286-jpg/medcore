import Foundation
import MedCoreCore

enum ChapterDirectory {
    struct Entry {
        let title: String
        let aliases: [String]
        let sections: [String]
    }
    static let anatomyEdition = UUID(uuidString: "E1CB0001-0000-4000-8000-000000000002")!
    static let anatomy = [
        Entry(title: "绪论", aliases: ["绪论"], sections: []),
        Entry(title: "第一章 运动系统", aliases: ["运动系统", "第一节 运动系统"], sections: ["概述", "骨学", "关节学", "肌学"]),
        Entry(title: "第二章 消化系统", aliases: ["消化系统"], sections: ["概述", "消化管", "消化腺", "腹膜"]),
        Entry(title: "第三章 呼吸系统", aliases: ["呼吸系统"], sections: ["概述", "肺外呼吸道", "肺", "胸膜和纵隔"]),
        Entry(title: "第四章 泌尿系统", aliases: ["泌尿系统"], sections: ["概述", "肾", "输尿管", "膀胱", "尿道"]),
        Entry(title: "第五章 生殖系统", aliases: ["生殖系统"], sections: ["概述", "男性生殖系统", "女性生殖系统"]),
        Entry(title: "第六章 循环系统", aliases: ["循环系统", "循环系统知识点"], sections: ["概述", "心血管系统", "淋巴系统"]),
        Entry(title: "第七章 内分泌系统", aliases: ["内分泌系统"], sections: ["概述", "内分泌腺"]),
        Entry(title: "第八章 感觉器", aliases: ["感觉器", "感觉器知识点"], sections: ["概述", "视器", "前庭蜗器"]),
        Entry(title: "第九章 神经系统", aliases: ["神经系统"], sections: ["概述", "脊髓和脊神经", "脑和脑神经", "传导通路", "内脏神经系统", "脊髓和脑的被膜", "脑室和脑脊液", "脊髓和脑的血管"])
    ]
    static func sectionNumber(_ index: Int) -> String {
        let number = NumberFormatter()
        number.locale = Locale(identifier: "zh_CN")
        number.numberStyle = .spellOut
        return number.string(from: NSNumber(value: index + 1)) ?? String(index + 1)
    }
    static func title(_ resource: InstalledResource) -> String {
        let raw = resource.chapterTitle ?? "整本教材包"
        guard resource.textbookID == anatomyEdition else { return raw }
        if resource.id == UUID(uuidString: "E1CB0001-0000-4000-8000-000000000001") { return "跨章节综合题库" }
        if raw.contains("肌学补充题") { return "第一章 运动系统 · 第四节 肌学" }
        if raw == "感觉器与内分泌系统" { return "综合复习 · 感觉器与内分泌系统" }
        if ["内脏学", "内脏学总复习"].contains(raw) { return "综合复习 · 内脏学" }
        return anatomy.first { $0.aliases.contains(raw) }?.title ?? raw
    }
    static func bare(_ title: String) -> String {
        title.replacingOccurrences(of: #"^第[零〇一二三四五六七八九十百千0-9]+[章节]\s*"#, with: "", options: .regularExpression)
    }
    static func practiceLabel(_ raw: String, edition: UUID?) -> String {
        let label = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard edition == anatomyEdition else { return label }
        if let entry = anatomy.first(where: { $0.title == label || $0.aliases.contains(label) }) { return entry.title }
        switch label {
        case "第一节 运动系统": return "第一章 运动系统"
        case "内脏学复习", "循环系统复习", "感觉器内分泌复习": return "综合复习 · " + label
        default: return label
        }
    }

    // Map reviewed topic labels to sections within their own chapter.
    static func sectionTitle(topic: String, chapter: String, subject: String, edition: UUID?, catalogEdition: String? = nil) -> String? {
        if edition != anatomyEdition {
            let versions = ApprovedTextbook.books[subject] ?? []
            guard let version = versions.first(where: { $0.editionID == catalogEdition || $0.editionID.caseInsensitiveCompare(edition?.uuidString ?? "") == .orderedSame }) else { return nil }
            let rows = version.chapters.filter { $0.title == chapter || bare($0.title) == bare(chapter) }
            guard rows.count == 1 else { return nil }
            let candidates = rows[0].sections
            if catalogEdition == LocalTextbookOriginal.edition, rows[0].title == "绪论" {
                func topicCore(_ value: String) -> String { value.replacingOccurrences(of: #"^[一二三四五六七八九十]+[、．.]\s*"#, with: "", options: .regularExpression) }
                return candidates.first(where: { topicCore($0) == topicCore(topic) })
            }
            if let exact = candidates.first(where: { $0 == topic || bare($0) == bare(topic) }) { return exact }
            let matching = candidates.filter { bare($0).count >= 2 && topic.contains(bare($0)) }
            return matching.count == 1 ? matching[0] : nil
        }
        guard let entry = anatomy.first(where: { $0.title == chapter || $0.aliases.contains(chapter) }) else { return nil }
        let aliases: [String:[String]] = [
            "概述":["总论","呼吸系统组成","内分泌系统"],
            "消化管":["口腔","味蕾","舌","咽","食管","胃","肠","消化管壁","消化道","梨状隐窝","腭扁桃体"],
            "消化腺":["腮腺","肝","胰","胆囊"], "腹膜":["网膜"],
            "肺外呼吸道":["鼻","气管","喉"], "胸膜和纵隔":["胸膜","纵隔"],
            "男性生殖系统":["男性","射精管","精索","睾丸","输精管","前列腺"],
            "女性生殖系统":["女性","子宫","卵巢","输卵管"],
            "淋巴系统":["淋巴","胸导管","乳糜池","脾"],
            "心血管系统":["心","房间隔","动脉","静脉","冠状窦","腹腔干","动脉弓","掌浅弓","掌深弓"],
            "内分泌腺":["内分泌器官","垂体","松果体","甲状腺","甲状旁腺","肾上腺"],
            "视器":["眼","房水","角膜","晶状体","视网膜"], "前庭蜗器":["听","迷路","耳","鼓膜","位置觉"],
            "脊髓和脊神经":["脊髓","脊神经"], "脑和脑神经":["脑","脑神经"],
            "内脏神经系统":["内脏神经"], "脊髓和脑的被膜":["被膜","脑脊膜"],
            "脑室和脑脊液":["脑室","脑脊液"], "脊髓和脑的血管":["血管"]
        ]
        func label(_ index: Int) -> String { "第" + sectionNumber(index) + "节 " + entry.sections[index] }
        if let i = entry.sections.indices.first(where: { topic == entry.sections[$0] || topic == label($0) }) { return label(i) }
        if let i = entry.sections.indices.first(where: { (aliases[entry.sections[$0]] ?? []).contains(topic) }) { return label(i) }
        return entry.sections.indices.first { index in
            ([entry.sections[index]] + (aliases[entry.sections[index]] ?? [])).contains { topic.contains($0) }
        }.map(label)
    }

    static func practicePath(_ question: Question, edition: UUID?) -> String {
        let chapter = practiceLabel(question.chapter, edition: edition)
        var topic = question.knowledge
        if edition == anatomyEdition, let entry = anatomy.first(where: { $0.title == chapter }) {
            let name = topic == "总论" ? "概述" : topic == "胸膜与纵隔" ? "胸膜和纵隔" : topic
            if let index = entry.sections.firstIndex(of: name) {
                topic = "第" + sectionNumber(index) + "节 " + name
            }
        }
        return [chapter, topic].filter { !$0.isEmpty }.joined(separator: " / ")
    }

    static func precedes(_ lhs: String, _ rhs: String) -> Bool {
        func rank(_ name: String) -> Int {
            if ["绪论", "序论", "导论", "前言"].contains(name.trimmingCharacters(in: .whitespacesAndNewlines)) { return -1 }
            if name.hasPrefix("综合复习") { return Int.max }
            let digits = name.drop(while: { $0.isWhitespace || $0 == "第" }).prefix {
                $0.isNumber || "十百千万零〇两".contains($0)
            }
            if let number = Int(digits) { return number }
            if !digits.isEmpty {
                let formatter = NumberFormatter()
                formatter.locale = Locale(identifier: "zh_CN")
                formatter.numberStyle = .spellOut
                if let number = formatter.number(from: String(digits)) { return number.intValue }
            }
            return Int.max - 1
        }
        let a = rank(lhs), b = rank(rhs)
        return a == b ? lhs.localizedStandardCompare(rhs) == .orderedAscending : a < b
    }
}
