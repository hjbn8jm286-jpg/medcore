import Foundation
import MedCoreCore

enum PublicKnowledgePresentation {
    static let sourceOrdinals = LocalAssets.read("PublicKnowledgeSourceOrdinals", as: [String: Int].self) ?? [:]

    private static func normalized(_ value: String) -> String {
        value.precomposedStringWithCompatibilityMapping.filter { !$0.isWhitespace }
    }

    private static func chapterKey(_ value: String) -> String? {
        let value = normalized(value)
        guard let range = value.range(of: #"^第[一二三四五六七八九十百零〇两0-9]+章"#, options: .regularExpression) else { return nil }
        return String(value[range])
    }

    private static func rank(_ point: KnowledgePoint, editionID: String?) -> Int {
        guard let key = chapterKey(point.chapter) else { return .max }
        let chapters = editionID.flatMap { ApprovedTextbook.contents[$0] } ?? ApprovedTextbook.contents[point.textbook] ?? []
        if let ordinal = chapters.firstIndex(where: { chapterKey($0.title) == key }) { return ordinal }
        let token = key.dropFirst().dropLast()
        if let ordinal = Int(token), ordinal > 0 { return 1000 + ordinal }
        let digits = Array("零一二三四五六七八九")
        if token.count == 1, let digit = token.first.flatMap({ digits.firstIndex(of: $0) }), digit > 0 { return 1000 + digit }
        let tens = token.split(separator: "十", omittingEmptySubsequences: false)
        if tens.count == 2 {
            let first = tens[0].first.flatMap { digits.firstIndex(of: $0) } ?? 1
            let last = tens[1].first.flatMap { digits.firstIndex(of: $0) } ?? 0
            return 1000 + first * 10 + last
        }
        return .max
    }

    static func ordered(_ points: [KnowledgePoint], editions: [String: String] = [:], ordinals: [String: Int] = sourceOrdinals) -> [KnowledgePoint] {
        // A staged workbook's input array is authoritative only for its own edition.
        // If no source ordinal survived, preserve the existing encounter order.
        points.enumerated().map { indexed in
            let (index, point) = indexed
            let edition = point.editionID ?? editions[point.textbook]
            let original = edition == "9787524703235" ? ordinals[point.id] : nil
            return (point, (rank(point, editionID: edition), original ?? Int.max, index))
        }.sorted { $0.1 < $1.1 }.map { $0.0 }
    }

    private static func hidesEvidence(_ point: KnowledgePoint) -> Bool {
        point.isPublic && normalized(point.textbook) == "中医基础理论"
    }

    static func body(_ point: KnowledgePoint) -> String {
        guard point.isPublic else { return point.body }
        // Some older records store the category and evidence on the same line.
        let body = point.body.replacingOccurrences(of: #"(?m)^[ \t　]*归类[：:][ \t　]*第[^。\r\n]*节[^。\r\n]*。[ \t　]*"#, with: "", options: .regularExpression)
        guard hidesEvidence(point) else { return body }
        // Strip the evidence footer and its surrounding blank lines, not words or
        // sentences in the study material itself. Leave stored provenance intact.
        return body.replacingOccurrences(of: #"(?m)(?:\r?\n[ \t　]*)*^[ \t　]*依据[：:][^\r\n]*(?:\r?\n[ \t　]*)*\z"#, with: "", options: .regularExpression)
    }

    static func documentBody(_ point: KnowledgePoint) -> String {
        hidesEvidence(point) ? body(point) : point.body
    }
}
