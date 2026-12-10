#!/usr/bin/env python3
"""
retrieve.py — 语料检索（BM25，中文字符二元组 + 单字）

不依赖第三方库。用于给模型提供「有出处的上下文」。

用法
----
  python3 infer/retrieve.py --query "桂枝汤主治什么" --top 5
"""
import argparse, glob, json, math, os, re, sys
from collections import Counter, defaultdict

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CORPUS = os.path.join(ROOT, "data", "corpus")


def tokens(s):
    s = re.sub(r"\s+", "", s)
    chars = list(s)
    bigrams = [s[i:i+2] for i in range(len(s) - 1)]
    return chars + bigrams


class Index:
    def __init__(self, corpus_dir=CORPUS):
        self.docs = []
        for f in sorted(glob.glob(os.path.join(corpus_dir, "*.jsonl"))):
            for line in open(f, encoding="utf-8"):
                line = line.strip()
                if line:
                    self.docs.append(json.loads(line))
        self.postings = defaultdict(list)
        self.df = Counter()
        self.len = {}
        for i, d in enumerate(self.docs):
            tf = Counter(tokens(d["text"] + " " + d["work"] + " " + (d.get("chapter") or "")))
            self.len[i] = sum(tf.values()) or 1
            for t, c in tf.items():
                self.postings[t].append((i, c))
                self.df[t] += 1
        self.avg_len = sum(self.len.values()) / max(1, len(self.len))
        self.N = len(self.docs)
        self.entities = self.load_entities()
        self.works = sorted({d["work"] for d in self.docs}, key=len, reverse=True)

    def load_entities(self):
        """从知识图谱读实体名，用于查询里的实体加权"""
        g = os.path.join(ROOT, "kg", "graph.json")
        names = set()
        if os.path.exists(g):
            for n in json.load(open(g)).get("nodes", []):
                if n["type"] in ("formula", "herb", "syndrome") and len(n["name"]) >= 2:
                    names.add(n["name"])
        return names

    def search(self, query, top=5):
        q = tokens(query)
        scores = defaultdict(float)
        k1, b = 1.5, 0.75
        for t in q:
            plist = self.postings.get(t)
            if not plist:
                continue
            idf = math.log(1 + (self.N - self.df[t] + 0.5) / (self.df[t] + 0.5))
            for i, tf in plist:
                denom = tf + k1 * (1 - b + b * self.len[i] / self.avg_len)
                scores[i] += idf * tf * (k1 + 1) / denom
        # 实体加权：查询里出现的方名/药名/证候，命中者大幅加分
        ents = [e for e in self.entities if e in query]
        if ents:
            for i, d in enumerate(self.docs):
                body = d["text"] + d["work"] + (d.get("chapter") or "")
                hit = sum(1 for e in ents if e in body)
                if hit:
                    scores[i] += 8.0 * hit
        # 作品加权：查询里点名某书（如《伤寒论》），该书条目大幅加分
        for i, d in enumerate(self.docs):
            if d["work"] and d["work"] in query:
                scores[i] += 15.0
        ranked = sorted(scores.items(), key=lambda x: -x[1])[:top]
        out = []
        for i, s in ranked:
            d = self.docs[i]
            out.append({"score": round(s, 3), "id": d["id"], "work": d["work"],
                        "chapter": d.get("chapter", ""),
                        "tradition": d["tradition"],
                        "evidence_level": d["evidence_level"],
                        "provenance": d.get("provenance", {}),
                        "text": d["text"][:400]})
        return out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--query", required=True)
    ap.add_argument("--top", type=int, default=5)
    ap.add_argument("--corpus", default=CORPUS)
    a = ap.parse_args()
    idx = Index(a.corpus)
    for r in idx.search(a.query, a.top):
        print(f"[{r['score']}] {r['work']}·{r['chapter']} ({r['evidence_level']})")
        print(f"    {r['text'][:80]}")


if __name__ == "__main__":
    main()
