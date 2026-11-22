import SwiftUI
import AppKit

func localTime(_ value: String?) -> String {
    guard let value = value else { return "未知" }
    let iso = ISO8601DateFormatter(); iso.formatOptions = [.withInternetDateTime,.withFractionalSeconds]
    guard let date = iso.date(from:value) else { return value }
    let formatter = DateFormatter(); formatter.locale = Locale(identifier:"zh_CN"); formatter.timeZone = TimeZone(identifier:"Asia/Shanghai"); formatter.dateFormat = "MM-dd HH:mm:ss"
    return formatter.string(from:date)
}

struct Metrics: Decodable {
    var cpus: Double; var memory_total_kib: Double; var memory_free_kib: Double
    var disk_total_kib: Double; var disk_free_kib: Double; var checked: String?
    var memory_measure: String?
}
struct Node: Decodable, Identifiable {
    var id: String; var online: Bool; var resources: Metrics?
    var name: String { ["ubuntu":"Ubuntu", "fedora":"Fedora KDE", "opensuse":"openSUSE", "arch":"Arch Linux", "windows":"Windows 11 ARM", "macos-vm":"macOS 测试机"][id] ?? id }
    var role: String { ["ubuntu":"后端构建", "fedora":"Linux 软件测试", "opensuse":"兼容性测试", "arch":"兼容性与脚本", "windows":"PowerShell · Codex", "macos-vm":"独立原生测试"][id] ?? id }
}
struct Host: Decodable { var pressure: String; var swap: String; var heavy_work_recommended: Bool }
struct TaskRecord: Decodable, Identifiable {
    var id: String; var target: String; var status: String; var exit_code: Int?
    var text: String; var output: String; var error: String?
    var active: Bool { ["pending","approved","running"].contains(status) }
}
struct RunRecord: Decodable, Identifiable { var id: String; var objective: String; var status: String; var error: String? }
struct Snapshot: Decodable { var nodes: [Node]; var host: Host; var tasks: [TaskRecord]; var runs: [RunRecord] }
struct Review: Identifiable {
    let id = UUID(); let arguments: [String]; let hash: String; let plan: String
}
struct CommandResult { let code: Int32; let text: String }

// Arguments go directly to Process; no local shell interpolation.
func bridgeCall(_ arguments: [String], executable: String = "bridge") async -> CommandResult {
    await withCheckedContinuation { continuation in
        DispatchQueue.global(qos: .utility).async {
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("veltrix-ui-" + UUID().uuidString)
            do {
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                defer { try? FileManager.default.removeItem(at: dir) }
                let output = dir.appendingPathComponent("output")
                FileManager.default.createFile(atPath: output.path, contents: nil)
                let handle = try FileHandle(forWritingTo: output)
                defer { try? handle.close() }
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
                guard let resource = Bundle.main.resourceURL else { throw NSError(domain:"Veltrix",code:1) }
                process.arguments = [resource.appendingPathComponent("cli").appendingPathComponent(executable).path] + arguments
                process.standardOutput = handle; process.standardError = handle
                process.standardInput = FileHandle.nullDevice
                try process.run(); process.waitUntilExit()
                let data = try Data(contentsOf: output)
                continuation.resume(returning: CommandResult(code: process.terminationStatus, text: String(decoding:data,as:UTF8.self)))
            } catch { continuation.resume(returning: CommandResult(code:2,text:error.localizedDescription)) }
        }
    }
}

@MainActor final class Center: ObservableObject {
    @Published var snapshot: Snapshot?
    @Published var busy = false
    @Published var refreshError = ""
    @Published var result = "选择系统后，可采集资源或运行同一项只读测试。"
    @Published var review: Review?
    @Published var selected: Set<String> = ["ubuntu","fedora","opensuse","arch","windows","macos-vm"]
    @Published var selectedTask: String?
    @Published var cancellations: [String:String] = [:]
    @Published var cancelling: Set<String> = []
    @Published var refreshed: Date?
    private var refreshing = false
    func refresh() async {
        guard !refreshing else { return }; refreshing = true
        defer { refreshing = false }
        let r = await bridgeCall(["dashboard"])
        guard r.code == 0, let data = r.text.data(using:.utf8) else { refreshError = r.text; return }
        do { snapshot = try JSONDecoder().decode(Snapshot.self, from:data); refreshed = Date(); refreshError = "" }
        catch { refreshError = "中心返回的数据无法读取：" + error.localizedDescription }
    }
    func execute(_ arguments: [String]) async {
        guard !busy else { return }; busy = true; result = "任务执行中；可在任务页查看状态和取消。"
        defer { busy = false }
        let r = await bridgeCall(arguments)
        result = (r.code == 0 ? "操作完成\n" : "未完成（退出码 \(r.code)）：" + (r.text.hasPrefix("{") ? "请在任务页查看原因。" : String(r.text.prefix(200))) + "\n") + r.text
        await refresh()
    }
    func prepare(_ arguments: [String]) async {
        guard !busy else { return }; busy = true
        defer { busy = false }
        let r = await bridgeCall(arguments)
        // The CLI prints exactly one review JSON followed by a diagnostic on stderr.
        if let start = r.text.firstIndex(of:"{"), let end = r.text.lastIndex(of:"}") {
            let raw = String(r.text[start...end])
            if let data = raw.data(using:.utf8), let obj = try? JSONSerialization.jsonObject(with:data) as? [String:Any],
               obj["review_required"] as? Bool == true, let hash = obj["approval_sha256"] as? String,
               let plan = obj["plan"], let planData = try? JSONSerialization.data(withJSONObject:plan,options:[.prettyPrinted,.sortedKeys,.withoutEscapingSlashes]) {
                review = Review(arguments:arguments,hash:hash,plan:String(decoding:planData,as:UTF8.self)); return
            }
        }
        result = "尚未执行。\n" + r.text
    }
    func confirm(_ value: Review) async {
        review = nil
        await execute(value.arguments + ["--approve",value.hash,"--confirm-effects"])
    }
    func cancel(_ id: String) async {
        guard !cancelling.contains(id) else { return }
        cancelling.insert(id); cancellations[id] = "已请求取消，正在核对远端状态……"
        defer { cancelling.remove(id) }
        let r = await bridgeCall(["cancel","--id",id]); cancellations[id] = "取消结果（退出码 \(r.code)）\n" + r.text
        await refresh()
    }
}

struct DashboardView: View {
    @ObservedObject var center: Center
    private let grid = [GridItem(.adaptive(minimum:250),spacing:16)]
    func gib(_ value: Double) -> String { String(format:"%.1f GB",value/1048576) }
    var body: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:20) {
                HStack {
                    VStack(alignment:.leading,spacing:6) {
                        Text("一台 Mac，六个开发环境").font(.largeTitle.bold())
                        Text("选定副本 · 串行执行 · Mac 核验并整合").foregroundStyle(.secondary)
                    }; Spacer()
                    Button("刷新状态") { Task { await center.refresh() } }
                }
                HStack {
                    Image(systemName: center.snapshot?.host.heavy_work_recommended == true ? "checkmark.shield.fill" : "memorychip")
                    Text(center.snapshot?.host.heavy_work_recommended == true ? "内存压力正常" : "内存压力偏高或尚未取得读数，暂停新的重负载任务")
                    Spacer(); Text("队列并发 1").font(.caption.bold())
                }.padding().background(Color.orange.opacity(0.10),in:RoundedRectangle(cornerRadius:12))
                if !center.refreshError.isEmpty { Text("连接异常；以下为上次读取的数据。\n" + center.refreshError).foregroundStyle(.red).textSelection(.enabled) }
                LazyVGrid(columns:grid,spacing:16) {
                    ForEach(center.snapshot?.nodes ?? []) { node in
                        VStack(alignment:.leading,spacing:12) {
                            HStack {
                                Toggle(isOn:Binding(get:{center.selected.contains(node.id)},set:{if $0 {center.selected.insert(node.id)} else {center.selected.remove(node.id)}})) { Text(node.name).font(.headline) }.toggleStyle(.checkbox)
                                Spacer(); Circle().fill(node.online ? Color.green : Color.gray).frame(width:8,height:8)
                                Text(node.online ? "在线" : "离线").font(.caption)
                            }
                            Text(node.role).foregroundStyle(.secondary)
                            Divider()
                            if let m = node.resources {
                                LabeledContent("CPU", value:"\(Int(m.cpus)) 个逻辑核心")
                                LabeledContent("内存总量", value:gib(m.memory_total_kib))
                                LabeledContent(m.memory_measure == "available" ? "可用内存" : "空闲内存",value:gib(m.memory_free_kib))
                                LabeledContent("磁盘可用 / 总量",value:"\(gib(m.disk_free_kib)) / \(gib(m.disk_total_kib))")
                                Text("采集于 " + localTime(m.checked)).font(.caption2).foregroundStyle(.secondary)
                            } else { Text("尚未采集资源\n点击下方“采集资源”读取客体实况。").foregroundStyle(.secondary).frame(height:105,alignment:.topLeading) }
                        }.padding(18).background(.background,in:RoundedRectangle(cornerRadius:16)).overlay(RoundedRectangle(cornerRadius:16).stroke(.quaternary))
                    }
                }
                HStack {
                    Button("采集资源") { Task { await center.execute(["metrics"] + center.selected.sorted()) } }
                    Button("分发同一只读测试") { Task { await center.execute(["test"] + center.selected.sorted()) } }
                    if center.busy { ProgressView().controlSize(.small) }
                    Spacer(); Text("已选择 \(center.selected.count) 台").foregroundStyle(.secondary)
                }.disabled(center.busy || center.selected.isEmpty)
                if let date = center.refreshed { Text("状态更新：\(date.formatted(date:.omitted,time:.standard)) · 资源读数不会随状态刷新自动更新").font(.caption).foregroundStyle(.secondary) }
                Text(center.result.components(separatedBy:"\n").first ?? "").font(.callout)
                DisclosureGroup("最近操作详情") { Text(center.result).font(.system(.caption,design:.monospaced)).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading) }
            }.padding(28)
        }
    }
}

struct TasksView: View {
    @ObservedObject var center: Center
    @State var runID = ""
    var selected: TaskRecord? { center.snapshot?.tasks.first { $0.id == center.selectedTask } }
    var body: some View {
        VStack(alignment:.leading,spacing:16) {
            Text("任务与执行记录").font(.largeTitle.bold())
            HStack {
                List(center.snapshot?.tasks ?? [],selection:$center.selectedTask) { task in
                    VStack(alignment:.leading,spacing:5) {
                        HStack { Text(task.target).bold(); Spacer(); Text(task.status).font(.caption) }
                        Text(task.text).lineLimit(2).font(.caption).foregroundStyle(.secondary)
                        Text("退出码：\(task.exit_code.map(String.init) ?? "尚无")").font(.caption2)
                    }.padding(.vertical,4).tag(task.id)
                }.frame(minWidth:260,maxWidth:350)
                ScrollView {
                    VStack(alignment:.leading,spacing:12) {
                        if let task = selected {
                            Text(task.id).font(.caption).textSelection(.enabled)
                            if task.active { Button("请求取消此任务",role:.destructive) { Task { await center.cancel(task.id) } }.disabled(center.cancelling.contains(task.id)) }
                            if let message = center.cancellations[task.id] { Text(message).font(.caption).textSelection(.enabled) }
                            Text(task.text).font(.system(.body,design:.monospaced)).textSelection(.enabled)
                            Divider()
                            Text(task.output.isEmpty ? "尚无输出" : task.output).font(.system(.caption,design:.monospaced)).textSelection(.enabled)
                            if let error = task.error { Text(error).foregroundStyle(.red) }
                        } else { Text("选择任务查看命令、输出和退出状态。").foregroundStyle(.secondary) }
                    }.frame(maxWidth:.infinity,alignment:.leading).padding()
                }
            }
            HStack {
                TextField("需要核对并恢复的运行编号",text:$runID)
                Button("审阅恢复计划") { Task { await center.prepare(["resume","--id",runID]) } }.disabled(center.busy || runID.count != 32)
            }
            Text("失败和状态不确定的任务不会自动重跑；恢复仅继续可恢复的未完成步骤。关闭窗口不等于取消远端任务。完整记录保存在工作区 reports 与中心 Orchestration。").font(.caption).foregroundStyle(.secondary)
            DisclosureGroup("最近运行编号") {
                ScrollView { ForEach(center.snapshot?.runs ?? []) { run in
                    HStack { Text(run.objective).lineLimit(1); Spacer(); Text(run.status); Button("使用编号") { runID = run.id } }.font(.caption)
                }}.frame(maxHeight:100)
            }
        }.padding(24)
    }
}

struct CommandsView: View {
    @ObservedObject var center: Center
    @State var command = ""
    @State var timeout = 120
    @State var heavy = false
    @State var ai = false
    var body: some View {
        VStack(alignment:.leading,spacing:18) {
            Text("授权命令与 Codex 协同").font(.largeTitle.bold())
            Text("目标在总览页选择。命令必须适用于所选系统；Windows 使用 PowerShell。").foregroundStyle(.secondary)
            Text("当前目标：" + center.selected.sorted().joined(separator:"、")).font(.headline)
            Toggle("由 Windows Codex 进行只读分析",isOn:$ai)
            TextEditor(text:$command).font(.system(.body,design:.monospaced)).frame(minHeight:180).overlay(RoundedRectangle(cornerRadius:6).stroke(.quaternary))
            HStack { Stepper("每步时限：\(timeout) 秒",value:$timeout,in:5...600,step:5); Spacer() }
            Toggle("构建或其他重负载任务（内存压力不正常时不派发）",isOn:$heavy)
            Text("任何自定义命令都要审阅完整内容并明确确认影响，包括删除、覆盖和系统修改。AI 返回的建议不会自行执行。").font(.callout).foregroundStyle(.secondary)
            Button("生成计划并审阅") {
                let targets = ai ? ["windows"] : center.selected.sorted()
                Task { await center.prepare(["--timeout",String(timeout),"--workload",heavy ? "heavy" : "normal",ai ? "ai" : "exec"] + targets + ["--command",command]) }
            }.buttonStyle(.borderedProminent).disabled(center.busy || command.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || (!ai && center.selected.isEmpty))
            Text(center.result.components(separatedBy:"\n").first ?? "").font(.callout)
            DisclosureGroup("操作详情") { ScrollView { Text(center.result).font(.system(.caption,design:.monospaced)).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading) }.frame(maxHeight:160) }
            Spacer()
        }.padding(28)
    }
}

struct BudgetView: View {
    @ObservedObject var center: Center
    var body: some View {
        VStack(alignment:.leading,spacing:20) {
            Text("32 GB 资源策略").font(.largeTitle.bold())
            Text("给 Mac 与开发工具保留 12 GB；活动客体目标 18 GB，计划上限 20 GB。").font(.title3)
            Text("现有六台客体配置总计约 32 GB，全部运行会挤占主机内存。串行任务只能减少峰值，不能回收已启动虚拟机的内存。").foregroundStyle(.secondary)
            Grid(alignment:.leading,horizontalSpacing:32,verticalSpacing:12) {
                GridRow { Text("建议组合").bold(); Text("来宾预算").bold() }
                GridRow { Text("Ubuntu + Fedora"); Text("8 GB") }
                GridRow { Text("Windows + Ubuntu + Arch"); Text("14 GB（Arch 建议 2 GB）") }
                GridRow { Text("macOS 测试机 + Fedora"); Text("12 GB") }
            }.padding().background(.quaternary,in:RoundedRectangle(cornerRadius:12))
            Text("建议配额：Ubuntu 4、Fedora 4、openSUSE 3、Arch 2、Windows 8、macOS 客体 8 GB。此方案尚未应用，调整需先保存工作并取得确认。")
            Divider()
            Text("当前压力：" + (center.snapshot?.host.pressure ?? "未知"))
            Text(center.snapshot?.host.swap ?? "尚无交换区数据").font(.caption).textSelection(.enabled)
            Label("不启动虚拟机，不强制关闭系统，不自动修改内存配额",systemImage:"checkmark.shield")
            Text("固定只读检查按轻负载执行；标记为重负载的任务在派发前检查压力，偏高或未知则拒绝派发。其他应用和绕过本入口的命令不受此检查约束。").font(.caption).foregroundStyle(.secondary)
            Spacer()
        }.padding(28)
    }
}

struct ReviewSheet: View {
    let review: Review; let submit: () -> Void; let dismiss: () -> Void
    @State var confirmed = false
    @State var phrase = ""
    var body: some View {
        VStack(alignment:.leading,spacing:16) {
            Text("确认本次执行范围").font(.title2.bold())
            Text("请逐项核对目标、具体命令、文件和时限。删除、覆盖或系统修改必须已获得你的明确授权。")
            ScrollView { Text(review.plan).font(.system(.caption,design:.monospaced)).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading) }.frame(height:260)
            Toggle("我已确认命令影响，并授权执行以上完整计划",isOn:$confirmed)
            TextField("输入“确认执行”",text:$phrase)
            HStack { Button("返回修改",action:dismiss); Spacer(); Button("确认执行",action:submit).buttonStyle(.borderedProminent).disabled(!confirmed || phrase != "确认执行") }
        }.padding(28).frame(width:680)
    }
}

@main struct VeltrixBridgeApp: App {
    @StateObject var center = Center()
    @State var page = "Cognitive"
    init() {
        if let index = CommandLine.arguments.firstIndex(of:"--self-check") {
            do {
                guard index+1 < CommandLine.arguments.count else { throw NSError(domain:"Veltrix",code:2) }
                let data = try Data(contentsOf:URL(fileURLWithPath:CommandLine.arguments[index+1]))
                let snapshot = try JSONDecoder().decode(Snapshot.self,from:data)
                guard snapshot.nodes.count == 6, snapshot.nodes.allSatisfy({$0.resources != nil}) else { throw NSError(domain:"Veltrix",code:3) }
                print("Veltrix native model: six nodes decoded; SwiftUI runtime loaded")
                exit(0)
            } catch { print("Native check failed: \(error)"); exit(1) }
        }
    }
    var body: some Scene {
        WindowGroup("Veltrix Bridge") {
            NavigationSplitView {
                VStack(alignment:.leading,spacing:12) {
                    Label("Veltrix Bridge",systemImage:"square.stack.3d.up.fill").font(.title3.bold()).padding(.horizontal)
                    Text("MAC 控制中心").font(.caption).foregroundStyle(.secondary).padding(.horizontal)
                    List(selection:$page) {
                        Label("总览",systemImage:"rectangle.grid.2x2").tag("总览")
                        Label("AI Hub",systemImage:"person.2").tag("AI Hub")
                        Label("Tri-AI",systemImage:"cpu").tag("Tri-AI")
                        Label("Cognitive",systemImage:"brain.head.profile").tag("Cognitive")
                        Label("Goals",systemImage:"target").tag("Goals")
                        Label("Flow",systemImage:"point.3.connected.trianglepath.dotted").tag("Flow")
                        Label("Memory",systemImage:"externaldrive.badge.checkmark").tag("Memory")
                        Label("Shield",systemImage:"shield.lefthalf.filled").tag("Shield")
                        Label("Lab",systemImage:"flask").tag("Lab")
                        Label("Search",systemImage:"magnifyingglass").tag("Search")
                        Label("Forge",systemImage:"hammer").tag("Forge")
                        Label("Cloud",systemImage:"cloud").tag("Cloud")
                        Label("Autonomy",systemImage:"arrow.triangle.branch").tag("Autonomy")
                        Label("Ops",systemImage:"gearshape.2").tag("Ops")
                        Label("Infra",systemImage:"network").tag("Infra")
                        Label("Phoenix",systemImage:"arrow.triangle.2.circlepath").tag("Phoenix")
                        Label("Factory",systemImage:"shippingbox").tag("Factory")
                        Label("Desktop",systemImage:"desktopcomputer").tag("Desktop")
                        Label("Fabric",systemImage:"network").tag("Fabric")
                        Label("Resources",systemImage:"gauge").tag("Resources")
                        Label("任务",systemImage:"list.bullet.rectangle").tag("任务")
                        Label("命令",systemImage:"terminal").tag("命令")
                        Label("资源策略",systemImage:"memorychip").tag("资源策略")
                    }
                    Button("打开工作区") { NSWorkspace.shared.open(FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Veltrix-Workspace")) }.padding()
                }.padding(.top,20).navigationSplitViewColumnWidth(200)
            } detail: {
                switch page {
                case "AI Hub": AIHubView(center:center)
                case "Tri-AI": TriAIView(center:center)
                case "Cognitive": CognitiveView(center:center)
                case "Goals": GoalsView(center:center)
                case "Flow": FlowView(center:center)
                case "Memory": MemoryView(center:center)
                case "Shield": ShieldView(center:center)
                case "Lab": LabView(center:center)
                case "Search": SearchView(center:center)
                case "Forge": ForgeView(center:center)
                case "Cloud": CloudView(center:center)
                case "Autonomy": AutonomyView(center:center)
                case "Ops": OpsView(center:center)
                case "Infra": InfraView(center:center)
                case "Phoenix": PhoenixView(center:center)
                case "Factory": FactoryView(center:center)
                case "Desktop": DesktopView(center:center)
                case "Fabric": FabricView(center:center)
                case "Resources": ResourcesView(center:center)
                case "任务": TasksView(center:center)
                case "命令": CommandsView(center:center)
                case "资源策略": BudgetView(center:center)
                default: DashboardView(center:center)
                }
            }.frame(minWidth:1060,minHeight:720)
             .sheet(item:$center.review) { review in ReviewSheet(review:review,submit:{Task { await center.confirm(review) }},dismiss:{center.review=nil}) }
             .task {
                 while !Task.isCancelled { await center.refresh(); try? await Task.sleep(nanoseconds:5_000_000_000) }
             }
        }.defaultSize(width:1200,height:850)
    }
}
