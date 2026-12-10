# Orbit 分诊 — G3 残差 52（2026-12-01）

数据源：`residual-adjudication-worksheet.json`（`count=52` · `withHoldReason=52`）  
全局：**`autoLiftExact=false`**（工作纸根字段 + 52/52 条目均为 `autoLiftExact: false`）  
状态：52/52 **`pendingHumanReview`**（分诊为处置队列，不视为已落库）

## 分诊计数（与 P0 路径对齐）

| 分诊桶 | 数量 | Orbit 处置 | 说明 |
|---|---:|---|---|
| 仅改解析 · 提案已审待批 | **4** | 改解析后重核 | rowid **17 / 302 / 673 / 1188**；见 `2026-12-01-ORBIT-proposal-adjudication.md`；673 须先重钉 paragraphHash |
| workbookHold · 答案/题干/范围冲突 | **20** | **keep_hold** | 其余 20 条 workbook；不瞎改答案键 |
| meridianHold | **7** | **改题后重核** | `rewrite_stem_or_key_then_reverify` |
| anatomyNoExclusiveSentence | **13** | **keep_hold** / 扩净读 | Batch68 无排他原句；可部分依赖第五版全文到货后再批链 |
| workbook221Hold | **3** | **keep_hold** | `human_review_key_ranges`，待 keyRanges 人工审 |
| essayNoExclusiveAnchor | **3** | **keep_hold** | 开放题，不抬 exact |
| pageReferenceOnly | **2** | **keep_hold** | `multi_anchor_or_rewrite` |
| **合计** | **52** | | |

## 按 kind（机器统计）

| kind | 数量 |
|---|---:|
| workbookHold | 24 |
| anatomyNoExclusiveSentence | 13 |
| meridianHold | 7 |
| workbook221Hold | 3 |
| essayNoExclusiveAnchor | 3 |
| pageReferenceOnly | 2 |

## 按 suggestedAction（机器统计）

| suggestedAction | 数量 |
|---|---:|
| rewrite_explanation_or_key_then_reverify | 24 |
| keep_hold_or_expand_clean_reading | 13 |
| rewrite_stem_or_key_then_reverify | 7 |
| human_review_key_ranges | 3 |
| keep_hold_open_ended | 3 |
| multi_anchor_or_rewrite | 2 |

## 与第五版关系

- 52 条**不**因 partial staging 自动降级或升 exact。
- 13 条解剖 + 部分 workbook/经络项在 **ISBN 9787513269056 全文隔离安装**前仅能 keep_hold 或等批次钉链（`install_fifth_edition_then_batch_link` 为允许动作，非自动动作）。

## 门禁

- 预期：`--g3-residual-adjudication-worksheet-check` → 52 pending · autoLiftExact=false  
- 本回合：**未复验**（本机 MedCore debug 二进制缺失）