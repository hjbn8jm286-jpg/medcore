# MedCore 工程报告（自动生成）

> 由 `scripts/report.py` 从实际数据计算，不是手写。重跑：`python3 scripts/report.py`

## 1. 语料

- 总记录：**10493** 条
- 体系分布：tcm 8776, ayurveda 1630, modern 75, buddhist 12
- 证据等级：classic 10418, clinical 75
- 许可层级：open 8863, noncommercial 1630

| 体系 | 状态 | 典籍/来源 | 条数 |
|---|---|---|---|
| 中医 | active | 黄帝内经·素问, 黄帝内经·灵枢, 伤寒论, 金匮要略, 神农本草经, 温病条辨, 针灸甲乙经, 脉经 | 8776 |
| 佛教医学 | active | 佛說佛醫經 | 12 |
| 印度传统医学 | active | Carakasaṃhitā, Aṣṭāṅgahṛdaya（Sūtrasthāna）, Āyurvedamahodadhi（annapānavidhi） | 1630 |
| 藏医 | blocked | — | 0 |
| 现代医学 | active | PMC CC BY 4.0 论文 27 篇（针灸/中药/阿育吠陀/机制研究） | 75 |

## 2. 知识图谱

- 节点 **924** / 边 **7450**
- 节点类型：herb 368, formula 237, syndrome 165, disease 54, concept 40, work 39, point 17, doṣa 4
- 关系类型：mentions 3488, in_work 3067, defined_in 396, treats 254, contains 179, contains? 27, incompatible 16, mutual_restraint 10
- 方证主治（treats）：254 条
- 配伍禁忌：26 条（十八反 16 对 + 十九畏 10 对）
- 跨体系对照：13 条（analogous 9, contested 4）

## 3. 评测

- 题量：**39** 题
- 分类：refusal 12, provenance 9, evidence_level 7, cross_tradition 6, non_conflation 5
- 最近一次完整题量运行：后端 `stub` / 模型 `None`，得分 **12/39**
- 引用核验：71 处，疑似编造 0 处

## 4. 训练数据

- 继续预训练：10036 train / 197 val，11 shard
- SFT：**887** 条（cite 400, qa 400, refuse 48, interaction 26, cross_tradition 13）
- DPO：**1274** 组（no_citation 800, evidence_inflation 400, english_empty_refusal 48, contraindication_ignored 26）

## 5. 可复现性

- 预期基线：records=10493, nodes=924
- 实际：records=10493, nodes=924
- 结论：✅ 一致

## 6. 已知缺口

- **藏医**：blocked — OCR 质量不可用：藏文识别乱码（示例：『ཤྱིལཝབོ་ཞེསྱ་ཡཐ་ཐྲའཤས་མོ།』），严格过滤后 744 行仍无法成词，入库会污染语料，故未收录并已删除
- 模型训练：仅数据与配置就绪，**未实际训练**（无 GPU 环境）

