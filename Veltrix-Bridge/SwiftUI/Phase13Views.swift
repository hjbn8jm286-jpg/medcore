import SwiftUI

private struct FabNode: Decodable, Identifiable {
    var id: String { node }
    let node: String
    let online: Bool
    let arch: String?
    let os: String?
    let toolchain: [String]?
}

private struct FabRegistry: Decodable {
    let nodes: [FabNode]
}

private struct MigRow: Decodable, Identifiable {
    let id: String
    let node: String
    let status: String
    let migrations: Int
}

private struct MigList: Decodable {
    let tasks: [MigRow]
}

private struct ResState: Decodable {
    let free_percent: Int?
    let swap_percent: Double?
    let level: String
    let parallelism: Int
    let reason: String
}

private struct ResSnap: Decodable {
    let memory: ResState
}

struct FabricView: View {
    @ObservedObject var center: Center
    @State private var nodes: [FabNode] = []
    @State private var migrations: [MigRow] = []
    @State private var memory: ResState?
    @State private var error = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("Veltrix Fabric").font(.largeTitle.bold())
                if !error.isEmpty { Text(error).foregroundStyle(.red) }

                if let m = memory {
                    HStack(spacing: 8) {
                        Circle().fill(m.level == "ok" ? Color.green : (m.level == "warn" ? Color.orange : Color.red))
                            .frame(width: 10, height: 10)
                        Text("资源：\(m.level)　建议并发 \(m.parallelism)").bold()
                    }
                    Text(m.reason).font(.caption).foregroundStyle(.secondary)
                    Divider()
                }

                Text("节点能力（真实探测）").font(.headline)
                ForEach(nodes) { n in
                    HStack(spacing: 6) {
                        Circle().fill(n.online ? Color.green : Color.gray).frame(width: 8, height: 8)
                        Text(n.node).bold().frame(width: 78, alignment: .leading)
                        Text(n.arch ?? "-").font(.caption).frame(width: 62, alignment: .leading)
                        Text((n.toolchain ?? []).joined(separator: ",")).font(.caption2).lineLimit(1)
                    }
                    .padding(.vertical, 1)
                }

                Divider()
                Text("任务迁移记录").font(.headline)
                if migrations.isEmpty {
                    Text("暂无迁移记录").font(.caption).foregroundStyle(.secondary)
                } else {
                    ForEach(migrations) { row in
                        HStack(spacing: 6) {
                            Text(row.id).font(.caption.monospaced()).frame(width: 76, alignment: .leading)
                            Text(row.node).font(.caption).frame(width: 70, alignment: .leading)
                            Text(row.status).font(.caption).foregroundStyle(row.status == "completed" ? .green : .orange)
                            Spacer()
                            Text("迁移 \(row.migrations) 次").font(.caption2).foregroundStyle(.secondary)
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

    func refresh() async {
        let fab = await bridgeCall(["show"], executable: "fabric.py")
        if fab.code == 0, let d = fab.text.data(using: .utf8),
           let v = try? JSONDecoder().decode(FabRegistry.self, from: d) {
            nodes = v.nodes
            error = ""
        }
        let mig = await bridgeCall(["list"], executable: "migrate.py")
        if mig.code == 0, let d = mig.text.data(using: .utf8),
           let v = try? JSONDecoder().decode(MigList.self, from: d) {
            migrations = v.tasks
        }
        let res = await bridgeCall(["snapshot"], executable: "resources.py")
        if res.code == 0, let d = res.text.data(using: .utf8),
           let v = try? JSONDecoder().decode(ResSnap.self, from: d) {
            memory = v.memory
        }
    }
}
