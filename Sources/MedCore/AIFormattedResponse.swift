import SwiftUI

/// Local presentation only: no HTML, remote resources, actions, or inferred citations.
enum AIResponseBlocks {
    enum Block: Equatable { case text(String), table([[String]]) }
    static func cells(_ line: String) -> [String] {
        var result: [String] = [], cell = "", escaped = false
        for c in line.trimmingCharacters(in:.whitespaces) {
            if escaped { if c != "|" && c != "\\" { cell.append("\\") }; cell.append(c); escaped = false }
            else if c == "\\" { escaped = true }
            else if c == "|" { result.append(cell.trimmingCharacters(in:.whitespaces)); cell = "" }
            else { cell.append(c) }
        }
        if escaped { cell.append("\\") }
        result.append(cell.trimmingCharacters(in:.whitespaces))
        if line.trimmingCharacters(in:.whitespaces).hasPrefix("|") { result.removeFirst() }
        if line.trimmingCharacters(in:.whitespaces).hasSuffix("|"), result.last == "" { result.removeLast() }
        return result
    }
    static func parse(_ text: String) -> [Block] {
        let lines = text.components(separatedBy:"\n")
        var blocks: [Block] = [], pending: [String] = [], i = 0, fenced = false
        func flush() { if !pending.isEmpty { blocks.append(.text(pending.joined(separator:"\n"))); pending=[] } }
        while i < lines.count {
            if lines[i].trimmingCharacters(in:.whitespaces).hasPrefix("```") { fenced.toggle() }
            if !fenced, i+1 < lines.count, lines[i].contains("|") {
                let header = cells(lines[i]), separator = cells(lines[i+1])
                let valid = header.count >= 2 && header.count <= 12 && separator.count == header.count && separator.allSatisfy {
                    $0.range(of:#"^:?-{3,}:?$"#,options:.regularExpression) != nil
                }
                if valid {
                    flush(); var rows = [header]; i += 2
                    while i < lines.count, lines[i].contains("|"), cells(lines[i]).count == header.count {
                        rows.append(cells(lines[i])); i += 1
                    }
                    blocks.append(.table(rows)); continue
                }
            }
            pending.append(lines[i]); i += 1
        }
        flush(); return blocks
    }
}
struct AIFormattedResponse: View {
    let text: String
    private func inline(_ text:String) -> Text {
        // Inline formatting only; remove link destinations to avoid AI-generated navigation.
        var value = (try? AttributedString(markdown:text,options:.init(interpretedSyntax:.inlineOnlyPreservingWhitespace))) ?? AttributedString(text)
        for run in value.runs { if run.link != nil { value[run.range].link = nil } }
        return Text(value)
    }
    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            ForEach(Array(AIResponseBlocks.parse(text).enumerated()),id:\.offset) { _, block in
                switch block {
                case .text(let value): inline(value).frame(maxWidth:.infinity,alignment:.leading)
                case .table(let rows):
                    ScrollView(.horizontal) {
                        Grid(alignment:.topLeading,horizontalSpacing:0,verticalSpacing:0) {
                            ForEach(Array(rows.enumerated()),id:\.offset) { index,row in
                                GridRow {
                                    ForEach(Array(row.enumerated()),id:\.offset) { _,cell in
                                        inline(cell).fontWeight(index == 0 ? .semibold : .regular)
                                            .frame(width:240,alignment:.topLeading).fixedSize(horizontal:false,vertical:true)
                                            .padding(10).frame(maxHeight:.infinity,alignment:.topLeading)
                                            .background(index == 0 ? Color.secondary.opacity(0.12) : Color.clear)
                                            .overlay(Rectangle().stroke(Color.secondary.opacity(0.25),lineWidth:0.5))
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }.textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading)
    }
}
func checkAIResponseBlocks() throws {
    struct Failed: Error {}
    let long = String(repeating:"很长的中文比较说明，保留原意。",count:35)
    let fixture = "| 标记 | 说明 |\n| --- | --- |\n| 红签 | \(long) |\n| 蓝签 | 组别 A \\| B |\n\n普通段落。"
    let blocks = AIResponseBlocks.parse(fixture)
    guard blocks == [.table([["标记","说明"],["红签",long],["蓝签","组别 A | B"]]),.text("\n普通段落。")],
          AIResponseBlocks.parse("これは表ではありません。") == [.text("これは表ではありません。")],
          AIResponseBlocks.parse("a | b\nnot a separator") == [.text("a | b\nnot a separator")],
          AIResponseBlocks.parse("```\n| a | b |\n| --- | --- |\n```") == [.text("```\n| a | b |\n| --- | --- |\n```")] else { throw Failed() }
    print("AI formatted response: long Chinese cells, escaped literal pipe, prose, Japanese, malformed table and code fence checks passed; no network")
}
