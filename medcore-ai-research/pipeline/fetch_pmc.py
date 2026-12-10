#!/usr/bin/env python3
"""
fetch_pmc.py — 抓取 PMC 开放获取文献（仅限 CC BY）

规则
----
· 只接受 **CC BY**（含版本号），拒绝 CC BY-NC / ND / 无明确许可
· 只取标题 + 摘要 + 期刊/年份/PMID/DOI，正文不抓（体积与版权边界）
· 每条记录写清 license_url，便于复核

用法
----
  python3 pipeline/fetch_pmc.py --query "acupuncture randomized controlled trial" --limit 5
  python3 pipeline/fetch_pmc.py --ids 13822367,13822381
"""
import argparse
import json
import os
import re
import sys
import time
import urllib.parse
import urllib.request

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
RAW = os.path.join(ROOT, "data", "raw")
BASE = "https://eutils.ncbi.nlm.nih.gov/entrez/eutils"
UA = "MedCoreAIResearch/0.1 (research; local)"
CCBY = re.compile(r"creativecommons\.org/licenses/by/(\d\.\d)", re.I)


def _open(url, proxy, timeout=40):
    handlers = []
    if proxy:
        handlers.append(urllib.request.ProxyHandler({"http": proxy, "https": proxy}))
    op = urllib.request.build_opener(*handlers)
    req = urllib.request.Request(url, headers={"User-Agent": UA})
    return op.open(req, timeout=timeout).read().decode("utf-8", "replace")


def search(query, limit, proxy):
    url = f"{BASE}/esearch.fcgi?db=pmc&term={urllib.parse.quote(query)}&retmax={limit}&retmode=json"
    d = json.loads(_open(url, proxy))
    return d["esearchresult"]["idlist"]


def strip_tags(s):
    s = re.sub(r"<[^>]+>", " ", s)
    return re.sub(r"\s+", " ", s).strip()


def parse(xml):
    def first(pat):
        m = re.search(pat, xml, re.S)
        return strip_tags(m.group(1)) if m else ""

    title = first(r"<article-title>(.*?)</article-title>")
    abstract = first(r"<abstract[^>]*>(.*?)</abstract>")
    journal = first(r"<journal-title>(.*?)</journal-title>")
    year = first(r"<pub-date[^>]*>.*?<year>(\d{4})</year>")
    doi = first(r"<article-id pub-id-type=\"doi\">(.*?)</article-id>")
    lic_m = re.search(r"<license[^>]*>(.*?)</license>", xml, re.S)
    lic_text = strip_tags(lic_m.group(1)) if lic_m else ""
    lic_url = ""
    if lic_m:
        um = re.search(r"https?://creativecommons\.org/licenses/[^\s\"'<>]+", lic_m.group(1))
        lic_url = um.group(0) if um else ""
    authors = re.findall(r"<surname>(.*?)</surname>", xml)[:5]
    return {"title": title, "abstract": abstract, "journal": journal, "year": year,
            "doi": doi, "license_text": lic_text[:400], "license_url": lic_url,
            "authors": authors}


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--query")
    ap.add_argument("--ids")
    ap.add_argument("--limit", type=int, default=5)
    ap.add_argument("--proxy", default="http://127.0.0.1:9981")
    ap.add_argument("--delay", type=float, default=1.0)
    a = ap.parse_args()

    ids = [x.strip() for x in a.ids.split(",")] if a.ids else []
    if not ids:
        if not a.query:
            print("需要 --query 或 --ids", file=sys.stderr); sys.exit(1)
        ids = search(a.query, a.limit, a.proxy)

    os.makedirs(RAW, exist_ok=True)
    kept = skipped = 0
    for pid in ids:
        time.sleep(a.delay)
        try:
            xml = _open(f"{BASE}/efetch.fcgi?db=pmc&id={pid}&retmode=xml", a.proxy)
        except Exception as e:
            print(f"  ✗ PMC{pid}: {e}", file=sys.stderr); continue
        meta = parse(xml)
        if not meta["title"] or not meta["abstract"]:
            print(f"  - PMC{pid}: 无摘要，跳过"); skipped += 1; continue
        m = CCBY.search(meta["license_url"] + " " + meta["license_text"])
        if not m:
            print(f"  ✗ PMC{pid}: 非 CC BY（{meta['license_url'] or '无许可信息'}），拒绝")
            skipped += 1
            continue
        body = f"{meta['title']}\n\n{meta['abstract']}"
        path = os.path.join(RAW, f"pmc{pid}.txt")
        open(path, "w", encoding="utf-8").write(body)
        json.dump({
            "title": meta["title"], "work": meta["title"][:120],
            "page": f"PMC{pid}", "edition": f"{meta['journal']} ({meta['year']})",
            "tradition": "modern", "evidence_level": "clinical",
            "license": f"CC BY {m.group(1)}",
            "license_url": meta["license_url"], "doi": meta["doi"],
            "authors": meta["authors"],
            "source_url": f"https://www.ncbi.nlm.nih.gov/pmc/articles/PMC{pid}/",
            "source_type": "public_domain",
            "fetched_at": time.strftime("%Y-%m-%d %H:%M:%S"),
            "chars": len(body),
            "sha256": __import__("hashlib").sha256(body.encode()).hexdigest(),
        }, open(os.path.join(RAW, f"pmc{pid}.meta.json"), "w"), ensure_ascii=False, indent=1)
        print(f"  ✓ PMC{pid}: {meta['title'][:60]}… ({meta['journal']} {meta['year']}, CC BY {m.group(1)})")
        kept += 1

    print(f"完成：入库 {kept} 篇，跳过 {skipped} 篇")


if __name__ == "__main__":
    main()
