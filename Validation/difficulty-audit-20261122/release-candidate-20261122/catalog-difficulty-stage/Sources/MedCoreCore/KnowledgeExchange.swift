import Foundation

public enum KnowledgeExchange {
    private struct Row:Decodable{let title:String;let body:String;let textbook:String?;let chapter:String?;let questionReferences:[String]?}
    public static func decode(_ data:Data,format:String,fallbackTitle:String="导入知识点")throws->[KnowledgePoint]{
        guard data.count<=10_000_000 else{throw StoreError.invalidInput}
        let points:[KnowledgePoint]
        if format=="json"{points=try JSONDecoder().decode([Row].self,from:data).map{KnowledgePoint(title:$0.title,body:$0.body,textbook:$0.textbook ?? "",chapter:$0.chapter ?? "",questionReferences:$0.questionReferences ?? [],origin:"imported")}}
        else{
            guard var text=String(data:data,encoding:.utf8)else{throw StoreError.invalidInput}
            if text.first=="\u{feff}"{text.removeFirst()}
            if format=="csv"{
                let rows=try QuestionExchange.parse(text,delimiter:",")
                guard rows.first==["title","body","textbook","chapter","questionReferences"]else{throw ExchangeError.invalid("CSV 表头：title,body,textbook,chapter,questionReferences；关联题目列为 JSON 数组。")}
                points=try rows.dropFirst().map{r in guard r.count==5 else{throw StoreError.invalidInput};return KnowledgePoint(title:r[0],body:r[1],textbook:r[2],chapter:r[3],questionReferences:r[4].isEmpty ? []:try JSONDecoder().decode([String].self,from:Data(r[4].utf8)),origin:"imported")}
            }else{
                points=text.components(separatedBy:"\n---").compactMap{block in
                    let lines=block.trimmingCharacters(in:.whitespacesAndNewlines).components(separatedBy:.newlines)
                    guard let first=lines.first,!first.isEmpty else{return nil}
                    return KnowledgePoint(title:first.replacingOccurrences(of:#"^#+\s*"#,with:"",options:.regularExpression),body:lines.count>1 ? lines.dropFirst().joined(separator:"\n"):first,textbook:"",chapter:"",origin:"imported")
                }
            }
        }
        guard !points.isEmpty,points.count<=10_000 else{throw StoreError.invalidInput};for p in points{try p.validate()};return points
    }
}
