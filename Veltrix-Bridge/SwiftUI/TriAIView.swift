import SwiftUI

private struct TriProvider: Decodable, Identifiable {
    let id: String
    let name: String
    let mode: String
    let role: String
    let priority: Int?
    let connected: Bool
}

private struct TriFallback: Decodable {
    let from: String
    let reason: String
}

private struct TriTask: Decodable, Identifiable {
    let id: String
    let objective: String
    let provider: String?
    let requested_provider: String?
    let fallback: TriFallback?
    let status: String
    let finished_at: String?
}

private struct TriSummary: Decodable {
    let providers: [TriProvider]
    let tasks: [TriTask]
}

private let modeLabels = ["primary": "Primary 协作", "parallel": "Parallel 并行", "continuity": "Continuity 接班"]

struct TriAIView: View {
    @ObservedObject var center: Center
    @State private var summary: TriSummary?
    @State private var error = ""
    @State private var mode = "primary"
    @State private var objective = ""
    @State private var running = false
    @State private var runResult = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Tri-AI Engine").font(.largeTitle.bold())
                if !error.isEmpty { Text(error).foregroundStyle(.red) }
                LabeledContent("PD 执行端", value: center.snapshot?.nodes.first(where: { $0.id == "windows" }).map { $0.online ? "在线" : "离线" } ?? "状态未知")

                if let summary {
                    Text("三 AI 状态").font(.headline)
                    ForEach(summary.providers) { p in
                        HStack(spacing: 8) {
                            Circle().fill(p.connected ? Color.green : Color.orange).frame(width: 10, height: 10)
                            Text(p.name).bold()
                            if let priority = p.priority { Text("优先级 \(priority)").font(.caption).foregroundStyle(.secondary) }
                            Spacer()
                            Text([p.connected ? "已接通" : "未接通·人工", p.role].joined(separator: " · ")).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }

                Divider()
                Picker("协同模式", selection: $mode) {
                    Text("Auto 自动").tag("auto")
                    Text("Primary 协作").tag("primary")
                    Text("Parallel 并行").tag("parallel")
                    Text("Continuity 接班").tag("continuity")
                }.pickerStyle(.segmented)
                TextField(mode == "parallel" ? "任务目标（多子任务用换行或「；」分隔）" : "任务目标", text: $objective)
                    .textFieldStyle(.roundedBorder)
                Button(action: { Task { await runTask() } }) {
                    Text(running ? "执行中…" : "发起任务").frame(maxWidth: .infinity)
                }.disabled(running || objective.isEmpty)
                if !runResult.isEmpty {
                    Text(runResult).textSelection(.enabled).font(.caption)
                        .padding(8).background(Color.secondary.opacity(0.1)).clipShape(RoundedRectangle(cornerRadius: 8))
                }

                Divider()
                if let tasks = summary?.tasks, !tasks.isEmpty {
                    Text("最近任务与分工（含交接记录）").font(.headline)
                    ForEach(tasks.prefix(20)) { t in
                        HStack(spacing: 8) {
                            Text(t.objective).lineLimit(1).truncationMode(.tail)
                            Spacer()
                            if let f = t.fallback {
                                Text("\(f.from) → \(t.provider ?? "?")").font(.caption).foregroundStyle(.orange)
                            } else {
                                Text(t.provider ?? "?").font(.caption).foregroundStyle(.secondary)
                            }
                            Text(t.status).font(.caption).foregroundStyle(t.status == "completed" ? .green : .secondary)
                        }
                    }
                } else {
                    Text("暂无任务记录")
                }
            }.padding(28).frame(maxWidth: .infinity, alignment: .leading)
        }
        .task {
            while !Task.isCancelled {
                await load()
                try? await Task.sleep(nanoseconds: 5_000_000_000)
            }
        }
    }

    func load() async {
        let result = await bridgeCall(["summary"], executable: "tri_ai.py")
        if result.code == 0, let data = result.text.data(using: .utf8),
           let value = try? JSONDecoder().decode(TriSummary.self, from: data) {
            summary = value; error = ""
        } else {
            error = "无法读取 Tri-AI 状态。退出码 " + String(result.code)
        }
    }

    func runTask() async {
        running = true; runResult = "任务执行中；可在任务记录查看进度与交接。"
        defer { running = false }
        var args = ["run", "--mode", mode, "--objective", objective, "--timeout", "300"]
        if mode == "parallel" {
            let parts = objective.components(separatedBy: CharacterSet(charactersIn: "\n；;")).filter { !$0.isEmpty }
            let subs = parts.isEmpty ? ["分析任务"] : parts
            for (index, part) in subs.enumerated() {
                args.append("--subtask")
                args.append("sub\(index + 1):codex:\(part)")
            }
        }
        let result = await bridgeCall(args, executable: "tri_scheduler.py")
        runResult = (result.code == 0 ? "完成\n" : "未完成（退出码 \(result.code)）\n") + String(result.text.prefix(4000))
        await load()
    }
}
