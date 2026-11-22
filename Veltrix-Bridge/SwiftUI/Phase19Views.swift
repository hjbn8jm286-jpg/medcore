import SwiftUI

private struct AutoStep: Decodable {
    let step: String
    let offline: [String]?
    let approved: Int?
    let blocked: Int?
    let ok: Bool?
    let skipped: String?
    let summary: String?
}

private struct AutoReview: Decodable {
    let provider: String?
    let status: String?
    let text: String?
}

private struct AutoCycle: Decodable {
    let id: String
    let started_at: String?
    let elapsed_seconds: Double?
    let steps: [AutoStep]?
}

private struct AutoStatus: Decodable {
    let cycles: Int
    let last: AutoCycle?
}

struct AutonomyView: View {
    @ObservedObject var center: Center
    @State private var cycles = 0
    @State private var last: AutoCycle?
    @State private var message = ""
    @State private var error = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("Autonomy Loop").font(.largeTitle.bold())
                    Spacer()
                    Button("立即巡检") { Task { await runCycle() } }
                        .buttonStyle(.borderedProminent)
                }
                if !error.isEmpty { Text(error).foregroundStyle(.red) }
                if !message.isEmpty { Text(message).font(.caption).foregroundStyle(.blue) }

                Text("闭环：Monitor → Diagnose → Plan → Policy → Execute → Verify → Learn")
                    .font(.caption).foregroundStyle(.secondary)

                HStack(spacing: 10) {
                    Text("已完成 \(cycles) 轮").bold()
                    if let c = last {
                        Text("｜耗时 \(String(format: "%.0f", c.elapsed_seconds ?? 0))s")
                            .font(.caption)
                        Text("｜\(c.id)").font(.caption2.monospaced()).foregroundStyle(.secondary)
                    }
                }
                Divider()

                Text("最近一轮步骤").font(.headline)
                if let steps = last?.steps {
                    ForEach(Array(steps.enumerated()), id: \.offset) { _, s in
                        HStack(spacing: 8) {
                            Text(s.step).font(.caption.monospaced()).frame(width: 78, alignment: .leading)
                            Text(detail(s)).font(.caption2).foregroundStyle(.secondary).lineLimit(2)
                        }
                    }
                } else {
                    Text("暂无记录").font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(28)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .task {
            while !Task.isCancelled {
                await refresh()
                try? await Task.sleep(nanoseconds: 15_000_000_000)
            }
        }
    }

    fileprivate func detail(_ s: AutoStep) -> String {
        if let skipped = s.skipped, !skipped.isEmpty { return skipped }
        if let summary = s.summary, !summary.isEmpty { return summary }
        if s.step == "diagnose" { return "offline: \(s.offline ?? [])" }
        if s.step == "policy" { return "approved \(s.approved ?? 0) / blocked \(s.blocked ?? 0)" }
        if s.step == "verify" { return "ok: \(s.ok == true ? "true" : "false")" }
        return ""
    }

    func runCycle() async {
        message = "正在执行闭环…"
        let r = await bridgeCall(["cycle"], executable: "autonomy.py")
        message = r.code == 0 ? "闭环完成" : "闭环失败(\(r.code))"
        await refresh()
    }

    func refresh() async {
        let s = await bridgeCall(["status"], executable: "autonomy.py")
        if s.code == 0, let d = s.text.data(using: .utf8),
           let v = try? JSONDecoder().decode(AutoStatus.self, from: d) {
            cycles = v.cycles
            last = v.last
            error = ""
        }
    }
}
