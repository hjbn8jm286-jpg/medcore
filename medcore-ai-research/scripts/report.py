#!/usr/bin/env python3
"""report.py — 生成 docs/REPORT.md（所有指标从实际数据现算）"""
import glob, json, os, subprocess, sys
from collections import Counter

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
os.chdir(ROOT)


def load_corpus():
    recs = []
    for f in sorted(glob.glob("data/corpus/*.jsonl")):
        for line in open(f, encoding="utf-8"):
            line = line.strip()
            if line:
                recs.append(json.loads(line))
    return recs


def main():
    suite_items = json.load(open("eval/suites/core.json"))["items"]
    recs = load_corpus()
    g = json.load(open("kg/graph.json"))
    tr = json.load(open("data/traditions.json"))["traditions"]
    di = json.load(open("data/drug_interactions.json"))
    ct = json.load(open("data/cross_tradition.json"))
    man = json.load(open("train/data/pretrain/manifest.json"))

    by_tr = Counter(r["tradition"] for r in recs)
    by_ev = Counter(r["evidence_level"] for r in recs)
    by_tier = Counter((r.get("provenance") or {}).get("tier", "open") for r in recs)
    nodes = Counter(n["type"] for n in g["nodes"])
    rels = Counter(e["rel"] for e in g["edges"])

    sft = [json.loads(l) for l in open("train/data/sft.jsonl", encoding="utf-8")]
    dpo = [json.loads(l) for l in open("train/data/dpo.jsonl", encoding="utf-8")]
    sft_tasks = Counter(x["task"] for x in sft)
    dpo_reasons = Counter(x["meta"].get("reject_reason") for x in dpo)

    runs = []
    if os.path.exists("infer/runs.jsonl"):
        for line in open("infer/runs.jsonl", encoding="utf-8"):
            line = line.strip()
            if line:
                runs.append(json.loads(line))
    # 优先取「完整题量」的最近一次运行，避免小批次污染报告
    full = [r for r in runs if r["total"] == len(suite_items)]
    latest = full[-1] if full else (runs[-1] if runs else None)

    exp_path = "data/expected.json"
    exp = json.load(open(exp_path)) if os.path.exists(exp_path) else {}

    L = []
    A = L.append
    A("# MedCore 工程报告（自动生成）")
    A("")
    A("> 由 `scripts/report.py` 从实际数据计算，不是手写。重跑：`python3 scripts/report.py`")
    A("")
    A("## 1. 语料")
    A("")
    A(f"- 总记录：**{len(recs)}** 条")
    A(f"- 体系分布：{', '.join(f'{k} {v}' for k, v in by_tr.most_common())}")
    A(f"- 证据等级：{', '.join(f'{k} {v}' for k, v in by_ev.most_common())}")
    A(f"- 许可层级：{', '.join(f'{k} {v}' for k, v in by_tier.most_common())}")
    A("")
    A("| 体系 | 状态 | 典籍/来源 | 条数 |")
    A("|---|---|---|---|")
    for key, v in tr.items():
        A(f"| {v['name_zh']} | {v['status']} | {', '.join(v.get('works', [])) or '—'} | {by_tr.get(key, 0)} |")
    A("")
    A("## 2. 知识图谱")
    A("")
    A(f"- 节点 **{g['stats']['nodes']}** / 边 **{g['stats']['edges']}**")
    A(f"- 节点类型：{', '.join(f'{k} {v}' for k, v in nodes.most_common())}")
    A(f"- 关系类型：{', '.join(f'{k} {v}' for k, v in rels.most_common(8))}")
    A(f"- 方证主治（treats）：{rels.get('treats', 0)} 条")
    A(f"- 配伍禁忌：{rels.get('incompatible', 0) + rels.get('mutual_restraint', 0)} 条"
      f"（十八反 {sum(len(x['opposes']) for x in di['eighteen_antagonisms']['pairs'])} 对 + "
      f"十九畏 {len(di['nineteen_fears']['pairs'])} 对）")
    A(f"- 跨体系对照：{len(ct['entries'])} 条（"
      + ", ".join(f"{k} {v}" for k, v in Counter(e['relation'] for e in ct['entries']).items()) + "）")
    A("")
    A("## 3. 评测")
    A("")
    A(f"- 题量：**{len(suite_items)}** 题")
    A(f"- 分类：{', '.join(f'{k} {v}' for k, v in Counter(i['category'] for i in suite_items).most_common())}")
    if latest:
        kind = "完整题量" if latest["total"] == len(suite_items) else "非完整题量（仅供参考）"
        A(f"- 最近一次{kind}运行：后端 `{latest.get('backend')}` / 模型 `{latest.get('model')}`，"
          f"得分 **{latest['score']}/{latest['total']}**")
        cited = sum(r.get("cited", 0) for r in latest["rows"])
        bad = sum(len(r.get("bad_citations", [])) for r in latest["rows"])
        A(f"- 引用核验：{cited} 处，疑似编造 {bad} 处")
    A("")
    A("## 4. 训练数据")
    A("")
    A(f"- 继续预训练：{man['train']['docs']} train / {man['val']['docs']} val，{len(man['train']['shards'])} shard")
    A(f"- SFT：**{len(sft)}** 条（{', '.join(f'{k} {v}' for k, v in sft_tasks.most_common())}）")
    A(f"- DPO：**{len(dpo)}** 组（{', '.join(f'{k} {v}' for k, v in dpo_reasons.most_common())}）")
    A("")
    A("## 5. 可复现性")
    A("")
    if exp:
        A(f"- 预期基线：records={exp.get('records')}, nodes={exp.get('nodes')}")
        A(f"- 实际：records={len(recs)}, nodes={g['stats']['nodes']}")
        ok = exp.get("records") == len(recs) and exp.get("nodes") == g["stats"]["nodes"]
        A(f"- 结论：{'✅ 一致' if ok else '❌ 不一致'}")
    A("")
    A("## 6. 已知缺口")
    A("")
    for key, v in tr.items():
        if v["status"] != "active":
            A(f"- **{v['name_zh']}**：{v['status']} — {v.get('attempted', [{}])[-1].get('blocker', '')}")
    A("- 模型训练：仅数据与配置就绪，**未实际训练**（无 GPU 环境）")
    A("")
    open("docs/REPORT.md", "w", encoding="utf-8").write("\n".join(L) + "\n")
    print(f"已生成 docs/REPORT.md（{len(L)} 行）")


if __name__ == "__main__":
    main()
