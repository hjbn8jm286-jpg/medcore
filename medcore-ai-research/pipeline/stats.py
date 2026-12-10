#!/usr/bin/env python3
"""stats.py — 语料统计：按体系/证据等级/字数分布"""
import argparse, collections, glob, json, os

def main():
    ap = argparse.ArgumentParser(); ap.add_argument("--corpus", required=True)
    a = ap.parse_args()
    recs = []
    for f in sorted(glob.glob(os.path.join(a.corpus, "*.jsonl"))):
        for line in open(f, encoding="utf-8"):
            line = line.strip()
            if line: recs.append(json.loads(line))
    if not recs:
        print("语料为空"); return
    by_tr = collections.Counter(r["tradition"] for r in recs)
    by_ev = collections.Counter(r["evidence_level"] for r in recs)
    lens = sorted(len(r["text"]) for r in recs)
    no_prov = [r["id"] for r in recs if not r.get("provenance", {}).get("edition")]
    print(f"记录数: {len(recs)}")
    print(f"字数: 最短 {lens[0]} / 中位 {lens[len(lens)//2]} / 最长 {lens[-1]}")
    print("按体系:", dict(by_tr))
    for tr in sorted(by_tr):
        works = collections.Counter(r["work"] for r in recs if r["tradition"] == tr)
        print(f"  [{tr}] " + ", ".join(f"{w}:{n}" for w, n in works.most_common()))
    print("按证据:", dict(by_ev))
    unpun = sum(1 for r in recs if (r.get("quality") or {}).get("format") == "unpunctuated")
    tiers = collections.Counter((r.get("provenance") or {}).get("tier", "open") for r in recs)
    print("按许可层级:", dict(tiers))
    print(f"无标点记录: {unpun}（僅供檢索，不宜直接用於訓練）")
    print(f"缺版本的记录: {len(no_prov)}")
    if no_prov: print("  ", no_prov[:5])

if __name__ == "__main__":
    main()
