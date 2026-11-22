import SwiftUI

private struct CogProvider: Decodable, Identifiable {
    let id: String
    let name: String
    let connected: Bool
    let priority: Int?
    let mode: String
}

private struct CogSystem: Decodable, Identifiable {
    let id: String
    let family: String
    let online: Bool?
}

private struct CogModule: Decodable, Identifiable {
    let id: String
    let name: String
    let status: String
}

private struct CogPlan: Decodable, Identifiable {
    let id: String
    let goal: String?
    let status: String?
    let risk: String?
}

private struct CogAudit: Decodable {
    let kind: String?
    let target: String?
    let event: String?
    let time: String
}

private struct CogDash: Decodable {
    let providers: [CogProvider]
    let systems: [CogSystem]
    let modules: [CogModule]
    let plans: [CogPlan]
    let approvals: [CogAudit]
}

struct CognitiveView: View {
    @ObservedObject var center: Center
    @State private var dash: CogDash?
    @State private var error = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Cognitive OS").font(.largeTitle.bold())
                if !error.isEmpty { Text(error).foregroundStyle(.red) }
                if let d = dash {
                    Text("三 AI（按优先级）").font(.headline)
                    ForEach(d.providers) { p in
                        HStack(spacing: 8) {
                            Circle().fill(p.connected ? Color.green : Color.orange).frame(width: 10, height: 10)
                            Text(p.name).bold()
                            if let pr = p.priority { Text("优先级 \(pr)").font(.caption).foregroundStyle(.secondary) }
                            Spacer()
                            Text([p.connected ? "已接通" : "未接通", p.mode].joined(separator: " · "))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Divider()
                    Text("七系统").font(.headline)
                    ForEach(d.systems) { s in
                        HStack {
                            Text(s.id)
                            Spacer()
                            Text(s.online == true ? "在线" : (s.online == false ? "离线" : "未知"))
                                .font(.caption)
                                .foregroundStyle(s.online == true ? .green : .orange)
                        }
                    }
                    Divider()
                    Text("八大模块").font(.headline)
                    ForEach(d.modules) { m in
                        HStack {
                            Text(m.name)
                            Spacer()
                            Text(m.status).font(.caption)
                                .foregroundStyle(m.status == "ready" ? .green : .orange)
                        }
                    }
                    Divider()
                    Text("最近计划与审批").font(.headline)
                    if d.plans.isEmpty {
                        Text("暂无计划").font(.caption).foregroundStyle(.secondary)
                    } else {
                        ForEach(d.plans.prefix(6)) { p in
                            HStack {
                                Text(p.goal ?? "").lineLimit(1)
                                Spacer()
                                Text(p.status ?? "").font(.caption)
                                if p.risk == "high" { Text("需审批").font(.caption).foregroundStyle(.orange) }
                            }
                        }
                    }
                }
            }.padding(28).frame(maxWidth: .infinity, alignment: .leading)
        }
        .task {
            while !Task.isCancelled {
                let result = await bridgeCall(["dashboard"], executable: "cognitive.py")
                if result.code == 0, let data = result.text.data(using: .utf8),
                   let value = try? JSONDecoder().decode(CogDash.self, from: data) {
                    dash = value
                    error = ""
                } else {
                    error = "无法读取 Cognitive OS 状态。退出码 " + String(result.code)
                }
                try? await Task.sleep(nanoseconds: 5_000_000_000)
            }
        }
    }
}
