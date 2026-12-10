import Foundation

public enum StructuredExport {
    public static let extensions = ["xml", "yaml"]

    public static func encode(_ questions: [ExchangeQuestion], extension ext: String, teacher: Bool) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        var output = ext == "xml" ? "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<questions>\n" : "---\nquestions:\n"
        guard extensions.contains(ext) else { throw ExchangeError.invalid("不支持的导出格式") }
        for question in questions {
            var data = try JSONSerialization.jsonObject(with: encoder.encode(question)) as! [String:Any]
            if !teacher {
                for key in ["answer","answerIndices","answerText","scoringPoints","translations","explanation","sourceReference"] { data.removeValue(forKey:key) }
            }
            if ext == "yaml" {
                // JSON flow mappings and quoted strings are valid YAML 1.2.
                let bytes = try JSONSerialization.data(withJSONObject:data,options:[.sortedKeys,.withoutEscapingSlashes])
                output += "  - " + String(decoding:bytes,as:UTF8.self) + "\n"
            } else {
                output += "  <question>\n"
                for key in data.keys.sorted() {
                    func escape(_ value: Any) throws -> String {
                        let text = String(describing:value)
                        guard text.unicodeScalars.allSatisfy({ [9,10,13].contains($0.value) || ($0.value >= 32 && $0.value != 65534 && $0.value != 65535) }) else { throw ExchangeError.invalid("题目含有 XML 不支持的控制字符") }
                        return text.replacingOccurrences(of:"&",with:"&amp;").replacingOccurrences(of:"<",with:"&lt;").replacingOccurrences(of:">",with:"&gt;")
                    }
                    let value = data[key]!
                    let body = try (value as? [Any])?.map { "<item>" + (try escape($0)) + "</item>" }.joined() ?? escape(value)
                    output += "    <\(key)>\(body)</\(key)>\n"
                }
                output += "  </question>\n"
            }
        }
        if ext == "xml" { output += "</questions>\n" }
        return Data(output.utf8)
    }
}
