import SwiftUI

private struct OpsGoal: Decodable, Identifiable {
    let id: String
    let title: String
    let status: String
}

private struct OpsGoalList: Decodable {
    let goals: [OpsGoal]
}

private struct OpsTask: Decodable, Identifiable {
    var id: String { kind + (node ?? "") }
    let kind: String
    let node: String?
    let risk: String?
    let reason: String?
}

private struct OpsNodes: Decodable {
    let online: Int
    let total: Int
}

private struct OpsPlan: Decodable {
    let nodes: OpsNodes?
    let tasks: [OpsTask]
}

private struct OpsHistRow: Decodable {
    let kind: String?
    let node: String?
    let ok: Bool?
}

private struct OpsHistory: Decodable {
    let count: Int
    let rows: [OpsHistRow]
}

struct OpsView: View {
    @ObservedObject var center: Center
    @State private var goals: [OpsGoal] = []
    @State private var tasks: [OpsTask] = []
    @State private var history: [OpsHistRow] = []
    @State private var online = 0
    @State private var total = 0
    @State private var message = ""
    @State private var error = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("Autonomous Operations").font(.largeTitle.bold())
                    Spacer()
                    Button("暂停全部自动化") {
                        Task { await pauseAll() }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.orange)
                }
                if !error.isEmpty { Text(error).foregroundStyle(.red) }
                if !message.isEmpty { Text(message).font(.caption).foregroundStyle(.blue) }

                HStack(spacing: 8) {
                    Circle().fill(online == total ? Color.green : Color.orange).frame(width: 10, height: 10)
                    Text("节点 \(online)/\(total)").bold()
                    Text("｜").foregroundStyle(.secondary)
                    Text("维护任务 \(tasks.count)").font(.caption)
                    Text("｜").foregroundStyle(.secondary)
                    Text("历史 \(history.count)").font(.caption)
                }
                Divider()

                Text("长期目标").font(.headline)
                if goals.isEmpty {
                    Text("暂无目标").font(.caption).foregroundStyle(.secondary)
                } else {
                    ForEach(goals) { g in
                        HStack(spacing: 8) {
                            Text(g.title).bold()
                            Text(g.status).font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            Button("暂停") { Task { await setStatus(g.id, "paused") } }
                            Button("恢复") { Task { await setStatus(g.id, "active") } }
                        }
                    }
                }

                Divider()
                Text("维护任务（只读计划）").font(.headline)
                if tasks.isEmpty {
                    Text("当前无需维护").font(.caption).foregroundStyle(.secondary)
                } else {
                    ForEach(tasks) { t in
                        HStack(spacing: 8) {
                            Text(t.kind).font(.caption)
                            Text(t.node ?? "-").font(.caption2).frame(width: 70, alignment: .leading)
                            Text(t.risk ?? "-").font(.caption2).foregroundStyle(.orange)
                            Text(t.reason ?? "").font(.caption2).lineLimit(1)
                        }
                    }
                }

                Divider()
                Text("维护历史").font(.headline)
                if history.isEmpty {
                    Text("暂无记录").font(.caption).foregroundStyle(.secondary)
                } else {
                    ForEach(Array(history.suffix(8).enumerated()), id: \.offset) { _, row in
                        HStack(spacing: 8) {
                            Text(row.kind ?? "-").font(.caption2)
                            Text(row.node ?? "-").font(.caption2).frame(width: 70, alignment: .leading)
                            Text(row.ok == true ? "成功" : "失败")
                                .font(.caption2).foregroundStyle(row.ok == true ? .green : .orange)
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
                try? await Task.sleep(nanoseconds: 20_000_000_000)
            }
        }
    }

    func setStatus(_ id: String, _ status: String) async {
        let r = await bridgeCall([status == "paused" ? "pause" : "resume", "--id", id], executable: "goals.py")
        message = "目标 \(id)：\(r.code == 0 ? status : "失败")"
        await refresh()
    }

    func pauseAll() async {
        for g in goals where g.status == "active" {
            _ = await bridgeCall(["pause", "--id", g.id], executable: "goals.py")
        }
        message = "已暂停全部自动化目标"
        await refresh()
    }

    func refresh() async {
        let g = await bridgeCall(["list"], executable: "goals.py")
        if g.code == 0, let d = g.text.data(using: .utf8),
           let v = try? JSONDecoder().decode(OpsGoalList.self, from: d) {
            goals = v.goals
            error = ""
        }
        let p = await bridgeCall(["plan"], executable: "ops.py")
        if p.code == 0, let d = p.text.data(using: .utf8),
           let v = try? JSONDecoder().decode(OpsPlan.self, from: d) {
            tasks = v.tasks
            online = v.nodes?.online ?? 0
            total = v.nodes?.total ?? 0
        }
        let h = await bridgeCall(["history", "--limit", "20"], executable: "ops.py")
        if h.code == 0, let d = h.text.data(using: .utf8),
           let v = try? JSONDecoder().decode(OpsHistory.self, from: d) {
            history = v.rows
        }
    }
}
