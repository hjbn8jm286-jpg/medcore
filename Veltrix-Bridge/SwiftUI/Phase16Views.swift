import SwiftUI

private struct PhxNodes: Decodable {
    let online: Int
    let total: Int
}

private struct PhxFlow: Decodable {
    let total: Int
}

private struct PhxBackupLast: Decodable {
    let last: String?
}

private struct PhxHealth: Decodable {
    let nodes: PhxNodes?
    let flow: PhxFlow?
    let backup: PhxBackupLast?
}

private struct PhxBackupRow: Decodable, Identifiable {
    var id: String { tag }
    let tag: String
    let files: Int?
    let mode: String?
}

private struct PhxBackupList: Decodable {
    let backups: [PhxBackupRow]
}

private struct PhxPlatform: Decodable {
    let usable: Bool?
}

private struct PhxSnapshots: Decodable {
    let parallels: PhxPlatform?
    let utm: PhxPlatform?
    let virtualbuddy: PhxPlatform?
}

struct PhoenixView: View {
    @ObservedObject var center: Center
    @State private var health: PhxHealth?
    @State private var backups: [PhxBackupRow] = []
    @State private var snapshots: PhxSnapshots?
    @State private var message = ""
    @State private var error = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("Phoenix Recovery").font(.largeTitle.bold())
                    Spacer()
                    Button("紧急停止") {
                        Task {
                            let r = await bridgeCall(["stop-all"], executable: "flow.py")
                            message = "紧急停止：" + (r.code == 0 ? "已执行" : "失败(\(r.code))")
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
                }
                if !error.isEmpty { Text(error).foregroundStyle(.red) }
                if !message.isEmpty { Text(message).font(.caption).foregroundStyle(.blue) }

                if let h = health {
                    HStack(spacing: 10) {
                        Circle().fill((h.nodes?.online ?? 0) == (h.nodes?.total ?? 1) ? Color.green : Color.orange)
                            .frame(width: 10, height: 10)
                        Text("节点 \(h.nodes?.online ?? 0)/\(h.nodes?.total ?? 0)").bold()
                        Text("｜").foregroundStyle(.secondary)
                        Text("任务 \(h.flow?.total ?? 0)").font(.caption)
                        Text("｜").foregroundStyle(.secondary)
                        Text("最近备份 \(h.backup?.last ?? "无")").font(.caption)
                    }
                    Divider()
                }

                Text("快照能力（真实探测）").font(.headline)
                if let s = snapshots {
                    ForEach([("Parallels", s.parallels), ("UTM", s.utm), ("VirtualBuddy", s.virtualbuddy)],
                            id: \.0) { name, platform in
                        HStack(spacing: 8) {
                            Circle().fill(platform?.usable == true ? Color.green : Color.gray)
                                .frame(width: 8, height: 8)
                            Text(name).frame(width: 110, alignment: .leading)
                            Text(platform?.usable == true ? "支持" : "不可用 / 需确认")
                                .font(.caption)
                                .foregroundStyle(platform?.usable == true ? .green : .secondary)
                        }
                    }
                }

                Divider()
                Text("备份").font(.headline)
                if backups.isEmpty {
                    Text("暂无备份").font(.caption).foregroundStyle(.secondary)
                } else {
                    ForEach(backups) { b in
                        HStack(spacing: 8) {
                            Text(b.tag).bold()
                            Text(b.mode ?? "-").font(.caption2).foregroundStyle(.secondary)
                            Spacer()
                            Text("\(b.files ?? 0) 文件").font(.caption2)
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
                try? await Task.sleep(nanoseconds: 15_000_000_000)
            }
        }
    }

    func refresh() async {
        let m = await bridgeCall(["monitor"], executable: "phoenix.py")
        if m.code == 0, let d = m.text.data(using: .utf8),
           let v = try? JSONDecoder().decode(PhxHealth.self, from: d) {
            health = v
            error = ""
        }
        let b = await bridgeCall(["backups"], executable: "phoenix.py")
        if b.code == 0, let d = b.text.data(using: .utf8),
           let v = try? JSONDecoder().decode(PhxBackupList.self, from: d) {
            backups = v.backups
        }
        let s = await bridgeCall(["snapshots"], executable: "phoenix.py")
        if s.code == 0, let d = s.text.data(using: .utf8),
           let v = try? JSONDecoder().decode(PhxSnapshots.self, from: d) {
            snapshots = v
        }
    }
}
