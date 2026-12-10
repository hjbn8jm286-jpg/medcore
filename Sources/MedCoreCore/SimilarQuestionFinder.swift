import Foundation

/// 相似题识别（B3）：本地、确定性、零模型成本。
///
/// 为什么不用向量：向量适合"语义相近"，但查重需要的是**字面改写**的判定。
/// 实测（2026-11-23）：同一题的标点/虚词改写，3-gram Jaccard 只有 0.50、Dice 0.67，
/// 而归一化编辑距离是 0.857；语序重排的编辑距离只有 0.364 —— 区分度最好。
/// 因此精排用归一化 Levenshtein，候选召回复用已有的 trigram 全文索引。
public enum SimilarQuestionFinder {
    /// 候选召回用的 n-gram 长度（与 trigram 索引一致）。
    public static let shingleSize = 3
    /// 精排时参与比对的字符上限：超长题干截断，避免 O(n·m) 膨胀。
    public static let maximumComparedCharacters = 400
    /// 判定为"相似"的默认阈值。实测：标点/虚词改写 0.86，语序重排 0.36。
    public static let defaultThreshold = 0.82

    /// 归一化：折叠全半角与大小写，去掉空白、标点、数字。
    /// 数字要去掉——同一题的选项编号、年份常被改写，保留会显著压低相似度。
    public static func normalize(_ text: String) -> String {
        let folded = text.folding(options: [.widthInsensitive, .caseInsensitive, .diacriticInsensitive], locale: nil)
        var output = String()
        output.reserveCapacity(folded.count)
        for character in folded where !character.isWhitespace && !character.isPunctuation && !character.isNumber {
            output.append(character)
        }
        return output
    }

    /// 归一化 Levenshtein 相似度：`1 - 编辑距离 / 较长者长度`。
    /// 两边都为空时视为不相似（避免把空题干判成重复）。
    public static func similarity(_ lhs: String, _ rhs: String) -> Double {
        var a = Array(normalize(lhs).prefix(maximumComparedCharacters))
        var b = Array(normalize(rhs).prefix(maximumComparedCharacters))
        guard !a.isEmpty, !b.isEmpty else { return 0 }
        // 让较短的一侧做列，内存与时间都更省。
        if a.count < b.count { swap(&a, &b) }
        var previous = Array(0...b.count)
        var current = [Int](repeating: 0, count: b.count + 1)
        for row in 1...a.count {
            current[0] = row
            for column in 1...b.count {
                let cost = a[row - 1] == b[column - 1] ? 0 : 1
                current[column] = min(previous[column] + 1, current[column - 1] + 1, previous[column - 1] + cost)
            }
            swap(&previous, &current)
        }
        let distance = Double(previous[b.count])
        return max(0, 1 - distance / Double(max(a.count, b.count)))
    }

    /// 生成候选召回的 MATCH 表达式：取若干 3-gram 做 OR。
    ///
    /// 之所以用 3-gram 而不是整句：被改写的题干往往只共享局部片段，
    /// 整句匹配会漏召回；OR 多个片段能把候选拉回来，再由 Jaccard 精排。
    public static func candidateExpression(_ text: String, maxTerms: Int = 24) -> String? {
        let normalized = normalize(text)
        let characters = Array(normalized)
        guard characters.count >= shingleSize else { return nil }
        // 取分布更均匀的片段：从头、中、尾分别取样，避免只命中开头套话。
        var picks: [String] = []
        let stride = max(1, (characters.count - shingleSize) / maxTerms)
        var index = 0
        while index + shingleSize <= characters.count && picks.count < maxTerms {
            let gram = String(characters[index..<(index + shingleSize)])
            picks.append(gram)
            index += stride
        }
        var seen = Set<String>()
        let terms = picks.filter { seen.insert($0).inserted }
        guard !terms.isEmpty else { return nil }
        return terms.map { "\"" + SearchIndex.escape($0) + "\"" }.joined(separator: " OR ")
    }

    /// 是否达到"需要人工复核"的相似度。
    public static func isSimilar(_ lhs: String, _ rhs: String, threshold: Double = defaultThreshold) -> Bool {
        similarity(lhs, rhs) >= threshold
    }
}
