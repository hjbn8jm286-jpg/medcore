# MedCore 核心层 Linux 移植报告

## 结论

`MedCoreCore`（73 个源文件）已在 **Linux aarch64** 原生编译并运行通过。
**macOS 构建未受影响**，两端同一份源码。

## 验证证据

### Linux（Fedora 45 / aarch64 / Swift 6.3.2）

```
Build of product 'MedCoreCore' complete! (73.07s)

STEP1 Store 打开成功                    ← SQLite + 全部 v1–v12 迁移
STEP2 内置题库包已安装                  ← Ed25519 签名校验通过
STEP3 读取题目: 50 条
STEP4 首题: 下列器官在人体正中矢状面上不能见到的是（　）
```

### macOS（同一份源码）

```
Build complete! (169.37s)
```

## 移植内容（27 个文件）

### 1. 加密：CryptoKit → swift-crypto

8 个文件：`AppUpdate` `DevelopmentPackage` `LocalApprovedPackage` `PackageInstaller`
`PrivateDocumentLibrary` `PublicSameIDCorrection` `QuestionExchange` `Store`

```swift
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif
```

用到两个 API：`SHA256`、`Curve25519.Signing`，swift-crypto 全部兼容。
依赖以本地路径方式加入（`swift-crypto` + `swift-asn1`），无需联网。

### 2. 自然语言：新增 Linux 兼容层

`Sources/MedCoreCore/NaturalLanguageLinux.swift`（新增 72 行）

在 `!canImport(NaturalLanguage)` 时提供 `NLTokenizer`、`NLLanguage`、`NLEmbedding`
的最小实现。macOS 上此文件不参与编译，原有行为完全不变。

`NLEmbedding` 在 Linux 返回 nil —— 语义检索功能在 Linux 降级，其余能力不受影响。

### 3. 网络

- 9 个文件补 `#if canImport(FoundationNetworking) import FoundationNetworking #endif`
  （Linux 上 `URLSession`/`URLRequest` 在该模块）
- `NetworkClient`：Linux 没有 `URLSession.bytes`，改为整包读取 + 上限校验
- `Connectivity`：Linux 无 `Network.framework`，改为「认为在线」，失败由请求错误暴露

### 4. 存储密钥：Keychain → 文件后端

`CryptoService.swift` 的 `KeychainStore` 在 Linux 改为
`~/.local/share/medcore/keys/<sha256(service)>/`，目录 0700、文件 0600、文件名哈希化。

### 5. 平台相关代码

- `StudyTextEditor`（纯 SwiftUI）整体 `#if canImport(SwiftUI)` 包裹，Linux 不编译
- `QuestionPDF`（CoreText/CoreGraphics）同上
- `AppLog`：OSLog → Linux 写标准错误
- `BundledPractice`：Linux 的 `Bundle.urls(...)` 返回 `[NSURL]`，显式转为 `[URL]`

## 复现步骤

```bash
# 1. 传输源码
tar -czf src.tgz Package.swift Sources/MedCoreCore Sources/CSQLite
scp src.tgz fedora@<vm>:/tmp/

# 2. 安装依赖
sudo dnf install -y swift-lang sqlite-devel

# 3. 准备本地依赖（Mac 下载后传输，虚拟机访问不了 download.swift.org）
#    swift-crypto 3.10.0（把 Package.swift 里的 swift-asn1 改成 path: "../swift-asn1"）
#    swift-asn1 1.3.0

# 4. 应用补丁并使用 Linux 版 Package.swift
patch -p0 < medcorecore-linux.patch
cp Package.linux.swift Package.swift

# 5. 构建与冒烟
swift build --product MedCoreCore
swift run smoke
```

## 尚未完成

界面层。macOS 版有 95 个 SwiftUI 视图文件（23,266 行），
Linux 原生化需要在这一层重写，核心逻辑已可复用。
