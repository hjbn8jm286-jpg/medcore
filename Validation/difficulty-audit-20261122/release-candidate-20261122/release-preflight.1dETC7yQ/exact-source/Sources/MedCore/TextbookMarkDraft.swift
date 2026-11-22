
import SwiftUI
import MedCoreCore
import CryptoKit

struct TextbookMarkDraft: Identifiable {
    let edition: String
    let page: Int
    let paragraphIndex: Int
    let paragraphSHA: String
    let quote: String
    let offset: Int
    var id: String {
        let key = "\(edition)|\(page)|\(paragraphIndex)|\(paragraphSHA)|\(offset)|\(quote)"
        return "reader-mark-" + SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    static func exact(edition: String, page: Int, source: String, quote: String) -> Self? {
        guard page > 0, !quote.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              quote.count <= 1800 else { return nil }
        let all = source as NSString
        let occurrence = all.range(of: quote, options: .literal)
        guard occurrence.location != NSNotFound else { return nil }
        let end = NSMaxRange(occurrence)
        if occurrence.location + 1 < all.length,
           all.range(of: quote, options: .literal,
                     range: NSRange(location: occurrence.location + 1, length: all.length - occurrence.location - 1)).location != NSNotFound {
            return nil
        }
        var start = 0
        for (index, paragraph) in source.components(separatedBy: "\n\n").enumerated() {
            let length = (paragraph as NSString).length
            if occurrence.location >= start, end <= start + length {
                let digest = SHA256.hash(data: Data(paragraph.utf8)).map { String(format: "%02x", $0) }.joined()
                return Self(edition: edition, page: page, paragraphIndex: index, paragraphSHA: digest,
                            quote: quote, offset: occurrence.location - start)
            }
            start += length + 2
        }
        return nil
    }

    static func suggestions(edition: String, page: Int, source: String) -> [Self] {
        let paragraphs = source.components(separatedBy: "\n\n")
        var candidates: [(Int, Self)] = []
        for paragraph in paragraphs {
            for clause in paragraph.split(whereSeparator: { "。！？；.!?;\n".contains($0) }) {
                let quote = String(clause).trimmingCharacters(in: .whitespacesAndNewlines)
                guard quote.count >= 14, quote.count <= 220,
                      let exact = exact(edition: edition, page: page, source: source, quote: quote) else { continue }
                let score = ["称为","由","位于","分为","功能","包括","作用","形成"].reduce(0) { $0 + (quote.contains($1) ? 10 : 0) }
                candidates.append((score, exact))
            }
        }
        return Array(candidates.enumerated().sorted {
            $0.element.0 == $1.element.0 ? $0.offset < $1.offset : $0.element.0 > $1.element.0
        }.map { $0.element.1 }.prefix(5))
    }

    func point(textbook: String) -> KnowledgePoint {
        let title = String(quote.trimmingCharacters(in: .whitespacesAndNewlines).prefix(72))
        let source = "ISBN \(edition) · 第 \(page) 頁 · 第 \(paragraphIndex + 1) 段 · UTF-16 \(offset) · SHA-256 \(paragraphSHA)"
        return KnowledgePoint(id: id, title: title, body: "\(quote)\n\n教材原文定位：\(source)",
                              textbook: textbook, origin: "manual", editionID: edition)
    }
}
