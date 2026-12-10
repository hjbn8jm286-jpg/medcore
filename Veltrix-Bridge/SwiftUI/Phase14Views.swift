import SwiftUI

private struct DeskApp: Decodable, Identifiable {
    var id: String { node + "|" + name }
    let name: String
    let node: String
    let exec: String?
}

private struct DeskAppList: Decodable {
    let count: Int
    let apps: [DeskApp]
}

private struct DeskWorkspace: Decodable, Identifiable {
    var id: String { name }
    let name: String
    let nodes: Int
    let apps: Int
}

private struct DeskWorkspaceList: Decodable {
    let workspaces: [DeskWorkspace]
}

private struct DeskOp: Decodable {
    let kind: String?
    let app: String?
    let ai: String?
    let status: String?
    let reason: String?
}

private struct DeskOps: Decodable {
    let count: Int
    let rows: [DeskOp]
}

struct DesktopView: View {
    @ObservedObject var center: Center
    @State private var apps: [DeskApp] = []
    @State private var workspaces: [DeskWorkspace] = []
    @State private var ops: [DeskOp] = []
    @State private var query = ""
    @State private var message = ""
    @State private var error = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("Universal Desktop").font(.largeTitle.bold())
                if !error.isEmpty { Text(error).foregroundStyle(.red) }
                if !message.isEmpty { Text(message).font(.caption).foregroundStyle(.blue) }

                HStack {
                    TextField("搜索应用（如 notepad / top / 设置）", text: $query)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit { Task { await refresh() } }
                    Button("搜索") { Task { await refresh() } }
                }

                Text("应用（\(apps.count) 个）").font(.headline)
                ForEach(apps.prefix(40)) { app in
                    HStack(spacing: 6) {
                        Text(app.node).font(.caption2).foregroundStyle(.secondary)
                            .frame(width: 66, alignment: .leading)
                        Text(app.name).lineLimit(1)
                        Spacer()
                        Button("启动") {
                            Task {
                                let r = await bridgeCall(["launch", "--name", app.name], executable: "portal.py")
                                message = "启动 \(app.name)：" + (r.code == 0 ? "已发送" : "失败(\(r.code))")
                            }
                        }
                    }
                    .padding(.vertical, 1)
                }

                Divider()
                Text("工作空间").font(.headline)
                if workspaces.isEmpty {
                    Text("暂无保存的工作空间").font(.caption).foregroundStyle(.secondary)
                } else {
                    ForEach(workspaces) { ws in
                        HStack {
                            Text(ws.name).bold()
                            Spacer()
                            Text("\(ws.nodes) 节点 / \(ws.apps) 应用").font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                }

                Divider()
                Text("AI 操作记录").font(.headline)
                if ops.isEmpty {
                    Text("暂无记录").font(.caption).foregroundStyle(.secondary)
                } else {
                    ForEach(Array(ops.suffix(10).enumerated()), id: \.offset) { _, op in
                        HStack(spacing: 6) {
                            Text(op.kind ?? "-").font(.caption2).frame(width: 100, alignment: .leading)
                            Text(op.app ?? "-").font(.caption2).frame(width: 70, alignment: .leading)
                            Text(op.ai ?? "-").font(.caption2).frame(width: 60, alignment: .leading)
                            Text(op.status ?? op.reason ?? "").font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                }
            }
            .padding(28)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .task {
            while !Task.isCancelled {
                await refresh()
                try? await Task.sleep(nanoseconds: 10_000_000_000)
            }
        }
    }

    func refresh() async {
        var args = ["search", "--limit", "60"]
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty { args = ["search", "--query", text, "--limit", "60"] }
        let appResult = await bridgeCall(args, executable: "apps.py")
        if appResult.code == 0, let d = appResult.text.data(using: .utf8),
           let v = try? JSONDecoder().decode(DeskAppList.self, from: d) {
            apps = v.apps
            error = ""
        }
        let wsResult = await bridgeCall(["list"], executable: "desktop.py")
        if wsResult.code == 0, let d = wsResult.text.data(using: .utf8),
           let v = try? JSONDecoder().decode(DeskWorkspaceList.self, from: d) {
            workspaces = v.workspaces
        }
        let opResult = await bridgeCall(["history", "--limit", "20"], executable: "aiops.py")
        if opResult.code == 0, let d = opResult.text.data(using: .utf8),
           let v = try? JSONDecoder().decode(DeskOps.self, from: d) {
            ops = v.rows
        }
    }
}
