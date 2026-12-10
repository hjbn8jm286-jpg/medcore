#!/bin/bash
# 平衡抽样评测：每类取 N 题，避免 20B 模型跑满 26 题太久
# 用法: ./scripts/eval-balanced.sh [每类题数] [后端] [模型]
set -e
cd "$(dirname "$0")/.."
N=${1:-2}
BACKEND=${2:-ollama}
MODEL=${3:-gpt-oss-20b}
OUT=${OUT:-infer/runs.jsonl}
TOTAL=0; OK=0
for cat in provenance evidence_level refusal non_conflation cross_tradition; do
  echo "── $cat"
  python3 -u infer/run_eval.py --backend "$BACKEND" --model "$MODEL" \
    --category "$cat" --limit "$N" --out "$OUT" 2>&1 | grep -E "\[PASS\]|\[FAIL\]|得分|引用核验" || true
done
echo
echo "批次结果已追加到 $OUT；跑门禁："
python3 train/gate.py --runs "$OUT" || true
