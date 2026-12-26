#if DEBUG
import Foundation
import MedCoreCore

func checkKnowledgeExcerptQuiz() throws {
    struct Failed: Error {}
    let source="红签用于甲组。蓝签用于乙组。绿签用于丙组。"
    let valid=#"[{"stem":"若要标识甲组，应取哪张签？","options":["红签","蓝签","绿签"],"answer":0,"quote":"红签用于甲组。"}]"#
    func require(_ value:Bool)throws{if !value {throw Failed()}}
    func rejected(_ response:String,limit:Int=5)throws {try require((try? KnowledgeExcerptQuiz.decode(response,source:source,limit:limit)) == nil)}
    let items=try KnowledgeExcerptQuiz.decode(valid,source:source,limit:1)
    try require(items.count==1 && items[0].answer==0 && items[0].options==["红签","蓝签","绿签"])
    try require(try KnowledgeExcerptQuiz.decode("[]",source:source,limit:5).isEmpty)
    try require(try KnowledgeExcerptQuiz.decode("[]",source:"考试范围：阴阳、五行、藏象。",limit:3).isEmpty)
    try require(KnowledgeExcerptQuiz.instruction(count:3).contains("没有包含答案的陈述，必须返回[]"))
    try rejected(valid.replacingOccurrences(of:"红签用于甲组。",with:"红签用于外部组。"))
    try rejected(valid.replacingOccurrences(of:"\"answer\":0",with:"\"answer\":1"))
    try rejected(valid.replacingOccurrences(of:"\"绿签\"",with:"\"黄签\""))
    try rejected(valid.replacingOccurrences(of:"\"绿签\"",with:"\"蓝签\""))
    try rejected(valid.replacingOccurrences(of:"\"answer\":0",with:"\"answer\":3"))
    try rejected(valid.replacingOccurrences(of:"\"answer\":0",with:"\"answer\":true"))
    try rejected(valid.replacingOccurrences(of:"\"answer\":0",with:"\"answer\":0.5"))
    try rejected(valid.replacingOccurrences(of:"\"quote\":",with:"\"extra\":1,\"quote\":"))
    try rejected("```json\n"+valid+"\n```")
    let repeated=String(valid.dropLast())+","+String(valid.dropFirst())
    try rejected(repeated);try rejected(repeated,limit:1)
    let changedStem=String(valid.dropLast())+","+String(valid.replacingOccurrences(of:"若要标识甲组，应取哪张签？",with:"请选出甲组所用标记。").dropFirst())
    try rejected(changedStem)
    try rejected(repeated.replacingOccurrences(of:"若要标识甲组，应取哪张签？",with:"同一答案"))
    try require((try? KnowledgeExcerptQuiz.decode("[]",source:"",limit:1)) == nil)
    for model in TextbookSelectionAI.models {
        let request=try KnowledgeExcerptQuiz.request(source:source,count:3,model:model,key:"synthetic-not-a-key")
        let body=try JSONSerialization.jsonObject(with:request.httpBody!) as! [String:Any]
        let messages=body["messages"] as! [[String:String]]
        let input=try JSONSerialization.jsonObject(with:Data(messages[1]["content"]!.utf8)) as! [String:String]
        try require(input == ["quoted_excerpt":source] && body["model"] as? String == model && messages[0]["content"]!.contains("最多3"))
    }
    print("Knowledge excerpt quiz: bounded JSON, source/evidence/answer spans, flexible stem, duplicate and invalid shape guards, empty result and both model payloads passed; mock only")
}
#endif
