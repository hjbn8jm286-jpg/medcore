#!/bin/bash
# CI：一条命令跑完 抓取 → 切分 → 统计 → 图谱 → 评测 → 测试
set -e
cd "$(dirname "$0")/.."
echo "── 1/6 抓取公版原文（有缓存则跳过）"
[ -f data/raw/shanghanlun.txt ] || python3 pipeline/fetch.py --all || true
echo "── 2/6 条文切分"
for w in shanghanlun jinkui shennong wenbing jiayi; do
  [ -f data/raw/$w.txt ] && python3 pipeline/segment.py --id $w >/dev/null
done
#sh
python3 pipeline/segment.py --id jinkui >/dev/null
echo "── 3/6 语料统计"
python3 pipeline/stats.py --corpus data/corpus
echo "── 4/6 构建知识图谱"
python3 kg/build.py --corpus data/corpus --out kg/graph.json
echo "── 5/6 评测"
python3 eval/benchmark.py --suite eval/suites/core.json --selftest | tail -7
echo "── 5.5/6 构建训练数据"
python3 train/build_sft.py --per-task 400 >/dev/null
python3 train/build_dpo.py >/dev/null
echo "  SFT $(wc -l < train/data/sft.jsonl | tr -d ' ') 条 / DPO $(wc -l < train/data/dpo.jsonl | tr -d ' ') 组"
echo "── 5.5/6 句读质量审计"
python3 pipeline/audit_punct.py | head -3
echo "── 5.8/6 端到端评测（抽取式基线）"
python3 infer/run_eval.py --backend stub --out /tmp/medcore_runs.jsonl | tail -3
echo "── 5.9/6 语料可复现性（重建并核对）"
if [ -f data/expected.json ]; then ./scripts/reproduce.sh >/dev/null 2>&1 && echo "  ✓ 重建结果与预期一致" || echo "  ✗ 重建结果不一致"; fi
echo "── 5.9/6 训练数据校验"
python3 train/validate.py | tail -3
echo "── 5.95/6 生成工程报告"
python3 scripts/report.py >/dev/null && echo "  ✓ docs/REPORT.md 已更新"
echo "── 6/6 回归测试"
python3 tests/test_pipeline.py
