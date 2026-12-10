# Windows MedCore 对齐 Mac 1.0.2 进度说明

- 时间：2026-11-26 23:55（上海时区）
- 本轮在未提交脏工作区上继续，未回退既有 OfficialBank / 加载器 / 侧栏等进展。
- 已完成隔离编译（含设置 / 备份 / 知识点 / 同步冲突面板后续修改后的再编译）；尚未提交、未添加远程、未 push。

## 目标与标准

以现有 Avalonia 版 Windows 应用为底，对齐已发布的 Mac MedCore **1.0.2（build 229）**，做成 Windows 原生应用。

- 所有功能、所有内容、页面布局模式必须与 1.0.2 完全一致：文案、题目、教材，一个字、一个标点都不能差。
- 像素、字体和系统外壳可以因平台不同而不一样（SwiftUI / macOS 与 Windows 原生）。
- Google 登录、Apple 登录按既有决定不做。
- 不要打开日常使用的 Mac 应用 `/Users/dangzihao/Applications/MedCore.app`，不要打开虚拟机里正在用的两份 Windows MedCore，也不要在个人或生产题库上测试。
- 构建必须用隔离输出，不要覆盖：
  - `C:\Users\dangzihao\AppData\Local\MedCore\App\`（开始菜单 1.0.0）
  - `C:\Users\dangzihao\Desktop\MedCore\`（桌面 1.0.0+220）
  - `%LOCALAPPDATA%\MedCore` 下的个人数据
- 不要混用或覆盖已停止的 WinUI 工程 `/Users/dangzihao/Documents/ChatGPT/MedCore-Windows-native`。
- 保留现有脏工作区。不要 `git add -A`，不要添加远程，不要擅自 push。
- 不要提高 `DatabaseMigrations.currentVersion`。

准绳是 **已发布的 Mac 1.0.2 安装包内容**，不是仓库里较旧的 `Sources/MedCoreCore/BundledContent`，也不是桌面上的 1.0.0+220。

## 工程位置

- 仓库：`/Users/dangzihao/Documents/ChatGPT/MedCore`
- 分支：`feature/windows-avalonia`（没有 remote）
- Windows 源码：`Windows/Avalonia/`（`MedCore.App`、`MedCore.Core`、`MedCore.Setup`、`MedCore.SyncTest`）
- 本机隔离 SDK：`Windows/Avalonia/.dotnet-10.0.404/`（10.0.404，勿用 PATH 里的 .NET 9）
- Windows 虚拟机内记录路径仍为 `C:\Users\dangzihao\AppData\Local\Microsoft\dotnet\dotnet.exe`
- 隔离运行时请设置 `MEDCORE_DATA_DIR`

## 对照结论

Mac 1.0.2 官方题包为 **22 个签名包、6696 道题、460 个知识点、3 个 ISBN**。在版次范围内没有题干重复（2749 / 2370 / 1577）；跨版重复保留（全局唯一题干 4991）。

不要用错来源：

- 仓库 `Sources/MedCoreCore/BundledContent` 不是 1.0.2：只有 8 个包，且部分文件与安装包存在字节级差异。
- 桌面 1.0.0+220 只是子集：15 个包、2536 道题。它和 1.0.2 不一致的文本都视为差距。
- 开始菜单 1.0.0 的 `bank.json`（2034 题）、`anatomy.txt`、`tcm.txt` 和 487 条 `verified-links.json` 是残留，不是目标。
- 1.0.2 的教材目录来自 `EditionContents.json`，并不附带上述两份 txt。
- 1.0.2 的 22 个包需四把发布公钥校验。Windows 现已在代码中钉死四把钥匙，不从题包目录读取。

## 本轮已完成

### 设置（布局模式对齐 1.0.2 六段侧栏）

`SettingsView.*` 改为左侧导航 + 右侧表单，分组顺序与 Mac 一致：

1. 学习偏好  
2. 全智能模式（开关文案「讲解与追问由你主动开启。」；开启后显示个人模型 / 服务商评阅配置）  
3. 语言与外观（外观主题、输入字号、教材正文字号）  
4. 账号与同步（本机学习账户入口、网络连接、服务器地址、**测试教材 API**、**保存地址**、**教材发布公钥（Base64）**、默认服务器脚注文案）  
5. 通知与权限（每日复习提醒 / 提醒时间 / 教材章节安装提醒 / 接收新教材等公告 / 发送测试通知 / 打开系统通知设置 / 系统权限申请与隐私设置）  
6. 关于 MedCore（应用版本 1.0.2、构建号 229、**检查版本更新**→`api.getmedcore.com/releases/windows/latest.json`、导出诊断报告、数据位置）

`SettingsStore` 增补 SmartMode 相关与通知、个人模型、评阅服务商字段。

### 个人中心备份恢复

`StatsView.*`：

- 文案与按钮：「完整私人备份…」「从备份恢复…」「备份范围与隐私说明」全文与 1.0.2 一致  
- 恢复确认详细说明与 Mac `PersonalCenterView` 一致；确认按钮为「恢复」  
- 安全备份写入 `MedCoreSafetyBackups/<uuid>.sqlite`  
- `App.ReplacePrivateStoreFromBackup`：关连接 → 覆盖 `private-v2.sqlite` → 清 WAL/SHM → 重开库  

### 包装脚本

`Install/package-windows-release.ps1` 已核对钉在 1.0.2：

- schema `medcore-official-bank-1.0.2` / productVersion `1.0.2` / build `229`  
- **22 包 / 6696 题 / 460 知识点**  
- 四把受信公钥；目录钉 `catalogPinSha256`  
- Assets 只允许 `medcore.ico,OfficialBank`  

另增 `Install/build-isolated-102.ps1`（供 Windows 虚拟机内用记录的 10.0.404 做隔离发布；不写开始菜单/桌面/个人数据目录）。

### 隔离编译（已成功）

在 Mac 上用隔离 SDK 交叉编译，**未启动**日常 Mac MedCore，也**未启动**虚拟机里的 Windows MedCore：

```bash
DN=Windows/Avalonia/.dotnet-10.0.404/dotnet
OUT=Windows/Avalonia/artifacts/isolated-1.0.2-229
DATA=Windows/Avalonia/artifacts/isolated-1.0.2-229-data
MEDCORE_DATA_DIR=$DATA $DN publish Windows/Avalonia/MedCore.App/MedCore.App.csproj \
  -c Release -r win-arm64 --self-contained true -o $OUT
```

产物核对：

- `MedCore.exe` 存在  
- OfficialBank：22 包 / 6696 题 / 460 知识点 / 4 公钥 / 80 文件  
- `inventory.json` SHA-256：`1895f6fe9a25d3b47c62205974c3e911a8aae079e1f9c036550d312d37a6b00b`  
- catalog pin：`9f4ee38340a0766adfb29783f72fb10890b1761600f7b13241e69ab74e946630`  
- Assets 仅 `medcore.ico` + `OfficialBank`  
- 输出与数据目录均在 `Windows/Avalonia/artifacts/`，不碰个人题库  

## 已改但未提交的源码（摘要）

此前已有且仍保留：

- `MedCore.App/Assets/OfficialBank/`：80 文件，22 包，证据与链接表  
- `OfficialBankLoader.cs`、`ApprovedAnatomyEditionScope.cs`、四把公钥  
- `MedCore.App.csproj` 版本 `1.0.2` / `1.0.2+229` / `1.0.2.229`  
- `App.axaml.cs`：OfficialBank + `MEDCORE_DATA_DIR` + 本轮 `ReopenPrivateStore` / `ReplacePrivateStoreFromBackup`  
- `MainWindow.*`：1.0.2 分组侧栏  
- `ExamView.*`：交卷文案；本轮修了对话框 `VisualRoot` 编译问题  
- `TextbookView.*`：已有「尚未导入本机教材原文。」 / 「显示原文」等文案；本轮补 `TryGetLocalPath` using  

本轮新增/重写：

- `Views/SettingsView.*`、`SettingsStore.cs`  
- `Views/StatsView.*`  
- `Install/package-windows-release.ps1`、`Install/build-isolated-102.ps1`  
- `artifacts/isolated-1.0.2-229/`（构建产物，勿提交）  
- `.dotnet-10.0.404/`（本机隔离 SDK，勿提交）  

仓库里还有与此次对齐无关的既有未提交改动（Mac 源码、网站、服务端等），不要用 `git add -A`。

## 侧栏与页面

Mac 1.0.2 侧栏结构（Windows 已基本对应）：

- 学习：题库资源 / 错题复习 / 我的收藏 / 组卷模考 / 知识点  
- 教材与题库：全部教材（47）+ 已安装教材  
- 工作空间：教材资源库 / 个人管理 / 导入与导出  
- 设置（六段侧栏已对齐）

### 知识点与个人中心续对齐（本轮后半）

- `KnowledgeView.*`：左右分栏；公共/私人来源切换；「请选择知识点」「公共知识点 · 只读」「搜索知识点」等文案；副标题显示公共知识点数量与关联题量。私人知识点列表/编辑器下一轮补齐。
- `StatsView` 增加「同步冲突」页签：未登录时显示「云同步尚未接入」及 Mac 同款说明；已登录时显示「暂无待处理冲突 / 待同步 · 冲突」占位。完整比较面板（保留云端 / 保留本机 / 保留两份）待接入本地冲突账本后再接。
- `TextbookView` 已有「尚未导入本机教材原文。」「显示原文」等 1.0.2 文案（此前已齐，本轮仅修编译 using）。

## 仍缺 / 待继续对照

- 私人知识点导入/导出/编辑与公共图片库  
- 同步冲突比较面板完整三选一（需冲突账本 API）  
- 完整交换面（粘贴、摄像头、PDF/Word、打印、学生/教师输出）  
- 应用内更新的完整 Windows 对等实现（现已有检查更新文案与 latest.json 通道）  
- 语言包、图标主题、高亮，以及更多页面级文案对照  
- 在 Windows 虚拟机内用 `build-isolated-102.ps1` 再验一遍原生 publish（App Store 版 Parallels 无 `prlctl exec`，本轮改在 Mac 交叉编译）

下列 macOS 专有能力不能原样搬到 Windows，应改用 Windows 原生等价实现，但布局模式和文案仍须与 1.0.2 一致：Sparkle、Dock、SwiftUI 窗口框架、字体与像素、Apple 登录、iCloud Drive 私人题库同步、Continuity Camera、服务菜单、系统语音/麦克风、macOS 设置场景。

## 下一步

1. 继续知识点工作区与同步冲突对齐。  
2. 逐页对照剩余文案与交换面。  
3. 需要时在虚拟机内跑 `Install/build-isolated-102.ps1` 做原生复核（勿启动正在使用的两份 MedCore）。  
4. 用户明确要求前不要提交。  
