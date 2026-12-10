Veltrix Bridge 0.2 — macOS SwiftUI 控制台

运行：打开 ~/Veltrix-Workspace/projects/Veltrix-Bridge-Build/Veltrix Bridge.app
便捷入口：~/Veltrix-Workspace/scripts/Open-Veltrix.command
源码：SwiftUI/VeltrixBridge.swift；构建：bash SwiftUI/build.sh。
使用本机已有 Swift 编译器及系统 SwiftUI，目标 Apple Silicon / macOS 14 以上。本机 Mac 及 macOS 客体均已运行原生自检。

总览：选择节点，查看带采集时间的 CPU 核心、内存与磁盘，点击采集资源或分发只读测试。状态每 5 秒读取现有中心，不自动启动虚拟机。
任务：最近 20 个任务的命令、退出码及输出；只显示最多 24,000 字符的输出尾部，完整日志仍在原报告中。取消先显示请求，再核对远端结果，结果单独保留。
命令：输入适合目标系统的命令，设置 5–600 秒时限；Windows 使用 PowerShell。选择 Windows Codex 分析时固定目标为 Windows。
确认：完整计划冻结，勾选授权并输入“确认执行”后，摘要与同一组参数一起传给 CLI；修改输入须重新审阅。
恢复：输入具体运行编号，审阅原计划；失败、不确定提交不自动重跑。
资源策略：显示当前压力及 32 GB 配额建议。重负载模式受压力与队列检查，普通模式用于已核对的轻负载任务。

执行使用 Process 参数数组，不把本机 shell 命令拼成字符串。应用复用现有中心，没有第二套队列。关闭窗口不会自动撤销远端任务，应在任务页取消并核对。
主机“空闲内存”与 Linux“可用内存”定义不同，界面分别标注。时间按 Asia/Shanghai 显示。

构建产物放在本地工作区，避免 Documents 文件同步自动附加 Finder 元数据影响签名。代码签名采用本机构建的 ad-hoc 签名，构建脚本会验证完整性；不需要下载新的编译工具或新增后台服务。
