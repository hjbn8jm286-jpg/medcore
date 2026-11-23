import CSQLite
import Foundation
import MedCoreCore

/// FTS5 trigram 索引与 `instr()` 检索的等价性检查。
///
/// 这是 B1 的安全底线：索引只允许更快，不允许改变"哪些题被搜出来"。
/// 因此逐用例对比两条路径的 id 集合，任何差异都直接失败。
func searchIndexChecks() throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent("medcore-search-\(UUID().uuidString)", isDirectory: true)
    try fm.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }

    var db: OpaquePointer?
    guard sqlite3_open(root.appendingPathComponent("search.sqlite").path, &db) == SQLITE_OK, let db else {
        throw CocoaError(.fileWriteUnknown)
    }
    defer { sqlite3_close(db) }

    func exec(_ sql: String) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else {
            throw NSError(domain: "SearchIndexCheck", code: Int(sqlite3_errcode(db)),
                          userInfo: [NSLocalizedDescriptionKey: String(cString: sqlite3_errmsg(db))])
        }
    }
    func ids(_ sql: String, _ binds: [String] = []) throws -> [Int64] {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw NSError(domain: "SearchIndexCheck", code: Int(sqlite3_errcode(db)),
                          userInfo: [NSLocalizedDescriptionKey: String(cString: sqlite3_errmsg(db))])
        }
        defer { sqlite3_finalize(statement) }
        for (offset, value) in binds.enumerated() {
            sqlite3_bind_text(statement, Int32(offset + 1), value, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
        }
        var result: [Int64] = []
        while sqlite3_step(statement) == SQLITE_ROW { result.append(sqlite3_column_int64(statement, 0)) }
        return result.sorted()
    }

    try exec("CREATE TABLE questions(id INTEGER PRIMARY KEY, body TEXT NOT NULL);")
    // 系统 SQLite 若未编译 FTS5，这里会直接失败——那 B1 需要换方案。
    try exec(SearchIndex.createSQL)

    let corpus: [String] = [
        "人体解剖学题库：运动系统包括骨学、关节学和肌学",
        "中医基础理论：阴阳五行与藏象学说，辨证论治为纲要",
        "膝关节由股骨下端、胫骨上端和髌骨构成，属滑车关节",
        "肩关节由肱骨头与肩胛骨关节盂构成，运动灵活",
        "呼吸系统包括鼻、咽、喉、气管、支气管和肺",
        "消化系统由消化管和消化腺组成，liver 与 Liver 均为肝",
        "带\"引号\"的题干用于验证 FTS5 字面量转义",
        "中药学：四气五味、升降浮沉、归经与毒性",
        "八纲辨证包括阴阳、表里、寒热、虚实",
        "肌学中三角肌起自锁骨外侧段、肩峰和肩胛冈"
    ]
    for index in 0..<600 {
        let body = corpus[index % corpus.count] + "；编号\(index)"
        try exec("INSERT INTO questions(id,body) VALUES(\(index + 1),'\(body.replacingOccurrences(of: "'", with: "''"))')")
    }
    try exec("INSERT INTO question_search(rowid, body) SELECT id, body FROM questions;")

    // instr() 路径：模拟 MedicalSearch.predicate 的 (OR 组) AND (OR 组)。
    func instrMatches(_ groups: [[String]]) throws -> [Int64] {
        var values: [String] = []
        let clauses: [String] = groups.map { group in
            "(" + group.map { option -> String in
                values.append(SearchIndex.normalize(option))
                return "instr(lower(body),?\(values.count))>0"
            }.joined(separator: " OR ") + ")"
        }
        return try ids("SELECT id FROM questions WHERE " + clauses.joined(separator: " AND "), values)
    }
    func ftsMatches(_ expression: String) throws -> [Int64] {
        try ids("SELECT rowid FROM question_search WHERE question_search MATCH ?", [expression])
    }

    // 1. 表达式编译本身。
    try verify(SearchIndex.matchExpression(keywordGroups: [["关节学"]]) == "\"关节学\"")
    try verify(SearchIndex.matchExpression(keywordGroups: [["关节学", "膝关节"]]) == "(\"关节学\" OR \"膝关节\")")
    try verify(SearchIndex.matchExpression(keywordGroups: [["运动系统"], ["关节学"]]) == "\"运动系统\" AND \"关节学\"")
    // 不足 3 字必须拒绝（trigram 无法匹配），由调用方回落 instr。
    try verify(SearchIndex.matchExpression(keywordGroups: [["骨"]]) == nil)
    try verify(SearchIndex.matchExpression(keywordGroups: [["骨"], ["关节学"]]) == nil)
    // 保守限制：组内混入 2 字同义词（如「肩膀」）会让整组退回 instr，
    // 因为 trigram 无法表达该 OR 分支。后续可用按组 OR 子查询扩展覆盖。
    try verify(SearchIndex.matchExpression(keywordGroups: [["肩关节", "肩膀"]]) == nil)
    try verify(SearchIndex.matchExpression(keywordGroups: []) == nil)
    // 引号转义。
    try verify(SearchIndex.matchExpression(keywordGroups: [["带\"引号\"的题干"]]) == "\"带\"\"引号\"\"的题干\"")

    // 2. 等价性：索引路径必须与原 instr 路径返回完全相同的 id 集合。
    let cases: [(String, [[String]])] = [
        ("单词", [["关节学"]]),
        ("同义词 OR", [["关节学", "膝关节"]]),
        ("双关键词 AND", [["运动系统"], ["关节学"]]),
        ("膝部解剖", [["膝关节"], ["髌骨构成"]]),
        ("中医术语", [["阴阳五行"]]),
        ("英文大小写", [["liver"]]),
        ("含引号", [["带\"引号\"的题干"]]),
        ("有结果与无结果", [["呼吸系统"], ["三角函数"]])
    ]
    for (label, groups) in cases {
        let expected = try instrMatches(groups)
        guard let expression = SearchIndex.matchExpression(keywordGroups: groups) else {
            throw NSError(domain: "SearchIndexCheck", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "用例「\(label)」本应可用索引却被拒绝"])
        }
        let actual = try ftsMatches(expression)
        guard actual == expected else {
            throw NSError(domain: "SearchIndexCheck", code: 2, userInfo: [
                NSLocalizedDescriptionKey: "用例「\(label)」结果不一致：instr=\(expected.count) 条，FTS=\(actual.count) 条"])
        }
        print("  ✓ \(label)：\(actual.count) 条，两条路径一致")
    }

    // 3. 短语匹配等价于 instr(field, 整句)>0。
    for phrase in ["关节学", "阴阳五行与藏象学说", "髌骨构成"] {
        let expected = try ids("SELECT id FROM questions WHERE instr(lower(body),?)>0", [SearchIndex.normalize(phrase)])
        guard let expression = SearchIndex.phraseExpression(phrase) else {
            throw NSError(domain: "SearchIndexCheck", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "短语「\(phrase)」本应可编译"])
        }
        let actual = try ftsMatches(expression)
        guard actual == expected else {
            throw NSError(domain: "SearchIndexCheck", code: 3, userInfo: [
                NSLocalizedDescriptionKey: "短语「\(phrase)」结果不一致：instr=\(expected.count) 条，FTS=\(actual.count) 条"])
        }
    }

    // 4. 短查询必须明确标记为不可用，交由 instr 回落。
    try verify(!SearchIndex.canUseIndex(keywordGroups: [["肾"]]))
    try verify(SearchIndex.phraseExpression("骨") == nil)

    print("PASS: search index (FTS5 available, expression building, instr equivalence, short-query fallback)")
}
