Veltrix Bridge — Windows OpenSSH 接入

此目录的 Setup-OpenSSH.ps1 仅适用于已检查并获用户批准的本机 Windows 虚拟机。
目标：10.211.55.3，已有账户 dangzihao；允许来源：Mac 10.211.55.2。
不要将其中的固定地址、账户和规则直接用于其他电脑。

安装前
通过既有 Windows 中心执行端确认系统、账户、私网地址、服务和规则。
将脚本和现有 Mac 公钥作为两个选定文件传入；不传私钥和 Codex 登录文件。
先用 Windows PowerShell Parser 检查语法，再记录脚本 SHA-256。
管理员启动器再次核对脚本 SHA-256 后运行，并指定独立的 ReportPath。
用户已批准本次具体安装方案；Windows 自身的管理员窗口仍须完成确认。

安装范围
仅使用系统 OpenSSH.Server~~~~0.0.1.0 可选组件。
先建立临时 TCP 22 阻断规则，再安装并配置服务。
仅监听 10.211.55.3:22，防火墙仅允许 10.211.55.2。
仅允许 dangzihao 公钥登录，默认 Shell 为 Windows PowerShell。
关闭密码登录、SSH 代理与 TCP 转发；不新增账户。
该既有账户属于 Administrators；不能把此通道描述为低权限隔离环境。
没有变更虚拟网卡、代理、共享目录、Codex 或路由器映射的步骤。

状态与恢复
ReportPath 的 status=running 表示仍在安装，不能认定 SSH 已接通。
ready-for-host-verification 仅表示服务准备好，还需 Mac 登录及传输验收。
启动器成功不等于安装成功；启动超时也不能立即重复运行。
先检查安装报告、对应进程及 sshd 服务，确认旧操作状态后再决定下一步。
Windows 系统组件安装可能持续数分钟；不要强制结束系统维护进程。
脚本遇到意外现有服务或同名规则会停止，避免覆盖其他安装。
备份位于 C:\ProgramData\VeltrixBridge\Backups，包含 before.json 和原配置。
失败会停止/禁用新 SSH 服务、禁用本次规则、恢复原配置及 DefaultShell，
报告 rollback_errors。若组件已安装则保留组件，不自动卸载或重启。
存在恢复错误时须先检查，不将失败视为完整回退。

主机端验收
从既有 Windows 执行通道获取 SSH 主机公钥，与新 SSH 连接使用的密钥对照。
写入单独的 windows_verified_hosts，保持 StrictHostKeyChecking=yes。
备份 ~/.ssh/config 后仅增加 windows 别名；对比其他五个别名的实际配置。
实际检查 ssh windows 的账户、系统、ARM64 架构、PowerShell 和退出码。
使用全新任务目录进行 SFTP 二进制文件往返，核对 SHA-256。
复验 Ubuntu/Fedora 原有登录，以及 Windows Codex --version 和 login status。
不以安装报告、任务提交成功或客户端存在代替上述实际验收。

官方依据
https://learn.microsoft.com/en-us/windows-server/administration/openssh/openssh_install_firstuse?pivots=windows-11
https://learn.microsoft.com/en-us/windows-server/administration/openssh/openssh-server-configuration

本轮启动恢复
系统组件安装成功后首次启动返回 1067；系统日志未给出具体根因，不能仅凭错误码认定目录权限故障。
Finish-OpenSSH.ps1 只允许在本轮安装报告已失败且回退无错误、服务停止并禁用的状态下使用。它不会重新安装组件或生成替代主机密钥。
保存并收紧本次主机私钥及配置文件权限，在临时阻断规则下运行受保护的短时前台诊断，保存诊断输出，再启动原私网服务。失败保留日志并回退。
诊断参考：https://learn.microsoft.com/en-us/troubleshoot/windows-server/system-management-components/error-1053-1067-7034-after-update-openssh-doesnt-start
此参考列出一种已知权限原因，当前机器的真实结果以安装报告与验证日志为准。
