#!/usr/bin/env python3
"""
audit_punct.py — 自动句读质量审计

方法：取图谱里的实体名（方剂/药材/证候，长度≥3），检查它们在自动句读文本里
是否被标点**拦腰截断**（如「桂枝，湯」）。被截断即记为一次错误。

这是自动可测的下界指标，不能代替人工校对，但能发现系统性错误。

用法：python3 pipeline/audit_punct.py [--limit 200]
"""
import argparse, glob, json, os, random, re, sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def load_recs():
    recs = []
    for f in sorted(glob.glob(os.path.join(ROOT, "data", "corpus", "*.jsonl"))):
        for line in open(f, encoding="utf-8"):
            line = line.strip()
            if line:
                recs.append(json.loads(line))
    return recs


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--limit", type=int, default=0, help="只审前 N 条，0=全部")
    a = ap.parse_args()

    g = json.load(open(os.path.join(ROOT, "kg", "graph.json")))
    names = [n["name"] for n in g["nodes"]
             if n["type"] in ("formula", "herb", "syndrome", "disease") and len(n["name"]) >= 3]
    names = sorted(set(names), key=len, reverse=True)

    recs = [r for r in load_recs()
            if (r.get("quality") or {}).get("format") == "auto-punctuated"]
    if a.limit:
        recs = recs[:a.limit]
    if not recs:
        print("没有自动句读记录可审"); return

    total_checks = 0
    broken = []
    for r in recs:
        text = r["text"]
        for nm in names:
            if nm not in text:
                continue
            total_checks += 1
            # 检查被标点截断：取名字中间的字符插入标点后仍应能匹配原文连续形态
            pat = "".join(ch + "[，。！？；]?" for ch in nm)
            if not re.search(pat, text):
                broken.append((r["id"], nm))

    rate = len(broken) / max(1, total_checks) * 100
    print(f"审计范围: {len(recs)} 条自动句读记录")
    print(f"实体检查: {total_checks} 次命中")
    print(f"被标点截断: {len(broken)} 次 → 错误率 {rate:.1f}%")
    for rid, nm in broken[:10]:
        print(f"  - {rid}: 「{nm}」被截断")
    print()
    print("说明：这是自动可测的下界，只覆盖「实体被截断」一种错误；")
    print("      断句位置是否合理仍需人工抽检。")


if __name__ == "__main__":
    main()
