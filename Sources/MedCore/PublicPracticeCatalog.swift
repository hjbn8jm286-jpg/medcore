import Foundation

struct PublicPracticeItem: Codable, Identifiable, Equatable {
    let id: String
    let revision: Int
    let ordinal: Int
    let title: String
    let prompt: String
    let options: [String]
    let answer: Int
    let explanation: String
    var responseID: String { "\(id)@\(revision)" }
}

/// Immutable public content, indexed in memory. Never opens the private Store.
struct PublicPracticeCatalog {
    struct Page {
        let items: [PublicPracticeItem]
        let next: Int?
    }
    let items: [PublicPracticeItem]
    private let documents: [String]
    private let postings: [Character: [Int]]
    static func approved() throws -> Self {
        try Self(items: JSONDecoder().decode([PublicPracticeItem].self, from: Data(PublicPracticeSeed.json.utf8)))
    }
    init(items: [PublicPracticeItem]) throws {
        guard Set(items.map(\.id)).count == items.count,
              items.allSatisfy({ !$0.id.isEmpty && $0.revision > 0 && !$0.prompt.isEmpty && $0.options.count == 5 && $0.options.indices.contains($0.answer) && !$0.explanation.isEmpty }) else {
            throw NSError(domain: "PublicPracticeCatalog", code: 1, userInfo: [NSLocalizedDescriptionKey: "公共目录内容校验失败"])
        }
        self.items = items.sorted { $0.id < $1.id }
        documents = self.items.map { Self.normalize(PublicPracticeSeed.title + " " + $0.title + " " + $0.prompt + " " + $0.options.joined(separator: " ") + " " + $0.explanation) }
        var index: [Character: [Int]] = [:]
        for (i, text) in documents.enumerated() {
            for char in Set(text) where !char.isWhitespace { index[char, default: []].append(i) }
        }
        postings = index
    }
    static func normalize(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .widthInsensitive], locale: Locale(identifier: "zh_CN"))
    }
    /// Keyset cursor is a stable position in this immutable revision; reset on query change.
    /// Candidate lookup uses the narrowest character posting, not an all-content scan.
    func page(query: String, after: Int? = nil, limit: Int = 5) -> Page {
        let terms = Self.normalize(String(query.prefix(120))).split(whereSeparator: \.isWhitespace).map(String.init)
        let chars = Set(terms.joined())
        let candidates: [Int]
        if chars.isEmpty { candidates = Array(items.indices) }
        else {
            guard chars.allSatisfy({ postings[$0] != nil }) else { return Page(items: [], next: nil) }
            candidates = chars.compactMap { postings[$0] }.min(by: { $0.count < $1.count }) ?? []
        }
        let bound = max(1, min(limit, 50))
        var lower = 0, upper = candidates.count
        while lower < upper {
            let middle = (lower + upper) / 2
            if candidates[middle] <= (after ?? -1) { lower = middle + 1 } else { upper = middle }
        }
        var matches: [Int] = []
        for offset in lower..<candidates.count {
            let i = candidates[offset]
            if terms.allSatisfy({ documents[i].contains($0) }) {
                matches.append(i)
                if matches.count > bound { break }
            }
        }
        let visible = Array(matches.prefix(bound))
        return Page(items: visible.map { items[$0] }, next: matches.count > bound ? visible.last : nil)
    }
}

func checkPublicPracticeCatalog() throws {
    let catalog = try PublicPracticeCatalog.approved()
    func require(_ condition: Bool, _ label: String) throws {
        if !condition { throw NSError(domain: "PublicPracticeChecks", code: 1, userInfo: [NSLocalizedDescriptionKey: label]) }
    }
    try require(catalog.items.count == 10, "approved count")
    try require(catalog.items.map(\.answer) == [1,3,0,4,2,1,0,3,2,4], "approved answers")
    let first = catalog.page(query: "", limit: 5)
    let second = catalog.page(query: "", after: first.next, limit: 5)
    try require(first.items.count == 5 && second.items.count == 5 && second.next == nil, "pagination")
    try require(Set((first.items + second.items).map(\.id)).count == 10, "no repeated rows")
    try require(catalog.page(query: "肾柱").items.contains { $0.ordinal == 1 }, "Chinese substring")
    try require(catalog.page(query: "膀胱 三角").items.contains { $0.ordinal == 8 }, "Chinese multi-term")
    try require(catalog.page(query: "不存在的检索词").items.isEmpty, "empty results")
    try require(catalog.page(query: "", limit: 0).items.count == 1, "lower bound")
    try require(catalog.page(query: "", after: 100).items.isEmpty, "exhausted cursor")
    try require(catalog.items[4].explanation.contains("| 中狭窄"), "table retained")
    try require(catalog.items[2].explanation.contains("页码请你对照原书核对"), "uncertainty retained")
    print("PublicPracticeCatalog: 11 checks passed; approved 10 rows only; no private database opened")
}
