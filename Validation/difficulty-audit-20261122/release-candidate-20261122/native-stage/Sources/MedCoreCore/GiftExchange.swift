import Foundation

enum GiftExchange {
    private static func escape(_ value: String) -> String {
        value.map { "\\{}~=#:%".contains($0) ? "\\" + String($0) : String($0) }.joined()
    }

    static func encode(_ rows: [ExchangeQuestion], teacher: Bool) throws -> Data {
        let blocks = try rows.map { question -> String in
            guard teacher else {
                return escape(question.prompt) + "\n" + question.options.map(escape).joined(separator: "\n")
            }
            let answers: String
            switch question.kind ?? "单选" {
            case "单选","判断":
                answers = question.options.enumerated().map { ($0.offset == question.answer ? "=" : "~") + escape($0.element) }.joined(separator: "\n")
            case "多选":
                let correct = Set(question.answerIndices ?? [question.answer])
                let weight = 100.0 / Double(correct.count)
                answers = question.options.enumerated().map { (correct.contains($0.offset) ? "~%\(weight)%" : "~") + escape($0.element) }.joined(separator: "\n")
            case "填空":
                answers = "=" + escape(question.answerText ?? "")
            default: throw ExchangeError.invalid("GIFT 可交换单选、多选、判断选项和单答案填空。主观题请选 JSONL 或 Word。")
            }
            return "$CATEGORY: " + escape(question.textbook) + "\n\n" + escape(question.prompt) + " {\n" + answers + "\n####" + escape(question.explanation) + "\n}"
        }
        return Data(blocks.joined(separator: "\n\n").utf8)
    }

    private struct Token {
        let char: Character
        let escaped: Bool
    }
    private static func tokens(_ text: String) throws -> [Token] {
        var result: [Token] = [], escaped = false
        for char in text {
            if char == "\\", !escaped { escaped = true; continue }
            result.append(Token(char: char, escaped: escaped))
            escaped = false
        }
        guard !escaped else { throw AdditionalFormats.invalid }
        return result
    }
    private static func text(_ values: ArraySlice<Token>) -> String {
        String(values.map(\.char)).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func decode(_ data: Data) throws -> [ExchangeQuestion] {
        guard let source = String(data:data,encoding:.utf8) else { throw AdditionalFormats.invalid }
        let lines = source.replacingOccurrences(of:"\r\n",with:"\n").components(separatedBy:"\n")
        var book = "GIFT", blocks: [String] = [], current: [String] = [], rows: [ExchangeQuestion] = []
        for line in lines where !line.trimmingCharacters(in:.whitespaces).hasPrefix("//") {
            if line.trimmingCharacters(in:.whitespaces).isEmpty {
                if !current.isEmpty { blocks.append(current.joined(separator:"\n")); current=[] }
            } else { current.append(line) }
        }
        if !current.isEmpty { blocks.append(current.joined(separator:"\n")) }
        for var block in blocks {
            if block.hasPrefix("$CATEGORY:") { book = text(try tokens(String(block.dropFirst(10)))[...]); continue }
            if block.hasPrefix("::"), let end=block.dropFirst(2).range(of:"::") { block=String(block[end.upperBound...]) }
            let input = try tokens(block)
            guard let start=input.firstIndex(where:{!$0.escaped && $0.char=="{"}),
                  let finish=input.lastIndex(where:{!$0.escaped && $0.char=="}"}), finish>start,
                  text(input[(finish+1)...]).isEmpty else { throw AdditionalFormats.invalid }
            var q=ExchangeQuestion(textbook:book,prompt:text(input[..<start]),options:[],answer:0,explanation:"")
            var body=input[(start+1)..<finish]
            if let feedback=body.indices.first(where:{ i in i+4<=finish && input[i..<i+4].allSatisfy{ !$0.escaped && $0.char=="#" } }) {
                q.explanation=text(body[(feedback+4)...]);body=body[..<feedback]
            }
            let literal=text(body).uppercased()
            if ["TRUE","FALSE","T","F"].contains(literal) {
                q.kind="判断"; q.options=["正确","错误"]; q.answer=["TRUE","T"].contains(literal) ? 0:1
            } else {
                let starts=body.indices.filter{!input[$0].escaped && ["=","~"].contains(input[$0].char)}
                guard let first=starts.first, text(body[..<first]).isEmpty else {throw AdditionalFormats.invalid}
                var correct:[Int]=[]
                for (index,offset) in starts.enumerated() {
                    let end=index+1<starts.count ? starts[index+1]:body.endIndex
                    var option=body[(offset+1)..<end]
                    if let feedback=option.firstIndex(where:{!$0.escaped && $0.char=="#"}) {option=option[..<feedback]}
                    var positive=input[offset].char=="="
                    if let first=option.first,!first.escaped,first.char=="%" {
                        guard let last=option.dropFirst().firstIndex(where:{!$0.escaped && $0.char=="%"}),let weight=Double(text(option.dropFirst()[..<last])),weight.isFinite else {throw AdditionalFormats.invalid}
                        positive=weight>0;option=option[(last+1)...]
                    }
                    if positive{correct.append(index)}
                    q.options.append(text(option))
                }
                guard let firstCorrect=correct.first else {throw AdditionalFormats.invalid}
                if starts.allSatisfy({input[$0].char=="="}) {
                    guard q.options.count==1 else{throw ExchangeError.invalid("此填空含多个替代答案，无法完整导入。")}
                    q.kind="填空";q.answerText=q.options[0];q.options=[]
                } else {q.answer=firstCorrect;if correct.count>1 {q.kind="多选";q.answerIndices=correct}}
            }
            try q.validate();rows.append(q)
        }
        return rows
    }
}
