#!/usr/bin/env python3
"""
build_pretrain.py — 继续预训练数据打包

产物：
  train/data/pretrain/shard-0000.jsonl ...   （每行一条文档）
  train/data/pretrain/manifest.json          （条数、字数、sha256、按体系/作品统计）

规则：
  · 按 sha256 去重
  · 按作品分层切分 train/val（避免同一部书跨集导致泄漏）
  · 每条保留 provenance（训练时可旁路记录，不进入损失）
  · 无标点记录（quality.format=unpunctuated）默认排除，可用 --include-unpunctuated 打开

用法
----
  python3 train/build_pretrain.py --shard-docs 1000
"""
import argparse, glob, hashlib, json, os, random, sys
from collections import Counter

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def load(corpus_dir):
    recs = []
    for f in sorted(glob.glob(os.path.join(corpus_dir, "*.jsonl"))):
        for line in open(f, encoding="utf-8"):
            line = line.strip()
            if line:
                recs.append(json.loads(line))
    return recs


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--corpus", default=os.path.join(ROOT, "data", "corpus"))
    ap.add_argument("--out", default=os.path.join(ROOT, "train", "data", "pretrain"))
    ap.add_argument("--shard-docs", type=int, default=1000)
    ap.add_argument("--val-ratio", type=float, default=0.02)
    ap.add_argument("--include-unpunctuated", action="store_true")
    ap.add_argument("--seed", type=int, default=42)
    a = ap.parse_args()

    random.seed(a.seed)
    recs = load(a.corpus)
    if a.include_unpunctuated is False:
        before = len(recs)
        recs = [r for r in recs if (r.get("quality") or {}).get("format") != "unpunctuated"]
        dropped = before - len(recs)
    else:
        dropped = 0

    # 去重
    seen, uniq = set(), []
    for r in recs:
        h = r["provenance"].get("sha256") or hashlib.sha256(r["text"].encode()).hexdigest()
        if h in seen:
            continue
        seen.add(h); uniq.append(r)

    # 按作品分层切分
    by_work = {}
    for r in uniq:
        by_work.setdefault(r["work"], []).append(r)
    train, val = [], []
    for w, rows in by_work.items():
        random.shuffle(rows)
        k = max(1, int(len(rows) * a.val_ratio)) if len(rows) >= 50 else 0
        val.extend(rows[:k]); train.extend(rows[k:])

    os.makedirs(a.out, exist_ok=True)
    for f in glob.glob(os.path.join(a.out, "*.jsonl")):
        os.remove(f)

    def write_split(name, rows):
        shards = []
        for i in range(0, len(rows), a.shard_docs):
            chunk = rows[i:i + a.shard_docs]
            p = os.path.join(a.out, f"{name}-{i // a.shard_docs:04d}.jsonl")
            with open(p, "w", encoding="utf-8") as f:
                for r in chunk:
                    f.write(json.dumps({
                        "id": r["id"], "text": r["text"], "work": r["work"],
                        "chapter": r.get("chapter", ""), "tradition": r["tradition"],
                        "evidence_level": r["evidence_level"],
                        "edition": r["provenance"].get("edition", ""),
                        "license": r["provenance"].get("license", ""),
                        "sha256": r["provenance"].get("sha256", ""),
                    }, ensure_ascii=False) + "\n")
            shards.append({"file": os.path.basename(p), "docs": len(chunk),
                           "chars": sum(len(x["text"]) for x in chunk),
                           "sha256": hashlib.sha256(open(p, "rb").read()).hexdigest()})
        return shards

    tr_shards = write_split("train", train)
    va_shards = write_split("val", val)
    manifest = {
        "generated_by": "train/build_pretrain.py",
        "corpus_records": len(recs),
        "after_dedup": len(uniq),
        "dropped_unpunctuated": dropped,
        "train": {"docs": len(train), "shards": tr_shards},
        "val": {"docs": len(val), "shards": va_shards},
        "by_tradition": dict(Counter(r["tradition"] for r in uniq)),
        "by_work": dict(Counter(r["work"] for r in uniq)),
        "by_evidence": dict(Counter(r["evidence_level"] for r in uniq)),
    }
    json.dump(manifest, open(os.path.join(a.out, "manifest.json"), "w"),
              ensure_ascii=False, indent=1)
    print(f"打包完成：train {len(train)} 条（{len(tr_shards)} shard）/ val {len(val)} 条")
    print(f"  去重后 {len(uniq)} 条（丢弃无标点 {dropped} 条）")
    print(f"  manifest: {os.path.join(a.out, 'manifest.json')}")


if __name__ == "__main__":
    main()
