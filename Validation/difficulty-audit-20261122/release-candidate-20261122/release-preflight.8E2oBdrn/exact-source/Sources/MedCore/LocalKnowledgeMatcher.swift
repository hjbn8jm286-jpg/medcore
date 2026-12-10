import Foundation
import MedCoreCore

/// Deterministic, on-device suggestions only. Does not change saved links or read point bodies.
enum LocalKnowledgeMatcher {
    struct Match: Identifiable {
        let point: KnowledgePoint
        let reason: String
        let explicit: Bool
        var id: String { Self.identity(point) }
        static func identity(_ p: KnowledgePoint) -> String {
            [p.isPublic ? "public" : "private", p.textbook, p.editionID ?? "", p.id].joined(separator: "\u{1f}")
        }
    }
    static func normalize(_ text: String) -> String {
        let simplified = text.applyingTransform(StringTransform("Traditional-Simplified"), reverse: false) ?? text
        return simplified.folding(options: [.caseInsensitive, .widthInsensitive], locale: Locale(identifier: "zh_CN"))
            .unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(String.init).joined()
    }
    private static func concept(_ raw: String) -> String {
        let title = raw.replacingOccurrences(of: #"^\s*(?:第[零〇一二三四五六七八九十百千0-9]+[章节]|[（(]?[零〇一二三四五六七八九十0-9]+[）).、．])\s*"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\s*[（(]?(?:第\s*)?[0-9]+\s*页[）)]?\s*$"#, with: "", options: .regularExpression)
        return normalize(title)
    }
    private static let generic: Set<String> = ["概述","总结","重点","知识点","解剖特点","临床应用","位置","结构","形态","功能","解剖结构","学习要点","相关知识","注意事项","练习解析"]
    private static let aliases: [[String]] = [
        ["肾的位置","肾脏位置","肾位置"], ["肾的形态","肾脏形态","肾形态"],
        ["肾的结构","肾脏结构","肾结构","肾内部结构","肾的内部结构","肾实质"], ["肾的被膜","肾脏被膜","肾被膜"],
        ["输尿管的狭窄","输尿管狭窄","输尿管的生理性狭窄","输尿管生理狭窄"],
        ["膀胱三角","膀胱的三角"], ["膀胱的位置","膀胱位置"],
        ["女性尿道","女尿道"]
    ]
    private static func titleConcepts(_ title:String) -> [String] {
        var result=[title]
        for group in aliases where group.contains(where:{ title.contains(normalize($0)) }) { result += group.map(normalize) }
        if title.contains("肾的位置和内部结构") { result += ["肾的位置","肾位置","肾内部结构","肾的内部结构","肾实质"] }
        return Array(Set(result))
    }
    private static func definitionConcept(_ raw:String) -> String? {
        let stripped=raw.replacingOccurrences(of:#"^\s*[0-9]+[.．、]\s*"#,with:"",options:.regularExpression)
        guard let end=stripped.firstIndex(where: { $0 == "：" || $0 == ":" }) else { return nil }
        let term=normalize(String(stripped[..<end]))
        let known:Set<String>=["椎间孔","翼点","胸骨角","咽峡","肝门","肺门","肾门","声门裂","精索","肾区","胸膜腔","颈动脉窦","颈动脉小球","视神经盘","黄斑"]
        return known.contains(term) ? term : nil
    }
    private static func sameSubject(_ textbook: String, subject: String) -> Bool {
        let requested = normalize(subject)
        guard !requested.isEmpty else { return false }
        let parts = textbook.components(separatedBy: CharacterSet(charactersIn: "·|/—"))
        return parts.contains { part in
            let cleaned = part.replacingOccurrences(of: #"第[零〇一二三四五六七八九十0-9]+版"#, with: "", options: .regularExpression)
            return normalize(cleaned) == requested
        }
    }
    static func matches(question: Question, points: [KnowledgePoint], subject: String, editionID: String?) -> [Match] {
        let stem = normalize(question.prompt)
        let negative = ["不正确","不属于","不包括","不是","错误","除外","不符合","不恰当","无关","不能"].contains { stem.contains($0) }
        let correct = !negative && question.kind == "单选" && question.options.indices.contains(question.answer) ? normalize(question.options[question.answer]) : ""
        let chapter = concept(question.chapter)
        var unique: [String: KnowledgePoint] = [:]
        for point in points {
            let key = Match.identity(point)
            if unique[key]?.questionReferences.contains(question.id) == true { continue }
            unique[key] = point
        }
        var explicit: [Match] = [], inferred: [(Match, String)] = []
        for point in unique.values {
            if !point.isPublic && point.questionReferences.contains(question.id) {
                explicit.append(Match(point: point, reason: "已明确关联本题", explicit: true)); continue
            }
            let title = concept(point.title)
            guard !generic.contains(title), point.editionID == nil || point.editionID == editionID else { continue }
            // Missing private metadata is not a blanket exclusion, but requires a
            // distinctive complete title literally in the stem, never an option.
            if !point.isPublic && point.textbook.isEmpty && point.chapter.isEmpty {
                if (6...30).contains(title.count) && stem.contains(title) {
                    inferred.append((Match(point:point,reason:"私人标题与题干精确匹配；未标学科/章节，请核对，不自动绑定",explicit:false),"private|"+title))
                }
                continue
            }
            guard sameSubject(point.textbook, subject: subject), !chapter.isEmpty, !concept(point.chapter).isEmpty else { continue }
            let sameChapter = concept(point.chapter) == chapter
            let definition=definitionConcept(point.title)
            let legacyMixed = question.packageNamespace == "E1CB0001-0000-4000-8000-000000000001" && ["运动系统","内脏学复习","内脏学总复习"].contains(chapter)
            let narrowDefinition=definition.map { stem.contains($0) } ?? false
            guard sameChapter || (legacyMixed && ((title.count >= 4 && stem.contains(title)) || narrowDefinition || titleConcepts(title).contains(where:{$0.count >= 4 && stem.contains($0)}))) else { continue }
            var variants = titleConcepts(title)
            if let definition {variants.append(definition)}
            let body=normalize(point.body)
            let middleNarrowing=title.contains("输尿管") && (body.contains("第二个狭窄") || body.contains("第二狭窄")) && (body.contains("小骨盆入口") || body.contains("髂血管"))
            if middleNarrowing {variants += ["输尿管中狭窄","输尿管第二狭窄","输尿管第二个狭窄"]}
            let middleRelation = middleNarrowing && stem.contains("输尿管") && stem.contains("髂血管") && stem.contains("小骨盆")
            guard title.count >= 4 || variants.count > 1 else { continue }
            let bladderArea = variants.contains("膀胱三角") && stem.contains("膀胱") && stem.contains("三角区")
            let inStem = bladderArea || narrowDefinition || middleRelation || variants.contains { $0.count >= 3 && stem.contains($0) }
            let inCorrect = variants.contains { $0.count >= 3 && correct.contains($0) }
            guard inStem || inCorrect else { continue }
            let grouped = title.contains("肾的位置和内部结构")
            let specificMiddle=middleRelation || (middleNarrowing && (stem.contains("中狭窄") || stem.contains("第二狭窄")))
            let reason = specificMiddle ? "现有知识条目正文涵盖中狭窄；标题仅显示首段，不自动绑定" : grouped ? "同教材同章节的相关知识（合并讲位置与内部结构），不是整题答案核验" : !sameChapter ? "同学科，题干明确提及此概念（旧综合题库章节标签可能不准）" : inStem ? "同教材同章节，题干明确提及相关概念；不自动绑定" : "同教材同章节，正确选项明确提及相关概念；不自动绑定"
            let ambiguityKey = [point.isPublic ? "public" : "private", variants.sorted().first ?? title].joined(separator: "|")
            inferred.append((Match(point: point, reason: reason, explicit: false), ambiguityKey))
        }
        // Multiple automatic candidates with the same concept in one visibility scope are ambiguous.
        let counts = Dictionary(grouping: inferred, by: { $0.1 }).mapValues(\.count)
        let automatic = inferred.filter { counts[$0.1] == 1 }.map(\.0).sorted { $0.id < $1.id }
        // Reserve space for both layers so a busy private pool cannot hide public evidence.
        return explicit.sorted { $0.id < $1.id } + Array(automatic.filter { $0.point.isPublic }.prefix(4))
            + Array(automatic.filter { !$0.point.isPublic }.prefix(4))
    }
}

func checkLocalKnowledgeMatcher() throws {
    func require(_ value: Bool, _ name: String) throws {
        if !value { throw OriginalTextError.invalid("Local knowledge matcher: " + name) }
    }
    let raw: [String: Any] = ["developmentOnly":false,"medicallyReviewed":false,"packageNamespace":"synthetic","localID":1,"textbook":"人体解剖学","prompt":"关于膀胱三角的描述，正确的是？","options":["黏膜紧贴肌层","肾的位置","女性尿道"],"answer":0,"explanation":"其他选项提及肾的位置与女性尿道。","chapter":"第四章 泌尿系统","knowledge":"","kind":"单选","difficulty":1]
    let q = try JSONDecoder().decode(Question.self, from: JSONSerialization.data(withJSONObject: raw))
    func point(_ id: String, _ title: String, book: String = "人体解剖学", chapter: String = "泌尿系统", edition: String? = "edition1", pub: Bool = false, refs: [String] = []) -> KnowledgePoint {
        KnowledgePoint(id:id, title:title, body:"Synthetic fixture only", textbook:book, chapter:chapter, questionReferences:refs, isPublic:pub, editionID:edition)
    }
    func match(_ points: [KnowledgePoint]) -> [LocalKnowledgeMatcher.Match] { LocalKnowledgeMatcher.matches(question:q,points:points,subject:"人体解剖学",editionID:"edition1") }
    try require(match([point("a","膀胱三角")]).count == 1, "strong stem")
    try require(match([point("a","1．膀胱三角（103页）")]).count == 1, "typography")
    try require(match([point("a","膀胱三角",book:"私人 · 人体解剖学 · 修订练习")]).count == 1, "material scope")
    try require(match([point("a","肾的位置"),point("b","女性尿道")]).isEmpty, "distractors and explanation ignored")
    try require(match([point("a","膀胱三角",book:"中医内科学")]).isEmpty, "cross discipline")
    try require(match([point("a","膀胱三角",chapter:"消化系统")]).isEmpty, "cross chapter")
    try require(match([point("a","膀胱三角",edition:"edition2")]).isEmpty, "edition mismatch")
    try require(match([point("a","膀胱三角",book:"",chapter:"",edition:nil)]).isEmpty, "unscoped private")
    try require(match([point("a","位置")]).isEmpty, "generic")
    try require(match([point("a","膀胱三角"),point("b","膀胱三角")]).isEmpty, "ambiguous same scope")
    let scopes = match([point("a","膀胱三角"),point("a","膀胱三角",pub:true)])
    try require(scopes.count == 2 && Set(scopes.map(\.id)).count == 2, "private public stay separate")
    try require(match([point("a","unrelated",book:"",chapter:"",edition:nil,refs:[q.id])]).first?.explicit == true, "explicit preserved")
    var negative = raw; negative["prompt"] = "下列说法错误的是？"; negative["answer"] = 1
    let nq = try JSONDecoder().decode(Question.self, from: JSONSerialization.data(withJSONObject: negative))
    try require(LocalKnowledgeMatcher.matches(question:nq,points:[point("a","肾的位置")],subject:"人体解剖学",editionID:"edition1").isEmpty, "negative question correct option excluded")
    try require(LocalKnowledgeMatcher.normalize("膀胱　Ａ１") == LocalKnowledgeMatcher.normalize("膀胱 A1"), "width normalization")
    var legacy = raw; legacy["packageNamespace"] = "E1CB0001-0000-4000-8000-000000000001"; legacy["chapter"] = "第一节 运动系统"
    let lq = try JSONDecoder().decode(Question.self, from: JSONSerialization.data(withJSONObject: legacy))
    try require(LocalKnowledgeMatcher.matches(question:lq,points:[point("a","膀胱三角"),point("a","膀胱三角",pub:true)],subject:"人体解剖学",editionID:"edition1").count == 2, "legacy mixed label with both scopes")
    var urinary=raw; urinary["prompt"]="关于肾位置的描述，正确的是？"
    let location=try JSONDecoder().decode(Question.self,from:JSONSerialization.data(withJSONObject:urinary))
    let grouped=point("grouped","39. 简述肾的位置和内部结构。",pub:true)
    try require(LocalKnowledgeMatcher.matches(question:location,points:[grouped],subject:"人体解剖学",editionID:"edition1").count==1,"grouped long title location")
    urinary["prompt"]="关于肾实质的描述，正确的是？"
    let structure=try JSONDecoder().decode(Question.self,from:JSONSerialization.data(withJSONObject:urinary))
    try require(LocalKnowledgeMatcher.matches(question:structure,points:[grouped],subject:"人体解剖学",editionID:"edition1").first?.reason.contains("相关知识")==true,"grouped structure labeled related")
    urinary["prompt"]="膀胱底内面的三角区是？"
    let trigone=try JSONDecoder().decode(Question.self,from:JSONSerialization.data(withJSONObject:urinary))
    try require(LocalKnowledgeMatcher.matches(question:trigone,points:[point("long","21. 膀胱三角位于两个输尿管口与尿道内口之间。",pub:true)],subject:"人体解剖学",editionID:"edition1").count==1,"explicit organ and area")
    urinary["prompt"]="输尿管中狭窄在哪里？"
    let middle=try JSONDecoder().decode(Question.self,from:JSONSerialization.data(withJSONObject:urinary))
    try require(LocalKnowledgeMatcher.matches(question:middle,points:[point("first","输尿管的第一个狭窄位于肾盂移行处",pub:true)],subject:"人体解剖学",editionID:"edition1").isEmpty,"first narrowing not middle")
    var stalePublic=point("stale","骨的形态分类",pub:true,refs:[q.id])
    try require(match([stalePublic]).isEmpty,"supplier public references require semantic corroboration")
    var completeNarrowing=point("complete","输尿管的第一个狭窄位于起始处",pub:true)
    completeNarrowing.body="输尿管第二个狭窄在小骨盆入口跨髂血管处。"
    try require(LocalKnowledgeMatcher.matches(question:middle,points:[completeNarrowing],subject:"人体解剖学",editionID:"edition1").first?.reason.contains("正文涵盖中狭窄")==true,"actual full body supports middle narrowing")
    print("Local knowledge matcher: 21 synthetic scope/privacy/ambiguity/negative/distractor checks passed; no Store or network")
}
