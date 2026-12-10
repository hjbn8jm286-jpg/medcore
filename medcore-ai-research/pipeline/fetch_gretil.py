#!/usr/bin/env python3
"""
fetch_gretil.py — 抓取 GRETIL 梵文医典（天城体/IAST 转写）

GRETIL 的许可逐文件不同，脚本会读取 TEI 头里的 <licence target="...">：
  · CC BY*       → 收录，tier=open
  · CC BY-NC*    → 收录，tier=noncommercial（衍生数据须遵守 NC-SA）
  · 无许可声明   → 拒绝

直接产出 data/corpus/ayurveda.jsonl（记录结构与其他体系一致）。

用法
----
  python3 pipeline/fetch_gretil.py --url <xml> --work "Carakasaṃhitā" \
      --edition "GRETIL TEI (Hellwig)"
"""
import argparse
import hashlib
import json
import os
import re
import sys
import time
import urllib.request

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
RAW = os.path.join(ROOT, "data", "raw")
CORPUS = os.path.join(ROOT, "data", "corpus")
UA = "MedCoreAIResearch/0.1 (research; local)"
MIN_LEN, MAX_LEN = 60, 900


def fetch(url, proxy, timeout=120):
    handlers = []
    if proxy:
        handlers.append(urllib.request.ProxyHandler({"http": proxy, "https": proxy}))
    op = urllib.request.build_opener(*handlers)
    req = urllib.request.Request(url, headers={"User-Agent": UA})
    return op.open(req, timeout=timeout).read().decode("utf-8", "replace")


def parse_license(xml):
    m = re.search(r'<licence[^>]*target="([^"]+)"', xml)
    url = m.group(1) if m else ""
    avail = re.search(r"<availability[^>]*>(.*?)</availability>", xml, re.S)
    text = re.sub(r"\s+", " ", re.sub(r"<[^>]+>", "", avail.group(1))).strip() if avail else ""
    if not url and not text:
        return None, "", ""
    tier = "open"
    if "nc" in url.lower() or "noncommercial" in text.lower() or "non-commercial" in text.lower():
        tier = "noncommercial"
    lic_name = url.rstrip("/").split("/")[-2:] if url else []
    name = " ".join(lic_name).replace("licenses", "").strip() or "custom"
    return {"url": url, "name": f"CC {name.upper()}" if "creativecommons" in url else url,
            "text": text[:300]}, tier, url


def extract_text(xml):
    body = re.search(r"<text[^>]*>(.*?)</text>", xml, re.S)
    t = body.group(1) if body else xml
    t = re.sub(r"<[^>]+>", "", t)
    t = re.sub(r"[ \t]+", " ", t)
    return re.sub(r"\n\s*\n+", "\n\n", t).strip()


def split_records(text):
    """按空行/双斜杠断句，聚合成 60–900 字符的块"""
    lines = [ln.strip() for ln in text.splitlines() if ln.strip()]
    chunks, buf = [], ""
    for ln in lines:
        if len(buf) + len(ln) + 1 <= MAX_LEN:
            buf = (buf + "\n" + ln).strip()
        else:
            if len(buf) >= MIN_LEN:
                chunks.append(buf)
            buf = ln if len(ln) <= MAX_LEN else ""
            while len(ln) > MAX_LEN and not buf:
                chunks.append(ln[:MAX_LEN]); ln = ln[MAX_LEN:]
                buf = ln
    if len(buf) >= MIN_LEN:
        chunks.append(buf)
    return chunks


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--url", required=True)
    ap.add_argument("--work", required=True)
    ap.add_argument("--edition", required=True)
    ap.add_argument("--proxy", default="http://127.0.0.1:9981")
    ap.add_argument("--id", default=None)
    a = ap.parse_args()

    bid = a.id or re.sub(r"[^a-z0-9]+", "_", a.work.lower())[:30]
    xml = fetch(a.url, a.proxy)
    lic, tier, lic_url = parse_license(xml)
    if not lic:
        print(f"❌ {a.work}: 无许可声明，拒绝", file=sys.stderr); sys.exit(2)
    print(f"许可: {lic['name']}  tier={tier}")
    print(f"  声明: {lic['text'][:160]}")

    text = extract_text(xml)
    os.makedirs(RAW, exist_ok=True)
    open(os.path.join(RAW, f"gretil_{bid}.txt"), "w", encoding="utf-8").write(text)
    chunks = split_records(text)
    print(f"正文 {len(text)} 字符 → {len(chunks)} 条")

    os.makedirs(CORPUS, exist_ok=True)
    out = os.path.join(CORPUS, "ayurveda.jsonl")
    existing = set()
    if os.path.exists(out):
        for line in open(out, encoding="utf-8"):
            line = line.strip()
            if line:
                existing.add(json.loads(line)["id"])
    added = 0
    with open(out, "a", encoding="utf-8") as f:
        for i, ch in enumerate(chunks):
            rid = f"ayurveda/{bid}/{i:05d}"
            if rid in existing:
                continue
            rec = {
                "id": rid, "tradition": "ayurveda", "lang": "sa",
                "work": a.work, "chapter": "", "section_type": "clause",
                "text": ch, "evidence_level": "classic",
                "provenance": {
                    "source_type": "public_domain" if tier == "open" else "licensed",
                    "edition": a.edition, "license": lic["name"],
                    "license_url": lic_url, "tier": tier,
                    "url": a.url, "sha256": hashlib.sha256(ch.encode()).hexdigest(),
                },
                "terms": [], "cross_refs": [],
                "safety": {"clinical_advice": False, "requires_disclaimer": True},
            }
            f.write(json.dumps(rec, ensure_ascii=False) + "\n")
            added += 1
    print(f"写入 {out}（新增 {added} 条）")


if __name__ == "__main__":
    main()
