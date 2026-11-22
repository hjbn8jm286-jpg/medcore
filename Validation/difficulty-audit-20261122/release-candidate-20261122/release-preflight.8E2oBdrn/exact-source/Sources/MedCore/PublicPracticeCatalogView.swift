import SwiftUI

struct PublicPracticeCatalogView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var catalog: PublicPracticeCatalog?
    @State private var error = ""
    @State private var query = ""
    @State private var cursor: Int?
    @State private var previous: [Int?] = []
    @State private var selection: String?
    @State private var answers: [String: Int] = [:]
    @State private var showingSummary = false
    @State private var programmaticQueryReset = false
    private var page: PublicPracticeCatalog.Page { catalog?.page(query: query, after: cursor) ?? .init(items: [], next: nil) }
    private var selected: PublicPracticeItem? { catalog?.items.first { $0.id == selection } }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("泌尿系统练习").font(.title2.bold())
                Spacer()
                Button("查看本轮结果") { showingSummary = true }.disabled(answers.isEmpty)
                Button("返回题库资源") { dismiss() }
            }
            Text(PublicPracticeSeed.title).font(.headline)
            Text("本机内置 · 10 题 · 修订 1 · 尚未远程同步或发布").font(.caption).foregroundStyle(.secondary)
            Text("本轮练习仅保留在此窗口，关闭后不保存，不写入私人答题记录或错题本。").font(.caption).foregroundStyle(.secondary)
            TextField("搜索题干、选项与解析，如：肾柱、输尿管、膀胱 三角", text: $query)
                .textFieldStyle(.roundedBorder)
                .onChange(of: query) { _, value in
                    if programmaticQueryReset { programmaticQueryReset = false; return }
                    if value.count > 120 { query = String(value.prefix(120)) }
                    cursor = nil; previous = []; selection = nil; showingSummary = false
                }
            if !error.isEmpty { Text(error).foregroundStyle(.red) }
            HSplitView {
                VStack(alignment: .leading) {
                    if page.items.isEmpty { ContentUnavailableView.search(text: query) }
                    else {
                        List(page.items, selection: $selection) { item in
                            VStack(alignment: .leading, spacing: 4) {
                                Text("\(item.ordinal)．\(item.title)")
                                Text(answers[item.responseID] == nil ? "未答" : "已答").font(.caption).foregroundStyle(.secondary)
                            }.tag(item.id)
                        }.onChange(of: selection) { showingSummary = false }
                    }
                    HStack {
                        Button("上一页") {
                            guard !previous.isEmpty else { return }
                            cursor = previous.removeLast(); selection = nil
                        }.disabled(previous.isEmpty)
                        Text("第 \(previous.count + 1) 页").font(.caption)
                        Button("下一页") {
                            guard let next = page.next else { return }
                            previous.append(cursor); cursor = next; selection = nil
                        }.disabled(page.next == nil)
                    }
                }.frame(minWidth: 220, idealWidth: 260, maxWidth: 340)
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        if showingSummary { summary }
                        else if let item = selected { detail(item) }
                        else { ContentUnavailableView("选择一道题目", systemImage: "list.bullet.rectangle", description: Text("点击选项即可判分并查看完整解析。可搜索、翻页或按顺序练习。")) }
                    }.padding().frame(maxWidth: .infinity, alignment: .leading)
                }.frame(minWidth: 430)
            }
        }.padding(20).frame(minWidth: 850, idealWidth: 1000, minHeight: 620, idealHeight: 720)
        .task {
            do { catalog = try PublicPracticeCatalog.approved(); selection = catalog?.items.first?.id }
            catch { self.error = error.localizedDescription }
        }
    }
    @ViewBuilder private func detail(_ item: PublicPracticeItem) -> some View {
        Text("\(item.ordinal)．\(item.title)").font(.title3.bold())
        Text(.init(item.prompt)).textSelection(.enabled)
        Text("单选题：点击即提交，本轮提交后不能修改。").font(.caption).foregroundStyle(.secondary)
        ForEach(item.options.indices, id: \.self) { i in
            Button {
                guard answers[item.responseID] == nil else { return }
                answers[item.responseID] = i
            } label: {
                HStack(alignment: .top) {
                    Image(systemName: answers[item.responseID] == i ? "checkmark.circle.fill" : "circle")
                    Text(String(UnicodeScalar(65 + i)!) + ". " + item.options[i]).multilineTextAlignment(.leading)
                    Spacer()
                }.padding(8).frame(maxWidth: .infinity, alignment: .leading)
            }.disabled(answers[item.responseID] != nil)
        }
        if let answer = answers[item.responseID] {
            Label(answer == item.answer ? "回答正确" : "回答错误", systemImage: answer == item.answer ? "checkmark.circle.fill" : "xmark.circle.fill")
                .foregroundStyle(answer == item.answer ? .green : .orange)
            Text("正确答案：" + String(UnicodeScalar(65 + item.answer)!)).bold()
            Text("解析（提供者原文；其中页码说明不等于已核验的教材跳转）").font(.caption).foregroundStyle(.secondary)
            // Verbatim preserves all paragraphs, bullet points and the authored table.
            Text(verbatim: item.explanation).textSelection(.enabled)
            if let status = PublicPracticeEvidence.inferredPageStatus(for: item) {
                Text(status).font(.caption).foregroundStyle(.secondary)
            }
            TextbookEvidenceEntry(link: PublicPracticeEvidence.link(for: item))
            HStack {
                Button("下一题") { next(after: item) }
                Button("查看本轮结果") { showingSummary = true }
            }
        }
        Text("\(item.id) · 修订 \(item.revision)").font(.caption2).foregroundStyle(.tertiary).textSelection(.enabled)
    }
    private var summary: some View {
        let all = catalog?.items ?? []
        let correct = all.filter { answers[$0.responseID] == $0.answer }.count
        return VStack(alignment: .leading, spacing: 12) {
            Text("本轮结果").font(.title2.bold())
            Text("已答 \(answers.count) / \(all.count) · 正确 \(correct) · 未答 \(all.count - answers.count)")
            ForEach(all) { item in
                Button {
                    navigate(to: item)
                } label: {
                    Text("\(item.ordinal)．\(item.title) · " + (answers[item.responseID].map { $0 == item.answer ? "正确" : "错误" } ?? "未答"))
                }
            }
            Button("开始新一轮") { answers = [:]; if let first = all.first { navigate(to: first) } }
        }
    }
    private func next(after item: PublicPracticeItem) {
        guard let all = catalog?.items, let index = all.firstIndex(where: { $0.id == item.id }) else { return }
        if index + 1 == all.count { showingSummary = true }
        else {
            navigate(to: all[index + 1])
        }
    }
    private func navigate(to item: PublicPracticeItem) {
        if !query.isEmpty { programmaticQueryReset = true; query = "" }
        guard let index = catalog?.items.firstIndex(where: { $0.id == item.id }) else { return }
        let pageNumber = index / 5
        cursor = pageNumber == 0 ? nil : pageNumber * 5 - 1
        previous = (0..<pageNumber).map { $0 == 0 ? nil : $0 * 5 - 1 }
        selection = item.id; showingSummary = false
    }
}
