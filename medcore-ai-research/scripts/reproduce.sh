#!/bin/bash
# 从 data/raw 的原典重建整个语料，并核对预期条数（可复现性验证）
set -e
cd "$(dirname "$0")/.."

echo "── 清空可重建语料（ayurveda 由 fetch_gretil.py 直出，需网络，保留）"
for f in data/corpus/*.jsonl; do
  case "$f" in
    *ayurveda.jsonl) ;;                       # 保留
    *) rm -f "$f" ;;
  esac
done

echo "── 从 raw 重新切分"
n=0
for meta in data/raw/*.meta.json; do
  id=$(basename "$meta" .meta.json)
  [ -f "data/raw/$id.txt" ] || continue
  python3 pipeline/segment.py --id "$id" >/dev/null
  n=$((n+1))
done
echo "  处理 $n 个源文件"

echo "── 重建图谱"
python3 kg/build.py --corpus data/corpus --out kg/graph.json

echo "── 统计"
python3 pipeline/stats.py --corpus data/corpus | head -6

echo "── 核对预期"
python3 - <<'PY'
import json, glob, os
expect_path = "data/expected.json"
total = sum(1 for f in glob.glob("data/corpus/*.jsonl")
            for l in open(f, encoding="utf-8") if l.strip())
g = json.load(open("kg/graph.json"))
actual = {"records": total, "nodes": g["stats"]["nodes"]}
if os.path.exists(expect_path):
    exp = json.load(open(expect_path))
    ok = True
    for k, v in exp.items():
        got = actual.get(k)
        mark = "✓" if got == v else "✗"
        print(f"  {mark} {k}: 期望 {v}, 实际 {got}")
        ok = ok and got == v
    raise SystemExit(0 if ok else 1)
else:
    json.dump(actual, open(expect_path, "w"), indent=1)
    print(f"  首次运行，已写入基线 {actual}")
PY
