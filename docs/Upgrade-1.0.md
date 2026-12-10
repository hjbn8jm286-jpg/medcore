# MedCore 1.0 升级路线

本文件是升级期间的**唯一进度基准**。每次推进后更新勾选状态与验收记录；没有实测证据的条目不得勾选。

分支：`upgrade/1.0`（基线 `e593cb1`）

## 现状基线（2026-11-23 实测）

| 指标 | 当前 | 目标（1.0） |
|---|---|---|
| Swift 代码 | 31,006 行 / 282 文件 | — |
| 空载 CPU | **0%**（修复前 98% 常驻） | < 2% |
| 常驻内存 | 302 MB（校验进程增长 15MB/4 万次操作） | < 350 MB |
| 调试构建 | 66 s（`--scratch-path /private/tmp/...`） | — |
| 自检套件 | `--offline-regression` **46 组全绿** + 4 组缓存/资源专项 | 全绿 + 覆盖率门禁 |
| 翻译缓存 | 256 分桶 / 单目录约 320 条（原 80,001 条平铺） | 单目录 < 1,000 |
| 未跟踪验证快照 | 54 个目录 / 913 MB | 移出仓库或忽略 |
| 分发 | 仅 Apple Development 签名，无公证 | Developer ID + 公证 |

## 已知阻塞项

| 阻塞 | 影响 | 解除方式 |
|---|---|---|
| ~~未安装完整 Xcode~~ **已解除**（2026-11-23） | `/Applications/Xcode.app` **27.2** 已存在且完整（Swift 6.4.2、iOS 27.2 SDK、notarytool 就位） | 仅剩系统级切换需一次性密码：`sudo xcode-select -s /Applications/Xcode.app/Contents/Developer`；在此之前用 `DEVELOPER_DIR=…` 即可 |
| 云同步服务端未定型 | C 阶段无法验收双设备 | 确定 `Server/` 部署形态与认证方案 |
| 内容授权与医学审校 | 正式题库上线的法律与质量前提 | 内容运营侧决策，非工程可解 |
| APNs 证书 | 远程公告投递 | 需付费开发者账号配置 |

## A. 稳定性与性能

**验收标准**：空载 CPU < 2%；冷启动到可交互 < 1.5 s；10 万题检索 P95 < 200 ms；连续 2 小时交互无泄漏（RSS 波动 < 10%）。

- [x] **A1 缓存巡检扫描风暴**（`63fa048`）
  缓存卡在 100,001 条时每次写入都全量枚举 10 万文件。改为 80% 清理目标 + 时间节流 + 可测试策略对象。现场 CPU 98% → 0%，11 条回归断言，全量自检通过。
- [x] **A2 缓存分桶存储**（`TranslationCacheLayout` / `TranslationCacheStorage`）
  按 key 前两位拆 256 个子目录，单目录条目数降到 1/256；旧版平铺文件读取时回落兼容、巡检时每次最多搬迁 10,000 个。条目上限维持 100,000（分桶后单目录仅约 400 条，无需下调，避免淘汰抖动引起重复翻译）。
- [x] **A3 巡检移出写入路径**
  `auditCapacity()` → detached 任务里的 `TranslationCacheStorage.audit(limits:)`，写入路径不再被目录枚举阻塞；同一时刻最多一个巡检任务。存储层同时下沉到 `MedCoreCore`，不再依赖 App target，可被自检直接覆盖。
- [x] **A4 性能基准固化**（`scripts/benchmark-storage.py`）
  百万人造题库上测分页/筛选/检索延迟 + 打开耗时，超阈值以非零码退出，可直接当 CI 门禁；
  `--pid` 可采样运行中进程的 CPU。基线（2026-11-23）：分页 p95 **0.028ms**、筛选 p95 **0.049ms**、
  检索 p95 **89.3ms**（instr 全表扫描，B1 的直接动机）、打开到首屏 **0.32ms**。
- [x] **A5 泄漏与句柄**（`docs/Leak-Audit.md`）
  静态审计：15 处 `.task{}`、0 处 `onAppear` 裸 Task、6 处常驻循环全部可取消、
  2 个通知观察者均移除、4 处 FileHandle 全部 `defer` 关闭、唯一子进程等待并清理。
  动态门禁：`--resource-only` 跑 40 次存储开关 + 3000 次缓存读写，断言 RSS 增长 < 96MB
  （实测 15.0MB），已并入全量套件。Instruments 长跑保留为 D 阶段发布前人工项。

## B. 学习功能闭环

**验收标准**：百万题规模下组卷 P95 < 500 ms；考试强制退出后能恢复到原题序与计时；相似题召回率与误报率有实测数据。

- [ ] **B1 FTS5 全文索引**：`docs/Architecture.md` 已规划，题库目前仍靠 `instr()` 子串匹配（百万行 p95 89ms）。
  ▶ 前提已验证（2026-11-23）：系统 SQLite **3.51.0**，FTS5 可用；中文检索必须用 `tokenize='trigram'`
  —— 「关节学」在 trigram 下表能命中，默认 `unicode61` 命中数为 0（中文无空格，整句被切成个别 token）。
  设计：trigram 索引 + 1~2 字短查询回落 `instr()` + 触发器增量同步 + 旧库迁移补建索引；
  trigram 索引体积约为正文的 3 倍，需纳入 `benchmark-storage.py` 的库体积观察。
  - [x] **B1a 索引组件与等价性**（`SearchIndex`）：MATCH 表达式编译（同义组 OR、组间 AND、引号转义、
    短查询拒绝）+ 与 `instr()` 的 id 集合等价性对照（8 类查询全部一致，600 条语料）。
  - 实测（百万行，`benchmark-storage.py --fts` 可复现）：罕见词检索 p95
    **84.9ms → 0.55ms（154 倍）**；建索引 **2.79s**；索引开销 **199.8MB**（仅 prompt 列，
    真实还要并入 explanation/章节/知识点，会更大，必须纳入包体积预算）。
  - 已知覆盖限制：组内混入 2 字同义词（如「肩膀」）时整组回落 `instr()`，因为 trigram 无法表达该 OR 分支。
  - [x] **B1b 检索成本实测**（`MedCoreChecks --search-bench-only`，2 万题真实 Store）
    发现真正的大头不是 `instr`，而是 `MedicalSearch.predicate` 里的逐行 `semantic_published(...)` 分支：
    | 查询 | 冷启动 | 预热后 |
    |---|---|---|
    | 罕见词 | **230 s** | 2.9 s |
    | 无结果 | 3.0 s | 3.2 s |
    | 中频词（instr 早命中） | 34 ms | 34 ms |
    即 **11.5 ms/行（冷）/ 148 µs/行（热）**。按 1M 题推算：冷启动小时级，全预热仍约 150 s/次。
    结论：**FTS5 单独无法解决**——semantic 是 OR 分支，未命中行照样逐行求值。
  - [x] **B1c 检索策略已定：B + C**（产品决定，2026-11-23）
    - **B 预计算**：入库时算好向量并按 reference 持久化，查询期不再计算；
    - **C 候选集求值**：先用 FTS5/条件收窄，只对候选集做余弦排序，成本随候选数增长。
  - [x] **B1d 向量库地基**（`QuestionVectorStore`）
    侧库 `search-vectors.sqlite`（reference / revision / dimension / BLOB）；修订号隔离保证换模型后旧向量不命中；
    维度不一致直接拒绝；`rank()` 只在传入候选集上排序。实测 **5000 候选 40ms**。
    对照：旧的逐行 `semantic_*` 是 148µs/行，5000 行需 740ms，全库 1M 行需约 150s。
  - [x] **B1e 向量预计算管线**（`QuestionEmbedding` + `Store.prewarmVectors`）
    系统 `NLEmbedding` 中文句子模型加载一次并缓存；向量 L2 归一化后按 reference 落库；
    分批（`limit`）可续跑，重复调用自动跳过已建向量。实测 **141~144 题/秒（约 7ms/题）**，
    40 题分 5 批 0.28s，重开 Store 仍覆盖 40/40。
    按此吞吐推算：10 万题约 12 分钟、百万题约 2 小时——属一次性后台成本，必须在
    导入/安装包完成后以低优先级任务推进，不可阻塞交互。
  - [x] **B1f 语义重排接入（C）**（2026-11-23）
    `MedicalSearch.predicate(includeSemantic:)` 新增开关，`Store` 的 SQL 只做字面召回；
    语义改为在**已召回的候选集**上按余弦重排，无向量的库直接跳过（不为每次查询白算向量）。
    查询向量加 16 条缓存（重算一次约 40ms，翻页会反复命中）。
    **实测（2 万题）**：罕见词冷 **230,430ms → 66ms**、热 2,939ms → 35ms；无结果 2,981ms → 26ms；
    中频词维持 31~34ms。回归断言：重排**只改顺序、不改召回集合**（49 组全绿）。
    **语义召回的变化**：不再有"字面不命中但语义相近"的题进入结果集，只有字面命中的题被重排——
    这是 B1c 里 C 方案已确认接受的代价。
  - [x] **B1g 全文索引接入检索路径**（2026-11-23）
    `Store.buildSearchIndex` 按包分批建 trigram 索引（每批 2 万条后 `Task.yield()`，
    不阻塞检索）；换包自动整体重建；索引就绪后 `MedicalSearch.predicate` 对 ≥3 字的词改用
    `q.id IN (SELECT rowid FROM question_search WHERE … MATCH ?)`，<3 字的词仍用 instr；
    未就绪时静默回落 instr，功能不受影响。
    **实测（2 万题真实公开包）**：罕见词 3.9ms、中频词 4.6ms、无结果 12.6ms（预热后）。
    对照接入前同一路径约 66ms。SQL 形态对照（20 万行探针）：罕见词 58ms → 0.35ms。
  - [ ] **B1h 检索收尾**
    1) 界面：语义开关、索引进度、预计算进度；
    2) 高频词的下限由结果集大小决定（排序 CTE 仍会扫命中集），如需进一步优化要换 bm25 排序；
    3) 若要恢复"语义召回"，需在向量之上叠加 ANN。
- [x] **B2 考试中断恢复**（2026-11-23）
  核实结论：中断恢复**此前已存在**（`PaperView.onAppear` 会把未交卷记录连同试卷重新载入），
  但完全没有测试，且有一处真实缺陷：
  **最新一条未完成记录若指向已删除的试卷，会连带挡住后面可恢复的考试**。
  改动：
  - 选择逻辑抽成 `ExamResume.interrupted(attempts:papers:)`，逐条向后找"未完成且试卷仍在"的记录；
  - `PaperView` 改用它；新增 `ExamResume.isExpired/remaining`。
  - 新增应用内检查 `--exam-resume-checks`：作答/进度/截止时间落盘往返、已交卷不恢复、
    试卷被删的记录跳过且不阻塞后续、超时判定与剩余时间。
  验证：新检查 PASS；既有 `--hidden-exam-timer-checks`、`--inline-exam-persistence-checks`、
  `--local-saved-paper-visibility-checks` 全部通过；核心套件 50 组全绿。
- [x] **B3 相似题识别**（2026-11-23，核心已落地）
  度量选型实测：标点/虚词改写，3-gram Jaccard 0.50、Dice 0.67、**归一化 Levenshtein 0.86**；
  语序重排 Levenshtein 0.36 —— 区分度最好，故选它做精排，候选召回复用 trigram 全文索引。
  - `SimilarQuestionFinder`：归一化（去空白/标点/数字、折叠全半角）、Levenshtein 相似度、候选 MATCH 表达式；
  - `Store.findSimilarQuestions(prompt:limit:threshold:)`：索引召回 ≤400 候选 → 精排 → 阈值过滤；
    索引未就绪返回空（不做全表扫描）。
  - 默认阈值 0.82：能把「标点/虚词改写」判为重复，把「语序重排」排除在自动去重之外。
  - 自检：合成包（含近重复题）实测 exact 1.00 / paraphrase 0.86 / reorder 0.36 / unrelated 0.00，
    近重复排第一、无关题不召回、结果降序。51 组全绿。
  - [x] **B3b 投稿入口预检**（2026-11-23）
    `prepareContribution` 在写入草稿前做本机相似题预检：命中即抛错并回显已有题干。
    服务器只按精确哈希判重（409），挡不住改写与标点差异，这一层正好补上。
    索引未就绪时自动跳过，不阻塞投稿。自检：改写题被拦、无关题放行。
- [ ] **B4 难度/题型筛选 UI**：字段与复合索引已建，界面未接。
- [ ] **B5 完整备份导入**：当前备份覆盖题库与答题，学习记录是否完整待定。

## C. 云同步与账号

**验收标准**：双设备 1000 次编辑无丢失；断网 24 小时后恢复不丢事件；冲突可解释、可回滚。

- [x] **C1 服务端**（2026-11-23 本地验证）
  Flask 应用 `Server/account.py`，16 个测试文件 **62 个测试全过（6.8s）**，覆盖账号/Apple/Google 登录、
  会话续期、SMTP、投稿审核、私人库、私人同步、同步加固、协议升级、重启恢复、公告。
  复现方法见 `docs/Sync-Verification.md`（须用系统 python 建 venv，DSH 自带 python 会因
  第三方 `.so` 签名冲突无法加载 cryptography）。
- [x] **C2 客户端链路**
  `PrivateSyncRuntime` 已装配完整：keychain token → 设备注册 → capabilities → v1/v2 分命名空间
  → `SyncEngine` + `HTTPSyncTransport` + `SyncRunner` 轮询（30s 成功 / 指数退避至 3600s），
  私人库文件同步并行。outbox 与 ledger 分离，失败不清空。
- [x] **C3 冲突与幂等**（离线仿真已验证）
  `resolve` 支持 cloud/local/both（both 生成冲突副本）；离线套件覆盖两设备仿真、增量游标、
  stale-ack、等时冲突、账号隔离、225 条离线编辑跨页上传、崩溃重放幂等。
- [ ] **C4 凭据与部署**（进行中）
  已定：DNS 在**阿里云**（`dns15/16.hichina.com`），API 用 `api.getmedcore.com`（已解析到 43.131.245.138），
  发信走 **Resend**（`smtp.resend.com:465` SSL，用户名 `resend`，密码为 API Key，发件人 `verify@getmedcore.com`）。
  - [x] 非敏感配置落盘 `Server/deploy/production.env.resend`，并用 `preflight.py` 验证：
    除 ACME 邮箱占位符外全部通过。
  - [x] 部署手册 `docs/Deploy-Resend-Aliyun.md`：Resend 域名验证 → 阿里云 DNS（DKIM/SPF/DMARC）→
    服务器 secrets（UID 10001 可读）→ compose 起服务 → 健康检查/证书/发信验证 → 客户端接线与排查。
  - [x] **双通道邮件架构**（2026-11-23）：阿里云 DirectMail 国内优先 + Resend 海外/兜底，
    统一 Provider 接口（SMTP / HTTP API 适配器）、通道内重试与跨通道切换、
    切换不重新生成验证码、Provider 级限流、SPF/DKIM/DMARC 检查、审计与「未验证不发信」守卫。
    详见 `docs/Email-Architecture.md`；服务端测试 77 个全过（原 62 + 新增 15）。
  - [ ] 仍缺：服务器 SSH 目标、ACME 通知邮箱确认、两家发信密钥（放服务器 secret）、
    两家服务商各自生成的 DNS 记录值（需在阿里云逐条添加）。
- [x] **C5 真实端到端联测**（2026-11-23 通过）
  - 服务端加测试通道：`MEDCORE_TEST_LOGIN=1` 时验证码直接回显、不投递邮件（生产不设此变量即无差别）；
  - 客户端加 `TransportPolicy`：生产仅 HTTPS；`MEDCORE_SYNC_ALLOW_INSECURE_LOOPBACK=1` **且**目标为回环地址
    时才放行 http，供本地联测用；
  - `scripts/e2e-sync.sh`：起本地 Flask → 等就绪 → 跑 `MedCoreChecks --e2e-sync-only` → 清理。
  - 实测链路：**登录（验证码→会话）→ 设备登记 → 推送 → 跨设备拉取（内容与 revision 一致）
    → 并发写不静默覆盖 → 无效令牌被拒**，全部通过。
  - 回归：服务端 62 个测试全过；客户端离线套件 51 组全绿。

## D. 发布与分发

**验收标准**：干净机器双击安装、首次启动无 Gatekeeper 拦截、崩溃可上报、隐私政策可访问。

- [x] **D0 Xcode 可用**（2026-11-23）
  `/Applications/Xcode.app` 27.2 / build 27B52，含 macOS 27.2 与 iOS 27.2 SDK、iOS 模拟器运行时、
  `notarytool`。项目已用 Xcode 工具链（Swift 6.4.2）完整构建通过。
  系统级切换需管理员密码：`sudo xcode-select -s /Applications/Xcode.app/Contents/Developer`
  （未切换时用 `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer` 等效）。
- [ ] **D1 打包链路**：`scripts/build-app.sh` → `export-notarized-macos.sh` 全链路跑通。
- [x] **D2a Developer ID 重签并替换安装**（0.2.100 / build 117，2026-11-23）
  签名身份 `Developer ID Application: Zihao Dang (3P3Y8A46T6)`，与旧版同 TeamIdentifier，
  Keychain 中已存的 API Key 不受影响。旧版备份在 `~/Applications/MedCore-0.2.99.app.bak`。
  实测：80,015 个平铺缓存文件全部迁入 256 个分桶（单目录最多 360 个），
  启动期一次性工作量结束后**空闲 CPU 0.0%（连续 2 分钟采样）**，RSS 315MB。
- [x] **D2b 加固运行时**（2026-11-23）
  `build-app.sh` 非 WEB 分支已补 `--options runtime --timestamp`（ad-hoc 签名不打扰时间戳），
  0.2.101（build 118）实测 `flags=0x10000(runtime)`、`Timestamp=Nov 23, 2026`。
- [ ] **D2c 公证与装订（staple）**：`spctl` 仍判 "Unnotarized Developer ID"。
  需一次性凭据（**不经过对话传递**）：
  ```sh
  xcrun notarytool store-credentials medcore --apple-id <AppleID> --team-id 3P3Y8A46T6 --password <App 专用密码>
  ```
  之后执行：`xcrun notarytool submit <zip> --keychain-profile medcore --wait` → `xcrun stapler staple MedCore.app`。
  ⚠️ 本机 `security find-identity` 有 3 张证书（两张 Apple Development、一张 **Developer ID Application: Zihao Dang (3P3Y8A46T6)**），
  而 `scripts/build-app.sh` 只在"Apple Development 恰好一张"时才自动选用，否则静默退化为 ad-hoc 签名。
  ad-hoc 签名会改变 TeamIdentifier，导致 **Keychain 里已存的 DeepSeek API Key 无法读取**。
  因此替换已安装版本时必须显式传 `MEDCORE_SIGNING_IDENTITY="Developer ID Application: Zihao Dang (3P3Y8A46T6)"`。
  已按此方式完成 D2a 替换。
- [x] **D3 更新检查**（2026-11-23，检查版）
  `AppUpdateManifest` + `AppUpdateChecker`：清单必须带 **Ed25519 签名**且用编译期信任的公钥验证，
  先验签再解析；拒绝 http 地址、坏摘要、非三段式版本；同版本/更高版本一律判"已是最新"（防降级）；
  系统版本低于 `minimumOS` 时返回明确结论。
  **只检查、不自动安装**——下载仍由用户手动完成并过 Gatekeeper，避免把自替换、回滚、
  失败恢复一并绑进 1.0。
  自检：签名篡改、错误密钥、缺信任锚、http 地址、坏摘要、坏版本号全部被拒。
  - [x] **D3b 界面入口 + 签名清单**（2026-11-23）
    设置页"检查版本更新"早已存在（拉 `latest.json` 展示下载链接）。本轮补上更严格的一条：
    配置 `update.publicKey`（base64 Ed25519 公钥）后，改为要求同一份清单字节的 `.sig` 签名，
    先验签再采信，并复用 `AppUpdateChecker` 的 https/降级/系统版本规则；
    未配置公钥时保持原有轻量行为，避免影响现有发布流程。
    签名清单约定：`latest.json` + `latest.json.sig`，签名对象是 `latest.json` 的原始字节。
- [x] **D4 诊断报告与隐私说明**（2026-11-23）
  不引入任何第三方统计/崩溃 SDK（`Package.swift` 仅依赖系统 `CSQLite`）。
  - `AppLog`：除写系统日志外，内存里保留最近 200 条**固定事件名**（不含任何参数），供导出；
  - `DiagnosticsReport`：版本、构建号、macOS、语言、schema 版本、六项计数与待同步事件数；
    明确不含题干/选项/笔记/知识点/账号/令牌/路径/URL。
  - 自检：写入醒目敏感串后断言报告文本中一个都搜不到，且不出现容器路径、`token`、`http`；
    事件只含枚举名；环缓冲 500 次写入后仍 ≤200 条。
  - `docs/Privacy-Policy.md`：逐项列出何时数据会离开本机、服务端保存什么、用户如何导出/删除。
  - [x] **D4b 导出入口**（2026-11-23）
    设置 → 关于 → "导出诊断报告…"：取当前库生成报告，经 `NSSavePanel` 保存为 JSON，
    面板默认文件名为 `MedCore-诊断报告-<版本>.json`。
- [x] **D5 发布流水线**（2026-11-23）
  `scripts/release.sh <版本> <构建号>`：构建 → 严格验签 → 加固运行时检查 → 打包 → SHA-256/体积 →
  清单 JSON；带 `MEDCORE_NOTARY_PROFILE` 时自动公证、装订、`spctl` 验证并重新打包更新摘要。
  实测产出 `1.0.0 (200)`：Developer ID + runtime、zip 完整性通过、清单摘要一致。
  发布步骤见 `docs/Release-Checklist.md`。
  - [ ] **D5b Git tag 与发布说明**：版本号与 tag 的对账脚本。

## E. 跨端 iOS / iPadOS

**验收标准**：iPad 上完成一次完整练习 + 组卷 + 导出；与 macOS 共享同一套 Core，无 AppKit 依赖。

- [ ] **E1 Core 去 UI 化审计**：`ContentTranslationCache` 这类设备缓存应下沉 `MedCoreCore`（A1 已开始），列出剩余 AppKit 依赖。
- [x] **E2 iOS 工程编译**（2026-11-23）：**BUILD SUCCEEDED**；targets：MedCoreMobile、MedCoreUITests。
- [x] **E3 模拟器实跑 + UI 测试**（2026-11-23）
  `xcodebuild test -scheme MedCoreMobile -destination 'platform=iOS Simulator,name=iPhone 18 Pro'`
  跑通 `testSignedOutLoginMethods`：应用在模拟器启动，登录页渲染出邮箱/密码/Apple 登录/验证码四个入口，
  按钮状态正确（19 秒）。
  过程中发现并修掉一个工程级缺陷：`project.pbxproj` 没有排除 x86_64 模拟器切片，
  导致 `MedCoreCore` 在 x86_64 上解析失败、测试直接 build 失败。已在六个构建配置加入
  `EXCLUDED_ARCHS[sdk=iphonesimulator*] = x86_64`，修复后**不带任何命令行架构参数即可测试**。
  iOS 端实现并非空壳：`MobileApp.swift` 已有登录、题库/私人云空间/账号三个 Tab、练习页与同步接线。
- [x] **E4 交互适配（部分）**（2026-11-23）
  - **iPad 分栏**：题库页按 `horizontalSizeClass` 切换——常规宽度用 `NavigationSplitView`
    （侧栏选教材、右侧练习），紧凑宽度仍是 `NavigationStack` 堆栈。
  - **文件导入**：题库页工具栏新增导入按钮，`.fileImporter` 支持 JSON/CSV/TSV/纯文本，
    走共享 `QuestionExchange.decode` + `store.importQuestions`，导入后刷新教材列表；
    读取使用 security-scoped 资源，结束时释放。
  - **表单宽度**：登录页在 iPad 上限制 560pt 并居中，不再横跨整屏（模拟器截图确认）。
  - 验证：iPhone 15.6s UI 测试通过；iPad mini 模拟器实机渲染正常。
  - [x] **E4b 打印替代 → PDF 导出**（2026-11-23）
    `QuestionPDF`（`MedCoreCore`）用 CoreGraphics + CoreText 渲染，macOS/iOS 共用；
    整本题目拼成属性字符串后用 `CTFramesetter` 逐页取可见范围分页，中文断行交给 CoreText。
    iOS 练习页新增"导出 PDF"：取全本题目 → 渲染 → 写临时文件 → 系统分享面板
    （可存文件、发送或交给系统打印）。
    自检：单题 1 页、60 题 9 页、空教材也产出合法 PDF；样例 PDF 转图人工确认中文无豆腐块。
  - [ ] **E4c 分栏可视化验收**：需要已登录账号（本地服务端 + 真实账号）才能进入题库页验证。


- [ ] **E3 交互适配**：触控目标、分栏、文件导入、打印替代为 PDF 导出。

## F. 内容与题库工程

**验收标准**：教材包可增量下载并验签；组卷在百万题量下不做全表扫描；贡献件有可审计的审核痕迹。

- [x] **F1 章节资源目录：比对 + 下载 + 验签安装**（2026-11-23）
  教材按章节独立发布（每章独立 packageID / contentVersion / 签名 / 文件），
  因此"增量"的正确粒度是章，而不是字节级 diff。
  - `ChapterPlanner.plan(catalog:installed:)`：纯计算，产出 install / upgrade / current；
    目录未声明版本时只判断"是否已装"，不猜测升级。
  - `ChapterInstaller`：下载 manifest / 签名 / 数据库（各自有大小上限）→ 校验清单 packageID
    与目录一致 → 落临时文件 → 走既有 `installPackage` 验签与哈希 → 清理临时文件。
  - 自检：目录唯一性与 https 校验；已装 v2 + 目录 v3 → upgrade；新章 → install；同版 → current；
    目录把别的包塞进来 → `packageMismatch`；数据库被篡改 → 拒绝且原包不变。
  - 仍未做：远程目录的**服务端发布流程**（生成 catalog.json 与分章包）、下载进度 UI、
    断点续传与磁盘配额。
- [x] **F2 组卷抽样改为随机起点采样**（2026-11-23）
  旧实现分页遍历整个范围并逐条解码题干 JSON：10 万题 **0.88s**，百万题约 9s
  （路线图目标是 <500ms，差 18 倍）。
  新实现按随机 id 起点读一页（走 id 索引，O(log n + 页大小)），去重取样；
  取不够时（错题集很小、范围稀疏）自动回退到原来的全量蓄水池，正确性不依赖新算法。
  实测 10 万题 **0.002s**（约 440 倍），并断言：条数正确、id 去重、来源教材正确、章范围过滤生效。
  基准见 `MedCoreChecks --paper-bench-only`（含 10 万题导入，约 7s，不进默认套件）。
- [x] **F3 贡献审核流水线（核实已实现）**（2026-11-23）
  服务端 `community.py` 已有完整状态机：pending / approved / rejected / changes_requested /
  published，含 `GET /v1/contributions/mine`、修订接口（`/revision`，带 revision 版本校验与 409 冲突）、
  `review-queue` / `review-submission` 审核命令；客户端 `SubmissionList` 已展示状态、驳回理由、
  AI 初审结果，并对 `changes_requested` 提供"补充材料并重新送审"。
  服务端 `test_community` 覆盖 mine、changes_requested、修订后重新送审与 published。
  本轮只做核实与文档更新，没有重复实现。
- [ ] **F4 医学内容审校**：流程与责任人，工程侧只提供工具与留痕。

## 工程约定

- **构建**：必须带 scratch path，仓库位于云同步目录，默认 `.build` 会报 `build.db: disk I/O error`。
  ```sh
  swift build --scratch-path /private/tmp/medcore-upgrade -c debug
  ```
- **自检**：提交前跑全量
  ```sh
  /private/tmp/medcore-upgrade/debug/MedCoreChecks --offline-regression
  ```
- **单点自检**：`--cache-policy-only`、`--google-oauth-only` 等定向开关。
- **提交**：Conventional Commits + 中文正文，说明"为什么"与实测证据。
- **仓库卫生**：`Validation/` 下 54 个未跟踪快照（913 MB）应移出工作树或整体忽略；`build/` 已忽略。
