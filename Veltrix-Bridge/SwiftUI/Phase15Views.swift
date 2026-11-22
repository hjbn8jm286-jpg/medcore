import SwiftUI

private struct FacProject: Decodable, Identifiable {
    var id: String { name }
    let name: String
    let commit: String?
}

private struct FacProjectList: Decodable {
    let projects: [FacProject]
}

private struct FacRelease: Decodable, Identifiable {
    var id: String { name + version }
    let name: String
    let version: String
    let commit: String?
    let files: Int?
}

private struct FacVault: Decodable {
    let releases: [FacRelease]
}

private struct FacNode: Decodable, Identifiable {
    var id: String { node }
    let node: String
}

private struct FacPlan: Decodable {
    let native: [FacNode]
}

struct FactoryView: View {
    @ObservedObject var center: Center
    @State private var projects: [FacProject] = []
    @State private var releases: [FacRelease] = []
    @State private var nativeNodes: [String] = []
    @State private var error = ""
    @State private var message = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("Software Factory").font(.largeTitle.bold())
                if !error.isEmpty { Text(error).foregroundStyle(.red) }
                if !message.isEmpty { Text(message).font(.caption).foregroundStyle(.blue) }

                Text("软件项目（\(projects.count)）").font(.headline)
                if projects.isEmpty {
                    Text("暂无项目。用 factory.py new 创建").font(.caption).foregroundStyle(.secondary)
                } else {
                    ForEach(projects) { p in
                        HStack(spacing: 8) {
                            Text(p.name).bold()
                            Text(p.commit ?? "-").font(.caption.monospaced()).foregroundStyle(.secondary)
                            Spacer()
                            Button("构建") {
                                Task {
                                    let r = await bridgeCall(["build", "--name", p.name], executable: "factory.py")
                                    message = "构建 \(p.name)：" + (r.code == 0 ? "完成" : "失败(\(r.code))")
                                }
                            }
                            Button("测试") {
                                Task {
                                    let r = await bridgeCall(["test", "--name", p.name], executable: "factory.py")
                                    message = "测试 \(p.name)：" + (r.code == 0 ? "完成" : "失败(\(r.code))")
                                }
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }

                Divider()
                Text("七系统构建矩阵（python 原生）").font(.headline)
                Text(nativeNodes.joined(separator: " · ")).font(.caption)

                Divider()
                Text("Release Vault").font(.headline)
                if releases.isEmpty {
                    Text("暂无发布记录").font(.caption).foregroundStyle(.secondary)
                } else {
                    ForEach(releases) { r in
                        HStack(spacing: 8) {
                            Text(r.name).bold()
                            Text(r.version).font(.caption).foregroundStyle(.secondary)
                            Text(r.commit ?? "-").font(.caption2.monospaced())
                            Spacer()
                            Text("\(r.files ?? 0) 文件").font(.caption2).foregroundStyle(.secondary)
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
                try? await Task.sleep(nanoseconds: 10_000_000_000)
            }
        }
    }

    func refresh() async {
        let list = await bridgeCall(["list"], executable: "factory.py")
        if list.code == 0, let d = list.text.data(using: .utf8),
           let v = try? JSONDecoder().decode(FacProjectList.self, from: d) {
            projects = v.projects
            error = ""
        }
        let vault = await bridgeCall(["vault"], executable: "factory.py")
        if vault.code == 0, let d = vault.text.data(using: .utf8),
           let v = try? JSONDecoder().decode(FacVault.self, from: d) {
            releases = v.releases
        }
        let plan = await bridgeCall(["plan", "--type", "python"], executable: "buildmatrix.py")
        if plan.code == 0, let d = plan.text.data(using: .utf8),
           let v = try? JSONDecoder().decode(FacPlan.self, from: d) {
            nativeNodes = v.native.map { $0.node }
        }
    }
}
