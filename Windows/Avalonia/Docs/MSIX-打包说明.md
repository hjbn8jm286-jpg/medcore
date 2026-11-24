# MSIX 打包说明（上架 Microsoft Store 用）

## 一键打包

```powershell
cd Windows\Avalonia\Install
.\package-msix.ps1 -Runtime win-arm64
.\package-msix.ps1 -Runtime win-x64
.\package-msix.ps1 -Runtime win-arm64 -Version 1.0.1.0 -Publisher "CN=你的PublisherId"
```

上架商店时 `-Publisher` 必须填 Partner Center 账号里的 Publisher ID。

## 依赖

不需要 Visual Studio 的 AppxPackage MSBuild 任务。脚本自动查找
`Microsoft.Windows.SDK.BuildTools` NuGet 包里的 `makeappx.exe`，
找不到再退到 `C:\Program Files (x86)\Windows Kits\10\bin`。

这正是 WinUI 3 路线卡住的地方——Avalonia 的 MSIX 打包不需要那套任务。

## 已验证产物

| 架构 | 文件 | 大小 | SHA-256 |
|---|---|---|---|
| ARM64 | `MedCore-1.0.0.0-arm64.msix` | 44.77 MB | `b11f0c4537c6f16a78ff59e399855698041d8af98e01ec1c4a7a300e7da82c90` |
| x64 | `MedCore-1.0.0.0-x64.msix` | 46.83 MB | `543f1f44862fa164bfb9d44df35cb120205726be3878d1a79f0f7f7bba52dda3` |

用 `makeappx validate` 校验通过；解包后确认
`ProcessorArchitecture` 分别为 `arm64` / `x64`，且都包含 `MedCore.App.exe`。

## 上架前还缺什么

1. **Partner Center 开发者账号**（个人 $19 一次性 / 公司 $99，需要你注册付费）
2. **真实 Publisher ID** 填进 `-Publisher`
3. 商店资料：隐私政策、年龄分级、截图、描述、分类
4. 微软会重新签名，**不需要**自购代码签名证书

旁加载安装（不走商店）需要自签名证书并在目标机导入信任。
