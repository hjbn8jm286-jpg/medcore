# Veltrix Bridge 升级验收 · 2026-11-22

六节点资源查询、相同任务分发和文件往返已实际通过。五个已有 SSH 别名配置未变且全部登录成功。Windows 原生 SSH 已修复并通过登录及 SFTP 验收，只有 Mac 可访问；现有 PowerShell 与 Codex 通道也正常。六个统一 SSH 别名现均可用。

[本轮完整验收报告](/Users/dangzihao/Veltrix-Workspace/reports/upgrade-implementation-20261122-082725/阶段验收报告.txt)包含运行编号、测试、失败记录及未完成项。以下保留 2026-11-21 历史记录，不代表当前状态。

---

# Veltrix Bridge 实机验收 · 2026-11-21

## VirtualBuddy 接入验收通过

主机通过 `ssh macos-vm` 严格校验主机身份并使用公钥免密登录。主控队列返回账号 `stanciu`、架构 `Darwin arm64` 和系统版本 `26.6.2`，退出码为 0。运行编号为 `a577b77558784ab49d2f11c6c3727d62`。

Veltrix 读取到 5 个逻辑 CPU 和 8 GiB 内存，只读任务返回 `veltrix-ok`。新建的测试文件经 SSH 发往客体，再通过 SFTP 取回。发送端、客体与取回副本的 SHA-256 均为 `a16e0d6f01a3aa09309772ded9ba2eb36bfe94d58374a643dc108c47c82b81a2`，逐字节比较也通过。

工作区 reports 目录中的发送回执为 `7ce561ae2b8e484b9ab47acba12ee36e.json`，取回回执为 `d1c2b8acb23a44a0a4043208c554ada5.json`。以下按阶段保留先前的诊断记录。

## 虚拟 Mac 后续复测

2026-11-21 22:15（上海时间），客体的链路本地 IPv6 经宿主 bridge100 抵达 SSH，客体控制台和网络端的 ED25519 主机指纹一致。已配置 macos-vm 别名并通过 8 项地址与路由边界检查。Ubuntu 和 Fedora 的实际任务均成功。此轮客体拒绝登录公钥，退出码 255，免密登录和文件往返待复验。记录见 ~/Veltrix-Workspace/reports/fdaa198c77b740549c6cd45f4616e4a8.json。

## 阶段结果

| 阶段 | 已核实 | 当前边界 |
|---|---|---|
| 环境发现 | M5、10 核、32 GiB，宿主 macOS 26.7.3（25G342）。三种虚拟化应用下共六台来宾 | 客体内可用内存和磁盘读数已采集四台 Linux |
| 统一连接 | 四个 Linux 别名使用既有密钥和严格指纹校验登录。Ubuntu、Fedora 原连接回归通过 | macOS 拒绝 SSH，Windows 超时 |
| 工作区 | 六个目录已建立。四台分别收到并返回测试文件，八次单向传输均通过校验 | Windows 和 macOS 的传输未实测 |
| 任务执行 | 同一只读任务四台成功；实际 SSH 超时返回 124，取消时节点记录 130，随后连接恢复 | 远端脱离会话的进程需另外核实 |
| 开发工具协同 | Ubuntu、Fedora、openSUSE 通过同一份 MedCore 后端文件的 Python 语法检查。Arch 找不到 python3，退出 127 | 后端完整构建未测。另一会话观察到 Windows Codex 正在运行，本次未独立取得版本、登录状态或 PowerShell 调度结果 |
| 资源管理 | VirtualBuddy 从原保存会话恢复，其余五台仍在运行。恢复后采样内核内存压力为 2，已达到单任务阈值 | 本次没有进行操作系统重启回归或调整配额 |

## 节点

| 系统 | 私网地址 | 核验结果 |
|---|---|---|
| Ubuntu 26.04.1 LTS | 10.211.55.5 | ubuntu，aarch64，2 个逻辑 CPU |
| Fedora 45 KDE | 10.211.55.7 | fedora，aarch64，2 个逻辑 CPU |
| openSUSE Tumbleweed | 10.211.55.6 | linux，aarch64，2 个逻辑 CPU |
| Arch Linux ARM | 10.211.55.4 | alarm，aarch64，4 个逻辑 CPU |
| Windows 11 ARM | 10.211.55.3 | Parallels 显示运行；网卡身份相符，22 端口在 4 秒内未响应。当前 Parallels 版本不提供客体命令执行。需在 Windows 内检查 sshd 服务和防火墙 |
| macOS Tahoe 26.6.2（虚拟机名称） | 192.168.64.2 | VirtualBuddy 恢复后显示 Pause，磁盘正在使用。桥接接口及客体网卡相符，22 端口明确拒绝连接。客体「远程登录」设置值仍待确认 |

## 原始证据

本机报告目录为 ~/Veltrix-Workspace/reports。四台 Linux 的重复验收包含资源读数、任务输出、传输回执及取回文件的路径。

| 文件 | 内容 |
|---|---|
| verification-uOofjk | 四台 Linux 的完整复验 |
| 4f430c16216f40468539f63ea39296e7.json | 文件取回，四台均为 0 |
| control-check-1795267637640146000.json | 实际超时、取消及恢复 |
| a4adf06f624146cfadb8f02367d79c3f.json | Python 文件编译检查，3 成功、1 失败 |
| inventory-72787599f6bd4b53b09fd8cf340f4cf9.json | 恢复后六台来宾、私网与主机压力 |
| remote-login-60b9f88b7efc4fcc936204630d4ce344.json | 两台来宾准确路由、网卡、端口结果和耗时 |

四份取回样本的 SHA-256 均为 bcf2e6b7a23a5734321464a573f07a34bfb58e1ff00c984afe92e0e278507a75。已达到两台以上来宾执行同一任务并回收结果的目标。六台系统的统一登录与调度仍待 Windows、macOS 分别完成验收。

## Windows 固定网络诊断复核

2026-11-21 22:22（上海时间）的网络中心验收记录显示，Mac 和 Windows 访问微软、Windows 访问 Mac 网络中心均返回 HTTP 200。Windows 登录启动入口和重复启动保护已验证，整机重启未测。此项覆盖固定网络诊断；Windows SSH 和 Veltrix 通用 PowerShell 调度仍待独立验收。原始报告位于 ~/Library/Application Support/Codex Network Center/reports/deployment-complete.json。

## 22:54 后续复测

虚拟 Mac 通过私网抵达 SSH，但尚未接受 medcore-mac 公钥。主机端新增一次性接入工具。隔离目录实测确认追加公钥保留原内容，重复执行不会重复写入，遇到符号链接会停止。虚拟机内实际免密登录及文件往返仍待首次认证。

Ubuntu 和 Fedora 的统一任务再次通过，回执为 `80ff02c7574344ae9434c420259482e6.json`。另已核对 Mac–PD 主控中心 22:52 的独立验收报告，Windows 文件往返退出码为 0。其结果归属现有主控中心，Veltrix 的 Windows SSH 通道仍待验证。
