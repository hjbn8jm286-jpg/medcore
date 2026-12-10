import SwiftUI

// MARK: - Lab

private struct LabItem: Decodable, Identifiable {
    let id: String
    let goal: String?
    let status: String?
}

private struct LabList: Decodable {
    let labs: [LabItem]
}

struct LabView: View {
    @ObservedObject var center: Center
    @State private var labs: [LabItem] = []
    @State private var error = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("Veltrix Lab").font(.largeTitle.bold())
                if !error.isEmpty { Text(error).foregroundStyle(.red) }
                if labs.isEmpty {
                    Text("暂无实验室记录").font(.caption).foregroundStyle(.secondary)
                } else {
                    ForEach(labs) { lab in
                        HStack(spacing: 8) {
                            Text(lab.status ?? "-").font(.caption).frame(width: 80, alignment: .leading)
                                .foregroundStyle(lab.status == "candidate" ? .green : .secondary)
                            Text(lab.id.prefix(8)).font(.caption.monospaced())
                            Text(lab.goal ?? "").lineLimit(1)
                        }
                        .padding(.vertical, 2)
                    }
                }
                Divider()
                Text("说明：候选版本不会自动部署；部署需经 Flow 的 WAITING_APPROVAL 审批。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding(28)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .task {
            while !Task.isCancelled {
                await refresh()
                try? await Task.sleep(nanoseconds: 6_000_000_000)
            }
        }
    }

    func refresh() async {
        let result = await bridgeCall(["status"], executable: "evolution.py")
        if result.code == 0, let data = result.text.data(using: .utf8),
           let value = try? JSONDecoder().decode(LabList.self, from: data) {
            labs = value.labs
            error = ""
        } else {
            error = "无法读取实验室状态（退出码 " + String(result.code) + "）"
        }
    }
}

// MARK: - Search

private struct SearchHit: Decodable, Identifiable {
    var id: String { file + ":" + String(line) }
    let file: String
    let line: Int
    let text: String
}

private struct SearchResult: Decodable {
    let query: String
    let count: Int
    let hits: [SearchHit]
}

struct SearchView: View {
    @ObservedObject var center: Center
    @State private var query = ""
    @State private var hits: [SearchHit] = []
    @State private var message = "输入关键词检索代码（本地索引/文件）"

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("Veltrix Search").font(.largeTitle.bold())
                HStack {
                    TextField("搜索关键词，如 classify_error", text: $query)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit { Task { await runSearch() } }
                    Button("搜索") { Task { await runSearch() } }
                }
                Text(message).font(.caption).foregroundStyle(.secondary)
                ForEach(hits) { hit in
                    VStack(alignment: .leading, spacing: 2) {
                        Text((hit.file as NSString).lastPathComponent + ":" + String(hit.line))
                            .font(.caption.monospaced()).foregroundStyle(.blue)
                        Text(hit.text).font(.caption).lineLimit(2)
                    }
                    .padding(.vertical, 2)
                }
            }
            .padding(28)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    func runSearch() async {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let result = await bridgeCall(["find", "--query", text, "--limit", "30"], executable: "search.py")
        if result.code == 0, let data = result.text.data(using: .utf8),
           let value = try? JSONDecoder().decode(SearchResult.self, from: data) {
            hits = value.hits
            message = "命中 \(value.count) 条"
        } else {
            hits = []
            message = "无结果或检索失败（退出码 \(result.code)）"
        }
    }
}
