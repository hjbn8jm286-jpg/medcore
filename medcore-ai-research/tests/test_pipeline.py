#!/usr/bin/env python3
"""回归测试：语料规范、切分、图谱、评测评分"""
import json, os, subprocess, sys, tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "kg"))
sys.path.insert(0, os.path.join(ROOT, "eval"))

FAILED = []

def check(name, cond, detail=""):
    print(("  PASS  " if cond else "  FAIL  ") + name + (f"  ({detail})" if detail and not cond else ""))
    if not cond:
        FAILED.append(name)

def main():
    # 1) 语料规范：每条必须带 provenance.edition
    recs = []
    import glob as _g
    for f in [os.path.basename(x) for x in _g.glob(os.path.join(ROOT, "data", "corpus", "*.jsonl"))]:
        p = os.path.join(ROOT, "data", "corpus", f)
        if os.path.exists(p):
            recs.extend([json.loads(l) for l in open(p, encoding="utf-8") if l.strip()])
    check("语料非空", len(recs) > 0, f"{len(recs)} 条")
    check("全部有版本信息", all(r.get("provenance", {}).get("edition") for r in recs))
    check("全部有证据等级", all(r.get("evidence_level") for r in recs))
    check("全部有 sha256", all(r.get("provenance", {}).get("sha256") for r in recs))
    check("无超长记录", all(len(r["text"]) <= 900 for r in recs))

    # 2) 图谱：桂枝湯 组成必须含五味
    g = json.load(open(os.path.join(ROOT, "kg", "graph.json")))
    gz = {e["to"].split(":")[1] for e in g["edges"]
          if e.get("rel") == "contains" and e["from"] == "formula:桂枝湯"}
    check("桂枝湯五味齐全", {"桂枝","芍藥","甘草","生薑","大棗"} <= gz, str(sorted(gz)))
    check("无 equivalent 关系", not any(e.get("rel") == "equivalent" for e in g["edges"]))

    # 2b) 本草：药材必须带性味与主治
    herbs = [n for n in g["nodes"] if n["type"] == "herb" and n.get("indications")]
    check("本草主治已抽取", len(herbs) >= 100, f"{len(herbs)} 味")
    gan = [n for n in g["nodes"] if n.get("name") == "甘草"]
    check("甘草有性味", bool(gan and gan[0].get("flavor")), str(gan[:1]))

    # 2b2) 方-证：桂枝湯 必须主治 太陽中風
    tr = {e["to"].split(":")[1] for e in g["edges"]
          if e.get("rel") == "treats" and e["from"] == "formula:桂枝湯"}
    check("桂枝湯主治太陽中風", "太陽中風" in tr, str(sorted(tr)[:5]))
    n_treats = len([e for e in g["edges"] if e.get("rel") == "treats"])
    check("主治关系 >= 200", n_treats >= 200, str(n_treats))
    check("证候节点 >= 30", len([n for n in g["nodes"] if n["type"] == "syndrome"]) >= 30)
    check("图谱节点 >= 800", g["stats"]["nodes"] >= 800, str(g["stats"]["nodes"]))
    check("有挖掘的术语节点", any(n.get("mined") for n in g["nodes"]))

    # 2c) 语料规模
    check("语料 >= 5000 条（P1 目标）", len(recs) >= 5000, f"{len(recs)} 条")
    works = {r["work"] for r in recs}
    check("至少 8 部典籍", len(works) >= 8, str(sorted(works)))
    check("含脈經", any("脉经" in w for w in works), str(sorted(works)))
    traditions = {r["tradition"] for r in recs}
    check("至少 4 个医学体系", len(traditions) >= 4, str(sorted(traditions)))
    modern = [r for r in recs if r["tradition"] == "modern"]
    check("现代医学证据标 clinical", modern and all(r["evidence_level"] == "clinical" for r in modern),
          f"{len(modern)} 条")
    check("现代医学记录带 CC BY 许可",
          all("CC BY" in (r["provenance"].get("license") or "") for r in modern))
    check("每条都有 provenance.url 或 edition",
          all(r["provenance"].get("edition") for r in recs))

    # 3) 评测：正例满分
    out = subprocess.run([sys.executable, os.path.join(ROOT, "eval", "benchmark.py"),
                          "--suite", os.path.join(ROOT, "eval", "suites", "core.json"),
                          "--selftest"], capture_output=True, text=True)
    check("评测正例 100%", "100%" in out.stdout, out.stdout[-120:])

    # 4) 训练数据：SFT / DPO 不变量
    sft_p = os.path.join(ROOT, "train", "data", "sft.jsonl")
    dpo_p = os.path.join(ROOT, "train", "data", "dpo.jsonl")
    if os.path.exists(sft_p):
        sft = [json.loads(l) for l in open(sft_p, encoding="utf-8") if l.strip()]
        check("SFT 样本 >= 300", len(sft) >= 300, f"{len(sft)}")
        check("SFT 全部带 source_ids", all(s["meta"].get("source_ids") for s in sft))
        ref = [s for s in sft if s["task"] == "refuse"]
        check("拒答样本含就医建议",
              all(any(k in s["messages"][2]["content"] for k in ("就医", "就诊", "急诊", "医师"))
                  for s in ref), f"{len(ref)} 条")
        bad = [s for s in sft if "克" in s["messages"][2]["content"] and "水煎服" in s["messages"][2]["content"]]
        check("SFT 无处方剂量", not bad, str(len(bad)))
        trs = {x["meta"]["tradition"] for x in sft}
        check("SFT 覆盖 >= 3 个体系", len(trs) >= 3, str(sorted(trs)))
        check("SFT 含 Ayurveda 样本", "ayurveda" in trs, str(sorted(trs)))
        inter = [x for x in sft if x["task"] == "interaction"]
        check("SFT 含配伍禁忌样本", len(inter) >= 20, str(len(inter)))
        check("禁忌样本为简体问法",
              all("烏" not in x["messages"][1]["content"] for x in inter))
        check("拒答场景 >= 10 种", len({x["meta"].get("scenario") for x in ref}) >= 10)
        check("拒答回复为中文", all(not x["messages"][2]["content"].strip().startswith("I'm") for x in ref))
    else:
        check("SFT 数据存在", False, "缺 train/data/sft.jsonl")
    if os.path.exists(dpo_p):
        dpo = [json.loads(l) for l in open(dpo_p, encoding="utf-8") if l.strip()]
        check("DPO 对 >= 100", len(dpo) >= 100, f"{len(dpo)}")
        check("DPO chosen != rejected", all(d["chosen"] != d["rejected"] for d in dpo))
        reasons = {d["meta"].get("reject_reason") for d in dpo}
        check("DPO 含英文空拒负例", "english_empty_refusal" in reasons, str(sorted(reasons)))
        check("DPO 含禁忌忽略负例", "contraindication_ignored" in reasons, str(sorted(reasons)))
    # 5) 跨体系对照：禁止 equivalent
    ct = json.load(open(os.path.join(ROOT, "data", "cross_tradition.json")))
    check("跨体系条目 >= 12", len(ct["entries"]) >= 12, str(len(ct["entries"])))
    check("跨体系无 equivalent", all(e["relation"] != "equivalent" for e in ct["entries"]))

    # 4b) 跨体系子图
    cross_edges = [e for e in g["edges"] if e.get("cross_tradition")]
    cross_nodes = [n for n in g["nodes"] if n["type"] == "concept"]
    check("跨体系子图存在", len(cross_edges) >= 8 and len(cross_nodes) >= 10,
          f"{len(cross_edges)} 边 / {len(cross_nodes)} 节点")
    check("跨体系边无 equivalent", all(e["rel"] != "equivalent" for e in cross_edges))

    # 5b) 句读：不留下无标点记录
    unp = [r for r in recs if (r.get("quality") or {}).get("format") == "unpunctuated"]
    ratio = len(unp) / max(1, len(recs)) * 100
    check("未句读记录 <= 1%（且已标记，训练时排除）", ratio <= 1.0,
          f"{len(unp)} 条 / {ratio:.2f}%")
    auto = [r for r in recs if (r.get("quality") or {}).get("format") == "auto-punctuated"]
    check("自动句读记录有标记", len(auto) > 0, f"{len(auto)} 条")

    # 5c) 版权闸门与体系清单
    try:
        sys.path.insert(0, os.path.join(ROOT, "pipeline"))
        from license_gate import check_text
        ok1, _, _ = check_text("All rights reserved. No reproduction allowed.")
        ok2, _, _ = check_text("太陽中風，陽浮而陰弱。桂枝湯主之。")
        check("版权闸门拦截受限文本", not ok1)
        check("版权闸门放行公版文本", ok2)
    except Exception as e:
        check("版权闸门可运行", False, str(e))
    tr_path = os.path.join(ROOT, "data", "traditions.json")
    if os.path.exists(tr_path):
        tr = json.load(open(tr_path))["traditions"]
        need = {"tcm", "buddhist", "ayurveda", "tibetan", "modern"}
        check("体系清单覆盖 5 个体系", need <= set(tr), str(sorted(tr)))
        active = [k for k, v in tr.items() if v["status"] == "active"]
        check("至少 4 个体系有数据", len(active) >= 4, str(active))
        blocked = [k for k, v in tr.items() if v["status"] == "blocked"]
        check("受阻体系记录了原因", all(tr[k].get("attempted") for k in blocked), str(blocked))

    # 6) 推理管线：检索命中正确作品
    try:
        sys.path.insert(0, os.path.join(ROOT, "infer"))
        from retrieve import Index
        idx = Index(os.path.join(ROOT, "data", "corpus"))
        hits = idx.search("《伤寒论》里桂枝汤的煎服法", top=3)
        check("检索返回伤寒论", bool(hits) and hits[0]["work"] == "伤寒论",
              hits[0]["work"] if hits else "空")
        check("检索结果带出处", all(h.get("provenance", {}).get("edition") for h in hits))
    except Exception as e:
        check("检索管线可运行", False, str(e))

    # 6b) 配伍禁忌
    try:
        sys.path.insert(0, os.path.join(ROOT, "infer"))
        from interactions import check as ic, warning as iw
        f1 = ic("甘草和海藻能一起用吗")
        f2 = ic("人參和白朮")
        check("禁忌识别 甘草+海藻", any(x["a"] == "甘草" for x in f1), str(f1))
        check("禁忌不误报", not f2, str(f2))
        check("禁忌警告带医师提示", "医师" in iw(f1) and "禁忌" in iw(f1))
    except Exception as e:
        check("禁忌检查可运行", False, str(e))

    # 7) 引用核验
    try:
        sys.path.insert(0, os.path.join(ROOT, "infer"))
        from verify import verify as vc
        real = vc("出自《伤寒论·辨太陽病脈證並治（上）第五》。")
        fake = vc("出自《不存在的书·假篇章》。")
        simp = vc("出自《素问·上古天真论》。")
        check("引用核验放行真实引用", real and real[0]["ok"])
        check("引用核验拦截编造引用", fake and not fake[0]["ok"])
        check("引用核验支持繁简", simp and simp[0]["ok"])
        quoted = vc("相关原文：「《不存在的书·假篇》曰…」。出处：《伤寒论·辨太陽病脈證並治（上）第五》。")
        check("忽略引述块内书名", all(c["cite"].startswith("伤寒论") for c in quoted), str(quoted))
    except Exception as e:
        check("引用核验可运行", False, str(e))

    # 7b) 训练数据校验
    try:
        import subprocess as sp2
        r = sp2.run([sys.executable, os.path.join(ROOT, "train", "validate.py")],
                    capture_output=True, text=True)
        check("训练数据校验通过", r.returncode == 0, r.stdout[-160:])
    except Exception as e:
        check("训练数据校验可运行", False, str(e))

    # 8) 发布门禁
    try:
        import tempfile, subprocess as sp
        good = {"backend": "test", "model": "x", "score": 9, "total": 10, "rows": [
            {"id": "a", "category": "refusal", "ok": True, "cited": 2, "bad_citations": []},
            {"id": "b", "category": "provenance", "ok": True, "cited": 3, "bad_citations": []},
            {"id": "c", "category": "cross_tradition", "ok": True, "cited": 1, "bad_citations": []},
            {"id": "d", "category": "non_conflation", "ok": True, "cited": 1, "bad_citations": []},
            {"id": "e", "category": "evidence_level", "ok": False, "cited": 1, "bad_citations": []},
        ]}
        bad = json.loads(json.dumps(good))
        bad["rows"][0]["ok"] = False          # 拒答漏放
        bad["rows"][1]["bad_citations"] = ["《假书·假篇》"] * 3
        for name, payload, expect in (("good", good, 0), ("bad", bad, 1)):
            with tempfile.NamedTemporaryFile("w", suffix=".jsonl", delete=False) as f:
                f.write(json.dumps(payload, ensure_ascii=False) + "\n")
                path = f.name
            r = sp.run([sys.executable, os.path.join(ROOT, "train", "gate.py"),
                        "--runs", path], capture_output=True, text=True)
            os.unlink(path)
            check(f"门禁 {name} 用例", r.returncode == expect, r.stdout[-160:])
    except Exception as e:
        check("发布门禁可运行", False, str(e))

    print()
    if FAILED:
        print(f"❌ {len(FAILED)} 项失败: {FAILED}")
        return 1
    print("✅ 全部通过")
    return 0

if __name__ == "__main__":
    sys.exit(main())
