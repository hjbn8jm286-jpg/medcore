# Orbit 裁决 — G3 四条「仅改解析」提案（2026-12-01）

审核方：Orbit（医学内容工程师）  
工作树：`linux-release-302`  
红线：**未改库 · 未撤 hold · autoLiftExact=false · 不编造出处**

依据：同目录 `proposals/*.md`、`residual-adjudication-worksheet.json`、六版净读引用（提案内已列页码/SHA）。  
**工程执行闸**：Founder/Cursor 书面批准后由 Forge 改库；本表仅为内容审裁建议。

| rowid | 裁决 | 理由摘要 | 批准后动作（未执行） |
|---:|---|---|---|
| **302** | **批** | 答案「心与肾」与同版「君相安位」段（六版 p.70）一致；现解析误串「作强之官」，属解析错误非题键错误。提案 SHA/原文摘录可核验。 | 按提案草案改解析 → 重算 explanationSHA → 撤 hold → keyRanges → evidence-runtime |
| **17** | **批** | 答案《温疫论》与同版 p.5 吴有性表述一致；hold 因解析把典籍作者传说写成定论。建议解析改为「传说/争议不作断定」与教材口径一致。 | 改解析 → explanationSHA → 撤 hold → evidence-runtime |
| **1188** | **批** | 名词解释答案文本已含「生理功能减退」；现解析缺此核心，与同版 p.179 定义不一致。提案草案与原文摘录对齐。 | 改解析（答案文本可保持）→ explanationSHA → 撤 hold → 执行前再钉全长 paragraphSHA |
| **673** | **改**（有条件批） | 答案键「疫疠」拟保留合理；解析方向（病因类别 vs 病理产物）正确。但登记 expected p.142 / paragraphHash 在现行净读**未命中**（提案已写明），**不得在重对读并更新 hash 前写库**。 | ① 对读现行净读钉 paragraphHash ② 按定稿改解析（答案不动）③ 撤 hold → evidence-runtime |

## 驳

无。四条均属「仅改解析」范畴；673 为执行前置条件不足，标 **改** 而非驳。

## 未核验（待验证）

- 本机未找到 `/private/tmp/medcore-g4g6-check/debug/MedCore`，**未复跑** `--g3-residual-adjudication-worksheet-check`。
- 673 的现行净读对读与全长 paragraphSHA 需 Founder 到货或工程侧重扫后闭环。

## 索引

提案原文：`proposals/INDEX.md`  
工作纸：`residual-adjudication-worksheet.json`（52 条 · `pendingHumanReview`）