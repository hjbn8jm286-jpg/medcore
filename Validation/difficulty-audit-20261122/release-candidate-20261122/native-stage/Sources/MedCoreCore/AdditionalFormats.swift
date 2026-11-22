import Foundation

enum AdditionalFormats {
    static let invalid = ExchangeError.invalid("题库格式无效，或题型超出此格式支持范围。")
    static func encode(_ rows: [ExchangeQuestion], format: QuestionExchange.Format, teacher: Bool) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        if format == .gift { return try GiftExchange.encode(rows, teacher: teacher) }
        if format == .parquet { return try ParquetExchange.convert(rows: rows, teacher: teacher) }
        var output = Data()
        for row in rows {
            var object = try JSONSerialization.jsonObject(with: encoder.encode(row)) as! [String: Any]
            if !teacher { for key in ["answer","answerIndices","answerText","scoringPoints","translations","explanation","sourceReference"] { object.removeValue(forKey:key) } }
            let bytes = try JSONSerialization.data(withJSONObject:object, options:[.sortedKeys])
            switch format {
            case .pb:
                output.append(10)
                var n = bytes.count
                while n >= 128 { output.append(UInt8(n & 127) | 128); n >>= 7 }
                output.append(UInt8(n)); output.append(bytes)
            case .jsonl: output.append(bytes); output.append(10)
            case .md, .tex:
                let text = QuestionTextTemplate.template([row],teacher:teacher)
                let block: String
                if format == .md {
                    block = text.components(separatedBy:"\n").map { "    " + $0 }.joined(separator:"\n") + "\n\n"
                } else {
                    guard !text.contains("\\end{verbatim}") else { throw invalid }
                    block = "\\begin{verbatim}\n" + text + "\n\\end{verbatim}\n\n"
                }
                output.append(Data(block.utf8))
            default: throw invalid
            }
        }
        if format == .tex { return Data("\\documentclass{ctexart}\n\\begin{document}\n".utf8) + output + Data("\\end{document}\n".utf8) }
        return output
    }
    static func decode(_ data: Data, format: QuestionExchange.Format) throws -> [ExchangeQuestion] {
        if format == .gift { return try GiftExchange.decode(data) }
        if format == .parquet { return try ParquetExchange.read(data) }
        var records: [Data] = []
        if format == .pb {
            var index = 0
            while index < data.count {
                guard data[index] == 10 else { throw invalid }; index += 1
                var length = 0, shift = 0
                while true {
                    guard index < data.count, shift <= 28 else { throw invalid }
                    let b = Int(data[index]); index += 1
                    length |= (b & 127) << shift
                    if b < 128 { break }; shift += 7
                }
                guard length <= data.count-index, records.count < 100_000 else { throw invalid }
                records.append(data.subdata(in:index..<index+length)); index += length
            }
        } else {
            guard let text = String(data:data,encoding:.utf8) else { throw invalid }
            if format == .md {
                let lines=text.components(separatedBy:.newlines).map { $0.hasPrefix("    ") ? String($0.dropFirst(4)) : $0 }
                return try QuestionTextTemplate.parseTemplate(lines.joined(separator:"\n"))
            }
            if format == .tex {
                var inside=false, lines:[String]=[]
                for line in text.components(separatedBy:.newlines) {
                    switch line.trimmingCharacters(in:.whitespaces) {
                    case "\\begin{verbatim}": guard !inside else{throw invalid}; inside=true
                    case "\\end{verbatim}": guard inside else{throw invalid}; inside=false
                    default: if inside {lines.append(line)}
                    }
                }
                guard !inside else{throw invalid}
                return try QuestionTextTemplate.parseTemplate(lines.joined(separator:"\n"))
            }
            records = text.split(whereSeparator: \.isNewline).map {Data($0.utf8)}

        }
        guard !records.isEmpty else { throw invalid }
        return try records.map { try JSONDecoder().decode(ExchangeQuestion.self,from:$0) }
    }
}
