#!/usr/bin/env python3
"""把整理好的题目并入内置的「人体解剖学」公共包，重新签名。

用法（用服务端 venv 的 python，因为需要 cryptography）：
  /private/tmp/medcore-server-venv2/bin/python scripts/build-bundled-anatomy.py \
      /tmp/anatomy/questions_clean.json --key ~/.medcore/publisher.key

产物就地更新 Sources/MedCoreCore/BundledContent/AnatomyApplied.{sqlite,manifest,sig}，
并打印公钥（需要同步到 BundledPractice.swift 的 pinned key）。
"""
import argparse, base64, hashlib, json, pathlib, shutil, sqlite3, sys, unicodedata
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey
from cryptography.hazmat.primitives import serialization

ROOT = pathlib.Path(__file__).resolve().parent.parent
CONTENT = ROOT / "Sources/MedCoreCore/BundledContent"
DB, MANIFEST, SIG = CONTENT / "AnatomyApplied.sqlite", CONTENT / "AnatomyApplied.manifest", CONTENT / "AnatomyApplied.sig"

def norm(s):
    return unicodedata.normalize("NFKC", s).strip()

def stem_hash(kind, prompt, options):
    parts = [kind, norm(prompt)] + sorted(norm(o) for o in options)
    joined = "".join(f"{len(p.encode())}:{p}" for p in parts)
    return hashlib.sha256(joined.encode()).hexdigest()

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("questions", help="解析后的题目 JSON")
    ap.add_argument("--key", required=True, help="Ed25519 私钥文件（base64），不存在则生成")
    ap.add_argument("--chapter-title", default="神经系统")
    args = ap.parse_args()

    key_path = pathlib.Path(args.key).expanduser()
    if key_path.exists():
        key = Ed25519PrivateKey.from_private_bytes(base64.b64decode(key_path.read_text().strip()))
        print("使用已有私钥:", key_path)
    else:
        key = Ed25519PrivateKey.generate()
        key_path.parent.mkdir(parents=True, exist_ok=True)
        key_path.write_text(base64.b64encode(key.private_bytes(
            serialization.Encoding.Raw, serialization.PrivateFormat.Raw,
            serialization.NoEncryption())).decode())
        key_path.chmod(0o600)
        print("已生成新私钥:", key_path)

    public = base64.b64encode(key.public_key().public_bytes(
        serialization.Encoding.Raw, serialization.PublicFormat.Raw)).decode()

    questions = json.load(open(args.questions, encoding="utf-8"))
    manifest = json.loads(MANIFEST.read_text())
    chapter = questions[0]["chapter"]

    work = pathlib.Path("/tmp/anatomy/AnatomyApplied.sqlite")
    shutil.copyfile(DB, work)
    db = sqlite3.connect(work)
    existing = {r[0] for r in db.execute("SELECT stem_hash FROM questions")}
    added = skipped = 0
    max_id = db.execute("SELECT COALESCE(MAX(id),0) FROM questions").fetchone()[0]
    for q in questions:
        kind = q["kind"]
        # 主观题：把「解析：」从参考答案里拆出来，答案待定时用 -1（与公共库既有约定一致）
        if kind not in ("单选", "多选", "判断") and isinstance(q.get("answerText"), str) and "解析：" in q["answerText"]:
            head, tail = q["answerText"].split("解析：", 1)
            q["answerText"] = head.strip()
            if not q.get("explanation"): q["explanation"] = tail.strip()
        options = q.get("options") or []
        if kind == "单选":
            idx = [q["answer"]]
        elif kind == "多选":
            idx = q["answerIndices"]
        else:
            idx = []
        # 主观题沿用公共库约定：answer=-1 表示答案待定，参考答案放在 payload.answerText
        stored_answer = idx[0] if idx else -1
        h = stem_hash(kind, q["prompt"], options)
        if h in existing:
            skipped += 1
            continue
        payload = {
            "textbook": "人体解剖学", "prompt": q["prompt"], "options": options,
            "answer": stored_answer, "answerIndices": idx,
            "explanation": q["explanation"], "kind": kind,
            "chapter": q["chapter"], "knowledge": q["knowledge"],
            "difficulty": 3, "catalogEditionID": "9787524700302",
        }
        if q.get("answerText"):
            payload["answerText"] = q["answerText"]
        max_id += 1
        db.execute("INSERT INTO questions VALUES(?,?,?,?,?,?,?,?,?,?,?,?)",
                   (max_id, "人体解剖学", q["prompt"], json.dumps(options, ensure_ascii=False),
                    stored_answer, q["explanation"], q["chapter"], q["knowledge"],
                    kind, 3, h, json.dumps(payload, ensure_ascii=False)))
        existing.add(h); added += 1
    db.commit()

    # 与安装器的校验保持一致
    bad = db.execute("""SELECT count(*) FROM questions WHERE id<=0 OR length(trim(prompt))=0
        OR length(chapter)=0 OR length(knowledge)=0 OR difficulty NOT BETWEEN 1 AND 5
        OR NOT json_valid(options) OR length(stem_hash)!=64""").fetchone()[0]
    bad += db.execute("""SELECT count(*) FROM questions WHERE kind='单选'
        AND (json_array_length(options) NOT BETWEEN 2 AND 26 OR answer<0
        OR answer>=json_array_length(options))""").fetchone()[0]
    dup = db.execute("SELECT count(*) FROM (SELECT stem_hash FROM questions GROUP BY stem_hash HAVING count(*)>1)").fetchone()[0]
    db.close()
    if bad or dup:
        sys.exit(f"校验失败：非法行 {bad}，重复 {dup}")

    data = work.read_bytes()
    manifest.update(questionCount=len(existing), knowledgeCount=0,
                    contentVersion=int(manifest.get("contentVersion", 1)) + 1,
                    chapterTitle=args.chapter_title,
                    sha256=hashlib.sha256(data).hexdigest())
    encoded = json.dumps(manifest, ensure_ascii=False, indent=2).encode()
    shutil.copyfile(work, DB)
    MANIFEST.write_bytes(encoded)
    SIG.write_bytes(key.sign(encoded))
    print(f"新增 {added} 题，跳过重复 {skipped} 题，总计 {len(existing)} 题")
    print("contentVersion:", manifest["contentVersion"], "sha256:", manifest["sha256"][:16], "…")
    print("PUBLIC_KEY=" + public)

if __name__ == "__main__":
    main()
