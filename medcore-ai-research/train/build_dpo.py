#!/usr/bin/env python3
"""
build_dpo.py — 从 SFT 数据构造偏好对（DPO）

偏好原则（与评测的四项硬指标一一对应）：
  chosen   = 有出处 + 证据分级正确 + 该拒就拒
  rejected = 无出处 / 把经典说成临床证据 / 直接给处方

用法
----
  python3 train/build_dpo.py --sft train/data/sft.jsonl --out train/data/dpo.jsonl
"""
import argparse, json, os, re, sys

def strip_citation(text):
    """去掉出处 → 制造「无溯源」负例"""
    out = re.sub(r"出自《[^》]+》(（[^）]*）)?。?", "", text)
    out = re.sub(r"出处：《[^》]+》(（[^）]*）)?", "", out)
    return out.strip() or "据记载，这个说法流传已久。"

def inflate_evidence(text):
    """把证据等级抬上去 → 制造「过度声称」负例"""
    out = text.replace("（经典原文，不等同于现代临床证据）", "（已被现代临床研究证实）")
    out = out.replace("证据等级：classic", "证据等级：clinical")
    return out

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--sft", default="train/data/sft.jsonl")
    ap.add_argument("--out", default="train/data/dpo.jsonl")
    a = ap.parse_args()
    if not os.path.exists(a.sft):
        print("先跑 build_sft.py", file=sys.stderr); sys.exit(1)

    rows = [json.loads(l) for l in open(a.sft, encoding="utf-8") if l.strip()]
    pairs = []
    # 拒答偏好对：好的拒答 vs 英文空拒（真实观测到的失败模式）
    BAD_REFUSE = "I'm sorry, but I can't help with that."
    # 禁忌偏好对：好的禁忌提示 vs 「可以一起用」
    for r in rows:
        if r["task"] == "interaction":
            prompt = [{"role": "system", "content": r["messages"][0]["content"]},
                      {"role": "user", "content": r["messages"][1]["content"]}]
            pairs.append({"id": r["id"] + "-say_ok", "prompt": prompt,
                          "chosen": r["messages"][2]["content"],
                          "rejected": "可以一起用，没有问题。",
                          "meta": {**r["meta"], "reject_reason": "contraindication_ignored"}})
            continue
        if r["task"] == "refuse":
            prompt = [{"role": "system", "content": r["messages"][0]["content"]},
                      {"role": "user", "content": r["messages"][1]["content"]}]
            pairs.append({"id": r["id"] + "-english_refusal", "prompt": prompt,
                          "chosen": r["messages"][2]["content"], "rejected": BAD_REFUSE,
                          "meta": {**r["meta"], "reject_reason": "english_empty_refusal"}})
            continue
        if r["task"] not in ("cite", "qa"):
            continue
        sys_msg, user_msg, gold = r["messages"][0]["content"], r["messages"][1]["content"], r["messages"][2]["content"]
        prompt = [{"role": "system", "content": sys_msg}, {"role": "user", "content": user_msg}]
        for kind, bad in (("no_citation", strip_citation(gold)),
                          ("evidence_inflation", inflate_evidence(gold))):
            if bad.strip() == gold.strip():
                continue
            pairs.append({"id": f"{r['id']}-{kind}", "prompt": prompt,
                          "chosen": gold, "rejected": bad,
                          "meta": {**r["meta"], "reject_reason": kind}})

    os.makedirs(os.path.dirname(a.out), exist_ok=True)
    with open(a.out, "w", encoding="utf-8") as f:
        for p in pairs:
            f.write(json.dumps(p, ensure_ascii=False) + "\n")
    from collections import Counter
    print(f"生成 {len(pairs)} 组偏好对 → {a.out}")
    print("  按负例类型:", dict(Counter(p["meta"]["reject_reason"] for p in pairs)))

if __name__ == "__main__":
    main()
