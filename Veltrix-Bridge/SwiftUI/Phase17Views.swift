import SwiftUI

private struct InfraSvc: Decodable {
    let ssh: Bool?
    let python3: Bool?
}

private struct InfraReg: Decodable {
    let services: [String: InfraSvc]?
}

private struct InfraAccess: Decodable {
    let `default`: String?
    let allow: [String]?
}

private struct FsHit: Decodable, Identifiable {
    var id: String { source + ":" + (line ?? "") }
    let kind: String?
    let source: String
    let line: String?
    let text: String?
}

private struct FsResult: Decodable {
    let count: Int
    let results: [FsHit]
}

private struct KnStats: Decodable {
    let indexed: Int?
}

struct InfraView: View {
    @ObservedObject var center: Center
    @State private var registry: [(String, InfraSvc)] = []
    @State private var access: InfraAccess?
    @State private var query = "phoenix"
    @State private var hits: [FsHit] = []
    @State private var indexed = 0
    @State private var error = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Intelligent Infrastructure").font(.largeTitle.bold())
                if !error.isEmpty { Text(error).foregroundStyle(.red) }

                if let a = access {
                    HStack(spacing: 8) {
                        Circle().fill(a.allow?.isEmpty == false ? Color.green : Color.orange)
                            .frame(width: 10, height: 10)
                        Text("访问策略：默认 \(a.default ?? "-")").bold()
                        Text("｜已授权：\((a.allow ?? []).joined(separator: ", "))")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Divider()
                }

                Text("七系统服务注册表").font(.headline)
                ForEach(registry, id: \.0) { node, svc in
                    HStack(spacing: 8) {
                        Text(node).frame(width: 92, alignment: .leading)
                        Text("SSH " + (svc.ssh == true ? "✅" : "❌")).font(.caption)
                        Text("Python " + (svc.python3 == true ? "✅" : "❌")).font(.caption)
                        Spacer()
                    }
                }

                Divider()
                Text("联合搜索（本地索引 \(indexed) 文件）").font(.headline)
                HStack {
                    TextField("搜索代码/日志/报告", text: $query)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit { Task { await runSearch() } }
                    Button("搜索") { Task { await runSearch() } }
                }
                ForEach(hits.prefix(10)) { hit in
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(hit.kind ?? "-") · \(URL(fileURLWithPath: hit.source).lastPathComponent):\(hit.line ?? "")")
                            .font(.caption2).foregroundStyle(.secondary)
                        Text(hit.text ?? "").font(.caption).lineLimit(1)
                    }
                    .padding(.vertical, 1)
                }
            }
            .padding(28)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .task {
            while !Task.isCancelled {
                await refresh()
                try? await Task.sleep(nanoseconds: 12_000_000_000)
            }
        }
    }

    func refresh() async {
        let svc = await bridgeCall(["services"], executable: "infra.py")
        if svc.code == 0, let d = svc.text.data(using: .utf8),
           let v = try? JSONDecoder().decode(InfraReg.self, from: d), let s = v.services {
            registry = s.sorted { $0.key < $1.key }
            error = ""
        }
        let acc = await bridgeCall(["access"], executable: "infra.py")
        if acc.code == 0, let d = acc.text.data(using: .utf8),
           let v = try? JSONDecoder().decode(InfraAccess.self, from: d) {
            access = v
        }
        let st = await bridgeCall(["stats"], executable: "fsearch.py")
        if st.code == 0, let d = st.text.data(using: .utf8),
           let v = try? JSONDecoder().decode(KnStats.self, from: d) {
            indexed = v.indexed ?? 0
        }
    }

    func runSearch() async {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let result = await bridgeCall(["search", "--query", text, "--limit", "20"], executable: "fsearch.py")
        if result.code == 0, let d = result.text.data(using: .utf8),
           let v = try? JSONDecoder().decode(FsResult.self, from: d) {
            hits = v.results
        }
    }
}
