#!/usr/bin/env python3
"""
ingest_tibetan.py — 藏文语料入库

藏文没有中文标点，且 OCR 常混入库藏号/拉丁噪声，所以单独处理：
  · 按行过滤（藏文字符占比 >= 50% 且长度 >= 10）
  · 以 །（shad，藏文句点）切分，聚合成 60–900 字符的块

用法
----
  python3 pipeline/ingest_tibetan.py --id tibetan_rgyud_bzhi --work "རྒྱུད་བཞི།" \
      --edition "18世纪刻本翻印（BDRC W30137）"
"""
import argparse, hashlib, json, os, sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
RAW = os.path.join(ROOT, "data", "raw")
CORPUS = os.path.join(ROOT, "data", "corpus")
MIN_LEN, MAX_LEN = 60, 900


def is_tibetan(ch):
    return "\u0f00" <= ch <= "\u0fff"


def clean_lines(text):
    out = []
    for ln in text.splitlines():
        s = ln.strip()
        if len(s) < 10:
            continue
        bo = sum(1 for c in s if is_tibetan(c))
        if bo / len(s) < 0.5:
            continue
        out.append(s)
    return out


def chunk(lines):
    chunks, buf = [], ""
    for ln in lines:
        for seg in ln.split("།"):
            seg = seg.strip()
            if not seg:
                continue
            piece = seg + "།"
            if len(buf) + len(piece) <= MAX_LEN:
                buf += piece
            else:
                if len(buf) >= MIN_LEN:
                    chunks.append(buf)
                buf = piece
    if len(buf) >= MIN_LEN:
        chunks.append(buf)
    return chunks


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--id", required=True)
    ap.add_argument("--work", required=True)
    ap.add_argument("--edition", required=True)
    ap.add_argument("--license", default="public-domain")
    a = ap.parse_args()

    src = os.path.join(RAW, f"{a.id}.txt")
    text = open(src, encoding="utf-8", errors="replace").read()
    lines = clean_lines(text)
    chunks = chunk(lines)
    print(f"{a.id}: 有效行 {len(lines)} → {len(chunks)} 条")

    os.makedirs(CORPUS, exist_ok=True)
    out = os.path.join(CORPUS, "tibetan.jsonl")
    existing = set()
    if os.path.exists(out):
        for line in open(out, encoding="utf-8"):
            line = line.strip()
            if line:
                existing.add(json.loads(line)["id"])
    added = 0
    with open(out, "a", encoding="utf-8") as f:
        for i, ch in enumerate(chunks):
            rid = f"tibetan/{a.id}/{i:05d}"
            if rid in existing:
                continue
            f.write(json.dumps({
                "id": rid, "tradition": "tibetan", "lang": "bo",
                "work": a.work, "chapter": "", "section_type": "clause",
                "text": ch, "evidence_level": "classic",
                "provenance": {"source_type": "public_domain", "edition": a.edition,
                               "license": a.license, "tier": "open",
                               "url": "https://archive.org/details/bdrc-W30137",
                               "sha256": hashlib.sha256(ch.encode()).hexdigest()},
                "terms": [], "cross_refs": [],
                "safety": {"clinical_advice": False, "requires_disclaimer": True},
            }, ensure_ascii=False) + "\n")
            added += 1
    print(f"写入 {out}（新增 {added} 条）")


if __name__ == "__main__":
    main()
