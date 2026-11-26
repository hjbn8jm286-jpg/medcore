# 已发布 Mac 版 1.0.2（构建 229）登记

核对日期：2026-11-26（上海时区）。本文件只记录已对外发布的 Mac 安装包与仓库之间的对齐情况，不改变产品功能。

## 已核实的发布事实

- 版本：1.0.2，构建 229，包名 `app.medcore.mac`，最低系统 macOS 14.0。
- 架构：通用版（`x86_64` + `arm64`），已公证，开发者团队 `3P3Y8A46T6`。
- 官方安装包：<https://getmedcore.com/downloads/MedCore-1.0.2-229.zip>
- 大小：36,434,960 字节（约 35 MB）
- SHA-256：`dcf848159ccf04eef9215b1badcd43aca810260c364b1f3d4541af851fed72a4`
- Sparkle 更新源：<https://getmedcore.com/releases/macos/appcast.xml>（发布时间 2026-11-26 19:54，上海时区）
- 安装包内含 Sparkle 2.10.1。

上述摘要已对官方 zip 逐字节计算，并与日常安装的 `/Users/dangzihao/Applications/MedCore.app` 的版本号、构建号、包名和更新源核对。核对过程只读取已安装包和官方下载，没有启动、替换或调试日常应用。

## 本仓库已对齐的部分

- `Server/deploy/website/releases.json` 现将 1.0.2（229）列为构建号最大的 Mac 记录，并写明官方下载地址与 SHA-256。
- `docs/User-Guide.md`、`docs/Release-Notes-1.0.md` 中过时的 1.0.0（200）下载说明已改为指向当前正式版。

## 仍无法对齐的部分

- 无法从已编译的 `.app` 还原 229 的完整 Swift 源码。登记时仓库分支仍为 `feature/windows-avalonia`，HEAD 仍为 `f8fbbaa6abb178aecff03beb6448fd24f5b98322`。之后改功能时，不能把当前仓库代码当成 1.0.2（229）的完整源码快照。
- Sparkle 已打进 229 安装包，但仓库 `Sources` 与 `Package.swift` 中没有 Sparkle 集成。本登记没有把自动更新实现补进源码，以免改变现有更新行为。
- 官方站点仍提供 `MedCore-1.0.1-228.zip`，但更新源当前只列出 229；本清单未补录 228（缺少已核实的 SHA-256 与发布说明）。
- 本地网站草稿仍写着更早的 1.0.0 构建（例如 `public-mac` 首页为 216，`site-v4/content/releases.json` 与 `public-next` 为 219）。这些文件会直接影响下一次站点构建或部署，本登记没有改它们。
- `scripts/build-app.sh` 的默认版本仍是 `0.2.90` / `107`。直接改默认值会改变下一次未显式传参的构建，因此保持不动。

数据库结构版本保持 12；Google 登录仍搁置。
