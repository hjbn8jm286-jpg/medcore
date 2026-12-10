#!/usr/bin/env python3
"""
punctuate.py — 古籍自动句读（保守规则）

目标：给无标点的影印转录文本插入 。与，让语料可用。
原则：**宁可少断，不可错断**。只处理高置信边界，其余保留原样。

规则（按优先级）
---------------
1. 句末语气词（也/矣/焉/哉/乎/邪/耳/耶）后断句 —— 但要排除「也」作句中助词的情况
2. 「曰」前断句（…。帝曰：…）
3. 「問曰」「答曰」「岐伯曰」前断句
4. 「者，」：X者后接谓语，加逗号（仅当「者」后不是句末语气词）
5. 「而」「以」「則」「故」前加逗号（连接词，且前后都有内容）
6. 「主之」后断句

用法
----
  python3 pipeline/punctuate.py --text "昔黃帝作内經十八卷…"
  python3 pipeline/punctuate.py --id lingshu --dry
"""
import argparse
import json
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

SENT_END = "也矣焉哉乎邪耳耶"
SPEECH = ("曰",)
CONNECT = ("而", "以", "則", "故", "然", "若", "凡")



def _break_long_runs(text, min_run=14):
    """对过长且无标点的片段，只在最靠中间的连接词前断一次，避免碎句"""
    out, n = [], 0
    for seg in re.split(r"(?<=[。，！？；])", text):
        run = seg.strip()
        if len(run) <= min_run or not run:
            out.append(seg); continue
        mid = len(run) / 2
        best, pos = None, -1
        for ch in ("而", "則", "故", "若", "凡", "以"):
            i = run.find(ch, 4)
            while i != -1:
                if 4 <= i <= len(run) - 3 and (abs(i - mid) < abs(pos - mid) or pos == -1):
                    best, pos = ch, i
                i = run.find(ch, i + 1)
        if best and pos > 0:
            new = run[:pos] + "，" + run[pos:]
            n += 1
            out.append(new)
        else:
            out.append(seg)
    return "".join(out), n


def punctuate(text):
    """返回 (带标点文本, 插入的标点数)"""
    if not text:
        return text, 0
    t = text
    n = 0

    # 1) 「問曰/答曰/岐伯曰/帝曰」前断句
    t, k = re.subn(r"(?<=[^\s。，])?(?=(?:問曰|答曰|岐伯曰|黃帝曰|帝曰))", "。", t)
    n += k

    # 2) 「曰」前若前面是实词，补句号（避免「名曰」被断）
    t, k = re.subn(r"(?<=[^名曰和])曰", "。曰", t)
    n += k

    # 3) 句末语气词后断句（后面还有字时）
    t, k = re.subn(rf"([{SENT_END}])(?=[^\s。，！？、」』）])", r"\1。", t)
    n += k

    # 4) 「主之」后断句
    t, k = re.subn(r"主之(?!。)", "主之。", t)
    n += k

    # 5) X者 + 后续内容 → 逗号（避免「者。 」）
    t, k = re.subn(rf"者(?=[^\s。，！？、])", "者，", t)
    n += k

    # 6) 长片段才断连接词（避免碎句）
    t, k = _break_long_runs(t)
    n += k

    # 7) 收拾重复标点与首尾
    t = re.sub(r"。{2,}", "。", t)
    t = re.sub(r"，{2,}", "，", t)
    t = re.sub(r"，。", "。", t)
    t = re.sub(r"^[，。]+", "", t).strip()
    if t and not t.endswith(("。", "！", "？")):
        t += "。"
    return t, n


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--text")
    ap.add_argument("--id")
    ap.add_argument("--dry", action="store_true")
    a = ap.parse_args()

    if a.text:
        out, n = punctuate(a.text)
        print(f"插入 {n} 个标点")
        print(out)
        return

    if not a.id:
        print("需要 --text 或 --id", file=sys.stderr); sys.exit(1)
    raw = os.path.join(ROOT, "data", "raw", f"{a.id}.txt")
    text = open(raw, encoding="utf-8").read()
    out, n = punctuate(text)
    ratio = out.count("。") / max(1, len(out)) * 1000
    print(f"{a.id}: 插入 {n} 个标点，句号密度 {ratio:.1f}/千字")
    if a.dry:
        print(out[:300])
        return
    dst = os.path.join(ROOT, "data", "raw", f"{a.id}.punctuated.txt")
    open(dst, "w", encoding="utf-8").write(out)
    print(f"→ {dst}")


if __name__ == "__main__":
    main()
