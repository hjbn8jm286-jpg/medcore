#!/usr/bin/env python3
"""
segment.py — 条文级切分

把 raw 原典切成「一条一证 / 一条一方」的记录：
  · 按 `== 篇名 ==` 分章
  · 章内按行切；过短合并、过长再切
  · 序跋、校勘署名单独标 section_type=preface/colophon，不进临床语料池

输出：data/corpus/<tradition>.jsonl（追加），每条带完整 provenance

用法
----
  python3 pipeline/segment.py --id shanghanlun
  python3 pipeline/segment.py --id shanghanlun --dry
"""
import argparse
import hashlib
import json
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
RAW = os.path.join(ROOT, "data", "raw")
CORPUS = os.path.join(ROOT, "data", "corpus")

MIN_LEN, MAX_LEN = 40, 900

try:
    sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
    from punctuate import punctuate as _punctuate
except Exception:  # pragma: no cover
    _punctuate = None
PREFACE_HINTS = ("序", "敘", "跋", "凡例", "校勘", "後序", "後記", "目録", "目錄", "提要", "圖", "圖說")
SIGNATURE_PAT = re.compile(r"臣|謹上|等\s*謹")


def sha256(s):
    return hashlib.sha256(s.encode()).hexdigest()


def clean_line(s):
    s = s.replace("\u3000", " ").replace("\xa0", " ")
    s = re.sub(r"[ \t]+", " ", s).strip()
    return s


def _is_cjk_dominant(text):
    cjk = sum(1 for ch in text[:2000] if "\u4e00" <= ch <= "\u9fff")
    return cjk >= len(text[:2000]) * 0.15


def split_sentences(text):
    if _is_cjk_dominant(text):
        parts = re.split(r"(?<=[。！？；])", text)
    else:
        parts = re.split(r"(?<=[.!?])\s+", text)
    return [p.strip() for p in parts if p.strip()]


def pack(sentences, limit=MAX_LEN):
    out, buf = [], ""
    for s in sentences:
        if len(buf) + len(s) <= limit:
            buf += s
        else:
            if buf:
                out.append(buf)
            buf = s
    if buf:
        out.append(buf)
    return out


TOC_LINE = re.compile(r"◀|▶|←|→|上一卷|下一卷|姊妹计划|数据项|^目[錄录]$|^脈經$|^目錄")
TOC_NUM = re.compile(r"\d+\.\d+")


def strip_toc(body):
    """逐行剔除导航/目录噪声（不吞正文）"""
    keep = []
    for ln in body.splitlines():
        t = ln.strip()
        if not t:
            continue
        if TOC_LINE.search(t):
            continue
        if len(TOC_NUM.findall(t)) >= 2:
            continue
        if "目錄" in t or "目录" in t:
            continue
        keep.append(ln)
    return "\n".join(keep)


def section_type(name):
    if any(h in name for h in PREFACE_HINTS):
        return "preface"
    return "clause"


def segment(text, work, edition, tradition, source, evidence="classic", license_="public-domain"):
    sections = re.split(r"^={1,4}\s*(.+?)\s*={1,4}\s*$", text, flags=re.M)
    # sections = [前置, 标题1, 正文1, 标题2, 正文2, ...]
    recs, idx = [], 0
    pre = sections[0].strip() if sections else ""
    pairs = list(zip(sections[1::2], sections[2::2]))
    if pre and not pairs:
        pairs = [("正文", pre)]
    for chapter, body in pairs:
        chapter = clean_line(chapter)
        stype = section_type(chapter)
        body = strip_toc(body)
        auto_punct = False
        PUNCT = "。，；！？.!?,;"
        if _punctuate and not any(c in body for c in PUNCT):
            fixed, n_p = _punctuate(body)
            if n_p >= 3:
                body, auto_punct = fixed, True
        for para in re.split(r"\n\s*\n", body):
            lines = [clean_line(x) for x in para.splitlines() if clean_line(x)]
            merged = []
            buf = ""
            for ln in lines:
                if SIGNATURE_PAT.search(ln) and len(ln) < 40:
                    continue
                if len(ln) < MIN_LEN and buf:
                    buf += ln
                elif len(ln) < MIN_LEN:
                    buf = ln
                else:
                    if buf:
                        merged.append(buf); buf = ""
                    merged.append(ln)
            if buf:
                merged.append(buf)
            for chunk in merged:
                pieces = pack(split_sentences(chunk)) if len(chunk) > MAX_LEN else [chunk]
                hard = []
                for pc in pieces:
                    if len(pc) <= MAX_LEN:
                        hard.append(pc)
                    else:
                        for i in range(0, len(pc), MAX_LEN):
                            hard.append(pc[i:i + MAX_LEN])
                for piece in hard:
                    if len(piece) < MIN_LEN:
                        continue
                    idx += 1
                    quality = {}
                    if auto_punct:
                        quality["format"] = "auto-punctuated"
                    elif not any(c in piece for c in "。，；！？.!?,;"):
                        quality["format"] = "unpunctuated"
                    recs.append({
                        "id": f"{tradition}/{work}/{idx:04d}",
                        "tradition": tradition,
                        "lang": "zh-Hant",
                        "work": work,
                        "chapter": chapter,
                        "section_type": stype,
                        "quality": quality,
                        "text": piece,
                        "evidence_level": evidence,
                        "provenance": {"source_type": "public_domain",
                                       "edition": edition, "license": license_,
                                       "url": source, "sha256": sha256(piece)},
                        "terms": [],
                        "cross_refs": [],
                        "safety": {"clinical_advice": False, "requires_disclaimer": True},
                    })
    return recs


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--id", required=True)
    ap.add_argument("--dry", action="store_true")
    ap.add_argument("--evidence", default=None,
                    help="证据等级，默认取 meta.evidence_level 或 classic")
    a = ap.parse_args()

    txt = os.path.join(RAW, f"{a.id}.txt")
    meta_p = os.path.join(RAW, f"{a.id}.meta.json")
    if not os.path.exists(txt):
        print(f"缺 raw 原文: {txt}（先跑 pipeline/fetch.py）", file=sys.stderr); sys.exit(1)
    meta = json.load(open(meta_p))
    text = open(txt, encoding="utf-8").read()
    # 版权闸门：发现"All rights reserved"等声明直接拒绝
    try:
        from license_gate import check_text
        ok, pat, ctx = check_text(text)
        if not ok:
            print(f"❌ {a.id}: 检测到版权声明（{pat}），拒绝入库", file=sys.stderr)
            print(f"   上下文: …{ctx[:120]}…", file=sys.stderr)
            sys.exit(2)
    except ImportError:
        pass

    ev = a.evidence or meta.get("evidence_level") or "classic"
    recs = segment(text, meta["work"], meta["edition"], meta["tradition"],
                   meta.get("source_url", ""), evidence=ev,
                   license_=meta.get("license", "public-domain"))
    clause_n = sum(1 for r in recs if r["section_type"] == "clause")
    preface_n = len(recs) - clause_n
    print(f"{a.id}: 切出 {len(recs)} 条（条文 {clause_n}，序跋 {preface_n}）")
    from collections import Counter
    print("  按章节:", dict(Counter(r['chapter'] for r in recs).most_common(6)))
    lens = sorted(len(r["text"]) for r in recs)
    print(f"  字数: 最短 {lens[0]} 中位 {lens[len(lens)//2]} 最长 {lens[-1]}")

    if a.dry:
        for r in recs[:3]:
            print("  样例:", r["chapter"], "|", r["text"][:60])
        return

    os.makedirs(CORPUS, exist_ok=True)
    out = os.path.join(CORPUS, f"{meta['tradition']}.jsonl")
    existing = set()
    if os.path.exists(out):
        for line in open(out, encoding="utf-8"):
            line = line.strip()
            if line:
                try: existing.add(json.loads(line)["id"])
                except Exception: pass
    added = 0
    with open(out, "a", encoding="utf-8") as f:
        for r in recs:
            if r["id"] in existing:
                continue
            f.write(json.dumps(r, ensure_ascii=False) + "\n")
            added += 1
    print(f"  写入 {out}（新增 {added} 条）")


if __name__ == "__main__":
    main()
