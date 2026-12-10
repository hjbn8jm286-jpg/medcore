# Avalonia 技术路线可行性验证报告

**结论：通过。** Avalonia 在本机 Windows 11 ARM64 上完成编译、资源加载、
窗口渲染与实际运行，且不依赖 Visual Studio。

## 一、验证环境

```
宿主机          macOS + Parallels Desktop
虚拟机          「Windows 11」，10.211.55.3，SSH 22
系统            Microsoft Windows 11 专业版，ARM64
.NET SDK        10.0.404
              C:\Users\dangzihao\AppData\Local\Microsoft\dotnet\dotnet.exe
Avalonia        11.3.23（NuGet）
目标框架        net10.0
主题            Avalonia.Themes.Fluent
```

注意：机器上还有第二个 SDK（`C:\Program Files\dotnet\sdk\9.0.321`）在 PATH 里，
用它编译会因模板 TFM 不匹配失败。必须显式使用 10.0.404 那个 dotnet。

## 二、验证项与结果

| 验证项 | 结果 | 证据 |
|---|---|---|
| 模板安装 | 通过 | `dotnet new install Avalonia.Templates` |
| 工程创建 | 通过 | `dotnet new avalonia.app` |
| 编译（ARM64） | 通过 | `dotnet build -c Release -r win-arm64` → 0 错误 0 警告 |
| 自包含发布 | 通过 | `- -self-contained true` → 220 个文件 |
| 实际运行 | 通过 | 进程存活，窗口标题 `MedCoreAvalonia` |
| 窗口渲染 | 通过 | 截图见 `avalonia-running-arm64.png` |
| 资源加载 | 通过 | Fluent 主题样式生效、Inter 字体加载 |
| x64 交叉编译 | 通过 | `-r win-x64`，PE Machine = `0x8664` |
| 是否依赖 VS | 不需要 | 全程仅用 .NET SDK + NuGet |

## 三、运行截图

见同目录 `avalonia-running-arm64.png`：

```
窗口标题    MedCoreAvalonia
窗口内容    Welcome to Avalonia!
主题        浅色（跟随系统），Fluent
运行位置    Parallels Windows 11 ARM64 交互式桌面
```

截图由计划任务在用户会话（session 1）内启动并抓屏获得。
SSH 默认在 session 0，GUI 窗口不可见，必须用计划任务方式验证。

## 四、踩到的两个坑（已解决，写入构建说明）

### 1. 两个 .NET SDK 冲突

```
PATH 上的 dotnet      → C:\Program Files\dotnet\dotnet.exe  (SDK 9.0.321)
实际需要的 dotnet     → C:\Users\dangzihao\AppData\Local\Microsoft\dotnet\dotnet.exe  (SDK 10.0.404)
```

Avalonia 模板生成的是 `net11.0`，两个 SDK 都不支持。
解决：TFM 改为 `net10.0`，Avalonia 用 11.3.23。

### 2. 模板主题类名不匹配

模板（Avalonia 12）用 `Fluent2Theme`，Avalonia 11 里叫 `FluentTheme`。
解决：`App.axaml` 中替换。

### 3. 框架依赖发布不可用

首次运行弹「You must install or update .NET」——
因为本机 .NET 10 装在用户目录，不在系统默认位置。
解决：一律 `--self-contained true` 发布。

## 五、对原技术路线的影响

WinUI 3 路线的阻塞点（缺 `Microsoft.Build.Packaging.Pri.Tasks.dll`、
需 Visual Studio AppxPackage 组件、PRI 资源编译）**在 Avalonia 下完全不存在**。
Avalonia 用 XAML 编译进程序集，不需要 PRI，不需要 VS。

## 六、下一步

技术路线可行，按新方针推进：

1. 分层：UI / 业务逻辑 / 数据 / 网络 / 教材处理 / 知识点引擎
2. 复用 macOS 侧已验证的数据规范与算法
3. 建立 macOS ↔ Windows 功能对照矩阵，逐项实现并验收
4. ARM64 与 x64 双架构发布

原 WinUI 3 工程保留在 `feature/windows-native` 分支作备份，不删除。
