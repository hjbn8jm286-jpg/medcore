# 语料规范（Data Spec）

## 一条记录长什么样

见 `schema/corpus-record.json`。最小必需字段：`id / tradition / text / provenance / evidence_level`。

```json
{
  "id": "tcm/huangdi-neijing/suwen-001",
  "tradition": "tcm",
  "lang": "zh-Hant",
  "work": "黄帝内经·素问",
  "chapter": "上古天真论",
  "text": "昔在黄帝，生而神灵……",
  "evidence_level": "classic",
  "provenance": {
    "source_type": "public_domain",
    "edition": "明·顾从德刻本",
    "year": "1550",
    "page": "卷一 第1页",
    "license": "public-domain"
  },
  "terms": ["上古天真论", "养生"],
  "cross_refs": [],
  "safety": {"clinical_advice": false, "requires_disclaimer": true}
}
```

## 证据分级（硬规则）

| 等级 | 含义 | 能否作为"结论"输出 |
|---|---|---|
| `classic` | 经典原文（内经、伤寒论、四部医典等） | 只能作为**引用**，不能作为"现代有效性证据" |
| `clinical` | 临床试验、系统评价、Meta 分析 | 可以，需带出处 |
| `case` | 医案、个案报告 | 只能作为"经验记录" |
| `folk` | 民间经验、口传 | 必须标注"未经系统验证" |
| `textbook` | 教材、指南 | 可以，需标版本年份 |

**禁止**：把 `classic` 当成 `clinical` 输出；把 `folk` 说成"研究表明"。

## 溯源三要素（缺一不可）

1. **版本**：同一本书有几十个版本，必须写清楚（如「明·万历刻本」「人民卫生出版社 2012 校注本」）
2. **位置**：卷/章/页，能让人翻到
3. **来源类型**：公有领域 / 授权 / 作者提供 / OCR，决定能不能再分发

## 跨体系对照

只允许三种关系，且必须写明理由：

- `analogous` 类似（不是等价）
- `contested` 有争议
- `no_equivalent` 该体系无对应概念

**禁止**写 `equivalent`（等价）。中医的"肝"不等于解剖学的 liver，这种归并是学术错误。

## 切分规则

- 按语义单元切：条文、方剂、病案独立成条
- 单条 200–1200 字；超过则按段落二次切分，保留 `chapter` + 序号
- 切分不得跨章
