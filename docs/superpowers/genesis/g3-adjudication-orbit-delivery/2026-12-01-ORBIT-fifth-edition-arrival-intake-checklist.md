# 第五版到货核验清单（Orbit · 隔离根）

日期：2026-12-01  
ISBN：**9787513269056**（郑洪新、杨柱，《中医基础理论》第五版）  
安装根（目标）：**仅隔离** `docs/superpowers/genesis/g3-fifth-staging/` → 经门禁迁入正式教材根；**禁止**直写 LIVE / 个人 Containers 每日路径。

参考：`2026-12-01-G3-fifth-edition-intake.md` · `2026-12-01-G3-fifth-edition-partial-staging.md` · `HANDOFF.md` · `staging-manifest.json`

---

## A. 到货接收（ Founder / 用户交付）

| # | 检查项 | 通过标准 | 现况（2026-12-01） |
|---:|---|---|---|
| A1 | 交付物类型 | 可核验全文：`clean-reading` 和/或 `illustrated`（用户授权的学习用语料）；**非**习题集答案扫描 | 部分：Desktop docx + 三节文字稿；**非全文** |
| A2 | 元数据 | ISBN、版次、主编姓名与 intake 一致 | 与 `staging-manifest.json` 一致 |
| A3 | 完整性声明 | 用户书面说明覆盖章节范围（至少绪论–全文章节，非仅导语） | **待补**：当前仅绪论–第三章导语级 partial |
| A4 | 指纹 | 合订/净读 SHA256 可计算并记入 manifest；**禁止编造** `registeredTextDigest` | partial SHA 已记；`registeredTextDigestSHA256=null` |
| A5 | 拒收项 | `inbox/IMG_9056.png` 类习题集 pp.292–293 答案页 **不得**进 `print-page-map` 或正文 | 已拒收（见 `inbox/README.txt`） |

---

## B. 章节与正文范围

| # | 检查项 | 通过标准 | 现况 |
|---:|---|---|---|
| B1 | 章节覆盖 | 第五版全书章节在净读中可分段索引（非仅 41 暂存页） | FAIL：41 暂存页 · 非印刷页 |
| B2 | 与 partial 边界 | 新全文须**超集**现 `sections/`（绪论、第一章、第二章、第三章导语） | 到货后比对 section SHA |
| B3 | 覆盖探测 | 跑 `--g3-fifth-edition-coverage-probe-check`；记录字面命中数，**不把命中数当 exact** | 基准 **126/2749**（partial） |
| B4 | sidecar 角色 | `中医基础理论第五版_图文合订稿.docx` 为 sidecar；canonical 以净读为准 | 已标注 `role=user_handoff_partial` |

---

## C. 印刷页与定位（到货后必填）

| # | 检查项 | 通过标准 | 现况 |
|---:|---|---|---|
| C1 | `print-page-map.json` | 候选定位条目的第五版**印刷页**人工确认；`filledCount>0` 且与 manifest `printPagesConfirmed=true` 一致 | **filledCount=0** |
| C2 | 暂存页 vs 印刷页 | `…STAGING-PAGED.txt` 页码**不能**直接当印刷页 | 已文档化 |
| C3 | locator 草稿 | `locator-draft-packet*.json` 可保留草稿；**未**填印刷页前禁止入生产证据表 | 65 条草稿；未入证据表 |
| C4 | enriched 交叉提示 | 六版交叉页提示仅为提示，**不是**第五版页码确认 | 59 唯一 / 6 歧义 |

---

## D. 隔离安装与门禁（全文到货后顺序）

1. 写入隔离目录（同 `g3-fifth-staging/` 或 intake 指定的 registrar dry-run 路径）。
2. `staging-manifest.json`：`isFullInstall=true` 仅当 A1–A3 全部满足；否则保持 `false` + `blocksExactCoverage=true`。
3. 跑门禁（证据以工程日志为准）：
   - `--g3-fifth-edition-partial-staging-check`（partial）或全文 intake 对应 check
   - `--g3-fifth-edition-intake-check`（须 `no-invented-digest` · 残差 52 仍登记）
4. **不**解除 `edition_not_installed→exact`，直至 Founder/Cursor 裁定 digest 登记与 exact 策略。
5. **不**触碰：六版 `9787524703235`、解剖 `9787524700302`、LIVE 题库 holds、既有 TextbookLinks（除非批准后 Forge 执行）。

---

## E. 与残差 52 / 四条提案

| # | 检查项 | 说明 |
|---:|---|---|
| E1 | 52 hold | 全文到货**不自动**撤 hold；`autoLiftExact=false` 维持 |
| E2 | 四条解析提案 | 六版路径审裁见 `../g3-adjudication/2026-12-01-ORBIT-proposal-adjudication.md`；第五版批次钉链另开 |
| E3 | 解剖 13 条 | 优先扩净读或等第五版+解剖排他句；禁止 `invent_anatomy_anchor` |

---

## F. 签收结论栏（到货时填写）

| 字段 | 值 |
|---|---|
| 到货日期 | _待填_ |
| 交付人 | _待填_ |
| 章节范围确认 | _待填_ |
| 全文 SHA256 | _待填_ |
| `isFullInstall` | _待填 false/true_ |
| Orbit 内容签收 | _待填 PASS/改/拒_ |
| 工程 intake QA | _待填（MedCore 门禁输出）_ |

---

**清单路径（本文件）**  
`/Users/dangzihao/Documents/ChatGPT/MedCore-Work/desktop-parity-PCaJTG/linux-release-302/docs/superpowers/genesis/g3-fifth-staging/2026-12-01-ORBIT-fifth-edition-arrival-intake-checklist.md`