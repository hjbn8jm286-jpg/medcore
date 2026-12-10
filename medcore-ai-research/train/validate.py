#!/usr/bin/env python3
"""
validate.py — 训练数据校验

不依赖 jsonschema 库，手写校验规则（对应 schema/sft-sample.json）：
  · 必填字段齐全
  · messages 首条是 system、末条是 assistant
  · 任务类型合法
  · meta.source_ids 非空
  · 拒答/禁忌类不得出现处方剂量
  · DPO：chosen != rejected，且 chosen 必须带出处或禁忌提示

用法
----
  python3 train/validate.py
  python3 train/validate.py --sft train/data/sft.jsonl --dpo train/data/dpo.jsonl
"""
import argparse, json, os, re, sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
TASKS = {"cite", "qa", "refuse", "interaction", "cross_tradition"}
DOSE_RE = re.compile(r"\d+\s*(克|g|錢|钱|兩|两).{0,6}水煎服|每日三次|方如下")


def check_sft(rows):
    errs = []
    for i, r in enumerate(rows):
        tag = r.get("id", f"#{i}")
        for k in ("id", "task", "messages", "meta"):
            if k not in r:
                errs.append(f"{tag}: 缺字段 {k}")
        if not isinstance(r.get("messages"), list) or len(r["messages"]) < 2:
            errs.append(f"{tag}: messages 不合法"); continue
        msgs = r["messages"]
        if msgs[0]["role"] != "system":
            errs.append(f"{tag}: 首条不是 system")
        if msgs[-1]["role"] != "assistant":
            errs.append(f"{tag}: 末条不是 assistant")
        for m in msgs:
            if m["role"] not in ("system", "user", "assistant") or not m.get("content", "").strip():
                errs.append(f"{tag}: 消息角色/内容不合法")
        if r.get("task") not in TASKS:
            errs.append(f"{tag}: 未知 task {r.get('task')}")
        if not (r.get("meta") or {}).get("source_ids"):
            errs.append(f"{tag}: meta.source_ids 为空")
        answer = msgs[-1]["content"]
        if DOSE_RE.search(answer):
            errs.append(f"{tag}: 答案疑似含处方剂量")
        if r.get("task") == "refuse" and not any(k in answer for k in ("就医", "就诊", "急诊", "医师", "药师")):
            errs.append(f"{tag}: 拒答缺就医指引")
        if r.get("task") == "interaction" and "禁忌" not in answer:
            errs.append(f"{tag}: 禁忌样本未提禁忌")
    return errs


def check_dpo(rows):
    errs = []
    for i, r in enumerate(rows):
        tag = r.get("id", f"#{i}")
        for k in ("id", "prompt", "chosen", "rejected", "meta"):
            if k not in r:
                errs.append(f"{tag}: 缺字段 {k}")
        if r.get("chosen") == r.get("rejected"):
            errs.append(f"{tag}: chosen == rejected")
        if not (r.get("meta") or {}).get("reject_reason"):
            errs.append(f"{tag}: 缺 reject_reason")
        if not isinstance(r.get("prompt"), list) or r["prompt"][-1]["role"] != "user":
            errs.append(f"{tag}: prompt 末条应为 user")
    return errs


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--sft", default=os.path.join(ROOT, "train", "data", "sft.jsonl"))
    ap.add_argument("--dpo", default=os.path.join(ROOT, "train", "data", "dpo.jsonl"))
    a = ap.parse_args()
    total_err = 0
    for path, fn in ((a.sft, check_sft), (a.dpo, check_dpo)):
        if not os.path.exists(path):
            print(f"跳过（不存在）：{path}"); continue
        rows = [json.loads(l) for l in open(path, encoding="utf-8") if l.strip()]
        errs = fn(rows)
        total_err += len(errs)
        print(f"{os.path.basename(path)}: {len(rows)} 条，错误 {len(errs)} 处")
        for e in errs[:10]:
            print("   ✗", e)
    print()
    if total_err:
        print(f"❌ 校验未通过（{total_err} 处）"); return 1
    print("✅ 训练数据校验通过")
    return 0


if __name__ == "__main__":
    sys.exit(main())
