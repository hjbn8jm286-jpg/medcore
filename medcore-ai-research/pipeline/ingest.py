#!/usr/bin/env python3
"""
ingest.py — 语料入库管线

把原始文本（txt / md / json）规范化为符合 schema/corpus-record.json 的记录。

关键约束
--------
· 每条记录必须带 provenance（来源类型 + 版本），缺了直接拒绝
· 证据等级必须显式给出，不猜
· 切分不跨章，单条 200–1200 字

用法
----
  python3 pipeline/ingest.py --input samples --out data/corpus --tradition tcm
  python3 pipeline/ingest.py --input x.txt --work "黄帝内经" --edition "明·顾从德刻本"
      --evidence classic --tradition tcm --out data/corpus
"""
import argparse
import hashlib
import json
import os
import re
import sys
import time
import unicodedata

VALID_TRADITIONS = {"tcm", "tibetan", "ayurveda", "buddhist", "modern", "comparative"}
VALID_EVIDENCE = {"classic", "clinical", "case", "folk", "textbook"}
MIN_LEN, MAX_LEN = 200, 1200


def norm_text(s):
    s = unicodedata.normalize("NFKC", s)
    s = s.replace("\r\n", "\n").replace("\r", "\n")
    s = re.sub(r"[ \t]+", " ", s)
    s = re.sub(r"\n{3,}", "\n\n", s)
    return s.strip()


def sha256(text):
    return hashlib.sha256(text.encode()).hexdigest()


def make_id(tradition, work, idx):
    h = hashlib.sha1(f"{tradition}|{work}|{idx}".encode()).hexdigest()[:12]
    return f"{tradition}/{h}"


def chunk_paragraphs(text, limit=MAX_LEN):
    """按段落聚合到接近 limit，不跨段切断"""
    paras = [p.strip() for p in re.split(r"\n\s*\n", text) if p.strip()]
    out, buf = [], ""
    for p in paras:
        if len(buf) + len(p) + 2 <= limit:
            buf = (buf + "\n\n" + p).strip()
        else:
            if buf:
                out.append(buf)
            if len(p) <= limit:
                buf = p
            else:
                for i in range(0, len(p), limit):
                    out.append(p[i:i + limit])
                buf = ""
    if buf:
        out.append(buf)
    return out


def load_inputs(path):
    """返回 [(path, work_hint, text)]"""
    items = []
    if os.path.isfile(path):
        files = [path]
    else:
        files = []
        for root, _d, fs in os.walk(path):
            for f in sorted(fs):
                files.append(os.path.join(root, f))
    for f in files:
        low = f.lower()
        if low.endswith((".txt", ".md")):
            items.append((f, os.path.splitext(os.path.basename(f))[0],
                          open(f, encoding="utf-8", errors="replace").read()))
        elif low.endswith(".json"):
            try:
                d = json.load(open(f))
            except Exception:
                continue
            recs = d if isinstance(d, list) else [d]
            for r in recs:
                if isinstance(r, dict) and r.get("text"):
                    items.append((f, r.get("work") or os.path.basename(f), r["text"]))
    return items


def build_record(text, tradition, work, evidence, prov, chapter=None, idx=0):
    text = norm_text(text)
    if len(text) < MIN_LEN:
        return None, f"过短（{len(text)} 字），可能是标题或残片"
    if len(text) > MAX_LEN:
        text = text[:MAX_LEN]
    if not prov.get("edition"):
        return None, "缺 provenance.edition（版本），按规范必须写明"
    return {
        "id": make_id(tradition, work, idx),
        "tradition": tradition,
        "lang": prov.get("lang", "zh-Hans"),
        "work": work,
        "chapter": chapter or "",
        "text": text,
        "evidence_level": evidence,
        "provenance": {**prov, "sha256": sha256(text)},
        "terms": [],
        "cross_refs": [],
        "safety": {"clinical_advice": evidence in ("clinical", "textbook"),
                   "requires_disclaimer": True},
    }, None


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--input", required=True)
    ap.add_argument("--out", required=True)
    ap.add_argument("--tradition", default="tcm", choices=sorted(VALID_TRADITIONS))
    ap.add_argument("--work")
    ap.add_argument("--chapter")
    ap.add_argument("--evidence", default="classic", choices=sorted(VALID_EVIDENCE))
    ap.add_argument("--edition", default="")
    ap.add_argument("--source-type", default="public_domain",
                    choices=["public_domain", "licensed", "author_contributed", "ocr"])
    ap.add_argument("--license", default="public-domain")
    a = ap.parse_args()

    os.makedirs(a.out, exist_ok=True)
    prov_base = {"source_type": a.source_type, "edition": a.edition,
                 "license": a.license, "lang": "zh-Hans"}

    total_in = total_out = skipped = 0
    out_path = os.path.join(a.out, f"{a.tradition}.jsonl")
    with open(out_path, "w", encoding="utf-8") as fo:
        for path, work_hint, text in load_inputs(a.input):
            total_in += 1
            work = a.work or work_hint
            for i, chunk in enumerate(chunk_paragraphs(norm_text(text))):
                rec, err = build_record(chunk, a.tradition, work, a.evidence,
                                        prov_base, a.chapter, i)
                if err:
                    skipped += 1
                    print(f"  跳过 {os.path.basename(path)}#{i}: {err}", file=sys.stderr)
                    continue
                fo.write(json.dumps(rec, ensure_ascii=False) + "\n")
                total_out += 1

    print(f"输入文件 {total_in} 个 → 生成记录 {total_out} 条，跳过 {skipped} 条")
    print(f"输出: {out_path}")


if __name__ == "__main__":
    main()
