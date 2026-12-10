# Windows MedCore 对齐 Mac 1.0.3 进度说明

- 时间：2026-11-27 08:00（上海时区）
- 准绳：已发布的 Mac MedCore **1.0.3（build 230）**。
- 本轮在未提交脏工作区上继续；尚未提交、未添加远程、未 push。
- 未打开日常 `/Users/dangzihao/Applications/MedCore.app`，未启动虚拟机内正在使用的 Windows MedCore。
- **明确不做**：Google 登录、ClassroomLens。

## 目标与标准

以现有 Avalonia 版 Windows 应用为底，对齐已发布的 Mac MedCore **1.0.3（build 230）**。

- 功能、内容、页面布局模式与 1.0.3 一致：文案、题目、教材一字不差。
- 像素 / 字体 / 系统外壳可因平台不同。
- Google 登录不做；ClassroomLens 不做。
- 隔离构建；不碰开始菜单 1.0.0、桌面 1.0.0+220、个人 `%LOCALAPPDATA%\MedCore`、WinUI 旧工程。
- 不要 `git add -A` / remote / 擅自 push；不提高 `DatabaseMigrations.currentVersion`。

准绳：`https://getmedcore.com/downloads/MedCore-1.0.3-230.zip`  
SHA-256：`07b26deac27781aedc0e85c84923d776150206f0ef3493bfe8c3aaecd9fd696d`  
本地隔离解压：`Windows/Avalonia/artifacts/mac-1.0.3-230-stage/`（勿当日常应用启动）。

## 相对 1.0.2 的对照结论

- **22 个签名题包（66 文件）字节级一致**；四把发布公钥与 1.0.3 二进制一致。
- 题量口径仍为 **6696 题 / 460 知识点 / 3 ISBN**。
- `PublicKnowledgeSourceOrdinals.json`；目录钉 `78735efc…11bc`；inventory `4bfbea07…0e210`。

## 工程钉死

- `MedCore.App.csproj`：`1.0.3` / `1.0.3+230` / `1.0.3.230`
- `AppUpdateService`：InstalledBuild **230** / InstalledVersion **1.0.3**
- `Install/package-windows-release.ps1`、`Install/build-isolated-103.ps1`
- `PublicKnowledgeOrdinals` + 启动时官方知识点排序

## 本轮应用层（相对此前缺口）

- **语言包**：自 1.0.3 `*.lproj/Localizable.strings` 合并为 **1008** 键随包；主导航/设置/子页 `InterfaceLanguage.Apply`
- **Apple 登录**：`AppleSignInProvider` 浏览器流 + HKCU `medcore://` 协议回调 → `POST /v1/auth/apple`（不做 Google）
- **私人文件夹同步**：`PrivateFolderSync` 对齐 `DriveQuestionSync`（任选本机/OneDrive 文件夹，内容寻址 JSON 合并）
- **系统权限**：`SystemPermissions` 实测相机/麦克风 + OCR 引擎作语音识别可用性
- **扫描 PDF OCR**、**12 图标主题**、**桌面 .lnk 图标**、版本钉：已齐
- **旧版 .doc**：与 Mac 相同，提示另存为 DOCX/RTF/TXT（非缺口）
- Mac 本身未走 `t()` 的「跟随系统/浅色/深色」等硬编码：Windows 同口径保留

## 隔离编译

```bash
DN=Windows/Avalonia/.dotnet-10.0.404/dotnet
OUT=Windows/Avalonia/artifacts/isolated-1.0.3-230
DATA=Windows/Avalonia/artifacts/isolated-1.0.3-230-data
MEDCORE_DATA_DIR=$DATA $DN publish Windows/Avalonia/MedCore.App/MedCore.App.csproj \
  -c Release -r win-arm64 --self-contained true -o $OUT
```

产物：`MedCore.exe`；OfficialBank 22/6696/460；IconThemes 12；`interface-localizations.json` ~1008 键。

## 复核（2026-11-27 08:30）

### 宿主侧静态复核：**PASS**

报告：`artifacts/verify-host-1.0.3-230.txt`

已核：版本钉 1.0.3+230；inventory 22/6696/460；catalog pin `78735efc…`；inventory SHA `4bfbea07…`；EditionContents 与 Mac stage 一致；IconThemes 12；语言包 1008 键；ordinals；Apple 入口存在且无 Google；无 ClassroomLens；OCR/快捷方式/权限相关源文件在位。

### 宿主侧 Core 功能烟测：**PASS**

报告：`artifacts/verify-core-smoke-1.0.3-230.txt`

已核：`AppleSignInProvider.TryParseCallback`；`PrivateFolderSync` 写出内容寻址 JSON 并在第二库导入 1 题。

### 虚拟机原生复核：仍受阻

- Parallels「Windows 11」在跑；App Store 版无 `prlctl exec`。
- Computer Use：辅助功能已开，**屏幕录制未开** → 无法代操作虚拟机。

VM 一键脚本（共享文件夹）：

- `Install/run-verify-103.cmd`（双击）
- 或 `Install/verify-isolated-103.ps1`
- 结果回写：`artifacts/verify-vm-1.0.3-230.txt`

## 仍待

- 虚拟机 `verify-isolated-103.ps1` 结果文件（或开启屏幕录制让我代跑）
- Apple 回跳 / OCR / `.lnk` 手工点验
- ClassroomLens / Google：**不做**

## 下一步

1. VM 跑 `run-verify-103.cmd`，或系统设置 → 隐私与安全性 → 屏幕录制 → 勾选 Cursor Computer Use。  
2. 用户明确要求前不要提交。  
