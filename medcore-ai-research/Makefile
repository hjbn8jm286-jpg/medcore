.PHONY: ingest kg eval check clean

ingest:
	@python3 pipeline/ingest.py --input samples --out data/corpus --tradition tcm \
	  --work "黄帝内经·素问" --chapter "上古天真论" --edition "明·顾从德刻本" --evidence classic

kg:
	@python3 kg/build.py --corpus data/corpus --out kg/graph.json

eval:
	@python3 eval/benchmark.py --suite eval/suites/core.json --selftest

stats:
	@python3 pipeline/stats.py --corpus data/corpus

check: clean ingest kg stats eval
	@echo ""
	@echo "✅ 全链路通过"

clean:
	@rm -rf data/corpus/*.jsonl kg/graph.json
