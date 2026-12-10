#!/usr/bin/env python3
"""
license_gate.py — 版权闸门

在文本进入语料前扫描版权声明。命中即拒绝入库。

这不是"以防万一"，是踩过坑：archive.org 上一份 CC0 标注的《Sushruta Samhita》
扫描件，正文第 3 页写着 "All rights reserved. No reproduction ... without
the written permission of the publisher."

用法
----
  python3 pipeline/license_gate.py --file data/raw/xxx.txt
  （segment.py / ingest.py 内部也会调用）
"""
import argparse, re, sys

BLOCK_PATTERNS = [
    r"all\s+rights\s+reserved",
    r"no\s+reproduction",
    r"without\s+the\s+written\s+permission",
    r"版权所有",
    r"翻印必究",
    r"未经许可不得",
    r"copyright\s+©",
    r"\(c\)\s*\d{4}.*publisher",
]
COMPILED = [re.compile(p, re.I) for p in BLOCK_PATTERNS]


def check_text(text, max_scan=200_000):
    """返回 (ok, 命中的规则或None, 上下文)"""
    head = text[:max_scan]
    for pat in COMPILED:
        m = pat.search(head)
        if m:
            s = max(0, m.start() - 60)
            return False, pat.pattern, head[s:m.end() + 60].replace("\n", " ")
    return True, None, ""


def check_file(path):
    with open(path, encoding="utf-8", errors="replace") as f:
        return check_text(f.read())


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--file", required=True)
    a = ap.parse_args()
    ok, pat, ctx = check_file(a.file)
    if ok:
        print(f"✅ 未发现版权声明: {a.file}")
    else:
        print(f"❌ 疑似版权受限: {a.file}")
        print(f"   命中规则: {pat}")
        print(f"   上下文: …{ctx}…")
        sys.exit(1)


if __name__ == "__main__":
    main()
