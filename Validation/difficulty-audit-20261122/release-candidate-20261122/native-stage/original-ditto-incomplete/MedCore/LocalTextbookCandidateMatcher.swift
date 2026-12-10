import Foundation
import MedCoreCore

/// On-device retrieval candidates, NEVER an assertion that an answer was verified.
/// The caller must establish the selected book's edition before calling this API.
enum LocalTextbookCandidateMatcher {
    private static func normalized(_ value: String) -> String {
        LocalKnowledgeMatcher.normalize(value)
    }
    // Specific anatomical concepts, not question IDs or preassigned paragraph pairs.
    // Short generic terms (结构/位置/神经/动脉/上方) deliberately do not qualify.
    private static let concepts = [
        "肾实质", "肾锥体", "肾皮质", "肾髓质", "肾筋膜", "肾的位置", "肾位置", "肾蒂", "肾门",
        "输尿管", "膀胱三角", "膀胱壁", "女性尿道", "男性尿道", "子宫动脉", "子宫颈",
        "胃小弯", "胃大弯", "十二指肠", "空肠", "回肠", "阑尾", "肝门静脉", "胆总管", "胰管",
        "左心房", "右心房", "左心室", "右心室", "二尖瓣", "三尖瓣", "冠状动脉", "主动脉弓",
        "肺动脉", "肺静脉", "胸膜腔", "胸膜隐窝", "肋膈隐窝", "声门裂", "主支气管",
        "肩关节", "肘关节", "髋关节", "膝关节", "踝关节", "椎间盘", "坐骨神经", "桡神经", "正中神经", "尺神经",
        "视神经", "动眼神经", "三叉神经", "面神经", "迷走神经", "舌下神经", "内囊", "蛛网膜下隙",
        "视网膜", "角膜", "晶状体", "鼓膜", "鼓室", "咽鼓管", "甲状腺", "甲状旁腺", "肾上腺", "垂体"
    ]
    // Retrieval is not logical negation reasoning. Reject even uncommon negative
    // constructions (e.g. 不与/非经/无须) rather than infer from their chosen answer.
    private static let negative = ["不", "非", "无", "除", "错误"]

    private static func documentConcepts(_ document: TextbookOriginalPages, stem: String) -> [String] {
        let generic = ["概述", "结构", "位置", "形态", "功能", "临床", "学习", "总结", "思考", "练习", "重点", "目录", "答案", "相关", "解剖特点", "组成", "分部"]
        var found = Set<String>()
        for page in document.pages.values {
            for raw in page.components(separatedBy: "\n").prefix(2_000) {
                let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                // Only explicit short headings or definition labels, not arbitrary ngrams.
                let label: String
                if let colon = line.firstIndex(where: { $0 == "：" || $0 == ":" }) {
                    label = String(line[..<colon])
                } else {
                    guard line.count <= 24, !line.contains("。"), !line.contains("，") else { continue }
                    label = line
                }
                let cleaned = label.replacingOccurrences(of: #"^\s*(?:第[一二三四五六七八九十百0-9]+[章节]|[（(]?[一二三四五六七八九十0-9]+[）).、．])\s*"#, with: "", options: .regularExpression)
                guard (4...12).contains(cleaned.count), cleaned.unicodeScalars.allSatisfy({ (0x3400...0x9FFF).contains($0.value) }) else { continue }
                let term = normalized(cleaned)
                guard !generic.contains(where: term.contains), stem.contains(term) else { continue }
                found.insert(term)
            }
        }
        return found.sorted()
    }

    static func candidates(question: Question, document: TextbookOriginalPages, editionID: String, subject: String) -> [VerifiedTextbookLink] {
        guard editionID == "9787524700302", normalized(subject) == "人体解剖学",
              question.kind == "单选", question.options.indices.contains(question.answer),
              question.answerIndices == nil || question.answerIndices == [question.answer],
              document.pages.count <= 600, document.pages.values.reduce(0, { $0 + $1.utf8.count }) <= 6_000_000 else { return [] }
        let stem = normalized(question.prompt)
        guard !negative.contains(where: stem.contains) else { return [] }
        let answer = normalized(question.options[question.answer])
        guard (4...180).contains(answer.count), !["以上", "上述", "均正确", "都正确", "均不", "皆", "不是", "不属于"].contains(where: answer.contains) else { return [] }
        // Require an independent stem concept: one merely repeated in the correct
        // answer is not independent corroboration of a matching paragraph.
        let stemConcepts = (concepts.map(normalized) + documentConcepts(document, stem: stem)).filter { stem.contains($0) && !answer.contains($0) }
        guard !stemConcepts.isEmpty else { return [] }
        var matches = [VerifiedTextbookLink]()
        var inspected = 0
        for pageNumber in document.pages.keys.sorted() {
            guard let page = document.pages[pageNumber] else { continue }
            for paragraph in page.components(separatedBy: "\n\n") {
                inspected += 1
                guard inspected <= 12_000 else { return [] }
                guard (10...4_000).contains(paragraph.count) else { continue }
                let text = normalized(paragraph)
                guard let answerRange = text.range(of: answer) else { continue }
                let start = text.index(answerRange.lowerBound, offsetBy: -180, limitedBy: text.startIndex) ?? text.startIndex
                let end = text.index(answerRange.upperBound, offsetBy: 180, limitedBy: text.endIndex) ?? text.endIndex
                let nearby = String(text[start..<end])
                guard stemConcepts.contains(where: nearby.contains) else { continue }
                // A literal answer embedded in a negated/contrasted sentence must
                // not look like evidence. Conservative rejection, not entailment.
                let sentences = paragraph.components(separatedBy: CharacterSet(charactersIn: "。！？；\n"))
                let relevant = sentences.filter { normalized($0).contains(answer) }
                guard !relevant.isEmpty, relevant.allSatisfy({ sentence in
                    let n = normalized(sentence)
                    return !["并非", "不是", "不为", "不位于", "不经过", "不通过", "错误", "误认为", "而非", "不能"].contains(where: n.contains)
                }) else { continue }
                let anchor = String(paragraph.prefix(32))
                guard !anchor.isEmpty else { continue }
                let link = VerifiedTextbookLink(questionID: question.id, questionHash: VerifiedTextbookLinks.fingerprint(question), edition: editionID,
                    page: pageNumber, heading: anchor, anchor: anchor, paragraphHash: VerifiedTextbookLinks.hash(paragraph))
                guard (try? VerifiedTextbookLinks.paragraph(link, document: document)) != nil else { continue }
                matches.append(link)
                // Two exact-looking paragraphs are ambiguous; never choose a page
                // based only on its order in the book.
                if matches.count > 1 { return [] }
            }
        }
        return matches
    }
}

func checkLocalTextbookCandidateMatcher() throws {
    func require(_ ok: Bool, _ name: String) throws { if !ok { throw OriginalTextError.invalid("Textbook candidate: " + name) } }
    func question(_ prompt: String = "关于肾实质，正确的是", _ answer: String = "肾柱是伸入肾锥体之间的皮质", id: Int = 98765) throws -> Question {
        let object: [String: Any] = ["developmentOnly":true,"medicallyReviewed":false,"chapter":"第四章 泌尿系统","knowledge":"","difficulty":1,"localID":id,"textbook":"人体解剖学 · 新增练习","packageNamespace":"future-fixture","prompt":prompt,"options":[answer,"颈动脉窦位于颈总动脉分叉处"],"answer":0,"answerIndices":[0],"explanation":"","kind":"单选"]
        return try JSONDecoder().decode(Question.self, from: JSONSerialization.data(withJSONObject: object))
    }
    let q = try question()
    let paragraph = "肾实质分为皮质和髓质。肾柱是伸入肾锥体之间的皮质。"
    let doc = try TextbookOriginalPages(text: "第99页\n肾的结构\n\n" + paragraph)
    func find(_ q: Question, _ d: TextbookOriginalPages, edition: String = "9787524700302", subject: String = "人体解剖学") -> [VerifiedTextbookLink] {
        LocalTextbookCandidateMatcher.candidates(question: q, document: d, editionID: edition, subject: subject)
    }
    let result = find(q, doc)
    try require(result.count == 1 && result[0].page == 99, "future unknown ID")
    try require(try VerifiedTextbookLinks.paragraph(result[0], document: doc) == paragraph, "exact paragraph resolver")
    try require(find(q, doc, edition: "9787513269025").isEmpty, "wrong edition")
    try require(find(q, doc, subject: "生理学").isEmpty, "wrong subject")
    try require(find(try question("关于肾实质，错误的是"), doc).isEmpty, "negative prompt")
    let negativeHeart = try question("下列结构中哪个不与右心房相通()", "肺静脉口", id: 146)
    let heartDoc = try TextbookOriginalPages(text: "第124页\n左心房位于右心房的左后方，入口均为肺静脉口。")
    try require(find(negativeHeart, heartDoc).isEmpty, "actual uncommon negative 不与 must not infer from correct choice")
    try require(find(try question("关于肾实质，正确的是", "完全不存在的结构描述"), doc).isEmpty, "absent answer")
    let ambiguous = try TextbookOriginalPages(text: "第99页\n" + paragraph + "\n第100页\n" + paragraph)
    try require(find(q, ambiguous).isEmpty, "ambiguous paragraphs")
    let contradiction = try TextbookOriginalPages(text: "第99页\n肾实质。\n\n误认为肾柱是伸入肾锥体之间的皮质，肾实质不是这样。")
    try require(find(q, contradiction).isEmpty, "negated answer mention")
    let distractor = try TextbookOriginalPages(text: "第99页\n肾实质。颈动脉窦位于颈总动脉分叉处。")
    try require(find(q, distractor).isEmpty, "distractor not searched")
    let first = try TextbookOriginalPages(text: "第1页\n" + paragraph)
    try require(find(q, first).first?.page == 1, "genuine exact page one is allowed")
    try require(find(try question("关于肾实质，正确的是", "不存在的完整答案"), first).isEmpty, "absent never falls back to page one")
    let future = try question("关于锁骨下动脉，正确的是", "左侧起自主动脉弓", id: 99999)
    let futureDoc = try TextbookOriginalPages(text: "第55页\n一、锁骨下动脉\n\n锁骨下动脉：左侧起自主动脉弓。")
    try require(find(future, futureDoc).first?.page == 55, "future concept extracted from actual definition")
    let generic = try question("关于临床应用，正确的是", "左侧起自主动脉弓")
    try require(find(generic, try TextbookOriginalPages(text: "第55页\n临床应用：左侧起自主动脉弓。")).isEmpty, "generic heading not a concept")
    print("Local textbook candidates: 14 synthetic scope/future-concept/unknown-ID/negative/absent/ambiguity/contradiction/distractor/resolver checks passed")
}
