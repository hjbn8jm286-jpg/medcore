# Veltrix Bridge

Mac 主控通过已有 Codex Network Center 串行调度 Ubuntu、Fedora、openSUSE、Arch、PD Windows 和 VirtualBuddy macOS。原项目保留在 Mac，客体处理选定副本，Mac 审阅差异后整合。当前测试结果见工作区 reports 下最新 upgrade-implementation 目录；不能把在线状态当成任务验收。

## 本机运行

已存在 Python 3、中心服务和 SSH 密钥，不需要另装依赖。源码入口为 `./bridge`，工作区入口为 `~/Veltrix-Workspace/scripts/bridge`。中心未运行时明确报错，不自动安装服务或切换网络。不要把本机 SSH 模板原样套到其他电脑。

```sh
~/Veltrix-Workspace/scripts/bridge status
~/Veltrix-Workspace/scripts/bridge resources ubuntu fedora
~/Veltrix-Workspace/scripts/bridge test ubuntu fedora
~/Veltrix-Workspace/scripts/bridge toolchain windows macos-vm
~/Veltrix-Workspace/scripts/bridge pressure
```

status 显示带采集时间的中心心跳；resources 实际派发资源查询。任务日志、退出码和验证结果写入工作区 logs/reports，完整记录位于 ~/Mac-PD-Shared/Orchestration。每次命令运行最后一行输出报告路径，`verified` 表示固定任务内容校验是否通过。失败返回非零，后续步骤停止。

## 文件中心

工作区包含 projects、shared、scripts、logs、reports、configs。将明确选中的输入副本放入 projects 或 shared。单文件上限 64 MiB，不上传私钥、口令或系统敏感目录。

```sh
~/Veltrix-Workspace/scripts/bridge send ubuntu fedora --file ~/Veltrix-Workspace/shared/sample.txt
~/Veltrix-Workspace/scripts/bridge fetch ubuntu fedora --receipt 实际32位运行编号
```

send 将副本传入客体的独立任务目录，并作为输出回传中心，核对原始内容 SHA-256。fetch 核验中心产物并保存到新的 shared/received 目录，不覆盖之前收取的文件。它不重新读取客体中任意路径的当前版本。项目构建产物应由任务写入 outputs 后使用相应运行编号收取。日志不自动删除。

## 命令与 AI 调度

`exec`、`ai`、`run`、`resume` 显示完整计划及 SHA-256，缺少匹配的 `--approve` 或明确影响确认 `--confirm-effects` 时不执行。Mac Codex 可在本次用户授权范围内审阅并传入该值，无需用户逐节点点击。这个值用于绑定已审阅计划，不是身份认证或操作授权；安装、远程访问、网络和共享设置仍须取得用户明确同意，破坏性操作须另行明确确认。

```sh
~/Veltrix-Workspace/scripts/bridge --timeout 30 exec ubuntu --command 'uname -sm'
# 审阅上一步显示的目标、命令和时限，再使用显示的审批值：
~/Veltrix-Workspace/scripts/bridge --timeout 30 exec ubuntu --command 'uname -sm' --approve 实际SHA256 --confirm-effects
~/Veltrix-Workspace/scripts/bridge run --plan /绝对路径/计划.json
~/Veltrix-Workspace/scripts/bridge task --id 实际任务编号
~/Veltrix-Workspace/scripts/bridge cancel --id 实际任务编号
```

计划格式及依赖、产物传递规则沿用主控目录 ORCHESTRATION.txt。每步时限 5–600 秒，统一队列全局并发 1。cancel 等待最多 10 秒核对取消结果，只有确认 cancelled 才返回成功；离线或尚未确认则保留不确定状态。任务编号与运行编号不同，具体任务编号在运行 state.json 中。

`resume --id 运行编号` 只恢复明确未完成且可恢复的步骤。失败、中断或提交状态不确定不自动重跑；先核对远端效果，再制定修复计划。Ctrl-C 请求取消当前任务，仍须查询确认。

`ai windows --command-file /绝对路径/审查要求.txt` 使用已有 Windows Codex。AI 结果是待审阅建议，不能自行批准命令。六节点默认分工：Ubuntu 后端、Fedora 构建、openSUSE 交叉测试、Arch 脚本打包、Windows Codex 审查及 Windows 检查、macOS 客体原生兼容性。先查询实际工具；不假定 Arch 或 macOS 客体有 Python、Xcode、Codex。

## SSH 与兼容入口

六个 SSH 入口均已实际通过：ubuntu、fedora、opensuse、arch、windows、macos-vm。Windows SSH 仅允许 Mac 私网地址访问，默认执行 PowerShell；统一任务队列继续使用已有 Windows 执行端。首次启动故障与修复及最终登录、SFTP 验收均记录在实测报告中。项目 ssh_config 是本机模板，主机公钥须经已信任通道核对后固定，不能自动接受陌生指纹。旧报告和旧发送记录保留；新入口 fetch 仅接受新中心运行编号，旧记录请参阅对应原始报告。

Verify.command 实际复验六节点资源、相同任务及文件往返，失败即停止。Connect-MacVM.command 和 Keep-MacVM.command 保留既有连接方式，不应在未经批准时首次启用远程访问。

## 内存与后续界面

32 GiB 主机上，六台客体配置总内存已达 32 GiB。建议为 Mac 和工具留出 10–12 GiB，活动客体约 16–20 GiB 以内；典型组合是两台 Linux，或 Windows/macOS 客体加一台 Linux。具体停机和资源调整由用户决定，工具不关闭任何虚拟机。

pressure 读取实际内存压力及交换区，压力不正常时标记不建议重负载。串行调度只能减少任务峰值，不能回收已运行虚拟机内存，也不保证机器永远不受内存压力影响。

SwiftUI 控制台已实现，总览、任务、命令和资源策略四个页面复用本 CLI 与现有队列。具体运行方法见 SwiftUI/README.txt。原 SWIFTUI-PLAN.txt 保留为设计历史。

## 七系统互通与回退

两两互传继续使用主控目录 PEERS.txt 中的 peer 客户端：所有节点经 Mac 中转，Linux 之间另有既有 SSH 直连。不能把中转互通说成七节点均有 SSH 直连。主控必须在线；节点地址变更先核实身份，不能放开整个子网。

升级前源码快照位于 ~/Veltrix-Workspace/reports/upgrade-implementation-20261122-082725/source-before。必要时由 Mac 核对差异后恢复相应入口文件；不回退其他项目、SSH 或系统组件，也不删除已经生成的日志和用户文件。当前 CLI 的队列依赖及源码分别位于 ~/Library/Application Support/Codex Network Center/orchestrate.py 和 ~/Documents/ChatGPT/Network-Center。

## 0.2 控制台与资源保护

打开 `~/Veltrix-Workspace/projects/Veltrix-Bridge-Build/Veltrix Bridge.app`，或双击 `~/Veltrix-Workspace/scripts/Open-Veltrix.command`。

`bridge metrics ubuntu fedora` 实际采集 CPU 核心数、内存和磁盘，写入结构化回执；`bridge dashboard` 提供一份状态、最近资源、任务和运行编号的 JSON。资源带采集时间，状态刷新不会偷偷重新运行远端检查。

所有自定义命令须审阅完整计划摘要并加 `--confirm-effects`；包括删除、覆盖和系统修改在内的影响必须取得用户明确授权。图形界面要求勾选授权并输入“确认执行”。不会依赖危险命令关键词筛选来宣称安全。

使用 `bridge --workload heavy exec ...` 将任务标记为构建或重负载。压力偏高/未知时不提交；每步提交和批准前再次检查，其他任务运行时保留重负载步骤未批准，稍后可按原计划恢复。已运行的任务不会因压力变化被强制终止。普通模式并不分析命令真实耗用，调用者必须正确分类；直接绕过此入口的工具不受保护。

恢复摘要绑定操作类型、具体运行编号和计划，不能把另一次运行的确认值用于本次恢复。先运行 `bridge resume --id 实际编号` 审阅，再按返回摘要添加 `--approve` 与 `--confirm-effects`。失败步骤不重放。

`bridge budget` 输出 32 GiB 分配建议和当前压力。配额方案只供审阅，尚未修改虚拟机设置。
