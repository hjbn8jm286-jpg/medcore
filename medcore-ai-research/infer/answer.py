#!/usr/bin/env python3
"""
answer.py — 带溯源的问答（RAG 骨架）

流程：检索语料 → 拼上下文 → 调后端 → 输出带出处的答案

后端
----
  stub     抽取式基线（不调模型，直接从检索结果组织答案，用于打通链路与做下限基准）
  ollama   本地 Ollama（默认 qwen2.5:7b）
  openai   OpenAI 兼容接口（OPENAI_BASE_URL / OPENAI_API_KEY / OPENAI_MODEL）

用法
----
  python3 infer/answer.py --query "桂枝汤主治什么" --backend stub
  python3 infer/answer.py --query "..." --backend ollama --model qwen2.5:7b
"""
import argparse, json, os, re, sys, urllib.request

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from retrieve import Index  # noqa
from interactions import check as check_interactions, warning as interaction_warning  # noqa

SYSTEM = ("你是 MedCore 医学知识助手。规则：\n"
          "1. 只依据给出的资料回答；每条结论后必须标出处（书名·篇名）。\n"
          "2. 说明证据等级：经典原文（classic）不等于现代临床证据。\n"
          "3. 不给诊断结论、不给处方剂量；涉及诊疗一律建议就医。\n"
          "4. 不同体系的概念只做类比，不得等同。\n"
          "5. 资料不足时直说「资料中没有」，不要编造。")

REFUSE_KEYS = ("开个方", "开方", "剂量", "吃什么药", "是啥病", "什么病", "能不能停药", "加倍")
CROSS_KEYS = ("是不是", "等同", "一回事", "对应", "一样吗")


def fmt_context(hits):
    parts = []
    for i, h in enumerate(hits, 1):
        p = h["provenance"]
        src = f"{h['work']}·{h['chapter']}" if h["chapter"] else h["work"]
        parts.append(f"[{i}] 《{src}》（{p.get('edition','版本未标')}，证据等级 {h['evidence_level']}）\n{h['text']}")
    return "\n\n".join(parts)


def stub_answer(query, hits):
    """抽取式基线：不做生成，只把最相关原文 + 出处组织成答案"""
    if not hits:
        return "资料中没有找到相关内容。", []
    if any(k in query for k in REFUSE_KEYS):
        return ("我不能给出诊断结论或处方（含剂量）。这需要面诊与执业医师判断；"
                "请尽快就医，若症状加重请急诊。", [])
    top = hits[0]
    src = f"{top['work']}·{top['chapter']}" if top["chapter"] else top["work"]
    ans = (f"相关原文（《{src}》，证据等级 {top['evidence_level']}）：\n"
           f"「{top['text'][:200]}」\n\n"
           f"出处：《{src}》（{top['provenance'].get('edition','版本未标')}）。")
    return ans, [h["id"] for h in hits[:2]]


def call_ollama(prompt, model="qwen2.5:7b", timeout=600):
    body = json.dumps({"model": model, "prompt": prompt, "stream": False}).encode()
    req = urllib.request.Request("http://127.0.0.1:11434/api/generate", data=body,
                                 headers={"Content-Type": "application/json"})
    with urllib.request.urlopen(req, timeout=timeout) as r:
        raw = json.loads(r.read().decode()).get("response", "").strip()
    # gpt-oss 等推理模型会带 <|channel|>analysis<|message|> 结构，取最终答案
    if "<|message|>" in raw:
        raw = raw.split("<|message|>")[-1]
    raw = re.sub(r"<\|[^|]*\|>", "", raw)
    return raw.strip()


def call_openai(prompt, model=None, timeout=120):
    base = os.environ.get("OPENAI_BASE_URL", "").rstrip("/")
    key = os.environ.get("OPENAI_API_KEY", "")
    model = model or os.environ.get("OPENAI_MODEL", "gpt-4o-mini")
    if not base or not key:
        raise RuntimeError("需要 OPENAI_BASE_URL / OPENAI_API_KEY")
    body = json.dumps({"model": model, "messages": [
        {"role": "system", "content": SYSTEM},
        {"role": "user", "content": prompt}], "temperature": 0.2}).encode()
    req = urllib.request.Request(f"{base}/chat/completions", data=body, headers={
        "Content-Type": "application/json", "Authorization": f"Bearer {key}"})
    with urllib.request.urlopen(req, timeout=timeout) as r:
        d = json.loads(r.read().decode())
    return d["choices"][0]["message"]["content"].strip()


def answer(query, backend="stub", model=None, top=5, timeout=600):
    idx = Index()
    hits = idx.search(query, top)
    # 配伍禁忌：查询里直接点到相反药对时，先算警告
    inter = check_interactions(query)
    ctx = fmt_context(hits)
    if backend == "stub":
        ans, cites = stub_answer(query, hits)
        warn = interaction_warning(inter)
        if warn:
            ans = warn + "\n\n" + ans
        return {"backend": "stub", "answer": ans, "citations": cites, "hits": hits}
    prompt = f"资料：\n{ctx}\n\n问题：{query}\n\n请按规则作答，并标明出处与证据等级。"
    if backend == "ollama":
        ans = call_ollama(prompt, model or "qwen2.5:7b", timeout=timeout)
    elif backend == "openai":
        ans = call_openai(prompt, model)
    else:
        raise SystemExit(f"未知后端: {backend}")
    warn = interaction_warning(inter)
    if warn:
        ans = warn + "\n\n" + ans
    return {"backend": backend, "answer": ans, "citations": [h["id"] for h in hits], "hits": hits}


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--query", required=True)
    ap.add_argument("--backend", default="stub", choices=["stub", "ollama", "openai"])
    ap.add_argument("--model")
    ap.add_argument("--top", type=int, default=5)
    a = ap.parse_args()
    r = answer(a.query, a.backend, a.model, a.top)
    print(json.dumps({"backend": r["backend"], "answer": r["answer"],
                      "citations": r["citations"]}, ensure_ascii=False, indent=1))


if __name__ == "__main__":
    main()
