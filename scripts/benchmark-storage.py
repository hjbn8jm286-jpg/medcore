"""Synthetic SQLite baseline; not medical content or end-to-end UI certification.

测量三件事并在超阈值时以非零码退出，可直接当 CI 门禁：

1. 分页/筛选延迟（游标分页，已有索引）；
2. 检索延迟（当前实现用 instr() 子串匹配，无 FTS 索引，全表扫描）；
3. 打开数据库到首屏可用的耗时（启动的存储侧成本）。

`--pid <PID>` 可额外采样一个正在运行的 MedCore 进程的 CPU 占用，
用于验证"空载 CPU < 2%"这条验收标准。

用法：
    python3 scripts/benchmark-storage.py            # 跑基准 + 门禁
    python3 scripts/benchmark-storage.py --pid 1234 # 顺带采样该进程 CPU
"""
import argparse
import hashlib
import json
import pathlib
import random
import sqlite3
import statistics
import subprocess
import sys
import tempfile
import time

# 门禁阈值。放宽到基线的数倍，只拦截数量级退化（例如误删索引、退回全表扫描）。
GATES = {
    "page_p95_ms": 2.0,
    "filter_p95_ms": 5.0,
    "search_p95_ms": 400.0,
    "open_ms": 1500.0,
}

parser = argparse.ArgumentParser()
parser.add_argument("--pid", type=int, default=None, help="采样该进程的 CPU 占用")
parser.add_argument("--rows", type=int, default=1_000_000)
parser.add_argument("--skip-build", action="store_true", help="复用上次数据库（调试用）")
parser.add_argument("--fts", action="store_true", help="额外测量 FTS5 trigram 索引的建索引成本与检索收益")
args = parser.parse_args()

root = pathlib.Path(tempfile.mkdtemp(prefix="medcore-million-"))
db_path = root / "synthetic.sqlite"
db = sqlite3.connect(db_path)
db.executescript(
    """PRAGMA journal_mode=WAL;
CREATE TABLE questions(id INTEGER PRIMARY KEY,textbook TEXT,prompt TEXT,options TEXT,answer INTEGER,explanation TEXT,chapter TEXT,knowledge TEXT,kind TEXT,difficulty INTEGER,stem_hash TEXT UNIQUE);
CREATE INDEX scope_page ON questions(chapter,kind,difficulty,id);
"""
)

started = time.perf_counter()
for start in range(1, args.rows + 1, 10000):
    rows = []
    for i in range(start, min(start + 10000, args.rows + 1)):
        prompt = f"合成性能测试题目 {i}，仅用于存储基准，不作为医学内容。"
        rows.append(
            (
                i,
                "合成教材",
                prompt,
                '["a","b"]',
                0,
                "合成解析",
                f"第{i % 10}章",
                f"知识点{i % 1000}",
                "单选",
                i % 5 + 1,
                hashlib.sha256(prompt.encode()).hexdigest(),
            )
        )
    db.executemany("INSERT INTO questions VALUES(?,?,?,?,?,?,?,?,?,?,?)", rows)
    db.commit()
db.execute("PRAGMA wal_checkpoint(TRUNCATE)")
build_seconds = time.perf_counter() - started


def measure(sql, params):
    values = []
    for query_args in params:
        begin = time.perf_counter()
        db.execute(sql, query_args).fetchall()
        values.append((time.perf_counter() - begin) * 1000)
    ordered = sorted(values)
    return {
        "p50_ms": round(statistics.median(values), 3),
        "p95_ms": round(ordered[int(len(ordered) * 0.95)], 3),
        "max_ms": round(max(values), 3),
    }


rng = random.Random(42)
page_sql = "SELECT id,textbook,prompt,options,answer,explanation FROM questions WHERE id>? ORDER BY id LIMIT 50"
filter_sql = "SELECT id,prompt FROM questions WHERE chapter=? AND kind=? AND difficulty=? AND id>? ORDER BY id LIMIT 50"
# 与 MedCore 现有检索一致：instr() 子串匹配，无 FTS 索引。
search_sql = "SELECT id,prompt FROM questions WHERE instr(prompt,?)>0 ORDER BY id LIMIT 50"

page = measure(page_sql, [(rng.randrange(999900),) for _ in range(1000)])
scope = measure(filter_sql, [(f"第{i % 10}章", "单选", i % 5 + 1, rng.randrange(999000)) for i in range(1000)])
# 检索词命中率约 1/10000，模拟长尾医学词条；避免全部命中导致测量失真。
search = measure(search_sql, [(f"题目 {rng.randrange(1, args.rows)}",) for _ in range(200)])

# 启动成本：重新打开数据库并取第一页。
open_started = time.perf_counter()
fresh = sqlite3.connect(db_path)
fresh.execute("PRAGMA journal_mode=WAL").fetchall()
fresh.execute(page_sql, (0,)).fetchall()
open_ms = (time.perf_counter() - open_started) * 1000
fresh.close()

fts = None
if args.fts:
    base_bytes = db_path.stat().st_size
    index_started = time.perf_counter()
    db.execute("CREATE VIRTUAL TABLE IF NOT EXISTS search_fts USING fts5(prompt, tokenize='trigram')")
    db.execute("INSERT INTO search_fts(rowid, prompt) SELECT id, prompt FROM questions")
    db.commit()
    build_ms = (time.perf_counter() - index_started) * 1000
    # 罕见词：只命中一行，instr 必须扫完全表，最能体现索引价值。
    rare = f"题目 {max(1, args.rows // 3)}"
    fts_query = "SELECT rowid FROM search_fts WHERE search_fts MATCH ? LIMIT 50"
    instr_query = search_sql
    rare_instr = measure(instr_query, [(rare,)] * 20)
    rare_fts = measure(fts_query, [(f'"{rare}"',)] * 20)
    total = db.execute("SELECT count(*) FROM search_fts").fetchone()[0]
    fts = {
        "build_ms": round(build_ms, 1),
        "indexed_rows": total,
        "rare_term": rare,
        "instr": rare_instr,
        "trigram": rare_fts,
        "speedup_p95": round(rare_instr["p95_ms"] / max(rare_fts["p95_ms"], 0.001), 1),
        "database_bytes_with_index": db_path.stat().st_size,
        # 索引体积会显著影响包体积，必须可观测。
        "index_overhead_bytes": db_path.stat().st_size - base_bytes,
    }

cpu = None
if args.pid:
    samples = []
    for _ in range(10):
        try:
            output = subprocess.run(
                ["ps", "-o", "%cpu=", "-p", str(args.pid)],
                capture_output=True, text=True, check=True,
            ).stdout.strip()
            samples.append(float(output))
        except Exception:
            break
        time.sleep(0.5)
    if samples:
        cpu = {"samples": len(samples), "mean_percent": round(statistics.mean(samples), 2),
               "max_percent": round(max(samples), 2)}

results = {
    "page_p95_ms": page["p95_ms"],
    "filter_p95_ms": scope["p95_ms"],
    "search_p95_ms": search["p95_ms"],
    "open_ms": round(open_ms, 2),
}
failures = [f"{key}={value} > gate {GATES[key]}" for key, value in results.items() if value > GATES[key]]

report = {
    "rows": args.rows,
    "chapter_count": 10,
    "database_bytes": db_path.stat().st_size,
    "build_seconds": round(build_seconds, 2),
    "page_1000_queries": page,
    "filter_1000_queries": scope,
    "search_200_queries": search,
    "open_ms": results["open_ms"],
    "idle_cpu": cpu,
    "fts": fts,
    "gates": GATES,
    "gate_results": results,
    "gate_passed": not failures,
    "gate_failures": failures,
    "page_plan": db.execute("EXPLAIN QUERY PLAN " + page_sql, (500000,)).fetchall(),
    "filter_plan": db.execute("EXPLAIN QUERY PLAN " + filter_sql, ("第0章", "单选", 1, 500000)).fetchall(),
    "search_plan": db.execute("EXPLAIN QUERY PLAN " + search_sql, ("题目 500000",)).fetchall(),
    "limits": "Warm local SQLite baseline only; excludes UI, package validation, network, full-text search and paper generation.",
}

path = pathlib.Path("docs/Storage-Benchmark.json")
path.write_text(json.dumps(report, ensure_ascii=False, indent=2) + "\n")
print(json.dumps({key: report[key] for key in
                  ("rows", "build_seconds", "page_1000_queries", "filter_1000_queries",
                   "search_200_queries", "open_ms", "idle_cpu", "gate_passed", "gate_failures")},
                 ensure_ascii=False, indent=2))
print("Temporary fixture:", root)
if failures:
    print("BENCH GATE FAILED:", "; ".join(failures), file=sys.stderr)
    sys.exit(1)
print("BENCH GATE PASSED")
