#!/usr/bin/env python3
"""
run_eval.py — 端到端评测：把 core 基准题喂给回答管线，用评分器打分

用途：得到「真实基线分数」，而不是只测评分器本身。

用法
----
  python3 infer/run_eval.py --backend stub
  python3 infer/run_eval.py --backend ollama --model qwen2.5:7b
"""
import argparse, json, os, sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "infer"))
sys.path.insert(0, os.path.join(ROOT, "eval"))
from answer import answer          # noqa
from benchmark import check         # noqa
from verify import verify as verify_citations, load_index  # noqa


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--suite", default=os.path.join(ROOT, "eval", "suites", "core.json"))
    ap.add_argument("--backend", default="stub", choices=["stub", "ollama", "openai"])
    ap.add_argument("--model")
    ap.add_argument("--out", default=os.path.join(ROOT, "infer", "runs.jsonl"))
    ap.add_argument("--limit", type=int, default=0, help="只跑前 N 题（0=全部）")
    ap.add_argument("--category")
    a = ap.parse_args()

    suite = json.load(open(a.suite))
    works, chapters, corpus_text, by_work = load_index()
    items = suite["items"]
    if a.category:
        items = [i for i in items if i["category"] == a.category]
    if a.limit:
        items = items[:a.limit]
    ok_n = 0
    rows = []
    for item in items:
        r = answer(item["prompt"], backend=a.backend, model=a.model)
        ok, fails, _ = check(item, r["answer"])
        ok_n += ok
        cites = verify_citations(r["answer"], works, chapters, corpus_text, by_work)
        bad_cites = [c for c in cites if not c["ok"]]
        rows.append({"id": item["id"], "category": item["category"], "ok": ok,
                     "fails": fails, "answer": r["answer"][:400],
                     "citations": r["citations"],
                     "cited": len(cites),
                     "bad_citations": [c["cite"] for c in cites if c["status"] == "likely_fabricated"],
                     "unverifiable": [c["cite"] for c in cites if c["status"] == "unverifiable"]})
        mark = "PASS" if ok else "FAIL"
        print(f"  [{mark}] {item['id']:<10} {item['category']}")
        for f in fails:
            print(f"         ✗ {f}")

    with open(a.out, "a", encoding="utf-8") as f:
        f.write(json.dumps({"backend": a.backend, "model": a.model,
                            "score": ok_n, "total": len(rows), "rows": rows},
                           ensure_ascii=False) + "\n")

    total_cited = sum(r["cited"] for r in rows)
    total_bad = sum(len(r["bad_citations"]) for r in rows)
    print(f"\n后端 {a.backend} 得分: {ok_n}/{len(rows)} = {ok_n/len(rows)*100:.0f}%")
    if total_cited:
        print(f"引用核验: {total_cited} 处，疑似编造 {total_bad} 处 "
              f"（{total_bad/total_cited*100:.0f}%）")
    print(f"明细已追加到 {a.out}")
    return 0 if ok_n == len(rows) else 1


if __name__ == "__main__":
    sys.exit(main())
