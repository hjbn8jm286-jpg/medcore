"""清洗题库：修正章节名空白与别名，保留「每个安装包 = 一本教材」的 macOS 模型。"""
import json, re, sys

ANAT = {
    "绪论": ["绪论"],
    "第一章 运动系统": ["运动系统", "第一节 运动系统", "运动系统复习"],
    "第二章 消化系统": ["消化系统"],
    "第三章 呼吸系统": ["呼吸系统"],
    "第四章 泌尿系统": ["泌尿系统"],
    "第五章 生殖系统": ["生殖系统"],
    "第六章 循环系统": ["循环系统", "循环系统知识点", "循环系统复习"],
    "第七章 内分泌系统": ["内分泌系统"],
    "第八章 感觉器": ["感觉器", "感觉器知识点", "感觉器复习", "感觉器内分泌复习"],
    "第九章 神经系统": ["神经系统"],
}
TCM = {
    "绪论": ["绪论"],
    "第一章 中医学的哲学基础": ["中医学的哲学基础", "哲学基础"],
    "第二章 中医学的主要思维方式": ["中医学的主要思维方式", "主要思维方式"],
    "第三章 藏象": ["藏象"],
    "第四章 精气血津液神": ["精气血津液神", "精气血津液"],
    "第五章 经络": ["经络"],
    "第六章 体质": ["体质"],
    "第七章 病因": ["病因"],
    "第八章 病机": ["病机"],
    "第九章 养生与防治原则": ["养生与防治原则", "养生与防治"],
}

def build_index(table):
    idx = {}
    for canonical, aliases in table.items():
        idx[canonical] = canonical
        for a in aliases:
            idx[a] = canonical
    return idx

def normalize_chapter(textbook, chapter):
    ch = (chapter or "").strip()
    if not ch:
        return "未分类"
    table = ANAT if textbook.startswith("人体解剖学") else TCM if textbook.startswith("中医基础理论") else None
    if table:
        idx = build_index(table)
        if ch in idx:
            return idx[ch]
        # 去掉「复习」后缀再试
        base = re.sub(r"复习$", "", ch).strip()
        if base in idx:
            return idx[base]
        # 包含匹配：「内脏学复习」这类跨章复习不强行归章
        for canonical in table:
            core = canonical.split(" ", 1)[-1] if " " in canonical else canonical
            if core and core in ch:
                return canonical
    return ch

def main(src, dst):
    bank = json.load(open(src, encoding="utf-8"))
    changed = 0
    for q in bank:
        old = q.get("chapter", "")
        new = normalize_chapter(q.get("textbook", ""), old)
        if new != old:
            q["chapter"] = new
            changed += 1
        # textbook 去掉首尾空白
        q["textbook"] = (q.get("textbook") or "").strip()
        q["knowledge"] = (q.get("knowledge") or "").strip()
    json.dump(bank, open(dst, "w", encoding="utf-8"), ensure_ascii=False)
    print(f"清洗 {len(bank)} 题，修正章节 {changed} 条 → {dst}")

if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2])
