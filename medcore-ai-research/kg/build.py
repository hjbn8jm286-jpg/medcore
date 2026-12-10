#!/usr/bin/env python3
"""
build.py — 知识图谱骨架

从语料里抽取实体与关系，输出 nodes/edges。
实体类型：方剂 formula / 药材 herb / 证候 syndrome / 病名 disease / 典籍 work / 穴位 point
关系：contains（方剂-药材）、treats（方剂-证候）、mentions（文-实体）、cites（文-典籍）

注意：这里只做「体系内」关系。跨体系对应必须人工审核后写入 cross_refs，
不做自动归并——这是项目原则。
"""
import argparse, glob, json, os, re, collections

HERBS = set("""甘草 人参 黄芪 白术 茯苓 当归 川芎 白芍 熟地黄 生地黄 桂枝 麻黄 生姜 大枣
柴胡 黄芩 半夏 黄连 黄柏 栀子 石膏 知母 麦冬 五味子 丹参 桃仁 红花 陈皮 枳实 厚朴
附子 干姜 细辛 吴茱萸 山药 枸杞 菊花 金银花 连翘 薄荷 防风 羌活 独活 葛根 升麻
泽泻 猪苓 车前子 滑石 木通 大黄 芒硝 火麻仁 龙骨 牡蛎 酸枣仁 远志 石菖蒲""".split())

FORMULAS = set("""桂枝汤 麻黄汤 小柴胡汤 大柴胡汤 四逆汤 理中丸 四君子汤 四物汤 八珍汤
六味地黄丸 补中益气汤 逍遥散 归脾汤 血府逐瘀汤 二陈汤 平胃散 白虎汤 承气汤 小青龙汤
五苓散 真武汤 苓桂术甘汤 炙甘草汤 酸枣仁汤 天麻钩藤饮 镇肝熄风汤 独活寄生汤""".split())

SYNDROMES = set("""气虚 血虚 阴虚 阳虚 气滞 血瘀 痰湿 湿热 寒湿 风热 风寒 肝郁 脾虚 肾虚
心阳虚 肺气虚 胃热 胆郁痰扰 气血两虚 阴阳两虚 上热下寒""".split())

POINTS = set("""合谷 足三里 三阴交 太冲 内关 外关 曲池 百会 关元 气海 神阙 涌泉 太溪 丰隆
血海 阴陵泉 阳陵泉 中脘 天枢 膻中 命门 大椎 风池 肩井 委中 承山""".split())

PATTERNS = [(HERBS, "herb"), (FORMULAS, "formula"), (SYNDROMES, "syndrome"), (POINTS, "point")]



# ---------- 方剂组成精确解析（高置信） ----------
DOSE_UNIT = r"(?:兩|两|枚|升|斤|銖|铢|分|個|个|片|錢|钱|合|把|莖|茎|尺|寸)"
HERB_NAME = r"[\u4e00-\u9fff]{1,4}"
COMP_RE = re.compile(
    r"([\u4e00-\u9fff]{2,8}(?:湯|丸|散))方?[：:]?\s*((?:" + HERB_NAME + r"\s*(?:[一二三四五六七八九十百半]+|\d+)\s*" + DOSE_UNIT + r"[^\s，。；]{0,8}[\s　、]?)+)")


def parse_compositions(text):
    """从「XX湯方：桂枝三兩 芍藥三兩 …」解析方剂组成

    返回 [(formula_name, [(herb, dose_text), ...])]，只保留 >=2 味药的解析结果。
    """
    out = []
    for m in COMP_RE.finditer(text):
        name = m.group(1)
        body = m.group(2)
        herbs = []
        for hm in re.finditer(r"([\u4e00-\u9fff]{1,5}?)[\s　]*((?:[一二三四五六七八九十百半]+|\d+)\s*" + DOSE_UNIT + r")", body):
            herbs.append((hm.group(1).strip(), hm.group(2).strip()))
        # 去掉误把方名当药材的情况
        herbs = [(h, d) for h, d in herbs if h not in ("方", name) and len(h) >= 1]
        if len(herbs) >= 2:
            out.append((name, herbs))
    return out



# ---------- 本草条目解析：药材 → 性味 + 主治（高置信） ----------
BENCAO_HEAD = re.compile(r"^([\u4e00-\u9fff]{1,6})\s*[：:]?\s*(味[^。]{0,40})")
INDICATION_RE = re.compile(r"(?:主|治|療|疗)([^。]{2,80})")


def parse_bencao(text):
    """解析「青芝 味酸平。主明目，補肝氣…」这类条目

    返回 (药材名, 性味, [主治片段]) 或 None
    """
    m = BENCAO_HEAD.match(text.strip())
    if not m:
        return None
    name, flavor = m.group(1).strip(), m.group(2).strip()
    if len(name) < 1 or not flavor.startswith("味"):
        return None
    inds = [x.strip() for x in INDICATION_RE.findall(text) if len(x.strip()) >= 2]
    return name, flavor, inds



# ---------- 方-证 主治关系（从「…者，X主之」条文） ----------
ZHUZHI_RE = re.compile(r"([\u4e00-\u9fff]{2,10}(?:湯|丸|散))主之")
# 补充：宜X湯 / 與X湯 / 屬X湯證 / 以X湯主之
YI_RE = re.compile(r"(?:宜|與|与|屬|属|以)\s*([\u4e00-\u9fff]{2,10}(?:湯|丸|散))")
SYNDROME_HINT = ("中風", "中风", "傷寒", "伤寒", "病", "證", "证", "逆", "結", "结", "痞", "煩", "烦")
SYNDROME_TAIL = ("病", "證", "中风", "中風", "伤寒", "傷寒", "逆", "痞", "结", "結",
                 "烦", "煩", "热", "熱", "利", "痛", "渴", "满", "滿")


def parse_treats(text):
    """从条文中抽「证 → 方」：证候取条文首个分句（2–14 字）"""
    out = []
    text = re.sub(r"〈[^〉]*〉", "", text)      # 去掉校注夹注
    for m in ZHUZHI_RE.finditer(text):
        formula = m.group(1)
        head = text[:m.start()]
        seg = re.split(r"[，。；：]", head)[0].strip()
        seg = re.sub(r"^[一二三四五六七八九十百零〇\d]+[、.．]\s*", "", seg)   # 去条文序号
        seg = re.sub(r"^(傷寒|伤寒|病)", "", seg)
        seg = re.sub(r"[者也]$", "", seg).strip()
        seg = re.sub(r"^(人|者|其|此)", "", seg).strip()
        if "日" in seg or re.search(r"[\d一二三四五六七八九十]{2,}日", seg):   # 病程描述不算证候
            continue
        if re.search(r"湯|丸|散|善|故|此|凡|若", seg):                        # 分句里含方名/虚词，剔除
            continue
        if (3 <= len(seg) <= 14 and any(h in seg for h in SYNDROME_HINT)
                and seg.endswith(SYNDROME_TAIL)):
            out.append((seg, formula))

    # 补充模式：宜/與/屬 X湯 —— 证候仍取首个分句
    for m in YI_RE.finditer(text):
        formula = m.group(1)
        head = text[:m.start()]
        seg = re.split(r"[，。；：]", head)[0].strip()
        seg = re.sub(r"^[一二三四五六七八九十百零〇\d]+[、.．]\s*", "", seg)
        seg = re.sub(r"^(傷寒|伤寒|病)", "", seg)
        seg = re.sub(r"[者也]$", "", seg).strip()
        seg = re.sub(r"^(人|者|其|此)", "", seg).strip()
        if "日" in seg or len(seg) < 2 or len(seg) > 14:
            continue
        if re.search(r"湯|丸|散|善|故|此|凡|若", seg):
            continue
        if any(h in seg for h in SYNDROME_HINT):
            out.append((seg, formula))
    return out



# ---------- 频次驱动的术语抽取（补充词典未覆盖的方/证/病/穴） ----------
TERM_PAT = re.compile(r"([\u4e00-\u9fff]{2,5})(湯|丸|散|證|病|穴)")
SUFFIX_TYPE = {"湯": "formula", "丸": "formula", "散": "formula",
               "證": "syndrome", "病": "disease", "穴": "point"}
MIN_TERM_FREQ = 3
LEADING_STOP = "宜用與与以服主治屬属為为此此諸诸動动則则而其於于所乃即"
FUNC_CHARS = set("之其則则也者為为此此是諸诸而以及於于所乃即矣焉哉曰如若夫且")


def clean_term(name, typ):
    """去掉动词前缀与含虚词的伪术语"""
    n = name
    while n and n[0] in LEADING_STOP:
        n = n[1:]
    if len(n) < 3:
        return None
    core = n[:-1] if n[-1] in "湯丸散證病穴" else n
    if any(c in FUNC_CHARS for c in core):
        return None
    if typ == "disease" and len(core) > 4:
        return None
    if typ == "point" and len(core) > 3:
        return None
    if len(core) < 2:
        return None
    return n


def mine_terms(recs):
    """统计「X湯/X證/X病/X穴」出现频次，返回 {term: (type, count)}"""
    cnt = {}
    for r in recs:
        for m in TERM_PAT.finditer(r["text"]):
            raw, suf = m.group(1) + m.group(2), m.group(2)
            typ = SUFFIX_TYPE[suf]
            name = clean_term(raw, typ)
            if not name:
                continue
            key = (name, typ)
            cnt[key] = cnt.get(key, 0) + 1
    return {k: v for k, v in cnt.items() if v >= MIN_TERM_FREQ}



# ---------- 药对关系（七情）：相反/相恶/相畏/相须/相使 ----------
QI_QING = {"反": "incompatible", "畏": "mutual_restraint", "惡": "antagonistic",
           "恶": "antagonistic", "須": "synergy", "须": "synergy",
           "使": "synergy", "殺": "detoxifying", "杀": "detoxifying"}


def mine_herb_relations(text, herb_names):
    """在文本里找「A反B」这类药对表述。herb_names 按长度降序，避免截断。"""
    out = []
    for h1 in herb_names:
        if h1 not in text:
            continue
        start = 0
        while True:
            i = text.find(h1, start)
            if i == -1:
                break
            tail = text[i + len(h1): i + len(h1) + 8]
            m = re.match(r"([反畏惡恶須须使殺杀])", tail[:1]) if tail else None
            if m:
                rel = QI_QING[m.group(1)]
                rest = tail[1:]
                for h2 in herb_names:
                    if rest.startswith(h2) and h2 != h1:
                        out.append((h1, rel, h2))
                        break
            start = i + len(h1)
    return out



# ---------- Ayurveda 术语（梵文 IAST） ----------
AYURVEDA_TERMS = {
    "vāta": "doṣa", "pitta": "doṣa", "kapha": "doṣa", "śleṣman": "doṣa",
    "agni": "concept", "āma": "concept", "rasa": "concept", "rakta": "concept",
    "māṃsa": "concept", "medas": "concept", "asthi": "concept", "majjan": "concept",
    "śukra": "concept", "prāṇa": "concept", "ojas": "concept", "srotas": "concept",
    "doṣa": "concept", "dhātu": "concept", "mala": "concept", "prakṛti": "concept",
    "sattva": "concept", "rajas": "concept", "tamas": "concept",
    "jvara": "disease", "kāsa": "disease", "śvāsa": "disease", "grahaṇī": "disease",
    "prameha": "disease", "kuṣṭha": "disease", "unmāda": "disease", "śotha": "disease",
}


def extract_ayurveda_terms(text, tradition):
    """在梵文转写文本里找术语（词边界匹配）"""
    out = []
    for term, typ in AYURVEDA_TERMS.items():
        if re.search(rf"(?<![\wāīūṛṝḷḹṃḥśṣṭḍṇñṅ]){re.escape(term)}(?![\wāīūṛṝḷḹṃḥśṣṭḍṇñṅ])",
                     text, re.I):
            out.append((term, typ))
    return out



# ---------- 中医病证词典（金匮/伤寒/温病篇名与常见病证） ----------
CLASSICAL_SYNDROMES = ['太陽病', '陽明病', '少陽病', '太陰病', '少陰病', '厥陰病', '中風', '傷寒', '溫病', '暑溫', '濕溫', '秋燥', '風溫', '春溫', '冬溫', '溫毒', '溫疫', '伏暑', '瘧病', '痢疾', '霍亂', '痙病', '濕病', '暍病', '百合病', '狐惑', '陰陽毒', '陰陽毒病', '血痹', '虛勞', '肺痿', '肺癰', '咳嗽上氣', '奔豚', '胸痹', '心痛', '腹滿', '寒疝', '宿食', '痰飲', '消渴', '水氣', '黃疸', '驚悸', '吐衄', '下血', '瘀血', '嘔吐', '噦', '下利', '腸癰', '蛔蟲', '妊娠', '產後', '臟躁', '癲狂', '癇證', '眩暈', '頭痛', '腰痛', '痹證', '痿證', '厥證', '鬱證', '汗證', '血證', '痰證', '飲證', '水腫', '淋證', '癃閉', '遺精', '陽痿', '便秘', '泄瀉', '胃痛', '腹痛', '脅痛', '黃疸', '積聚', '癥瘕', '鼓脹', '瘧疾', '咳嗽', '喘證', '哮證', '肺脹', '肺癆', '失音', '喉痹', '乳蛾', '口瘡', '牙痛', '目赤', '耳鳴', '鼻淵', '鼻衄', '血淋', '石淋', '膏淋', '氣淋', '勞淋', '尿濁', '遺尿', '自汗', '盜汗', '心悸', '怔忡', '失眠', '健忘', '痴呆', '顫證', '痙證', '痿躄', '腳氣', '脫肛', '痔瘡', '疝氣', '乳癖', '月經不調', '痛經', '閉經', '崩漏', '帶下', '不孕', '惡阻', '子腫', '子癇', '乳少', '乳癰', '陰癢', '陽強', '遺溺']


def mine_dictionary_syndromes(text):
    """按词典命中病证名（长度降序，避免被短词截断）"""
    hit = []
    for term in sorted(set(CLASSICAL_SYNDROMES), key=len, reverse=True):
        if term in text:
            hit.append(term)
    return hit


def load(corpus):
    recs = []
    for f in sorted(glob.glob(os.path.join(corpus, "*.jsonl"))):
        for line in open(f, encoding="utf-8"):
            line = line.strip()
            if line:
                recs.append(json.loads(line))
    return recs


def build(recs):
    nodes, edges = {}, []
    def add(nid, ntype, name, tradition):
        if nid not in nodes:
            nodes[nid] = {"id": nid, "type": ntype, "name": name, "traditions": {tradition}}
        else:
            nodes[nid]["traditions"].add(tradition)

    for r in recs:
        tr = r["tradition"]
        wid = f"work:{r['work']}"
        add(wid, "work", r["work"], tr)
        found = collections.defaultdict(set)
        for pool, typ in PATTERNS:
            for term in pool:
                if term and term in r["text"]:
                    add(f"{typ}:{term}", typ, term, tr)
                    found[typ].add(term)
                    edges.append({"from": f"work:{r['work']}", "to": f"{typ}:{term}",
                                  "rel": "mentions", "evidence": r["evidence_level"],
                                  "record": r["id"]})
        # 方-证：条文级主治关系（高置信）
        for syn, fname in parse_treats(r["text"]):
            add(f"syndrome:{syn}", "syndrome", syn, tr)
            add(f"formula:{fname}", "formula", fname, tr)
            edges.append({"from": f"formula:{fname}", "to": f"syndrome:{syn}",
                          "rel": "treats", "confidence": "high",
                          "record": r["id"], "evidence": r["evidence_level"]})

        # 病证词典命中（标注 source=dictionary）
        for term in mine_dictionary_syndromes(r["text"]):
            nid = f"syndrome:{term}"
            add(nid, "syndrome", term, tr)
            nodes[nid].setdefault("source", "dictionary")
            edges.append({"from": nid, "to": f"work:{r['work']}", "rel": "in_work",
                          "record": r["id"], "evidence": r["evidence_level"]})

        # Ayurveda：梵文术语（doṣa / dhātu / 病名等）
        if tr == "ayurveda":
            for term, typ in extract_ayurveda_terms(r["text"], tr):
                nid = f"{typ}:{term}"
                add(nid, typ, term, tr)
                edges.append({"from": nid, "to": f"work:{r['work']}", "rel": "mentions",
                              "record": r["id"], "evidence": r["evidence_level"]})

        # 本草：药材性味 + 主治（高置信，来自《神农本草经》条目）
        bc = parse_bencao(r["text"])
        if bc:
            bname, flavor, inds = bc
            nid = f"herb:{bname}"
            add(nid, "herb", bname, tr)
            node = nodes[nid]
            node.setdefault("flavor", flavor)
            if inds:
                node.setdefault("indications", [])
                for x in inds:
                    if x not in node["indications"]:
                        node["indications"].append(x)
                node["indication_source"] = r["id"]
            edges.append({"from": nid, "to": f"work:{r['work']}", "rel": "defined_in",
                          "record": r["id"], "evidence": r["evidence_level"]})

        # 方剂-药材：先尝试精确解析（高置信）
        for fname, herbs in parse_compositions(r["text"]):
            add(f"formula:{fname}", "formula", fname, tr)
            for hname, dose in herbs:
                add(f"herb:{hname}", "herb", hname, tr)
                edges.append({"from": f"formula:{fname}", "to": f"herb:{hname}",
                              "rel": "contains", "dose": dose, "confidence": "high",
                              "record": r["id"], "evidence": r["evidence_level"]})
        # 兜底：同段共现只作弱候选（标记 needs_review）
        for fm in found.get("formula", ()):
            for hb in found.get("herb", ()):
                edges.append({"from": f"formula:{fm}", "to": f"herb:{hb}",
                              "rel": "contains?", "needs_review": True, "record": r["id"]})
        for fm in found.get("formula", ()):
            for sy in found.get("syndrome", ()):
                edges.append({"from": f"formula:{fm}", "to": f"syndrome:{sy}",
                              "rel": "treats?", "needs_review": True, "record": r["id"]})

    # 药对关系（七情）：从原文挖「A反B/A畏B/A惡B/A須B」
    herb_names = sorted({n["name"] for n in nodes.values() if n["type"] == "herb"},
                        key=len, reverse=True)
    for r in recs:
        for h1, rel, h2 in mine_herb_relations(r["text"], herb_names):
            edges.append({"from": f"herb:{h1}", "to": f"herb:{h2}", "rel": rel,
                          "confidence": "high", "record": r["id"],
                          "evidence": r["evidence_level"]})

    # 频次挖掘：只补词典没覆盖的
    mined = mine_terms(recs)
    for (name, typ), freq in mined.items():
        nid = f"{typ}:{name}"
        if nid in nodes:
            continue
        nodes[nid] = {"id": nid, "type": typ, "name": name,
                      "traditions": sorted({r["tradition"] for r in recs}),
                      "mined": True, "freq": freq}

    for n in nodes.values():
        n["traditions"] = sorted(n["traditions"])
    return {"nodes": list(nodes.values()), "edges": edges,
            "stats": {"nodes": len(nodes), "edges": len(edges)}}



# ---------- 跨体系概念层（来自 data/cross_tradition.json，人工审核前标 pending） ----------
def build_cross_layer(g, cross_path=None):
    cross_path = cross_path or os.path.join(os.path.dirname(os.path.dirname(
        os.path.abspath(__file__))), "data", "cross_tradition.json")
    if not os.path.exists(cross_path):
        return 0
    d = json.load(open(cross_path))
    added = 0
    ids = {n["id"] for n in g["nodes"]}
    for i, e in enumerate(d.get("entries", [])):
        a, b = e["concept_a"], e["concept_b"]
        for side in (a, b):
            nid = f"concept:{side['tradition']}:{side['term']}"
            if nid not in ids:
                g["nodes"].append({"id": nid, "type": "concept", "name": side["term"],
                                   "traditions": [side["tradition"]],
                                   "cross_tradition": True,
                                   "note": side.get("note", "")})
                ids.add(nid); added += 1
        g["edges"].append({
            "from": f"concept:{a['tradition']}:{a['term']}",
            "to": f"concept:{b['tradition']}:{b['term']}",
            "rel": e["relation"], "reason": e.get("reason", ""),
            "reviewed_by": e.get("reviewed_by", "pending"),
            "cross_tradition": True, "entry": i,
        })
    g["stats"]["nodes"] = len(g["nodes"])
    g["stats"]["edges"] = len(g["edges"])
    return added



# ---------- 配伍禁忌（十八反 / 十九畏，来自 data/drug_interactions.json） ----------
def build_interaction_layer(g):
    path = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))),
                        "data", "drug_interactions.json")
    if not os.path.exists(path):
        return 0
    d = json.load(open(path))
    added = 0

    def node_for(name):
        nid = f"herb:{name}"
        if nid not in {n["id"] for n in g["nodes"]}:
            g["nodes"].append({"id": nid, "type": "herb", "name": name,
                               "traditions": ["tcm"], "source": "reference"})
        return nid

    for grp in d.get("eighteen_antagonisms", {}).get("pairs", []):
        a = node_for(grp["herb"])
        for b in grp["opposes"]:
            bid = node_for(b)
            g["edges"].append({"from": a, "to": bid, "rel": "incompatible",
                               "source": "reference", "classical": "十八反",
                               "reviewed_by": d.get("reviewed_by", "pending"),
                               "verse": d["eighteen_antagonisms"]["verse"]})
            added += 1
    for pr in d.get("nineteen_fears", {}).get("pairs", []):
        a = node_for(pr["herb"]); b = node_for(pr["fears"])
        g["edges"].append({"from": a, "to": b, "rel": "mutual_restraint",
                           "source": "reference", "classical": "十九畏",
                           "reviewed_by": d.get("reviewed_by", "pending"),
                           "verse": d["nineteen_fears"]["verse"]})
        added += 1
    g["stats"]["nodes"] = len(g["nodes"]); g["stats"]["edges"] = len(g["edges"])
    return added


def main():
    ap = argparse.ArgumentParser(); ap.add_argument("--corpus", required=True)
    ap.add_argument("--out", required=True)
    a = ap.parse_args()
    g = build(load(a.corpus))
    n_cross = build_cross_layer(g)
    n_inter = build_interaction_layer(g)
    os.makedirs(os.path.dirname(os.path.abspath(a.out)), exist_ok=True)
    json.dump(g, open(a.out, "w"), ensure_ascii=False, indent=1)
    print(f"节点 {g['stats']['nodes']} 个，边 {g['stats']['edges']} 条 → {a.out}")
    by_type = collections.Counter(n["type"] for n in g["nodes"])
    print("节点类型:", dict(by_type))
    print(f"跨体系概念节点: 新增 {n_cross} 个")
    print(f"配伍禁忌边: 新增 {n_inter} 条（十八反/十九畏，source=reference）")

if __name__ == "__main__":
    main()
