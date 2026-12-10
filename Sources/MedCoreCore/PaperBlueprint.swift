import Foundation

/// 智能组卷模板（P5）：按五级难度配额选卷，而不是随机抽题。
public enum PaperBlueprint: String, CaseIterable, Sendable {
    case foundation = "基础巩固"
    case balanced = "均衡练习"
    case challenge = "进阶挑战"
    case weakSpots = "薄弱点训练"

    /// 各模板在 L1...L5 上的目标占比。
    public var weights: [Double] {
        switch self {
        case .foundation: return [0.45, 0.35, 0.15, 0.05, 0.00]
        case .balanced:   return [0.20, 0.30, 0.30, 0.15, 0.05]
        case .challenge:  return [0.05, 0.15, 0.30, 0.35, 0.15]
        case .weakSpots:  return [0.10, 0.20, 0.35, 0.25, 0.10]
        }
    }

    /// 给定题量，返回每级需要抽多少题（四舍五入后补偿差额，保证总数精确）。
    public func quotas(total: Int) -> [Int: Int] {
        guard total > 0 else { return [:] }
        var exact = weights.map { $0 * Double(total) }
        var counts = exact.map { Int($0.rounded(.down)) }
        var remainder = total - counts.reduce(0, +)
        // 按小数部分从大到小补位
        let order = exact.indices.sorted { (exact[$0] - Double(counts[$0])) > (exact[$1] - Double(counts[$1])) }
        var index = 0
        while remainder > 0 {
            counts[order[index % order.count]] += 1
            remainder -= 1
            index += 1
        }
        exact = []
        var result: [Int: Int] = [:]
        for (offset, count) in counts.enumerated() where count > 0 { result[offset + 1] = count }
        return result
    }
}
