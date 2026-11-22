import SwiftUI
import MedCoreCore

struct AnswerCorrectionImpact {
    struct Row: Identifiable {
        let id: UUID
        let date: Date
        let title: String
        let before: Int?
        let after: Int?
        let reason: String?
        var changed: Bool { before != nil && after != nil && before != after }
    }
    static func rows(question: Question, proposed: Set<Int>, papers: [FixedExam], attempts: [ExamAttempt]) -> [Row] {
        let valid = !proposed.isEmpty && proposed.isSubset(of: Set(question.options.indices)) && (question.kind == "多选" || proposed.count == 1)
        return attempts.compactMap { attempt in
            let matchingPapers = papers.filter { $0.id == attempt.paperID }
            guard matchingPapers.count == 1, let paper = matchingPapers.first else {
                guard attempt.responses[question.id] != nil else { return nil }
                return Row(id: attempt.id, date: attempt.started, title: "历史试卷", before: nil, after: nil, reason: "试卷快照缺失或重复，无法计算")
            }
            let items = paper.items.filter { $0.question.id == question.id }
            guard !items.isEmpty else { return nil }
            let title = paper.rules.name.isEmpty ? "未命名试卷" : paper.rules.name
            func unknown(_ text: String) -> Row { Row(id: attempt.id, date: attempt.started, title: title, before: nil, after: nil, reason: text) }
            guard items.count == 1, let item = items.first else { return unknown("题目身份重复，无法计算") }
            guard attempt.submitted else { return unknown("尚未提交，不计入历史影响") }
            guard valid, item.objective, !item.question.needsAnswerKey else { return unknown("答案不完整或题型不支持，无法计算") }
            guard item.question.prompt == question.prompt, item.question.options == question.options, item.question.kind == question.kind else { return unknown("历史题干、选项或题型已变化，不能套用当前答案") }
            let oldKey = Set(item.question.answerIndices ?? [item.question.answer])
            guard !oldKey.isEmpty, oldKey.isSubset(of: Set(item.question.options.indices)) else { return unknown("历史答案无效，无法计算") }
            var revised = item.question
            revised.answerIndices = proposed.sorted()
            let newItem = FixedExam.Item(question: revised, points: item.points, catalogChapter: item.catalogChapter)
            return Row(id: attempt.id, date: attempt.started, title: title, before: attempt.score(item), after: attempt.score(newItem), reason: nil)
        }.sorted { $0.date > $1.date }
    }
}

struct AnswerCorrectionPreview: View {
    let question: Question
    let root: URL
    @Environment(\.dismiss) private var dismiss
    @State private var proposed = Set<Int>()
    @State private var papers: [FixedExam] = []
    @State private var attempts: [ExamAttempt] = []
    @State private var warning = ""
    @State private var loaded = false
    private var rows: [AnswerCorrectionImpact.Row] { AnswerCorrectionImpact.rows(question: question, proposed: proposed, papers: papers, attempts: attempts) }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack { Text("答案更正预览").font(.title2.bold()); Spacer(); Button("关闭") { dismiss() } }
            Text("只读模拟。不会修改题库、历史试卷、分数、错题本或同步记录。").foregroundStyle(.secondary)
            Text(verbatim: question.prompt).lineLimit(4)
            Text("选择拟更正的答案（不是保存答案）").font(.headline)
            ForEach(question.options.indices, id: \.self) { index in
                Toggle(isOn: Binding(get: { proposed.contains(index) }, set: { selected in
                    if selected { if question.kind != "多选" { proposed.removeAll() }; proposed.insert(index) }
                    else { proposed.remove(index) }
                })) { Text(verbatim: "\(index + 1). " + question.options[index]) }
            }
            Divider()
            if !loaded { ProgressView() }
            else if proposed.isEmpty { Text("先选择拟更正答案。") }
            else {
                Text("可计算 \(rows.filter { $0.before != nil }.count) 次 · 分数变化 \(rows.filter(\.changed).count) 次 · 无法计算/未提交 \(rows.filter { $0.before == nil }.count) 次")
                List(rows) { row in
                    VStack(alignment: .leading) {
                        Text(verbatim: row.title).font(.headline)
                        Text(row.date, style: .date).font(.caption)
                        if let reason = row.reason { Text(verbatim: reason).foregroundStyle(.secondary) }
                        else if let before = row.before, let after = row.after { Text("本题得分：\(before) → \(after)" + (row.changed ? "（变化）" : "（不变）")) }
                    }
                }.frame(minHeight: 160)
                if rows.isEmpty { Text("没有找到可关联的历史试卷记录，不代表普通练习记录不受影响。") }
            }
            Text("范围：本机独立试卷快照。普通练习、未保留题目身份的记录及其他设备尚未同步的记录未计算。相同 ID 但题干/选项变化时不推算。").font(.caption).foregroundStyle(.secondary)
            if !warning.isEmpty { Text(verbatim: warning).font(.caption).foregroundStyle(.orange) }
        }.padding(20).frame(minWidth: 580, minHeight: 530)
        .task { load() }
    }
    private func load() {
        var failures = 0
        func read<T: Decodable>(_ kind: String, as: T.Type) -> [T] {
            let directory = root.appendingPathComponent("Exams").appendingPathComponent(kind)
            guard FileManager.default.fileExists(atPath: directory.path) else { return [] }
            do {
                return try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil).filter { $0.pathExtension == "json" }.compactMap { url in
                    do { return try JSONDecoder().decode(T.self, from: Data(contentsOf: url)) }
                    catch { failures += 1; return nil }
                }
            } catch { failures += 1; return [] }
        }
        PersonalExamArchive.coordinated {
            papers = read("papers", as: FixedExam.self)
            attempts = read("attempts", as: ExamAttempt.self)
        }
        let known = Set(papers.map(\.id))
        let missing = attempts.filter { !known.contains($0.paperID) }.count
        warning = (failures > 0 ? "\(failures) 个文件/目录无法读取，结果不完整。" : "") + (missing > 0 ? "\(missing) 次答题缺少试卷快照，可能有无法关联的记录。" : "")
        loaded = true
    }
}

@MainActor func checkAnswerCorrectionPreview() throws {
    let bytes = Data(#"{"developmentOnly":false,"medicallyReviewed":false,"chapter":"","knowledge":"","difficulty":1,"localID":7,"textbook":"Synthetic","packageNamespace":"fixture","prompt":"Synthetic question","options":["A","B","C","D"],"answer":0,"answerIndices":[0],"explanation":"","kind":"多选"}"#.utf8)
    let q = try JSONDecoder().decode(Question.self, from: bytes)
    let paper = FixedExam(rules: ExamRules(), items: [.init(question: q, points: 2)])
    var attempt = ExamAttempt(paper: paper); attempt.submitted = true
    attempt.responses[q.id] = .init(selected: [0,1])
    func rows(_ keys: Set<Int>, _ ps: [FixedExam]? = nil, _ ats: [ExamAttempt]? = nil) -> [AnswerCorrectionImpact.Row] { AnswerCorrectionImpact.rows(question: q, proposed: keys, papers: ps ?? [paper], attempts: ats ?? [attempt]) }
    func require(_ yes: Bool) throws { if !yes { throw CocoaError(.validationMissingMandatoryProperty) } }
    try require(rows([0,1]).first?.before == 0 && rows([0,1]).first?.after == 2)
    try require(rows([0]).first?.changed == false)
    try require(rows([2]).first?.before == 0 && rows([2]).first?.after == 0)
    try require(rows([0], []).first?.before == nil)
    var unsubmitted = attempt; unsubmitted.submitted = false
    try require(rows([0,1], [paper], [unsubmitted]).first?.before == nil)
    var changed = q; changed.kind = "单选"
    let changedPaper = FixedExam(id: paper.id, rules: paper.rules, items: [.init(question: changed, points: 2)])
    try require(rows([0], [changedPaper]).first?.before == nil)
    try require(rows([9]).first?.before == nil)
    let unrelated = FixedExam(id: paper.id, rules: paper.rules, items: [])
    try require(rows([0], [unrelated]).isEmpty)
    try require(rows([0], [paper, paper]).first?.before == nil)
    var historical = q; historical.answerIndices = [0,1]
    let historicalPaper = FixedExam(id: paper.id, rules: paper.rules, items: [.init(question: historical, points: 2)])
    try require(rows([0], [historicalPaper]).first?.before == 2 && rows([0], [historicalPaper]).first?.after == 0)
    var unanswered = attempt; unanswered.responses = [:]
    try require(rows([0,1], [paper], [unanswered]).first?.after == 0)
    let otherBytes = Data(String(decoding: bytes, as: UTF8.self).replacingOccurrences(of: "fixture", with: "another-package").utf8)
    let other = try JSONDecoder().decode(Question.self, from: otherBytes)
    try require(AnswerCorrectionImpact.rows(question: other, proposed: [0], papers: [paper], attempts: [attempt]).isEmpty)
    print("Answer correction preview: 12 synthetic checks passed; no Store or user files opened")
}
