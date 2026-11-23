# 1.0 就绪报告

验收时间：2026-11-23 · 分支 `upgrade/1.0` · 基线提交 159 个

结论先行：**工程侧可以发版**。阻塞项全部是外部输入（服务器、公证凭据、DNS 记录、真机），
没有剩余的可独立完成的工程缺口。

## 一、已验证通过（可复现）

| 检查 | 命令 | 结果 |
|---|---|---|
| macOS 自检套件 | `MedCoreChecks --offline-regression` | **55 组全绿**，退出码 0 |
| 服务端测试 | `cd Server && python -m unittest discover -p "test_*.py"` | **83 个全过**（9.4s） |
| 端到端同步 | `sh scripts/e2e-sync.sh` | PASS：登录→设备登记→推送→跨设备拉取→并发写不静默覆盖→无效令牌被拒 |
| iOS 编译 + UI 测试 | `xcodebuild test -scheme MedCoreMobile -destination 'platform=iOS Simulator,name=iPhone 18 Pro'` | BUILD SUCCEEDED，`testSignedOutLoginMethods` 13.9s 通过 |
| 发布流水线 | `sh scripts/release.sh 1.0.0 200` | 产出 `MedCore-1.0.0-200.zip`（24,249,584 B，sha256 `1e2c6f3e…3257`），Developer ID + `flags=0x10000(runtime)` |
| 组卷性能 | `MedCoreChecks --paper-bench-only` | 10 万题组 50 题 **0.006s**（原 0.88s） |
| 检索性能 | `MedCoreChecks --search-bench-only` | 2 万题罕见词 冷 76ms / 热 38ms（原 230s / 2.9s） |
| 邮件双通道 | `Server/test_email_platform.py`、`test_email_integration.py` | 21 个测试：故障切换、切换不重生成验证码、429/401 分类、审计脱敏 |
| 章节包增量 | `MedCoreChecks --chapter-sync-only` | 目录比对 install/upgrade/current、验签安装、包身份不匹配与篡改均被拒 |

## 二、性能基线（实测）

| 指标 | 数值 | 目标 |
|---|---|---|
| 空载 CPU | 0.0%（连续 2 分钟采样） | < 2% ✅ |
| 常驻内存 | 315 MB | < 350 MB ✅ |
| 翻译缓存 | 256 分桶，单目录 ≤ 360 项 | 单目录 < 1000 ✅ |
| 组卷抽样（10 万题） | 0.006 s | — |
| 检索（2 万题，罕见词） | 38 ms（热） | — |
| FTS 索引（百万行） | 建索引 2.79 s，检索 p95 0.55 ms | — |

## 三、待外部输入（阻塞发版，非工程缺口）

| 事项 | 需要谁 | 说明 |
|---|---|---|
| **公证（D2c）** | 你 | `xcrun notarytool store-credentials medcore --apple-id … --team-id 3P3Y8A46T6 --password <App 专用密码>`；之后 `MEDCORE_NOTARY_PROFILE=medcore sh scripts/release.sh 1.0.0 200` 会自动公证+装订 |
| **服务器部署（C4）** | 你 | 需 `SSH 目标`、`ACME 邮箱`；两家邮件服务商的 DNS 记录与密钥放服务器 secret |
| **DNS 记录** | 你 | `getmedcore.com` 目前无 MX/SPF/DKIM/DMARC；两家服务商各自生成记录后加入阿里云 DNS |
| **Apple 登录服务端密钥** | 你 | `APPLE_CLIENT_ID / TEAM_ID / KEY_ID / PRIVATE_KEY_FILE` |
| **真机验证（E5）** | 你 | 需开发者证书与设备 |
| **内容交付（F4）** | 内容团队 | 医学审校与授权，工程侧只提供工具与留痕 |

## 四、已知限制（不是缺陷，是明确取舍）

1. **语义检索的召回面**：默认检索只做字面召回（FTS/`instr`），语义向量只用于**候选集重排**。
   "字面不命中但语义相近"的题不会进入结果集——这是 C 方案（候选集求值）的既定代价。
   要恢复语义召回需在向量之上叠加 ANN。
2. **私有题库未用 FTS**：私人库体量小，继续走 `instr`；公开包才建 trigram 索引。
3. **高频词检索下限**：排序 CTE 仍会扫过命中集，进一步优化需换 bm25 排序。
4. **章节包增量粒度是章**：不做字节级 diff；服务端目录发布流程尚未实现。
5. **更新检查**：未配置 `update.publicKey` 时仍走未签名的 `latest.json`（保持既有发布流程）；
   配置后要求 `latest.json` + `.sig` 验签。
6. **诊断报告**不含用户内容（有测试锁定），因此排障时看不到具体题目——这是隐私取舍。
7. **iOS 与 macOS 均为 11 种界面语言**（`ar de en es fr ja ko pt ru zh-Hans zh-Hant`）。
   iOS 跟随系统首选语言；iOS 专属界面文案提供中/英，繁体按字形转换。
8. **iOS 应用图标沿用 macOS 图标的造型**（已拍平为不透明方图）；如需专门的 iOS 图标设计需另做。

## 四点五、干净安装验证（2026-11-23 已实测）

把发布 zip 解压到全新目录并按真实下载形态验证：

| 检查 | 结果 |
|---|---|
| `ditto -x -k` 解压 | 成功，61 MB |
| 版本 | 1.0.0 (200) |
| `codesign --verify --deep --strict` | ✅ 通过 |
| 签名身份 | Developer ID Application: Zihao Dang (3P3Y8A46T6)，`flags=0x10000(runtime)` |
| 本地构建的 quarantine | 无（直接运行不受阻） |
| **打上隔离属性（模拟下载）** | `spctl` 判为 **rejected / Unnotarized Developer ID** |

结论：**未公证的包一旦从网络下载就会被 Gatekeeper 拦截**——这不是代码问题，
而是没有完成 D2c 公证。公证凭据到位后，同样的 zip 会被判定为
`accepted / Notarized Developer ID`。

## 五、发版前人工检查表

- [ ] 在干净机器上安装 zip，确认首次启动无 Gatekeeper 拦截（公证后）
- [ ] 用真实邮箱完成一次验证码登录（需已部署服务端）
- [ ] 双设备同步一次私人题目并确认冲突提示
- [ ] iPad 上进入题库页确认分栏（需已登录账号）
- [ ] 导出一次 PDF 与一份诊断报告，确认可读
- [ ] `spctl -a -vvv -t exec MedCore.app` 为 `accepted / Notarized Developer ID`

## 五点五、线上部署（2026-11-23）

| 检查 | 结果 |
|---|---|
| `https://api.getmedcore.com/healthz` | 200 `{"status":"ok"}` |
| 未鉴权同步请求 | 401 |
| `https://getmedcore.com/` | 200，页面已是 1.0.0（构建 200） |
| 安装包下载 | 24,249,584 字节，SHA-256 与页面一致 |
| 解压后签名 | `codesign --verify` 通过，版本 1.0.0 |
| 数据卷 | 保留，账号表与备份正常 |
| 每日备份 | 已装 cron（03:20），手动执行一次成功 |
| 中国大陆可达性 | iPhone 5G 直连下载页正常（非 IP 级封锁） |
| 邮件投递 | ✅ 阿里云通道真实投递成功，通道登记为已验证 |
| 邮箱验证码登录 | ✅ 返回 200 并创建账号（`jueshiqinyin@qq.com`） |
| 公证 | **Accepted**（提交 080dc56a），装订并验证通过 |
| 公证产物复检 | 带 `com.apple.quarantine` 模拟下载 → `accepted / Notarized Developer ID` |
| 线上安装包 | 24,272,926 字节，SHA-256 与页面/清单一致 |

运维细节见 `docs/Server-Deployment-Log.md`。

## 六、复验记录（2026-11-23，产物与脚本调整后）

把安装包移出 git、新增站点校验与仓库清理脚本之后再跑一遍，确认没有漂移：

| 检查 | 结果 |
|---|---|
| macOS 自检 | 55 组全绿 |
| 服务端测试 | 83 个全过（8.8s） |
| 端到端同步 | PASS |
| iOS UI 测试 | 10.7s 通过 |
| 站点产物校验 | 2/2 OK（含 sha256 比对） |
| 部署包自检 | 导入 / Dockerfile 覆盖 / preflight / gunicorn 冒烟全过 |
| 诊断导出 | 565 字节，不含路径/令牌/URL |
| 无障碍标签 | 所有纯图标按钮均有 VoiceOver 标签 |
| 验证快照 dry-run | 6 个目录 / 约 23 MB（未删除） |
| iOS 深色模式 | 模拟器切换 dark 后截图确认：卡片、文字、强调色对比正常 |

本地一键验收：`sh scripts/verify-all.sh --full`（九步）。
运维流程见 `docs/Ops-Runbook.md`（发版、部署、回滚、排障、应急）；
用户文档见 `docs/User-Guide.md`；一键验收 `sh scripts/verify-all.sh --full`。
