import Foundation
enum StoreError:Error { case invalidInput }
public struct KnowledgePoint: Identifiable, Codable, Sendable {
    public var medicallyReviewed: Bool? = nil
    public var editionID: String?
    public var reviewSource: String? = nil
    public var id: String
    public var title: String
    public var body: String
    public var textbook: String
    public var chapter: String
    public var questionReferences: [String]
    public var origin: String
    public var isPublic: Bool
    public init(id: String = UUID().uuidString, title: String = "", body: String = "", textbook: String = "", chapter: String = "", questionReferences: [String] = [], origin: String = "manual", isPublic: Bool = false, editionID: String? = nil) {
        self.editionID = editionID
        self.id=id; self.title=title; self.body=body; self.textbook=textbook; self.chapter=chapter; self.questionReferences=questionReferences; self.origin=origin; self.isPublic=isPublic
    }
    public func validate() throws {
        guard !id.isEmpty, !title.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty, !body.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty, title.count<=500, body.count<=100_000, questionReferences.count<=1000, ["manual","imported"].contains(origin) else { throw StoreError.invalidInput }
    }
}

let args=CommandLine.arguments
if args[1]=="encode" {
 let fixture=[KnowledgePoint(id:"C0DA787A-B581-4F3B-A5D0-201B164E0F23",title:"来自 Mac 的自测笔记",body:"JSON 往返测试。\n保留第二行。",textbook:"中医基础理论",chapter:"第五章 经络",questionReferences:["QA-MAC:23"],origin:"manual",editionID:"9787524703235")]
 try JSONEncoder().encode(fixture).write(to:URL(fileURLWithPath:args[2]),options:.atomic)
} else {
 let items=try JSONDecoder().decode([KnowledgePoint].self,from:Data(contentsOf:URL(fileURLWithPath:args[2])))
 try items.forEach {try $0.validate()}
 let copied=items.first { $0.id=="C0DA787A-B581-4F3B-A5D0-201B164E0F23" }
 guard let copied,copied.body=="JSON 往返测试。\n保留第二行。" && copied.editionID=="9787524703235" && copied.questionReferences==["QA-MAC:23"] && !copied.isPublic else { fatalError("Mac did not recover exact reference fields") }
 print("PASS Mac KnowledgePoint decodes Linux JSON, including edition and links")
}
