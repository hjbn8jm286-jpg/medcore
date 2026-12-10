import SwiftUI

private struct ResState: Decodable {
    let free_percent: Int?
    let swap_percent: Double?
    let level: String
    let parallelism: Int
    let reason: String
}

private struct ResSwap: Decodable {
    let used_percent: Double?
}

private struct ResDisk: Decodable {
    let used_percent: Int?
}

private struct ResVMs: Decodable {
    let utm_processes: Int
    let virtualbuddy: Int
}

private struct ResUsage: Decodable {
    let by_provider: [String: Int]
    let sample: Int
}

private struct ResUsageDays: Decodable {
    let by_day: [String: [String: Int]]
}

private struct ResReleaseItem: Decodable {
    let item: String
    let count: Int?
    let value: String?
    let hint: String
}

private struct ResRelease: Decodable {
    let suggestions: [ResReleaseItem]
}

private struct ResSnapshot: Decodable {
    let memory: ResState
    let swap: ResSwap
    let disk: ResDisk
    let vms: ResVMs
    let ai_usage: ResUsage
    let usage_by_day: ResUsageDays
    let release: ResRelease
}

struct ResourcesView: View {
    @ObservedObject var center: Center
    @State private var snapshot: ResSnapshot?
    @State private var error = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("Veltrix Resources").font(.largeTitle.bold())
                if !error.isEmpty { Text(error).foregroundStyle(.red) }
                if let s = snapshot {
                    HStack(spacing: 8) {
                        Circle().fill(levelColor(s.memory.level)).frame(width: 10, height: 10)
                        Text("并发等级：\(s.memory.level)（建议并发 \(s.memory.parallelism)）").bold()
                    }
                    Text(s.memory.reason).font(.caption).foregroundStyle(.secondary)
                    Divider()
                    HStack(spacing: 24) {
                        metric("内存空闲", value: s.memory.free_percent.map { "\($0)%" } ?? "—")
                        metric("Swap 已用", value: s.swap.used_percent.map { String(format: "%.0f%%", $0) } ?? "—")
                        metric("磁盘已用", value: s.disk.used_percent.map { "\($0)%" } ?? "—")
                    }
                    HStack(spacing: 24) {
                        metric("UTM 进程", value: String(s.vms.utm_processes))
                        metric("VirtualBuddy", value: String(s.vms.virtualbuddy))
                        metric("任务样本", value: String(s.ai_usage.sample))
                    }
                    Divider()
                    Text("AI 调用分布（按 provider）").font(.headline)
                    ForEach(s.ai_usage.by_provider.keys.sorted(), id: \.self) { key in
                        HStack {
                            Text(key).frame(width: 90, alignment: .leading)
                            Text(String(s.ai_usage.by_provider[key] ?? 0)).bold()
                        }
                    }
                    Divider()
                    Text("近 7 天用量（按日）").font(.headline)
                    ForEach(s.usage_by_day.by_day.keys.sorted(), id: \.self) { day in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(day).font(.caption).foregroundStyle(.secondary)
                            ForEach((s.usage_by_day.by_day[day] ?? [:]).keys.sorted(), id: \.self) { provider in
                                HStack {
                                    Text(provider).frame(width: 90, alignment: .leading).font(.caption)
                                    Text(String(s.usage_by_day.by_day[day]?[provider] ?? 0)).font(.caption.bold())
                                }
                            }
                        }
                    }
                    Divider()
                    Text("可释放资源建议").font(.headline)
                    if s.release.suggestions.isEmpty {
                        Text("暂无建议").font(.caption).foregroundStyle(.secondary)
                    } else {
                        ForEach(Array(s.release.suggestions.enumerated()), id: \.offset) { _, item in
                            VStack(alignment: .leading, spacing: 2) {
                                HStack {
                                    Text(item.item).bold().font(.caption)
                                    if let count = item.count { Text("×\(count)").font(.caption2) }
                                    if let value = item.value { Text(value).font(.caption2) }
                                }
                                Text(item.hint).font(.caption2).foregroundStyle(.secondary)
                            }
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
                try? await Task.sleep(nanoseconds: 8_000_000_000)
            }
        }
    }

    func metric(_ title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.title3.bold())
        }
    }

    func levelColor(_ level: String) -> Color {
        switch level {
        case "ok": return .green
        case "warn": return .orange
        case "critical": return .red
        default: return .gray
        }
    }

    func refresh() async {
        let result = await bridgeCall(["snapshot"], executable: "resources.py")
        if result.code == 0, let data = result.text.data(using: .utf8),
           let value = try? JSONDecoder().decode(ResSnapshot.self, from: data) {
            snapshot = value
            error = ""
        } else {
            error = "无法读取资源快照（退出码 \(result.code)）"
        }
    }
}
