#!/usr/bin/env python3
"""
fetch.py — 公版文献抓取（带来源元数据）

只抓**公有领域**原典，且必须记录：
  · 来源 URL
  · 版本说明（如「明·趙開美校刻」）
  · 抓取时间
  · 正文 sha256

抓下来的原文存 data/raw/<id>.txt，元数据存 data/raw/<id>.meta.json。

用法
----
  python3 pipeline/fetch.py --list            # 看内置书目
  python3 pipeline/fetch.py --id shanghanlun  # 抓一本
  python3 pipeline/fetch.py --all
"""
import argparse
import hashlib
import json
import os
import re
import sys
import time
import urllib.parse
import urllib.request

RAW = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "data", "raw")
UA = "MedCoreAIResearch/0.1 (research; local)"

# 内置书目：维基文库公版原典
BOOKS = {
    "shanghanlun": {
        "title": "傷寒論", "work": "伤寒论", "page": "傷寒論",
        "edition": "明·趙開美校刻（宋·林億校正本）",
        "tradition": "tcm", "license": "public-domain",
    },
    "jinkui": {
        "title": "金匱要略", "work": "金匮要略", "page": "金匱要略",
        "edition": "维基文库整理本", "tradition": "tcm", "license": "public-domain",
    },
    "suwen": {
        "title": "重廣補注黃帝內經素問", "work": "黄帝内经·素问",
        "index": "重廣補注黃帝內經素問 (四部叢刊本)/",
        "edition": "四部叢刊本（重廣補注）", "tradition": "tcm", "license": "public-domain",
    },
    "lingshu": {
        "title": "黃帝素問靈樞經", "work": "黄帝内经·灵枢",
        "index": "黃帝素問靈樞經 (四部叢刊本)/",
        "edition": "四部叢刊本", "tradition": "tcm", "license": "public-domain",
    },
    "shennong": {
        "title": "神農本草經", "work": "神农本草经", "page": "神農本草經",
        "edition": "维基文库整理本", "tradition": "tcm", "license": "public-domain",
    },
    "wenbing": {
        "title": "溫病條辨", "work": "温病条辨",
        "index": "溫病條辨/",
        "edition": "维基文库整理本", "tradition": "tcm", "license": "public-domain",
    },
    "maijing": {
        "title": "脈經", "work": "脉经",
        "index": "脈經/",
        "edition": "维基文库整理本", "tradition": "tcm", "license": "public-domain",
    },
    "foyijing": {
        "title": "佛說佛醫經", "work": "佛說佛醫經", "page": "佛說佛醫經",
        "edition": "吳·竺律炎共支越譯（大正藏本）",
        "tradition": "buddhist", "license": "public-domain",
    },
    "jiayi": {
        "title": "針灸甲乙經", "work": "针灸甲乙经",
        "index": "針灸甲乙經/",
        "edition": "维基文库整理本", "tradition": "tcm", "license": "public-domain",
    },
}

API = "https://zh.wikisource.org/w/api.php"



CN_NUM = {"一":1,"二":2,"三":3,"四":4,"五":5,"六":6,"七":7,"八":8,"九":9,"十":10}


def cn2int(s):
    """中文数字 → int，支持 十一/二十/二十四"""
    s = s.strip()
    if not s:
        return 0
    if s.isdigit():
        return int(s)
    if "十" in s:
        a, _, b = s.partition("十")
        tens = CN_NUM.get(a, 1) if a else 1
        ones = CN_NUM.get(b, 0) if b else 0
        return tens * 10 + ones
    return CN_NUM.get(s, 0)


def natural_key(title):
    m = re.search(r"(?:卷|第)?([零一二三四五六七八九十百\d]+)$", title)
    return (cn2int(m.group(1)) if m else 0, title)


def list_subpages(prefix, opener, limit=80):
    q = urllib.parse.urlencode({"action": "query", "list": "allpages",
                                "apprefix": prefix, "aplimit": limit, "format": "json"})
    req = urllib.request.Request(f"{API}?{q}", headers={"User-Agent": UA})
    d = json.loads(opener.open(req, timeout=40).read())
    return sorted([x["title"] for x in d["query"]["allpages"]], key=natural_key)


def fetch_page(page, proxy=None, timeout=40):
    q = urllib.parse.urlencode({
        "action": "query", "prop": "extracts", "explaintext": "1",
        "titles": page, "format": "json", "redirects": "1"})
    url = f"{API}?{q}"
    handlers = []
    if proxy:
        handlers.append(urllib.request.ProxyHandler({"http": proxy, "https": proxy}))
    opener = urllib.request.build_opener(*handlers)
    req = urllib.request.Request(url, headers={"User-Agent": UA})
    last = None
    for attempt in range(5):
        try:
            d = json.loads(opener.open(req, timeout=timeout).read())
            break
        except Exception as e:
            last = e
            wait = 3 * (attempt + 1)
            print(f"    重试 {attempt+1}/5（{e}），等 {wait}s", file=sys.stderr)
            time.sleep(wait)
    else:
        raise last
    pages = d.get("query", {}).get("pages", {})
    p = list(pages.values())[0]
    if "missing" in p:
        raise RuntimeError(f"页面不存在: {page}")
    return p.get("title", page), p.get("extract", "")



def clean_wikitext(s):
    """把 wikitext 洗成纯文本：去模板、保留链接文字、去标签、去多余空白"""
    s = re.sub(r"<!--.*?-->", "", s, flags=re.S)
    s = re.sub(r"<ref[^>]*>.*?</ref>", "", s, flags=re.S)
    s = re.sub(r"<[^>]+>", "", s)
    s = re.sub(r"\{\{[^{}]*\}\}", "", s)
    s = re.sub(r"\[\[(?:[^\]|]*\|)?([^\]]+)\]\]", r"\1", s)
    s = re.sub(r"'{2,}", "", s)
    s = re.sub(r"^\s*[*#:;]+", "", s, flags=re.M)
    s = re.sub(r"\n{3,}", "\n\n", s)
    return s.strip()


def fetch_wikitext(page, proxy=None, timeout=40):
    q = urllib.parse.urlencode({"action": "query", "prop": "revisions",
                                "rvprop": "content", "rvslots": "main",
                                "titles": page, "format": "json", "redirects": "1"})
    handlers = []
    if proxy:
        handlers.append(urllib.request.ProxyHandler({"http": proxy, "https": proxy}))
    opener = urllib.request.build_opener(*handlers)
    req = urllib.request.Request(f"{API}?{q}", headers={"User-Agent": UA})
    last = None
    for attempt in range(5):
        try:
            d = json.loads(opener.open(req, timeout=timeout).read())
            p = list(d["query"]["pages"].values())[0]
            if "missing" in p:
                raise RuntimeError(f"页面不存在: {page}")
            return clean_wikitext(p["revisions"][0]["slots"]["main"]["*"])
        except Exception as e:
            last = e
            time.sleep(3 * (attempt + 1))
    raise last



def fetch_rendered(page, proxy=None, timeout=60):
    """抓渲染后的正文（用于 <pages/> 转写的影印本卷页）"""
    import html as _html
    q = urllib.parse.urlencode({"action": "parse", "page": page, "prop": "text",
                                "disableeditsection": "1", "format": "json"})
    handlers = []
    if proxy:
        handlers.append(urllib.request.ProxyHandler({"http": proxy, "https": proxy}))
    opener = urllib.request.build_opener(*handlers)
    req = urllib.request.Request(f"{API}?{q}", headers={"User-Agent": UA})
    last = None
    for attempt in range(5):
        try:
            d = json.loads(opener.open(req, timeout=timeout).read())
            if "error" in d:
                raise RuntimeError(d["error"].get("info", "parse error"))
            raw = d["parse"]["text"]["*"]
            raw = re.sub(r"<style[^>]*>.*?</style>", "", raw, flags=re.S | re.I)
            raw = re.sub(r"<script[^>]*>.*?</script>", "", raw, flags=re.S | re.I)
            raw = re.sub(r"<[^>]+>", "", raw)
            raw = _html.unescape(raw)
            lines = []
            for ln in raw.splitlines():
                t = ln.strip()
                if not t or "{" in t or "}" in t or "mw-parser" in t or t.startswith("."):
                    continue
                lines.append(t)
            return "\n".join(lines)
        except Exception as e:
            last = e
            time.sleep(3 * (attempt + 1))
    raise last


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--id")
    ap.add_argument("--all", action="store_true")
    ap.add_argument("--list", action="store_true")
    ap.add_argument("--proxy", default="http://127.0.0.1:9981")
    ap.add_argument("--delay", type=float, default=1.2)
    a = ap.parse_args()

    if a.list:
        for k, v in BOOKS.items():
            print(f"  {k:<14} {v['work']:<18} {v['edition']}")
        return

    targets = list(BOOKS) if a.all else ([a.id] if a.id else [])
    if not targets:
        print("指定 --id 或 --all", file=sys.stderr); return

    os.makedirs(RAW, exist_ok=True)
    for tid in targets:
        meta = BOOKS[tid]
        handlers = []
        if a.proxy:
            handlers.append(urllib.request.ProxyHandler({"http": a.proxy, "https": a.proxy}))
        opener = urllib.request.build_opener(*handlers)
        try:
            if meta.get("index"):
                subs = list_subpages(meta["index"], opener)
                if not subs:
                    print(f"  ✗ {tid}: 索引页无子页面", file=sys.stderr); continue
                parts = []
                for sp in subs:
                    time.sleep(a.delay)
                    body = fetch_rendered(sp, proxy=a.proxy)
                    if not body.strip():
                        try:
                            body = fetch_page(sp, proxy=a.proxy)[1]
                        except Exception:
                            body = ""
                    parts.append(f"== {sp.split('/')[-1]} ==\n{body}")
                title, text = meta["title"], "\n\n".join(parts)
            else:
                title, text = fetch_page(meta["page"], proxy=a.proxy)
        except Exception as e:
            print(f"  ✗ {tid}: {e}", file=sys.stderr); continue
        if len(text.strip()) < 1000:
            print(f"  ✗ {tid}: 正文过短（{len(text.strip())} 字），疑似抓取失败，不落盘",
                  file=sys.stderr); continue
        txt_path = os.path.join(RAW, f"{tid}.txt")
        open(txt_path, "w", encoding="utf-8").write(text)
        side = {
            **meta,
            "resolved_title": title,
            "source_url": "https://zh.wikisource.org/wiki/" + urllib.parse.quote(
                meta.get("page") or meta.get("index", "").rstrip("/")),
            "fetched_at": time.strftime("%Y-%m-%d %H:%M:%S"),
            "chars": len(text),
            "sha256": hashlib.sha256(text.encode()).hexdigest(),
            "source_type": "public_domain",
        }
        json.dump(side, open(os.path.join(RAW, f"{tid}.meta.json"), "w"),
                  ensure_ascii=False, indent=1)
        print(f"  ✓ {tid}: {title} {len(text)} 字 → {txt_path}")


if __name__ == "__main__":
    main()
