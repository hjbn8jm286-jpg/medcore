import Foundation
import NaturalLanguage

public enum MedicalSearch {
    private struct Term {
        let names: [String]
        let phonetic: String
        let initials: String
        let domain: Int
    }

    private static let terms: [Term] = [
        ["翼点","翼腭窝","椎间孔","三角肌","肺|肺脏","支气管肺段|肺段","肺外呼吸道","胸膜与纵隔|胸膜和纵隔","消化管","消化腺","肩关节|肩膀","肌肉|肌群|肌肉群","外展|外展运动","肘关节|胳膊肘","膝关节|膝盖","髌骨|膝盖骨","外踝|外脚踝","肱骨","桡骨|挠骨","髋关节|髋骨关节","肾盂|肾孟","输尿管","膀胱","主动脉","十二指肠","甲状腺","脑神经|颅神经","胸骨角","膈肌|横膈膜","运动系统","骨学","关节学","肌学","呼吸系统","消化系统"],
        ["阴阳","五行","藏象|脏象","辨证论治|辨症论治","气血津液","营卫","经络","六淫","肝主疏泄","脾主运化","肾藏精","四诊","八纲辨证","气虚","血瘀|血淤","脏腑","方剂","本草"],
        ["单选|单项选择|单选题","多选|多项选择|多选题","判断|判断题","配伍|配伍题","填空|填空题"]
    ].enumerated().flatMap { domain, entries in
        entries.map { entry in
            let names = entry.components(separatedBy: "|")
            let latin = (names[0].applyingTransform(.toLatin, reverse: false) ?? names[0])
                .folding(options: .diacriticInsensitive, locale: nil).lowercased().split(separator: " ")
            return Term(names: names, phonetic: latin.joined(), initials: String(latin.compactMap(\.first)), domain: domain)
        }
    }

    static let glossaryWords = terms.filter { $0.domain < 2 }.flatMap(\.names) + ["主动脉裂孔","腔静脉孔","食管裂孔","喙肩韧带","喙肱韧带","关节囊","寰椎","枢椎"]

    private static func ranked(_ query: String, context: String) -> [Term] {
        let q = query.folding(options: [.widthInsensitive,.caseInsensitive,.diacriticInsensitive], locale: nil).lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty, q.count <= 64 else { return [] }
        let domain = context.contains("中医") || context.contains("方剂") ? 1 : context.contains("解剖") ? 0 : -1
        return terms.compactMap { term -> (Int, Term)? in
            let score: Int
            if term.names.contains(q) || term.phonetic == q { score = 0 }
            else if term.initials == q || term.names.contains(where: { $0.hasPrefix(q) }) { score = 1 }
            else if term.phonetic.hasPrefix(q) || term.names.contains(where: { $0.contains(q) }) { score = 2 }
            else if q.count >= 4 && abs(term.phonetic.count - q.count) <= 1 && term.phonetic.difference(from: q).count <= 2 { score = 3 }
            else { return nil }
            return (score * 2 + (domain == term.domain ? 0 : 1), term)
        }.sorted { ($0.0,$0.1.names[0]) < ($1.0,$1.1.names[0]) }.map(\.1)
    }

    public static func suggestions(_ query: String, context: String) -> [String] {
        ranked(query, context: context).prefix(5).map { $0.names[0] }
    }

    public static func highlights(_ query: String, context: String) -> [String] {
        predicate(query, context: context, field: "text", first: 1, visibility: "published").1
    }

    static func ordered(_ base: String, cursor: String, emptyCursor: String, id: String,
                        terms: [String], first: Int, fields: [(String, Int)], bonus: String = "0") -> String {
        guard !terms.isEmpty else { return base.replacingOccurrences(of:"/*rank*/",with:"") + " AND " + id + ">" + cursor + " ORDER BY " + id + " LIMIT 50" }
        var seen = Set<String>()
        let scores = terms.enumerated().filter { seen.insert($0.element).inserted }.map { index, _ in
            fields.map { field, weight in
                "(instr(lower(" + field + "),?" + String(first + index) + ")>0)*" + String(weight)
            }.joined(separator: "+")
        }
        let score = scores.joined(separator: "+") + "+" + bonus
        let projected = base.replacingOccurrences(of:"/*rank*/",with:", (" + score + ") AS points")
        return "WITH hits AS (" + projected + ") SELECT * FROM hits WHERE " + cursor + "=" + emptyCursor
            + " OR points<(SELECT points FROM hits WHERE id=" + cursor + ") OR (points=(SELECT points FROM hits WHERE id=" + cursor + ") AND id>" + cursor + ") ORDER BY points DESC,id LIMIT 50"
    }

    // Compile each space-separated keyword to bound alternatives once per query.
    /// - Parameter includeSemantic: 是否在 SQL 里加入逐行 `semantic_*` 分支。
    ///   该分支对未命中的每一行都要求值，实测 2 万题罕见词查询 230 秒；
    ///   大库检索应传 false，改由调用方在候选集上用向量重排（见 `Store.browse`）。
    static func predicate(_ query: String, context: String, field: String, first: Int, visibility: String,
                          includeSemantic: Bool = true, index: String? = nil) -> (String, [String]) {
        var values: [String] = []
        // 有全文索引时，满足 trigram 长度的词改走 MATCH；不足 3 字的词仍用 instr。
        func comparison(_ value: String) -> String {
            if let index, let expression = SearchIndex.matchExpression(keywordGroups: [[value]]) {
                values.append(expression)
                return "q.id IN (SELECT rowid FROM \(index) WHERE \(index) MATCH ?\(first + values.count - 1))"
            }
            values.append(value)
            return "instr(\(field),?\(first + values.count - 1))>0"
        }
        let input = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if input.count >= 2, (input.first == "\"" && input.last == "\"") || (input.first == "“" && input.last == "”") {
            let phrase = String(input.dropFirst().dropLast())
            return phrase.isEmpty ? ("0", []) : (comparison(phrase), values)
        }
        guard !input.isEmpty else { return ("1", []) }
        let tokenizer = NLTokenizer(unit: .word)
        tokenizer.setLanguage(.simplifiedChinese)
        var words: [String] = []
        for fragment in input.split(whereSeparator: \.isWhitespace) {
            let text = String(fragment)
            if terms.contains(where: { $0.names.contains(text) }) {
                words.append(text)
            } else {
                tokenizer.string = text
                var pieces = tokenizer.tokens(for: text.startIndex..<text.endIndex).map { String(text[$0]) }
                var i = 0
                while i + 1 < pieces.count {
                    let joined = pieces[i] + pieces[i + 1]
                    if ["外展","内收","旋内","旋外","屈曲","伸展"].contains(joined) {
                        pieces.replaceSubrange(i...i+1, with: [joined])
                    }
                    i += 1
                }
                words += pieces
            }
        }
        words.removeAll { ["的","哪些","什么","有","是","请问","如何","了","？","?"].contains($0) }
        guard !words.isEmpty, words.count <= 16 else { return ("instr(\(field),?\(first))>0", [input]) }
        let clauses = words.map { part in
            let word = String(part).lowercased()
            let matches = ranked(word, context: context)
            let latin = word.allSatisfy { $0.isASCII && $0.isLetter }
            let exact = matches.filter { $0.names.contains(word) || $0.phonetic == word || $0.initials == word }
            let expanded = exact.isEmpty && latin ? Array(matches.prefix(5)) : exact
            var seen = Set<String>()
            let options = ([word] + expanded.flatMap(\.names)).filter { seen.insert($0).inserted }
            return "(" + options.map { comparison($0) }.joined(separator: " OR ") + ")"
        }
        let segmented = clauses.joined(separator: " AND ")
        if input.count < 4 && words.count == 1 && words[0] == input { return (segmented, values) }
        let fullCondition = comparison(input)
        let param = "?"+String(first + values.count - 1)
        if !includeSemantic {
            return ("((\(fullCondition)) OR (\(segmented)))", values)
        }
        return ("((\(fullCondition)) OR (\(segmented)) OR semantic_\(visibility)(\(param),\(field)))", values)
    }
}
