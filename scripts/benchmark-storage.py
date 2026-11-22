"""Synthetic SQLite baseline; not medical content or end-to-end UI certification."""
import hashlib, json, pathlib, random, sqlite3, statistics, tempfile, time
root = pathlib.Path(tempfile.mkdtemp(prefix='medcore-million-'))
db = sqlite3.connect(root / 'synthetic.sqlite')
db.executescript('''PRAGMA journal_mode=WAL;
CREATE TABLE questions(id INTEGER PRIMARY KEY,textbook TEXT,prompt TEXT,options TEXT,answer INTEGER,explanation TEXT,chapter TEXT,knowledge TEXT,kind TEXT,difficulty INTEGER,stem_hash TEXT UNIQUE);
CREATE INDEX scope_page ON questions(chapter,kind,difficulty,id);
''')
started = time.perf_counter()
for start in range(1, 1_000_001, 10000):
    rows = []
    for i in range(start, start+10000):
        prompt = f'合成性能测试题目 {i}，仅用于存储基准，不作为医学内容。'
        rows.append((i,'合成教材',prompt,'["a","b"]',0,'合成解析',f'第{i%10}章',f'知识点{i%1000}','单选',i%5+1,hashlib.sha256(prompt.encode()).hexdigest()))
    db.executemany('INSERT INTO questions VALUES(?,?,?,?,?,?,?,?,?,?,?)',rows)
    db.commit()
db.execute('PRAGMA wal_checkpoint(TRUNCATE)')
build_seconds = time.perf_counter() - started
rng = random.Random(42)
def measure(sql, params):
    values=[]
    for args in params:
        start=time.perf_counter(); db.execute(sql,args).fetchall(); values.append((time.perf_counter()-start)*1000)
    return {'p50_ms':round(statistics.median(values),3),'p95_ms':round(sorted(values)[int(len(values)*.95)],3),'max_ms':round(max(values),3)}
page_sql='SELECT id,textbook,prompt,options,answer,explanation FROM questions WHERE id>? ORDER BY id LIMIT 50'
filter_sql='SELECT id,prompt FROM questions WHERE chapter=? AND kind=? AND difficulty=? AND id>? ORDER BY id LIMIT 50'
report={'rows':1_000_000,'chapter_count':10,'rows_per_chapter':100_000,'database_bytes':(root/'synthetic.sqlite').stat().st_size,'build_seconds':round(build_seconds,2),'page_1000_queries':measure(page_sql,[(rng.randrange(999900),) for _ in range(1000)]),'filter_1000_queries':measure(filter_sql,[(f'第{i%10}章','单选',i%5+1,rng.randrange(999000)) for i in range(1000)]),'page_plan':db.execute('EXPLAIN QUERY PLAN '+page_sql,(500000,)).fetchall(),'filter_plan':db.execute('EXPLAIN QUERY PLAN '+filter_sql,('第0章','单选',1,500000)).fetchall(),'limits':'Warm local SQLite baseline only; excludes UI, package validation, network, full-text search and paper generation.'}
path=pathlib.Path('docs/Storage-Benchmark.json');path.write_text(json.dumps(report,ensure_ascii=False,indent=2)+'\n')
print(json.dumps(report,ensure_ascii=False,indent=2))
print('Temporary fixture:',root)
