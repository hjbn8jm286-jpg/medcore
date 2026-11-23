# 发布清单（1.0）

本文是发一个可分发版本的完整步骤。所有命令都在仓库根目录执行。

## 0. 前置

- 完整 Xcode（用于 notarytool 与最新 SDK）：`export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer`
- 签名身份：`Developer ID Application: Zihao Dang (3P3Y8A46T6)`
  > 注意：`security find-identity` 里有多张证书时，`build-app.sh` 的自动选证会退化成 ad-hoc，
  > 从而改变 TeamIdentifier、导致 Keychain 里已存的 API Key 失效。必须显式传 `MEDCORE_SIGNING_IDENTITY`。
- 公证凭据（一次性）：
  ```sh
  xcrun notarytool store-credentials medcore \
    --apple-id <AppleID> --team-id 3P3Y8A46T6 --password <App 专用密码>
  ```
  App 专用密码在 appleid.apple.com → 登录与安全 → App 专用密码生成。

## 1. 版本号

- `CFBundleShortVersionString`：`x.y.z` 三段式，由 `release.sh` 的第一个参数写入。
- `CFBundleVersion`：单调递增整数，由第二个参数写入。
- 1.0 首个版本：`1.0.0` / `200`。

## 2. 构建与打包

```sh
sh scripts/release.sh 1.0.0 200
```

脚本会依次：构建 → 严格校验签名 → 检查加固运行时 → `ditto` 打包 → 计算 SHA-256 与字节数 → 写清单 JSON。

产物在 `MEDCORE_OUTPUT_DIR`（默认 `/private/tmp/MedCoreRelease`）：

| 文件 | 用途 |
|---|---|
| `MedCore.app` | 签名后的应用 |
| `MedCore-<版本>-<构建>.zip` | 分发包 |
| `MedCore-<版本>-<构建>.json` | 发布清单（含摘要/体积/时间/签名身份） |

## 3. 公证与装订

```sh
MEDCORE_NOTARY_PROFILE=medcore sh scripts/release.sh 1.0.0 200
```

脚本会提交公证、`stapler staple`、`spctl` 验证，并在装订后**重新打包**、更新清单里的摘要与 `notarized: true`。

未公证的构建 `spctl` 会判为 `Unnotarized Developer ID`：本机双击可开（没有 quarantine 标记），
但**用户从网上下载会被 Gatekeeper 拦截**，所以对外分发必须走这一步。

## 3.5 生成下载页

```sh
sh scripts/build-download-site.sh 1.0.0 200 /private/tmp/MedCoreRelease/MedCore-1.0.0-200.zip
```

会做四件事：读安装包真实架构（`lipo`，不是靠文件名猜）、渲染
`Server/deploy/public-mac/index.html`、把下载路径加入 Caddy 白名单
`downloads.caddy`、更新 `website/releases.json` 版本历史。
arm64 专用包会在页面显式提示 Intel 用户继续用旧版。

**安装包不再提交进 git**（只留在构建机的 `Server/deploy/public-mac/downloads/`）。
部署前先校验页面引用的包都在且摘要一致：

```sh
sh scripts/check-site-artifacts.sh   # 缺文件或摘要不符会以非 0 退出
```

然后把 `Server/deploy/public-mac/`（含 downloads/）同步到服务器 `/srv/medcore-public`。

## 4. 发布前自检

```sh
sh scripts/verify-all.sh --full     # 构建 + macOS 自检 + 服务端 + 端到端同步 + 站点产物 + iOS
sh scripts/verify-all.sh            # 同上但跳过 iOS（约 1 分钟）
```

单跑某一项仍可用：`MedCoreChecks --offline-regression`、`Server` 下的 unittest、
`scripts/e2e-sync.sh`、`scripts/check-site-artifacts.sh`、`scripts/check-deploy-bundle.sh`。

排障时可无界面导出诊断报告：

```sh
MedCore --export-diagnostics /tmp/diag.json
```

报告只含版本、系统、计数与固定事件名（无题目/笔记/账号/令牌/路径）。

## 5. 更新清单（D3）

客户端只检查、不自动安装：拉到清单 → 验 Ed25519 签名 → 比较版本 → 提示用户去下载页。

发布时需额外生成与清单同内容、带签名的 `manifest.json` + `manifest.sig`，
并用**编译期信任的同一把公钥**校验。签名对象是清单原始字节（先验签再解析）。

> 当前 `release.sh` 只产出未签名清单；签名步骤在拿到 Ed25519 私钥后补入，
> 未签名清单客户端会直接拒绝（`missingTrustAnchor`/`invalidSignature`）。

## 6. 分发前检查表

- [ ] `codesign --verify --strict --deep` 通过
- [ ] `codesign -dv` 显示 `flags=0x10000(runtime)` 且 `TeamIdentifier=3P3Y8A46T6`
- [ ] `spctl -a -vvv -t exec MedCore.app` 显示 `accepted / Notarized Developer ID`
- [ ] `unzip -t` 无错误
- [ ] 清单里的 `sha256` 与 zip 实际摘要一致
- [ ] 隐私说明与内容授权文案随版本更新
