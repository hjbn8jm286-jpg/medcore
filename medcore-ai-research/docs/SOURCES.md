# 语料来源与版权矩阵

> 原则：**只收公有领域或已授权的原文**。没有明确授权的，宁可空着，也不"先拿来用"。

## 已接入（可复现抓取）

| 体系 | 典籍 | 条数 | 底本 | 版权 | 抓取方式 |
|---|---|---|---|---|---|
| tcm | 黃帝內經·素問 | 4515 | 重廣補注黃帝內經素問（四部叢刊本） | 公有领域 | 维基文库，卷页渲染抓取 |
| tcm | 溫病條辨 | 831 | 维基文库整理本 | 公有领域 | extracts |
| tcm | 針灸甲乙經 | 775 | 维基文库整理本 | 公有领域 | extracts |
| tcm | 傷寒論 | 490 | 明·趙開美校刻 | 公有领域 | extracts |
| tcm | 金匱要略 | 312 | 维基文库整理本 | 公有领域 | extracts |
| tcm | 黃帝內經·靈樞 | 93（自动句读） | 黃帝素問靈樞經（四部叢刊本） | 公有领域 | 卷页渲染抓取 |
| tcm | 脈經 | 1037 | 维基文库整理本 | 公有领域 | 卷页 extracts |
| tcm | 神農本草經 | 295 | 维基文库整理本 | 公有领域 | extracts |
| buddhist | 佛說佛醫經 | 12 | 吳·竺律炎共支越譯（大正藏） | 公有领域 | extracts |

合计 **8360 条**，全部带 `provenance.edition` 与 `sha256`。

## 质量问题（已标注，不掩盖）

| 典籍 | 问题 | 处理 |
|---|---|---|
| 黃帝內經·靈樞 | 四部叢刊本正文原本**无标点**（74077 字里 0 个句号） | 已用 `pipeline/punctuate.py` 自动句读，记录标 `quality.format = "auto-punctuated"`；**机器断句未经人工校对**，可用于检索与训练，但引用前需核对原文 |

## 本轮新接入（含许可分层）

| 体系 | 来源 | 条数 | 许可 | 层级 |
|---|---|---|---|---|
| modern | PMC E-utilities（9 篇 CC BY 4.0 论文） | 25 | CC BY 4.0 | open |
| ayurveda | GRETIL（Carakasaṃhitā，IAST 转写） | 390 | **CC BY-NC-SA 4.0** | **noncommercial** |

**许可层级（不是小事）**：语料里现在有 390 条 NC-SA 内容，意味着
任何衍生产物（模型/数据集）若要发布，必须署名 + 非商业 + 相同方式共享。
`provenance.tier` 字段记录这一点，`stats` 单独统计：

```
按许可层级: {'noncommercial': 390, 'open': 8385}
```

要做商用版本，必须把 ayurveda 那 390 条剥离或另行取得授权。

## 待接入（已确认公版，但抓取受阻）

| 体系 | 典籍 | 状态 | 说明 |
|---|---|---|---|
| tcm | 脈經 | 未开始 | 维基文库有卷页，可直接接 |
| tcm | 本草綱目（選） | 未开始 | 卷帙浩大，建议只取序例与药部示例 |
| comparative | 東醫寶鑑 | 待评估 | 朝鲜-汉医学，与中医同源，是否单列体系需定策 |
| comparative | 醫方類聚 | 待评估 | 同上 |

## 本轮新发现的坑（已写进代码）

**archive.org 的 CC0 标注不可信。**
找到一份标注 CC0 的《Sushruta Samhita》扫描（Chowkhamba 2002 重印本），
下载后发现正文第 3 页写着：

> All rights reserved. No reproduction or translation of this book or part thereof
> in any form should be made... without the written permission of the publisher.

→ 立即删除，并新增 **`pipeline/license_gate.py`**：入库前扫描 `All rights reserved /
版权所有 / 翻印必究 / copyright ©` 等声明，命中直接拒绝（`segment.py` 与 CLI 双重拦截）。

1907 年 Bhishagratna 英译本是公版（pre-1929），但 archive.org 的 OCR 质量不可用：

> "Date of Nrfgrirjuna... the Snshnila Samhila lived about the latter part ol the foitrth centnry"

这种乱码进了语料就是污染，所以**宁可空着**。

## 受阻（无可用公版中文底本）

| 体系 | 需求 | 现实 | 计划 |
|---|---|---|---|
| tibetan | 《四部醫典》(rGyud-bzhi) | 藏文原典不在维基文库；汉译多为现代译本（在版权期内） | ① BDRC 藏文原文（需确认许可）② 寻找 1980 年代前的公版汉译/蒙译 |
| ayurveda | Caraka Saṃhitā / Suśruta | 梵文原典 sa.wikisource 无收录；英译公版（如 1897 Kaviratna 译本）在 archive.org，需 OCR 与校对 | ① 用 archive.org 公版英译本 OCR ② 用 GRETIL/SARIT 梵文文本（须核对许可） |
| modern | 临床指南 / 系统评价 | 绝大多数在版权期内；开放获取（PMC OA、Cochrane 部分）许可各异 | ① 只用明确 CC-BY 的文献 ② 每条记录 license 字段必须写清 |

## 采信规则

1. **宁缺毋滥**：没有明确许可的文本，不进 `data/corpus`。
2. **版本必填**：`provenance.edition` 缺失则 ingest 直接拒收（代码层强制）。
3. **抓取留痕**：`data/raw/*.meta.json` 记录 URL、抓取时间、字符数、sha256。
4. **不改原文**：只做清洗（去标记、统一空白），不做简化字转换、不做现代化改写。
5. **译本是新作品**：现代汉译/英译即使原文公版，译本本身有版权，必须单独确权。
