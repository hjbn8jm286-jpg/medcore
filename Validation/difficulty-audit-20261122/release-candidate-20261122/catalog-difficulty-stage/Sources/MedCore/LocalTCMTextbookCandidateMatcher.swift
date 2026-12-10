import Foundation
import MedCoreCore

/// Conservative lexical retrieval in one SHA-pinned TCM book, not logical entailment or clinical diagnosis.
enum LocalTCMTextbookCandidateMatcher {
    private static let terms = [
        "阴阳互根","阴阳互藏","阴阳消长","阴阳转化","阴阳格拒","五行相生","五行相克","五行制化","五行相乘","五行相侮",
        "心主血脉","心主神明","肺主宣发","肺主肃降","肺通调水道","脾主运化","脾气散精","脾气主升","脾主统血","肝主疏泄","肝主藏血",
        "肾主藏精","肾不纳气","肾主纳气","三焦水道","津液输布","津液排泄","津液输布障碍","津液排泄障碍",
        "人体之精","精血同源","津血同源","气血关系","气为血之帅","血为气之母","津能载气","气随津脱",
        "十二经脉","十二经别","奇经八脉","十二经筋","十五络脉","手太阴肺经","足少阴肾经","足厥阴肝经","足少阳胆经",
        "体质形成","体质构成","同病异治","异病同治","既病防变","未病先防","治病求本","虚则补之","实则泻之","寒因寒用","热因热用",
        "风邪","燥邪","湿邪","暑邪","火热邪气","瘀血致病","内生五邪","热极生风","真实假虚","真虚假实","气机失调"
    ]
    private static let rejectStem = ["不","非","无","除","错误","否定","相反","患者","患儿","病例","诊断","拟用","应服","剂量","病历"]
    private static let rejectAnswer = ["以上","上述","均","都正确","皆","并非","不是","不属于","不应","错误"]
    private static let rejectSentence = ["并非","不是","不属于","不为","不应","不能","不可","而非","不能说","不等于","勿把","误作","误认为","错误","否定","而不是","假如","有人认为"]
    private static let generic = ["概述","序言","功能","特点","概念","特性","作用","定义","原理","应用","临床","意义","考点","构成","内容","复习","思考","目录","学习","症状","下列","选项","解答","正确","辨析","以上"]
    private static func normalize(_ value: String) -> String { LocalKnowledgeMatcher.normalize(value) }
    private static func distinctiveTerms(stem: String, document: TextbookOriginalPages) -> Set<String> {
        var found = Set(terms.map(normalize).filter(stem.contains))
        // Use actual heading/definition labels only, never token fragments from distractors or arbitrary n-grams.
        for page in document.pages.values {
            for raw in page.components(separatedBy:"\n") where raw.count <= 100 {
                var line=raw.trimmingCharacters(in:.whitespacesAndNewlines)
                if let first=line.firstIndex(where: { $0=="：" || $0==":" || $0=="　" }) {
                    line=String(line[..<first])
                }
                let cleaned=line.replacingOccurrences(of:#"^\s*(?:第[一二三四五六七八九十百0-9]+[章节]|[（(]?[一二三四五六七八九十0-9]+[）).、．])\s*"#,with:"",options:.regularExpression)
                guard (4...16).contains(cleaned.count), cleaned.unicodeScalars.allSatisfy({(0x3400...0x9FFF).contains($0.value)}) else {continue}
                let term=normalize(cleaned)
                guard !generic.contains(where:{term==$0}),stem.contains(term) else { continue }
                found.insert(term)
            }
        }
        return found
    }
    static func candidates(question: Question, document: TextbookOriginalPages, editionID: String, subject: String) -> [VerifiedTextbookLink] {
        guard editionID==LocalIllustratedTextbook.edition, question.catalogEditionID==editionID,
              normalize(subject)=="中医基础理论",
              (1...200).contains(document.pages.count),
              document.pages.values.reduce(0,{$0+$1.utf8.count})<=6_000_000 else { return [] }
        let indices:[Int]
        if question.kind=="单选", question.options.indices.contains(question.answer),
           question.answerIndices==nil || question.answerIndices==[question.answer] {
            indices=[question.answer]
        } else if question.kind=="多选", let selected=question.answerIndices,
                  (2...6).contains(selected.count), Set(selected).count==selected.count,
                  selected.contains(question.answer), selected.allSatisfy(question.options.indices.contains) {
            indices=selected.sorted()
        } else {return []}
        let stem=normalize(question.prompt)
        guard (4...600).contains(stem.count), !rejectStem.contains(where:stem.contains) else { return [] }
        let answers=indices.map { normalize(question.options[$0]) }
        guard Set(answers).count==answers.count, answers.allSatisfy({ (4...160).contains($0.count) && !rejectAnswer.contains(where:$0.contains) }) else {return []}
        let concepts=distinctiveTerms(stem:stem,document:document)
        let usable=answers.map { answer in concepts.filter{ !answer.contains($0) && !$0.contains(answer) }}
        guard usable.allSatisfy({!$0.isEmpty}) else {return []}
        var matches=[Int:VerifiedTextbookLink](), inspected=0
        let fingerprint=VerifiedTextbookLinks.fingerprint(question)
        for page in document.pages.keys.sorted() {
            guard let source=document.pages[page] else {continue}
            for paragraph in source.components(separatedBy:"\n\n") {
                inspected+=1
                guard inspected<=12_000 else{return []}
                guard (10...4_000).contains(paragraph.count) else {continue}
                let plain=normalize(paragraph)
                for i in answers.indices {
                    let answer=answers[i]
                    guard let range=plain.range(of:answer) else {continue}
                    let start=plain.index(range.lowerBound,offsetBy:-150,limitedBy:plain.startIndex) ?? plain.startIndex
                    let end=plain.index(range.upperBound,offsetBy:150,limitedBy:plain.endIndex) ?? plain.endIndex
                    let nearby=String(plain[start..<end])
                    guard usable[i].contains(where:nearby.contains) else {continue}
                    let relevant=paragraph.components(separatedBy:CharacterSet(charactersIn:"。！？；\n")).map(normalize).filter{$0.contains(answer)}
                    guard !relevant.isEmpty,relevant.allSatisfy({ line in !rejectSentence.contains(where:line.contains) }) else {continue}
                    // A second plausible paragraph for any correct component makes the whole answer ambiguous.
                    guard matches[i]==nil else{return []}
                    let anchor=String(paragraph.prefix(35))
                    let link=VerifiedTextbookLink(questionID:question.id,questionHash:fingerprint,edition:editionID,page:page,
                        heading:anchor,anchor:anchor,paragraphHash:VerifiedTextbookLinks.hash(paragraph),automaticCandidate:true,
                        supportNote:"本机同版原文的自动候选；未核验印刷页码或参考答案。")
                    guard (try? VerifiedTextbookLinks.paragraph(link,document:document)) != nil else { return [] }
                    matches[i]=link
                }
            }
        }
        guard matches.count==answers.count else {return []}
        var existing=Set<String>()
        return answers.indices.compactMap { matches[$0] }.filter {existing.insert("\($0.page):\($0.paragraphHash)").inserted}
    }
}
