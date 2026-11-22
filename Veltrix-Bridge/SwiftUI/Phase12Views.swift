import SwiftUI

private struct GoalRow: Decodable, Identifiable {
    let id: String
    let title: String
    let status: String
    let milestones: Int
    let progress: Int?
}

private struct GoalList: Decodable {
    let goals: [GoalRow]
}

struct GoalsView: View {
    @ObservedObject var center: Center
    @State private var goals: [GoalRow] = []
    @State private var error = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("Veltrix Goals").font(.largeTitle.bold())
                Text("长期目标 → 里程碑 → Flow 任务树").font(.caption).foregroundStyle(.secondary)
                if !error.isEmpty { Text(error).foregroundStyle(.red) }
                if goals.isEmpty {
                    Text("暂无目标。用 veltrix.py goal add --title ... 创建").font(.caption).foregroundStyle(.secondary)
                }
                ForEach(goals) { goal in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(goal.title).bold()
                            Spacer()
                            Text(goal.status).font(.caption)
                                .foregroundStyle(goal.status == "done" ? .green : .secondary)
                        }
                        HStack(spacing: 10) {
                            ProgressView(value: Double(goal.progress ?? 0), total: 100)
                            Text("\(goal.progress ?? 0)%").font(.caption.monospaced())
                            Text("\(goal.milestones) 里程碑").font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 6)
                    Divider()
                }
            }
            .padding(28)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .task {
            while !Task.isCancelled {
                await refresh()
                try? await Task.sleep(nanoseconds: 6_000_000_000)
            }
        }
    }

    func refresh() async {
        let result = await bridgeCall(["goal", "list", "--with-progress"], executable: "veltrix.py")
        if result.code == 0, let data = result.text.data(using: .utf8),
           let value = try? JSONDecoder().decode(GoalList.self, from: data) {
            goals = value.goals
            error = ""
        } else {
            error = "无法读取目标（退出码 \(result.code)）"
        }
    }
}
