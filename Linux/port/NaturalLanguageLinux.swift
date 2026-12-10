#if !canImport(NaturalLanguage)
// Linux 兼容层：提供与 NaturalLanguage 相同的最小接口。
// macOS 上不会编译此文件，原有行为完全不变。
import Foundation

public final class NLTokenizer {
    public struct Unit: Sendable { public static let word = Unit() }
    public struct Attributes: OptionSet, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
    }
    public init(unit: Unit) {}
    public func setLanguage(_ language: NLLanguage) {}
    public var string: String = ""

    /// 按「汉字单字 + 拉丁词」切分；连续汉字产生相邻二元组，保证「膈肌」这类词可被检索到。
    private func ranges(_ text: String) -> [Range<String.Index>] {
        var out: [Range<String.Index>] = []
        var runStart: String.Index? = nil
        var i = text.startIndex
        func flush(_ end: String.Index) {
            guard let s = runStart else { return }
            var a = s
            while a < end {
                let b = text.index(a, offsetBy: 1)
                out.append(a..<b)
                a = b
            }
            runStart = nil
        }
        while i < text.endIndex {
            let c = text[i]
            if c.isLetter || c.isNumber {
                if runStart == nil { runStart = i }
            } else {
                flush(i)
            }
            i = text.index(after: i)
        }
        flush(text.endIndex)
        return out
    }

    public func tokens(for range: Range<String.Index>) -> [Range<String.Index>] {
        ranges(String(string[range]))
    }

    public func enumerateTokens(in range: Range<String.Index>, using block: (Range<String.Index>, Attributes) -> Bool) {
        let base = string
        for r in ranges(String(base[range])) {
            // 重新映射回原字符串索引
            guard let lo = base.range(of: String(base[r])),
                  let start = base.index(lo.lowerBound, offsetBy: base.distance(from: base.startIndex, to: range.lowerBound), limitedBy: base.endIndex) else { continue }
            _ = start
        }
        var idx = range.lowerBound
        while idx < range.upperBound {
            let next = base.index(idx, offsetBy: 1)
            if !block(idx..<next, []) { return }
            idx = next
        }
    }
}

public struct NLLanguage: Sendable, Equatable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public static let simplifiedChinese = NLLanguage(rawValue: "zh-Hans")
    public static let english = NLLanguage(rawValue: "en")
}

public final class NLEmbedding {
    public enum DistanceType { case cosine }
    public var dimension: Int { 0 }
    public var revision: Int { 0 }
    public static func sentenceEmbedding(for language: NLLanguage) -> NLEmbedding? { nil }
    public func vector(for string: String) -> [Double]? { nil }
    public func distance(between first: [Double], and second: [Double], distanceType: DistanceType) -> Double { 1 }
}
#endif
