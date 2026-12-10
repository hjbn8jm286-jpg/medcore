# MedCore for Windows（Avalonia + C# + .NET）

## 当前状态

可运行的真实应用，已接入 2034 题题库。

```
分支      feature/windows-avalonia
技术栈    Avalonia 11.3.23 / .NET 10 / C# / SQLite
架构      MedCore.Core（数据与算法层） + MedCore.App（Avalonia UI 层）
运行验证  Windows 11 ARM64，窗口正常渲染
```

## 已实现

| 功能 | 状态 | 说明 |
|---|---|---|
| 题库练习 | 已实现 | 随机抽题、选项作答、提交判分、显示解析 |
| 错题复习 | 已实现 | 答错自动入库，列表展示 |
| 我的收藏 | 已实现 | 收藏/取消，持久化到 SQLite |
| 教材资源 | 已实现 | 按教材+章节分组统计 |
| 数据持久化 | 已实现 | `%LOCALAPPDATA%\MedCore\private-v2.sqlite`，schema 与 macOS 对齐 |

## 项目结构

```
Windows/Avalonia/
  MedCore.Core/
    Models/Question.cs          题目模型，contentHash 与 macOS 一致
    Data/BankStore.cs           SQLite（attempts/annotations/mistakes/
                                private_questions/question_archive）
    Algorithms/                 算法层（预留）
  MedCore.App/
    Program.cs / App.axaml       Avalonia 入口
    MainWindow.axaml             NavigationView 式左导航
    Views/PracticeView          题库练习
    Views/QuestionListView      错题 / 收藏
    Views/LibraryView           教材资源
    Assets/bank.json            2034 题
```

## 构建与运行

必须使用 10.0.404 那个 dotnet（PATH 上的 9.0.321 会失败）：

```powershell
$dn = "C:\Users\dangzihao\AppData\Local\Microsoft\dotnet\dotnet.exe"
cd Windows\Avalonia\MedCore.App
& $dn publish MedCore.App.csproj -c Release -r win-arm64 --self-contained true -o <输出目录>
```

自包含发布，目标机无需安装 .NET。

## 验证截图

`Docs/running-arm64-practice.png` —— Windows 11 ARM64 实机运行。

## 与 macOS 的差距

macOS 正式版有 95 个 SwiftUI 视图、23,266 行。本 Windows 版目前是
可运行的垂直切片，功能迁移在持续进行中。
