import Foundation
import PDFKit
import MedCoreCore

struct PDFQuizBook: Sendable {
    struct Passage: Sendable {
        let chapter: String
        let page: Int
        let text: String
    }
    struct Batch: Sendable {
        let chapter: String
        var passages: [Passage]
        var text: String { passages.map(\.text).joined(separator: "\n\n") }
        func questions(from output: String, title: String, count: Int, kinds: [String]) throws -> [ExchangeQuestion] {
            let rows = try MaterialQuiz.decode(output, material: text, textbook: title, chapter: chapter,
                                               source: "", count: count, kinds: kinds, allowEmpty: true)
            return try rows.map { item in
                guard let quote = item.sourceReference, let passage = passages.first(where: { $0.text.contains(quote) }) else {
                    throw ExchangeError.invalid("引文无法定位到教材原页。")
                }
                var row = item
                row.sourceReference = title + " · PDF p. " + String(passage.page) + "\n" + quote
                return row
            }
        }
        var pageLabel: String {
            let first = passages[0].page, last = passages[passages.count - 1].page
            return first == last ? "p. \(first)" : "pp. \(first)–\(last)"
        }
    }
    let pageCount: Int
    let passages: [Passage]
    let unreadablePages: Int

    static func load(_ url: URL) throws -> Self {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        guard let pdf = PDFDocument(url: url), !pdf.isLocked, pdf.pageCount > 0 else {
            throw ExchangeError.invalid("无法读取 PDF，请确认文件可打开。")
        }
        var bookmarks = [Int: String]()
        func visit(_ outline: PDFOutline) {
            for i in 0..<outline.numberOfChildren {
                guard let node = outline.child(at: i) else { continue }
                if let label = node.label?.trimmingCharacters(in: .whitespacesAndNewlines), isHeading(label),
                   let page = (node.destination ?? (node.action as? PDFActionGoTo)?.destination)?.page {
                    let index = pdf.index(for: page)
                    if index != NSNotFound, bookmarks[index] == nil { bookmarks[index] = label }
                }
                visit(node)
            }
        }
        if let root = pdf.outlineRoot { visit(root) }
        return try parse(pageCount: pdf.pageCount, bookmarks: bookmarks) { i in
            autoreleasepool {
                guard let page = pdf.page(at: i) else { return "" }
                if let text = page.string, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    return text
                }
                let bounds = page.bounds(for: .mediaBox)
                guard bounds.width > 0, bounds.height > 0 else { return "" }
                let scale = 2200 / max(bounds.width, bounds.height)
                let size = CGSize(width: bounds.width * scale, height: bounds.height * scale)
                guard let raster = page.thumbnail(of: size, for: .mediaBox).tiffRepresentation else { return "" }
                return (try? QuestionOCR.recognize(raster)) ?? ""
            }
        }
    }

    private static func isHeading(_ line: String) -> Bool {
        guard line.count <= 100, !line.contains("……"), !line.contains("..."), !line.contains("···") else { return false }
        return line.range(of: #"^(?:(?:第[零〇一二三四五六七八九十百千万两\d\s]+章|(?i:chapter)\s+(?:\d+|[IVXLCDM]+)\b)[^\n。；！？]{0,80}|绪论|序论|导论|Introduction)$"#, options: .regularExpression) != nil
    }

    static func parse(pageCount: Int, bookmarks: [Int: String], pageText: (Int) -> String) throws -> Self {
        var result = [Passage](), chapter = "", empty = 0
        for index in 0..<pageCount {
            try Task.checkCancellation()
            let lines = pageText(index).components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }
            if let bookmark = bookmarks[index] { chapter = bookmark }
            guard lines.contains(where: { !$0.isEmpty }) else { empty += 1; continue }
            let top = lines.filter { !$0.isEmpty }.prefix(4)
            if top.contains(where: { ["目录","目錄","contents","table of contents"].contains($0.replacingOccurrences(of: " ", with: "").lowercased()) || $0.lowercased() == "table of contents" }) { continue }
            let nonempty = lines.filter { !$0.isEmpty }
            let headings = nonempty.filter(isHeading)
            if headings.count >= 4 && headings.count * 2 >= nonempty.count { continue }
            var buffer = [String]()
            func flush() {
                let content = buffer.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                if !content.isEmpty { result.append(Passage(chapter: chapter, page: index + 1, text: content)) }
                buffer.removeAll(keepingCapacity: true)
            }
            for line in lines {
                if isHeading(line), chapter != line { flush(); chapter = line }
                buffer.append(line)
            }
            flush()
        }
        guard !result.isEmpty else { throw ExchangeError.invalid("PDF 无可用于出题的正文文字，请检查页面是否清晰。") }
        return Self(pageCount: pageCount, passages: result, unreadablePages: empty)
    }

    func batches(in range: ClosedRange<Int>) -> [Batch] {
        var batches = [Batch](), size = 0
        for passage in passages where range.contains(passage.page) {
            var remaining = passage.text[...]
            while !remaining.isEmpty {
                let slice = remaining.prefix(8_000)
                let chunk = Passage(chapter: passage.chapter, page: passage.page, text: String(slice))
                if let last = batches.last, last.chapter == chunk.chapter, size + slice.count + 2 <= 8_000,
                   chunk.page - last.passages[0].page < 4 {
                    batches[batches.count - 1].passages.append(chunk)
                    size += slice.count + 2
                } else {
                    batches.append(Batch(chapter: chunk.chapter, passages: [chunk]))
                    size = slice.count
                }
                remaining = remaining[slice.endIndex...]
            }
        }
        return batches
    }
}
