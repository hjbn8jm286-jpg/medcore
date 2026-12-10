import Foundation

/// 题库全文检索的倒排索引基础设施。
///
/// 为什么必须用 trigram：中文没有词间空格，FTS5 默认的 `unicode61` 会把「关节学」
/// 整体当成一个 token，导致子串检索命中数为 0（2026-11-23 实测）。`trigram`
/// 分词器按三字滑窗建索引，支持任意子串匹配，代价是索引体积约为正文的三倍。
///
/// 为什么保留 `instr()` 回落：trigram 无法匹配少于 3 个字符的查询（如「骨」「肾」），
/// 这类查询仍走原有的 `instr()` 子串扫描。两条路径的结果必须一致，等价性由
/// `MedCoreChecks` 里的对照测试锁定。
public enum SearchIndex {

    /// trigram 分词器能匹配的最小查询长度（按 Character 计，汉字算 1 个）。
    public static let minimumTrigramLength = 3

    /// 索引表名。rowid 与题目 id 对齐，因此检索结果可以直接 `IN (SELECT rowid …)`。
    public static let table = "question_search"

    /// 创建索引表；已存在则什么都不做。
    public static var createSQL: String {
        "CREATE VIRTUAL TABLE IF NOT EXISTS \(table) USING fts5(body, tokenize='trigram');"
    }

    /// 清空并重建（换教材包时必须整体重建，因为 rowid 只在单个包内有意义）。
    public static var resetSQL: String {
        "DROP TABLE IF EXISTS \(table); " + createSQL
    }

    /// 把一段关键词组编译成 FTS5 的 MATCH 表达式。
    ///
    /// - Parameter keywordGroups: 每个元素是一组同义/别名选项，组内 OR、组间 AND，
    ///   与 `MedicalSearch.predicate` 的 `(instr OR instr) AND (instr OR instr)` 语义一致。
    /// - Returns: 可直接绑定到 `… WHERE \(table) MATCH ?` 的表达式；
    ///   任一组含不足 3 字的选项时返回 nil，调用方必须回落到 `instr()`。
    public static func matchExpression(keywordGroups: [[String]]) -> String? {
        guard !keywordGroups.isEmpty else { return nil }
        var clauses: [String] = []
        for group in keywordGroups {
            var seen = Set<String>()
            let options = group
                .map { normalize($0) }
                .filter { !$0.isEmpty && seen.insert($0).inserted }
            guard !options.isEmpty else { return nil }
            // 只要有一个选项短于 trigram 长度，这一组就无法用索引表达。
            guard options.allSatisfy({ $0.count >= minimumTrigramLength }) else { return nil }
            let joined = options.map { "\"\(escape($0))\"" }.joined(separator: " OR ")
            // 单选组不需要括号，表达式更短也更好读。
            clauses.append(options.count > 1 ? "(\(joined))" : joined)
        }
        return clauses.joined(separator: " AND ")
    }

    /// 整句短语的 MATCH 表达式，等价于 `instr(field, 整句) > 0`。
    public static func phraseExpression(_ input: String) -> String? {
        let value = normalize(input)
        guard value.count >= minimumTrigramLength else { return nil }
        return "\"\(escape(value))\""
    }

    /// 该查询是否适合走索引。
    public static func canUseIndex(keywordGroups: [[String]]) -> Bool {
        matchExpression(keywordGroups: keywordGroups) != nil
    }

    /// 归一化：与 `lower(field)` 的检索侧保持一致。
    public static func normalize(_ text: String) -> String {
        text.folding(options: [.widthInsensitive, .caseInsensitive, .diacriticInsensitive], locale: nil)
            .lowercased()
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// FTS5 字符串字面量里的双引号需要成对转义。
    static func escape(_ value: String) -> String {
        value.replacingOccurrences(of: "\"", with: "\"\"")
    }
}
