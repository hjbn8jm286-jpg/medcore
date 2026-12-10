import Foundation
import CSQLite

enum AnatomyTopics {
    private static let vocabulary = [
        "冠状动脉", "心传导系统", "肝门静脉", "肠系膜上动脉", "大隐静脉", "主动脉", "肺动脉", "颈动脉", "锁骨下动脉", "心包", "心房", "心室", "心瓣膜", "胸导管", "乳糜池", "淋巴结", "脾", "掌浅弓", "掌深弓", "阑尾", "直肠", "结肠", "十二指肠", "小肠", "空肠", "回肠", "腹膜", "网膜", "食管", "胃", "胆囊", "胰", "肝", "舌", "咽", "喉", "支气管", "气管", "胸膜", "肺", "输尿管", "膀胱", "尿道", "肾", "输卵管", "子宫", "卵巢", "前列腺", "睾丸", "输精管", "甲状旁腺", "甲状腺", "垂体", "肾上腺", "视网膜", "角膜", "晶状体", "眼球", "鼓膜", "内耳", "中耳", "动脉", "静脉", "心"
    ]
    static func classify(_ label: String, prompt: String) -> String {
        guard label.trimmingCharacters(in:.whitespacesAndNewlines) == "外部复习题" else { return label }
        if prompt.contains("起博点") || prompt.contains("起搏点") { return "心传导系统" }
        var remaining = prompt
        var found: [String] = []
        for name in vocabulary.sorted(by: { $0.count > $1.count }) where remaining.contains(name) {
            found.append(name)
            remaining = remaining.replacingOccurrences(of:name,with:" ")
            if found.count == 2 { break }
        }
        return found.isEmpty ? "待归类" : found.joined(separator:"、")
    }
    static func register(_ db: OpaquePointer?) {
        sqlite3_create_function_v2(db,"anatomy_topic",2,SQLITE_UTF8 | SQLITE_DETERMINISTIC,nil,{ ctx,_,args in
            guard let args, let label = sqlite3_value_text(args[0]), let stem = sqlite3_value_text(args[1]) else { sqlite3_result_null(ctx); return }
            sqlite3_result_text(ctx,AnatomyTopics.classify(String(cString:label),prompt:String(cString:stem)),-1,unsafeBitCast(-1,to:sqlite3_destructor_type.self))
        },nil,nil,nil)
    }
}
