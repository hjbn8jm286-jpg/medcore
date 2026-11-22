import SwiftUI

// MARK: - Flow

private struct FlowTask: Decodable, Identifiable {
    let id: String
    let state: String
    let priority: Int
    let needs: [String]
    let objective: String
}

private struct FlowQueue: Decodable {
    let paused: Bool
    let tasks: [FlowTask]
}

struct FlowView: View {
    @ObservedObject var center: Center
    @State private var queue: FlowQueue?
    @State private var error = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("Veltrix Flow").font(.largeTitle.bold())
                if !error.isEmpty { Text(error).foregroundStyle(.red) }
                if let q = queue {
                    HStack(spacing: 10) {
                        Circle().fill(q.paused ? Color.orange : Color.green).frame(width: 10, height: 10)
                        Text(q.paused ? "已暂停" : "运行中")
                        Spacer()
                        Button("暂停全部") { Task { _ = await bridgeCall(["pause"], executable: "flow.py"); await refresh() } }
                        Button("恢复") { Task { _ = await bridgeCall(["resume"], executable: "flow.py"); await refresh() } }
                    }
                    if q.tasks.isEmpty {
                        Text("队列为空").font(.caption).foregroundStyle(.secondary)
                    } else {
                        ForEach(q.tasks) { t in
                            HStack(spacing: 8) {
                                Text(t.state).font(.caption).frame(width: 110, alignment: .leading)
                                    .foregroundStyle(t.state == "COMPLETED" ? .green : (t.state == "WAITING_APPROVAL" ? .orange : .primary))
                                Text(t.objective).lineLimit(1)
                                Spacer()
                                if !t.needs.isEmpty { Text("依赖 \(t.needs.count)").font(.caption2).foregroundStyle(.secondary) }
                                Text("P\(t.priority)").font(.caption).foregroundStyle(.secondary)
                                if t.state == "WAITING_APPROVAL" {
                                    Button("批准") {
                                        Task {
                                            _ = await bridgeCall(["approve", "--id", t.id, "--note", "SwiftUI 批准"], executable: "flow.py")
                                            await refresh()
                                        }
                                    }
                                    Button("拒绝") {
                                        Task {
                                            _ = await bridgeCall(["reject", "--id", t.id, "--note", "SwiftUI 拒绝"], executable: "flow.py")
                                            await refresh()
                                        }
                                    }
                                }
                            }
                            .padding(.vertical, 2)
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
                try? await Task.sleep(nanoseconds: 4_000_000_000)
            }
        }
    }

    func refresh() async {
        let result = await bridgeCall(["list"], executable: "flow.py")
        if result.code == 0, let data = result.text.data(using: .utf8),
           let value = try? JSONDecoder().decode(FlowQueue.self, from: data) {
            queue = value
            error = ""
        } else {
            error = "无法读取 Flow 队列（退出码 " + String(result.code) + "）"
        }
    }
}

// MARK: - Memory

private struct MemEntry: Decodable, Identifiable {
    let id: String
    let text: String
    let source: String?
    let project: String?
}

private struct MemStore: Decodable {
    let sections: [String: [MemEntry]]
}

struct MemoryView: View {
    @ObservedObject var center: Center
    @State private var store: MemStore?
    @State private var error = ""

    private let order = ["goal", "decisions", "versions", "progress", "failures", "evidence", "todos"]
    private let labels = ["goal": "目标", "decisions": "决策", "versions": "版本",
                          "progress": "进度", "failures": "故障", "evidence": "证据", "todos": "待办"]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("Veltrix Memory").font(.largeTitle.bold())
                if !error.isEmpty { Text(error).foregroundStyle(.red) }
                if let s = store {
                    ForEach(order, id: \.self) { key in
                        let entries = s.sections[key] ?? []
                        VStack(alignment: .leading, spacing: 4) {
                            Text("\(labels[key] ?? key)（\(entries.count)）").font(.headline)
                            if entries.isEmpty {
                                Text("暂无记录").font(.caption).foregroundStyle(.secondary)
                            } else {
                                ForEach(entries.prefix(6)) { e in
                                    HStack(alignment: .top, spacing: 6) {
                                        Text(e.project ?? "default").font(.caption2).foregroundStyle(.secondary)
                                        Text(e.source ?? "user").font(.caption2).foregroundStyle(.blue)
                                        Text(e.text).font(.caption).lineLimit(2)
                                    }
                                }
                            }
                        }
                        Divider()
                    }
                }
            }
            .padding(28)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .task {
            while !Task.isCancelled {
                await refresh()
                try? await Task.sleep(nanoseconds: 5_000_000_000)
            }
        }
    }

    func refresh() async {
        let result = await bridgeCall(["show"], executable: "memory.py")
        if result.code == 0, let data = result.text.data(using: .utf8),
           let value = try? JSONDecoder().decode(MemStore.self, from: data) {
            store = value
            error = ""
        } else {
            error = "无法读取 Memory（退出码 " + String(result.code) + "）"
        }
    }
}

// MARK: - Shield

private struct AuditEvent: Decodable, Identifiable {
    let id: String?
    let kind: String?
    let target: String?
    let time: String
}

private struct ApprovalItem: Decodable, Identifiable {
    let id: String
    let objective: String
    let tier: String
    let priority: Int
}

struct ShieldView: View {
    @ObservedObject var center: Center
    @State private var events: [AuditEvent] = []
    @State private var approvals: [ApprovalItem] = []
    @State private var error = ""

    private let tiers: [(String, String, String)] = [
        ("低风险", "读取/查询/只读诊断/隔离分支/已批准测试", "绿"),
        ("中风险", "安装依赖/改项目文件/启停闲置虚拟机/测试环境配置", "橙"),
        ("高风险", "删除重要文件/系统安全/VPN-DNS-路由/开放公网端口/凭据/付费/发布生产/不可逆", "红"),
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("Veltrix Shield").font(.largeTitle.bold())
                if !error.isEmpty { Text(error).foregroundStyle(.red) }
                Text("风险分级").font(.headline)
                ForEach(tiers, id: \.0) { tier in
                    HStack(alignment: .top, spacing: 8) {
                        Text(tier.0).font(.caption).bold().frame(width: 56, alignment: .leading)
                        Text(tier.1).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Divider()
                Text("待审批（高风险优先）").font(.headline)
                if approvals.isEmpty {
                    Text("暂无待审批").font(.caption).foregroundStyle(.secondary)
                } else {
                    ForEach(approvals) { item in
                        HStack(spacing: 8) {
                            Text(item.tier).font(.caption2).bold()
                                .foregroundStyle(item.tier == "high" ? .red : .orange)
                                .frame(width: 52, alignment: .leading)
                            Text(item.objective).lineLimit(1)
                            Spacer()
                            Button("批准") {
                                Task {
                                    _ = await bridgeCall(["approve", "--id", item.id, "--note", "Shield 批准"], executable: "flow.py")
                                    await refresh()
                                }
                            }
                            Button("拒绝") {
                                Task {
                                    _ = await bridgeCall(["reject", "--id", item.id, "--note", "Shield 拒绝"], executable: "flow.py")
                                    await refresh()
                                }
                            }
                        }
                    }
                }
                Divider()
                Text("最近审计").font(.headline)
                if events.isEmpty {
                    Text("暂无审计记录").font(.caption).foregroundStyle(.secondary)
                } else {
                    ForEach(Array(events.suffix(15).reversed())) { e in
                        HStack(spacing: 6) {
                            Text(e.kind ?? "event").font(.caption2).foregroundStyle(.blue).frame(width: 70, alignment: .leading)
                            Text(e.target ?? "").font(.caption).lineLimit(1)
                            Spacer()
                            Text(e.time.prefix(16)).font(.caption2).foregroundStyle(.secondary)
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
                try? await Task.sleep(nanoseconds: 5_000_000_000)
            }
        }
    }

    func refresh() async {
        let result = await bridgeCall(["audit", "--tail", "20"], executable: "policy.py")
        if result.code == 0, let data = result.text.data(using: .utf8),
           let value = try? JSONDecoder().decode([AuditEvent].self, from: data) {
            events = value
            error = ""
        } else {
            error = "无法读取审计日志（退出码 " + String(result.code) + "）"
        }
        let pending = await bridgeCall(["approvals"], executable: "flow.py")
        if pending.code == 0, let data = pending.text.data(using: .utf8),
           let value = try? JSONDecoder().decode([ApprovalItem].self, from: data) {
            approvals = value
        }
    }
}
