"""从已安装的公共题库包导出完整离线题库（供 Linux/Windows 离线版使用）。

读取应用的数据目录，遍历 installed_packages 里的每个包，取出每道题的 payload，
按「题型 + 题干 + 排序后选项」去重，输出与 Web/dist/bank.json 相同结构的数组。
"""
import json
import os
import sqlite3
import sys
import unicodedata
from pathlib import Path

STORE = Path(sys.argv[1] if len(sys.argv) > 1 else
             os.path.expanduser("~/Library/Containers/app.medcore.mac/Data/Library/"
                                "Application Support/MedCore"))
OUT = Path(__file__).resolve().parent / "bank-full.json"


def normalize(s: str) -> str:
    return unicodedata.normalize("NFKC", s or "").strip()


def content_key(kind, prompt, options):
    parts = [kind or "单选", normalize(prompt)] + sorted(normalize(o) for o in options)
    return "\x1e".join(parts)


def main():
    lib = sqlite3.connect(STORE / "private-v2.sqlite")
    packages = lib.execute("SELECT title, filename FROM installed_packages").fetchall()
    lib.close()

    bank, seen, per_package = [], set(), {}
    for title, filename in packages:
        path = STORE / filename
        if not path.exists():
            continue
        db = sqlite3.connect(f"file:{path}?mode=ro", uri=True)
        try:
            rows = db.execute("SELECT id, payload FROM questions ORDER BY id").fetchall()
        except sqlite3.Error:
            rows = []
        db.close()
        kept = 0
        for local_id, payload in rows:
            try:
                q = json.loads(payload)
            except Exception:
                continue
            kind = q.get("kind") or "单选"
            options = q.get("options") or []
            key = content_key(kind, q.get("prompt"), options)
            if key in seen:
                continue
            seen.add(key)
            item = {
                "id": f"{title}#{local_id}",
                "textbook": q.get("textbook") or title,
                "chapter": q.get("chapter") or "",
                "knowledge": q.get("knowledge") or "",
                "kind": kind,
                "prompt": q.get("prompt") or "",
                "options": options,
                "answerIndices": q.get("answerIndices"),
                "explanation": q.get("explanation") or "",
            }
            for extra in ("answerText", "catalogEditionID", "scoringPoints", "sourceReference"):
                if q.get(extra):
                    item[extra] = q[extra]
            bank.append(item)
            kept += 1
        per_package[title] = (len(rows), kept)

    OUT.write_text(json.dumps(bank, ensure_ascii=False), encoding="utf-8")
    print(f"输出 {OUT}（{len(bank)} 题）")
    for title, (total, kept) in sorted(per_package.items(), key=lambda kv: -kv[1][1]):
        if total:
            print(f"  {title}: 读 {total} 去重后 {kept}")


if __name__ == "__main__":
    main()
