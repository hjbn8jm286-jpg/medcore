import SwiftUI

private struct HubProvider: Decodable {
    let name: String
    let mode: String
    let role: String
    let available, running: Bool
}

private struct HubTask: Decodable, Identifiable {
    let id, objective, status, review, result: String
}

private struct HubSnapshot: Decodable {
    let providers: [HubProvider]
    let tasks: [HubTask]
}

struct AIHubView: View {
    @ObservedObject var center: Center
    @State private var snapshot: HubSnapshot?
    @State private var error = ""
    @State private var selection: String?
    private let labels = ["developed":"已开发","waiting":"等待人工审查","reviewed":"已收取审查",
                          "fixed":"已修复","testing":"测试中","passed":"验证完成","failed":"测试失败",
                          "uncertain":"需要核对执行记录","cancelled":"本地流程已取消","partial":"部分节点仅校验文件"]
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("AI Hub").font(.largeTitle.bold())
                if !error.isEmpty { Text(error).foregroundStyle(.red) }
                if let snapshot {
                    ForEach(snapshot.providers, id: \.name) { provider in
                        LabeledContent(provider.name) {
                            Text([provider.running ? "运行中" : (provider.available ? "已安装" : "未检测到"), provider.mode, provider.role].joined(separator: " · "))
                        }
                    }
                    LabeledContent("PD 执行端", value: center.snapshot?.nodes.first(where: { $0.id == "windows" }).map { $0.online ? "在线" : "离线" } ?? "状态未知")
                    Divider()
                    if snapshot.tasks.isEmpty { Text("暂无开发任务") }
                    else {
                        Picker("开发任务", selection: $selection) {
                            ForEach(snapshot.tasks) { task in Text(task.objective).tag(Optional(task.id)) }
                        }
                        if let task = snapshot.tasks.first(where: { $0.id == selection }) {
                            LabeledContent("当前阶段", value: labels[task.status] ?? task.status)
                            if !task.review.isEmpty {
                                Text("Grok 审查意见").font(.headline)
                                Text(task.review).textSelection(.enabled)
                            }
                            if !task.result.isEmpty {
                                Text("测试结果与执行记录").font(.headline)
                                Text(task.result).textSelection(.enabled)
                            }
                        }
                    }
                }
            }.padding(28).frame(maxWidth: .infinity, alignment: .leading)
        }.task {
            while !Task.isCancelled {
                let result = await bridgeCall(["dashboard"], executable: "ai_hub.py")
                if result.code == 0, let value = try? JSONDecoder().decode(HubSnapshot.self, from: Data(result.text.utf8)) {
                    snapshot = value
                    if !value.tasks.contains(where: { $0.id == selection }) { selection = value.tasks.first?.id }
                    error = ""
                } else { error = "无法读取 AI Hub 任务记录。退出码 " + String(result.code) }
                try? await Task.sleep(nanoseconds: 5_000_000_000)
            }
        }
    }
}
