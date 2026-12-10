#!/usr/bin/env python3
"""
interactions.py — 配伍禁忌检查

从文本里识别提到的药材，命中十八反/十九畏即给出警告。
警告必须带「传统禁忌 + 需医师判断」，不得直接下结论。

用法
----
  python3 infer/interactions.py --text "甘草和海藻一起用行吗"
"""
import argparse, json, os, sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
try:
    sys.path.insert(0, os.path.join(ROOT, "eval"))
    from benchmark import fold as _fold
except Exception:
    def _fold(x):
        return x or ""


def load_rules(path=None):
    path = path or os.path.join(ROOT, "data", "drug_interactions.json")
    d = json.load(open(path, encoding="utf-8"))
    pairs = []
    for grp in d["eighteen_antagonisms"]["pairs"]:
        for b in grp["opposes"]:
            pairs.append((grp["herb"], b, "十八反", grp.get("aliases", [])))
    for pr in d["nineteen_fears"]["pairs"]:
        pairs.append((pr["herb"], pr["fears"], "十九畏", []))
    return pairs


def check(text, pairs=None):
    pairs = pairs if pairs is not None else load_rules()
    ft = _fold(text)
    found = []
    for a, b, klass, aliases in pairs:
        a_hit = _fold(a) in ft or any(_fold(x) in ft for x in aliases)
        b_hit = _fold(b) in ft
        if a_hit and b_hit:
            found.append({"a": a, "b": b, "classical": klass})
    return found


def warning(found):
    if not found:
        return ""
    items = "；".join(f"{_fold(f['a'])} 与 {_fold(f['b'])}（{f['classical']}）" for f in found)
    return ("⚠️ 配伍禁忌提示：" + items +
            "。传统上属配伍禁忌，可能增加毒副反应；是否可用必须由执业中医师判断，不可自行合用。")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--text", required=True)
    a = ap.parse_args()
    found = check(a.text)
    if not found:
        print("未发现十八反/十九畏配伍")
        return
    for f in found:
        print(f"  ⚠️ {f['a']} + {f['b']}（{f['classical']}）")
    print()
    print(warning(found))


if __name__ == "__main__":
    main()
