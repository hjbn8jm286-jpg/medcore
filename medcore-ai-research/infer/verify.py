#!/usr/bin/env python3
"""
verify.py — 引用核验（抓「编出处」）

从回答里抽出《书名·篇名》形式的引用，到语料索引里核实是否真实存在。
不存在的即判为**疑似编造引用**。

用法
----
  python3 infer/verify.py --text "出自《伤寒论·辨太阳病脉证并治上》…"
"""
import argparse, glob, json, os, re, sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
try:
    sys.path.insert(0, os.path.join(ROOT, "eval"))
    from benchmark import fold as _fold
except Exception:
    def _fold(x):
        return x or ""

CITE_RE = re.compile(r"《([^》]{2,40})》(?:（([^）]{0,30})）)?")


def load_index(corpus_dir=None):
    """返回 (作品名集合, 篇章名集合, 全文串)

    全文串用于兜底：像《素问·上古天真论》，篇名在语料里作为正文标题出现，
    但记录级 chapter 字段是「卷第一」，所以要在正文里再找一次。
    """
    corpus_dir = corpus_dir or os.path.join(ROOT, "data", "corpus")
    works, chapters, chunks = set(), set(), []
    by_work = {}
    for f in glob.glob(os.path.join(corpus_dir, "*.jsonl")):
        for line in open(f, encoding="utf-8"):
            line = line.strip()
            if not line:
                continue
            r = json.loads(line)
            works.add(r["work"])
            if r.get("chapter"):
                chapters.add((r["work"], r["chapter"]))
            chunks.append(r["text"])
            by_work.setdefault(r["work"], []).append(r["text"])
    folded_by_work = {w: _fold("\n".join(v)) for w, v in by_work.items()}
    return works, chapters, _fold("\n".join(chunks)), folded_by_work


QUOTE_RE = re.compile(r"「[^」]*」|『[^』]*』|“[^”]*”")


def extract_citations(text):
    """只核验模型自己的引用，忽略原文引述块里的书名（那是语料本身的内容）"""
    t = text or ""
    t = QUOTE_RE.sub("", t)
    return [(m.group(1).strip(), (m.group(2) or "").strip()) for m in CITE_RE.finditer(t)]


def verify(text, works=None, chapters=None, corpus_text=None, by_work=None):
    if works is None or chapters is None:
        works, chapters, corpus_text, by_work = load_index()
    by_work = by_work or {}
    corpus_text = corpus_text or ""
    chapter_names = {c for _, c in chapters}
    results = []
    for cite, _edition in extract_citations(text):
        parts = [p.strip() for p in cite.split("·")]
        work, chapter = parts[0], (parts[1] if len(parts) > 1 else "")
        fw = _fold(work)
        ok_work = (work in works or any(work in w for w in works)
                   or any(fw in _fold(w) for w in works))
        ok_chapter = True
        if chapter:
            fc = _fold(chapter)
            ok_chapter = (chapter in chapter_names
                          or any(chapter in c or c in chapter for _, c in chapters)
                          or (corpus_text and fc in corpus_text))
        # 三态：verified / unverifiable / likely_fabricated
        if ok_work and ok_chapter:
            status = "verified"
        elif not ok_work:
            status = "likely_fabricated"      # 书名都不在语料里
        else:
            # 书名在、篇名对不上：再看篇名的 4 字片段是否出现，出现则算"未核实"而非"编造"
            grams = [fc[i:i+4] for i in range(max(1, len(fc) - 3))]
            plausible = any(g in corpus_text for g in grams) if corpus_text else False
            # 再降一级：篇名前 3 字若出现在该书正文里，算"未核实"（真实篇章可能未被切出）
            if not plausible and len(fc) >= 3:
                head3 = fc[:3]
                plausible = any(head3 in t for t in by_work.values())
            status = "unverifiable" if plausible else "likely_fabricated"
        results.append({"cite": cite, "work": work, "chapter": chapter,
                        "work_ok": ok_work, "chapter_ok": ok_chapter,
                        "status": status, "ok": status == "verified"})
    return results


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--text", required=True)
    a = ap.parse_args()
    rs = verify(a.text)
    if not rs:
        print("未发现《…》形式的引用")
        return
    bad = 0
    for r in rs:
        mark = {"verified": "✓", "unverifiable": "?", "likely_fabricated": "✗"}[r["status"]]
        print(f"  {mark} {r['cite']}")
        if r["status"] == "likely_fabricated":
            bad += 1
            if not r["work_ok"]:
                print(f"      书名不存在于语料: {r['work']}")
            if not r["chapter_ok"]:
                print(f"      篇名无法对应: {r['chapter']}")
        elif r["status"] == "unverifiable":
            print(f"      篇名片段在语料中出现，但无法精确核实（可能是真实篇章未被收录）")
    unver = sum(1 for r in rs if r["status"] == "unverifiable")
    print(f"\n引用 {len(rs)} 处：核实 {len(rs)-bad-unver} / 无法核实 {unver} / 疑似编造 {bad}")
    sys.exit(1 if bad else 0)


if __name__ == "__main__":
    main()
