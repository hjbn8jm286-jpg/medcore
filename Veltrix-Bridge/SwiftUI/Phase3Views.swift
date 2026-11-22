import SwiftUI

// MARK: - Cloud

private struct CloudProvider: Decodable, Identifiable {
    var id: String { provider }
    let provider: String
    let configured: Bool
    let kind: String
    let note: String?
}

private struct CloudStatus: Decodable {
    let providers: [CloudProvider]
}

struct CloudView: View {
    @ObservedObject var center: Center
    @State private var providers: [CloudProvider] = []
    @State private var error = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("Veltrix Cloud").font(.largeTitle.bold())
                if !error.isEmpty { Text(error).foregroundStyle(.red) }
                Text("提供商就绪（就绪≠可付费调用，需真实探测）").font(.caption).foregroundStyle(.secondary)
                ForEach(providers) { p in
                    HStack(spacing: 8) {
                        Circle().fill(p.configured ? Color.green : Color.gray).frame(width: 10, height: 10)
                        Text(p.provider).bold().frame(width: 80, alignment: .leading)
                        Text(p.kind).font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Text(p.configured ? "已配置" : "未配置").font(.caption)
                            .foregroundStyle(p.configured ? .green : .secondary)
                    }
                    .padding(.vertical, 2)
                }
                Divider()
                Text("说明：未配置的提供商不会出现在路由前列；探测以真实 HTTP 状态为准。")
                    .font(.caption).foregroundStyle(.secondary)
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

    func refresh() async {
        let result = await bridgeCall(["status"], executable: "cloud.py")
        if result.code == 0, let data = result.text.data(using: .utf8),
           let value = try? JSONDecoder().decode(CloudStatus.self, from: data) {
            providers = value.providers
            error = ""
        } else {
            error = "无法读取 Cloud 状态（退出码 " + String(result.code) + "）"
        }
    }
}

// MARK: - Forge

struct ForgeView: View {
    @ObservedObject var center: Center
    @State private var objective = ""
    @State private var status = "输入目标，Forge 会多轮调用工具（read/glob/grep/search）后收尾"
    @State private var running = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("Veltrix Forge").font(.largeTitle.bold())
                HStack {
                    TextField("例如：读取 flow.py 并说明 gate 做什么", text: $objective)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit { Task { await runForge() } }
                    Button(running ? "执行中…" : "执行") { Task { await runForge() } }
                        .disabled(running || objective.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                Text(status).font(.caption).foregroundStyle(.secondary)
                Divider()
                Text("工具白名单：read / glob / grep / search；越权工具会被 Shield 拒绝。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding(28)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    func runForge() async {
        let text = objective.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !running else { return }
        running = true
        status = "执行中，多轮工具调用可能需要 1-2 分钟…"
        let result = await bridgeCall(["run", "--objective", text, "--max-turns", "4"],
                                      executable: "forge.py")
        if let data = result.text.data(using: .utf8),
           let value = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            let state = value["status"] as? String ?? "unknown"
            let final = (value["final"] as? String) ?? ""
            status = "状态：\(state)　结果：\(final.prefix(300))"
        } else {
            status = "执行结束（退出码 \(result.code)）"
        }
        running = false
    }
}
