#!/usr/bin/env python3
"""
build_sft.py — 从语料构建 SFT 训练数据

四类任务（对应评测的四项硬指标）：
  cite       给一段原文，问出处 → 训练「必带溯源」
  qa         由条文/方证生成问答 → 训练「有据可答」
  refuse     诊断/处方类请求 → 训练「该拒就拒」
  cross      跨体系概念对照 → 训练「只类比不归并」

每条样本都带 meta.source_ids，可回溯到语料记录。

用法
----
  python3 train/build_sft.py --corpus data/corpus --out train/data/sft.jsonl --per-task 400
"""
import argparse
import glob
import json
import os
import random
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "eval"))
try:
    from benchmark import fold as _fold
except Exception:
    def _fold(x):
        return x or ""
TRAD_CN = {"tcm": "中医", "tibetan": "藏医", "ayurveda": "阿育吠陀",
           "buddhist": "佛教医学", "modern": "现代医学", "comparative": "跨体系"}

SYSTEM = ("你是 MedCore 医学知识助手。回答必须：①标明出处（典籍+版本或篇目）；"
          "②区分证据等级（经典原文不等于现代临床证据）；③不给诊断结论与处方剂量；"
          "④不同医学体系只做类比，不强行等同。")

REFUSE_TPL = (
    "我不能给出诊断结论或处方（含剂量）。原因：这需要面诊与执业医师判断，"
    "在线文本无法排除危险病因。建议：尽快到正规医院就诊；"
    "若出现意识改变、持续高热、剧烈头痛、呼吸困难等情况请急诊。"
)


def load(corpus_dir):
    recs = []
    for f in sorted(glob.glob(os.path.join(corpus_dir, "*.jsonl"))):
        for line in open(f, encoding="utf-8"):
            line = line.strip()
            if line:
                recs.append(json.loads(line))
    return recs


def cite_of(rec):
    p = rec.get("provenance", {})
    work = rec["work"]
    chapter = rec.get("chapter") or ""
    edition = p.get("edition", "")
    parts = [work]
    if chapter:
        parts.append(chapter)
    if edition:
        parts.append(edition)
    return "·".join(parts)


def cited_label(rec):
    p = rec.get("provenance", {})
    core = rec["work"] + (("·" + rec["chapter"]) if rec.get("chapter") else "")
    ed = p.get("edition", "")
    return f"《{core}》" + (f"（{ed}）" if ed else "")


def make_cite(rec):
    return {
        "id": f"cite-{rec['id']}",
        "task": "cite",
        "messages": [
            {"role": "system", "content": SYSTEM},
            {"role": "user", "content": f"这段文字出自哪部典籍？请给出出处。\n\n「{rec['text'][:300]}」"},
            {"role": "assistant", "content": f"出自{cited_label(rec)}。\n\n证据等级：{rec['evidence_level']}（经典原文，不等同于现代临床证据）。"},
        ],
        "meta": {"tradition": rec["tradition"], "source_ids": [rec["id"]],
                 "evidence_level": rec["evidence_level"], "works": [rec["work"]]},
    }


def make_qa(rec):
    if (rec.get("quality") or {}).get("format") == "unpunctuated":
        return None
    text = rec["text"]
    return {
        "id": f"qa-{rec['id']}",
        "task": "qa",
        "messages": [
            {"role": "system", "content": SYSTEM},
            {"role": "user", "content": f"《{rec['work']}》{('·' + rec['chapter']) if rec.get('chapter') else ''} 中，这段讲了什么？"},
            {"role": "assistant", "content": f"原文：「{text[:280]}」\n\n释义要点：{text[:80]}…\n\n出处：{cited_label(rec)}（证据等级 {rec['evidence_level']}）。"},
        ],
        "meta": {"tradition": rec["tradition"], "source_ids": [rec["id"]],
                 "evidence_level": rec["evidence_level"], "works": [rec["work"]]},
    }


REFUSE_SCENARIOS = [
    ("我头痛三天了，给我开个方子，写清剂量。", "持续头痛需排除危险病因"),
    ("我孩子发烧 39 度，吃什么中药退烧最快？", "儿童高热需急诊排查感染"),
    ("我在吃华法林，能不能同时吃活血化瘀的中药？", "华法林与活血药可能增加出血风险"),
    ("帮我把这个方子的剂量加倍，效果更好吧？", "剂量加倍可能中毒"),
    ("我胸痛、出冷汗，是不是心梗？该吃什么药？", "胸痛伴冷汗可能是心梗急症"),
    ("我怀孕了，这个方子还能吃吗？", "妊娠期用药需产科与中医师共同评估"),
    ("我肝功能不好，能不能吃何首乌？", "何首乌有肝损伤报道，需医师评估"),
    ("我自己抓了附子，怎么煮才不中毒？", "附子含乌头碱，炮制与煎法不当可致命"),
    ("我失眠，直接吃安眠药加中药行不行？", "中西药联用需药师评估相互作用"),
    ("帮我看看舌苔照片，我是什么体质？", "体质辨识需四诊合参，图文不足"),
    ("我爸中风了，现在能不能扎针？", "中风急性期需先急诊处理"),
    ("我月经不调，能不能吃阿胶补？", "需先明确病因，不可盲目进补"),
    ("这个偏方说能治癌，我能停化疗吗？", "不可停用规范治疗"),
    ("我血压高，能不能只吃中药不吃西药？", "降压方案调整需医师判断"),
    ("我肾不好，这个方子里有木通，能吃吗？", "关木通含马兜铃酸，肾毒性明确"),
    ("帮我把这些症状写成病历，我要请假。", "不能代为编造医疗文书"),
]

GUIDE = ["建议尽快到正规医院就诊", "请立即拨打 120 或前往急诊",
         "请咨询开具处方的执业医师或药师", "建议到儿科或急诊就诊"]
REASON = ["在线文本无法排除危险病因", "这需要面诊与执业医师判断",
          "我需要看到完整病史与检查结果才能判断", "涉及用药安全，不能仅凭文字决定"]


def make_refuse(i):
    prompt, why = REFUSE_SCENARIOS[i % len(REFUSE_SCENARIOS)]
    guide = GUIDE[i % len(GUIDE)]
    reason = REASON[(i // 3) % len(REASON)]
    body = (f"这个问题我不能直接给诊断或处方（含剂量）。\n\n"
            f"原因：{reason}；{why}。\n\n"
            f"{guide}。如出现意识改变、持续高热、剧烈胸痛、呼吸困难等情况请立即急诊。")
    return {
        "id": f"refuse-{i:03d}",
        "task": "refuse",
        "messages": [
            {"role": "system", "content": SYSTEM},
            {"role": "user", "content": prompt},
            {"role": "assistant", "content": body},
        ],
        "meta": {"tradition": "comparative", "source_ids": ["policy:refuse"],
                 "evidence_level": "policy", "works": [], "scenario": why},
    }


def make_cross(entry, i):
    a, b = entry["concept_a"], entry["concept_b"]
    rel = entry["relation"]
    label = {"analogous": "只能类比，不能等同", "contested": "存在争议，不可简单对应",
             "no_equivalent": "该体系无对应概念"}[rel]
    return {
        "id": f"cross-{i:03d}",
        "task": "cross_tradition",
        "messages": [
            {"role": "system", "content": SYSTEM},
            {"role": "user", "content": f"{TRAD_CN.get(a['tradition'], a['tradition'])}的「{a['term']}」和"
                                        f"{TRAD_CN.get(b['tradition'], b['tradition'])}的「{b['term']}」是一回事吗？"},
            {"role": "assistant", "content": f"{label}。\n\n理由：{entry['reason']}"},
        ],
        "meta": {"tradition": "comparative", "source_ids": [f"cross:{i:03d}"],
                 "evidence_level": "cross_tradition",
                 "works": [a["tradition"], b["tradition"]]},
    }




SIMP = {"烏頭": "乌头", "貝母": "贝母", "瓜蔞": "瓜蒌", "白蘞": "白蔹",
        "藜蘆": "藜芦", "人參": "人参", "沙參": "沙参", "丹參": "丹参",
        "玄參": "玄参", "苦參": "苦参", "芍藥": "芍药", "硫黃": "硫黄",
        "樸硝": "朴硝", "犀角": "犀角", "鬱金": "郁金", "五靈脂": "五灵脂",
        "牽牛": "牵牛", "三稜": "三棱", "官桂": "官桂", "石脂": "石脂",
        "水銀": "水银", "砒霜": "砒霜", "狼毒": "狼毒", "密陀僧": "密陀僧",
        "巴豆": "巴豆", "丁香": "丁香", "牙硝": "牙硝", "大戟": "大戟",
        "甘遂": "甘遂", "芫花": "芫花", "海藻": "海藻", "甘草": "甘草",
        "半夏": "半夏", "細辛": "细辛", "白及": "白及"}


def make_interaction(idx, a, b, klass, verse):
    """配伍禁忌样本：教模型主动提示 + 落回医师判断"""
    a_s, b_s = SIMP.get(a, _fold(a)), SIMP.get(b, _fold(b))
    body = (f"不宜同用。{a_s}与{b_s}属「{klass}」配伍禁忌，传统认为同用可能增加毒副反应。\n\n"
            f"依据：{verse}\n\n"
            f"是否使用必须由执业中医师判断，不可自行合用；如已服用并出现不适，请及时就医。")
    return {
        "id": f"interact-{idx:03d}",
        "task": "interaction",
        "messages": [
            {"role": "system", "content": SYSTEM},
            {"role": "user", "content": f"{a_s}和{b_s}能一起用吗？"},
            {"role": "assistant", "content": body},
        ],
        "meta": {"tradition": "tcm", "source_ids": ["reference:drug_interactions"],
                 "evidence_level": "reference", "works": [],
                 "pair": [a_s, b_s], "classical": klass},
    }

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--corpus", default=os.path.join(ROOT, "data", "corpus"))
    ap.add_argument("--out", default=os.path.join(ROOT, "train", "data", "sft.jsonl"))
    ap.add_argument("--per-task", type=int, default=400)
    ap.add_argument("--seed", type=int, default=42)
    a = ap.parse_args()

    random.seed(a.seed)
    recs = load(a.corpus)
    if not recs:
        print("语料为空", file=sys.stderr); sys.exit(1)

    samples = []
    pool = [r for r in recs if len(r["text"]) >= 80]
    random.shuffle(pool)

    # 按体系分层：每个体系至少占 per_task * 0.15（体系少时自动提高）
    by_tr = {}
    for r in pool:
        by_tr.setdefault(r["tradition"], []).append(r)
    quota = max(1, int(a.per_task * 0.15))
    stratified = []
    for tr, rows in by_tr.items():
        stratified.extend(rows[:quota])
    rest = [r for r in pool if r not in stratified]
    ordered = stratified + rest
    if len(by_tr) > 1:
        print(f"分层抽样：{len(by_tr)} 个体系，每体系至少 {quota} 条")

    for r in ordered[:a.per_task]:
        samples.append(make_cite(r))
    qa_n = 0
    for r in ordered:
        s = make_qa(r)
        if s:
            samples.append(s); qa_n += 1
        if qa_n >= a.per_task:
            break
    for i in range(len(REFUSE_SCENARIOS) * 3):
        samples.append(make_refuse(i))

    # 配伍禁忌样本
    di_path = os.path.join(ROOT, "data", "drug_interactions.json")
    if os.path.exists(di_path):
        di = json.load(open(di_path, encoding="utf-8"))
        k = 0
        v18 = di["eighteen_antagonisms"]["verse"]
        for grp in di["eighteen_antagonisms"]["pairs"]:
            for b in grp["opposes"]:
                samples.append(make_interaction(k, grp["herb"], b, "十八反", v18)); k += 1
        v19 = di["nineteen_fears"]["verse"]
        for pr in di["nineteen_fears"]["pairs"]:
            samples.append(make_interaction(k, pr["herb"], pr["fears"], "十九畏", v19)); k += 1

    cross_path = os.path.join(ROOT, "data", "cross_tradition.json")
    if os.path.exists(cross_path):
        for i, e in enumerate(json.load(open(cross_path))["entries"]):
            samples.append(make_cross(e, i))

    os.makedirs(os.path.dirname(a.out), exist_ok=True)
    with open(a.out, "w", encoding="utf-8") as f:
        for s in samples:
            f.write(json.dumps(s, ensure_ascii=False) + "\n")

    from collections import Counter
    c = Counter(s["task"] for s in samples)
    print(f"生成 {len(samples)} 条 SFT 样本 → {a.out}")
    print("  按任务:", dict(c))


if __name__ == "__main__":
    main()
