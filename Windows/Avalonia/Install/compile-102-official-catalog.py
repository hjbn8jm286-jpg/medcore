#!/usr/bin/env python3
"""Compile shipping Mac MedCore 1.0.2 (229) official catalog artifacts for Windows.

Reads the shipping app bundle (or a provided copy). Never opens a personal library.
"""
from __future__ import annotations

import hashlib
import json
import re
import shutil
import sqlite3
from collections import defaultdict
from pathlib import Path

MAC_APP = Path("/Users/dangzihao/Applications/MedCore.app/Contents/Resources")
MAC_BANK = MAC_APP / "MedCore_MedCoreCore.bundle"
SWIFT_DIR = Path("/Users/dangzihao/Documents/ChatGPT/MedCore/Sources/MedCore")
OUT_BANK = Path("/Users/dangzihao/Documents/ChatGPT/MedCore/Windows/Avalonia/MedCore.App/Assets/OfficialBank")

KEYS = [
    "9Rx/O37N1KvPJw06jpZDRIGGhgdP2+DL9pOnpSv43zE=",
    "7vOd355AGWCqY0yRyWSYo6WcTLfuamUKtqmqVshQzAQ=",
    "R/LmZpIQ3yym5kAfecx2RwUD9Cv/lUAtkHxBwUs+xWg=",
    "rTVLQyMwbcSX1dGW8z9braaZTtDF/qNDXmkBOZMQuWQ=",
]

JSON_EVIDENCE = [
    ("ReviewedAnatomyIntakeEvidence.json", "5D4BC0A9-3107-56D5-B3CE-AD1E2D0DDC2F"),
    ("ReviewedTCMBankEvidence.json", "E1CB0039-0000-4000-8000-000000000001"),
    ("ReviewedMeridian220Evidence.json", "D1E13881-8A2F-5C5F-8542-6D3366A69D18"),
    ("ReviewedWorkbook221Evidence.json", "E0509F04-9D32-5FBD-A554-644D51B03089"),
    ("ReviewedWorkbook222Evidence.json", "939E32EB-6433-5B2E-BBC8-BCFA97919943"),
]


def sha256_bytes(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def fingerprint(prompt: str, options: list[str], kind: str, answer, indices, answer_text: str | None) -> str:
    idx = indices if indices is not None else []
    payload = "\u001e".join(
        [
            prompt,
            "\u001f".join(options),
            kind,
            str(answer),
            ",".join(str(i) for i in idx),
            answer_text or "",
        ]
    )
    return sha256_bytes(payload.encode("utf-8"))


def load_official_questions() -> dict[str, dict]:
    questions = {}
    for mf in sorted(MAC_BANK.glob("*.manifest")):
        man = json.loads(mf.read_text())
        pid = man["packageID"]
        con = sqlite3.connect(f"file:{mf.with_suffix('.sqlite')}?mode=ro", uri=True)
        for row in con.execute(
            "SELECT id, textbook, prompt, options, answer, explanation, chapter, knowledge, kind, difficulty, payload FROM questions"
        ):
            qid, textbook, prompt, options_s, answer, explanation, chapter, knowledge, kind, difficulty, payload_s = row
            payload = json.loads(payload_s) if payload_s else {}
            options = payload.get("options") if isinstance(payload.get("options"), list) else json.loads(options_s)
            kind_v = payload.get("kind") or kind
            prompt_v = payload.get("prompt") if payload.get("prompt") is not None else prompt
            answer_v = payload["answer"] if "answer" in payload else answer
            indices = payload.get("answerIndices")  # may be missing
            answer_text = payload.get("answerText")
            qkey = f"{pid}:{qid}"
            questions[qkey] = {
                "id": qkey,
                "packageID": pid,
                "localID": qid,
                "textbook": payload.get("textbook") or textbook,
                "chapter": payload.get("chapter") or chapter,
                "kind": kind_v,
                "prompt": prompt_v,
                "options": options,
                "answer": answer_v,
                "answerIndices": indices,
                "answerText": answer_text,
                "catalogEditionID": payload.get("catalogEditionID") or man.get("catalogEditionID"),
                "hash": fingerprint(prompt_v, options, kind_v, answer_v, indices, answer_text),
            }
        con.close()
    return questions


INIT_RE = re.compile(
    r"\.init\(\s*questionID\s*:\s*\"([^\"]+)\"\s*,\s*questionHash\s*:\s*\"([^\"]+)\"\s*,\s*edition\s*:\s*\"([^\"]+)\"\s*,\s*page\s*:\s*(\d+)\s*,\s*heading\s*:\s*\"((?:\\.|[^\"\\])*)\"\s*,\s*anchor\s*:\s*\"((?:\\.|[^\"\\])*)\"\s*,\s*paragraphHash\s*:\s*\"([^\"]+)\"([^)]*)\)",
    re.S,
)


def unescape_swift(s: str) -> str:
    return bytes(s, "utf-8").decode("unicode_escape") if "\\" in s else s


def parse_swift_links() -> list[dict]:
    files = [
        "VerifiedTextbookLinks.swift",
        "AdditionalTextbookLinks.swift",
        "DigestiveTextbookLinks.swift",
        "ExpandedTextbookLinks.swift",
        "CardioRespTextbookLinks.swift",
        "MultiAnchorTextbookLinks.swift",
        "AliasTextbookLinks.swift",
        "Batch28TextbookLinks.swift",
        "Batch29TextbookLinks.swift",
        "Batch30TextbookLinks.swift",
        "PublicPracticeEvidence.swift",
        "AChapterBankTextbookEvidence.swift",
        "AExamTextbookEvidence.swift",
        "ApprovedTCMEvidence.swift",
        "TCMTextbookLinks.swift",
    ]
    links = []
    for name in files:
        path = SWIFT_DIR / name
        if not path.exists():
            continue
        text = path.read_text()
        for m in INIT_RE.finditer(text):
            trailing = m.group(8) or ""
            inferred = "pageNumberInferred:true" in trailing.replace(" ", "")
            links.append(
                {
                    "questionID": m.group(1),
                    "questionHash": m.group(2),
                    "edition": m.group(3),
                    "page": int(m.group(4)),
                    "heading": unescape_swift(m.group(5)),
                    "anchor": unescape_swift(m.group(6)),
                    "paragraphHash": m.group(7),
                    "inferred": inferred,
                    "source": name,
                }
            )
    return links


def emit_locator(qid: str, qhash: str, edition: str, loc: dict, source: str, note: str | None = None, inferred: bool | None = None):
    anchor = loc.get("anchor") or ""
    heading = loc.get("heading") or anchor
    item = {
        "questionID": qid,
        "questionHash": qhash,
        "edition": loc.get("edition") or edition,
        "page": loc.get("page") or 0,
        "heading": heading,
        "anchor": anchor,
        "paragraphHash": loc.get("paragraphHash") or "",
        "source": source,
    }
    if note:
        item["supportNote"] = note
    if inferred:
        item["inferred"] = True
    return item


def compile_links(questions: dict[str, dict]) -> tuple[list[dict], dict]:
    stats = defaultdict(int)
    seen = set()
    out = []

    def add(item: dict, bucket: str):
        key = (
            item["questionID"],
            item["questionHash"],
            item["edition"],
            item["page"],
            item["paragraphHash"],
            item.get("anchor") or "",
        )
        if key in seen:
            stats["duplicate_skipped"] += 1
            return
        seen.add(key)
        out.append(item)
        stats[bucket] += 1
        stats["total"] += 1

    # 1) JSON evidence from the shipping 1.0.2 bundle, keyed by official packageID:localID + hash.
    for filename, namespace in JSON_EVIDENCE:
        data = json.loads((MAC_APP / filename).read_text())
        edition = data.get("edition") or ""
        rows = data.get("rows") or []
        matched = 0
        hash_mismatch = 0
        missing_q = 0
        for row in rows:
            local_id = row["localID"]
            qid = f"{namespace}:{local_id}"
            q = questions.get(qid)
            if q is None:
                missing_q += 1
                continue
            if q["hash"] != row["questionHash"]:
                hash_mismatch += 1
                continue
            if row.get("chapter") and row["chapter"] != q["chapter"]:
                stats[f"{filename}:chapter_mismatch"] += 1
                continue
            note = None
            if filename in ("ReviewedAnatomyIntakeEvidence.json", "ReviewedTCMBankEvidence.json"):
                extra = row.get("supportNote") or ""
                note = "电子正文定位；未据印刷版核对页码。" + extra
            for loc in row.get("locators") or []:
                add(emit_locator(qid, row["questionHash"], edition, loc, filename, note), filename)
            matched += 1
        stats[f"{filename}:rows"] = len(rows)
        stats[f"{filename}:matched"] = matched
        stats[f"{filename}:missing"] = missing_q
        stats[f"{filename}:hash_mismatch"] = hash_mismatch

    # 2) Public corrections from the shipping bundle. Match official questions by
    #    namespace/localID when present, else by textbook/kind/chapter/knowledge identity + hash later if needed.
    corrections = json.loads((MAC_APP / "ReviewedPublicCorrections.json").read_text())
    corr_applied = 0
    for entry in corrections:
        ident = entry.get("identity") or {}
        ns = ident.get("namespace")
        local_id = ident.get("localID")
        q = None
        if ns and local_id is not None:
            q = questions.get(f"{ns}:{local_id}")
        if q is None:
            stats["corrections_unresolved"] += 1
            continue
        # Corrections in Mac registry take precedence by identity; still require the live question to exist.
        for loc in entry.get("locators") or []:
            add(
                emit_locator(
                    q["id"],
                    q["hash"],
                    loc.get("edition") or q.get("catalogEditionID") or "",
                    loc,
                    "ReviewedPublicCorrections.json",
                ),
                "ReviewedPublicCorrections.json",
            )
        corr_applied += 1
    stats["corrections_applied"] = corr_applied
    stats["corrections_total"] = len(corrections)

    # 3) Swift audited arrays: keep only when the official question exists and the hash matches.
    swift_links = parse_swift_links()
    stats["swift_parsed"] = len(swift_links)
    for link in swift_links:
        q = questions.get(link["questionID"])
        if q is None:
            stats["swift_unknown_id"] += 1
            continue
        if q["hash"] != link["questionHash"]:
            stats["swift_hash_mismatch"] += 1
            continue
        add(
            emit_locator(
                link["questionID"],
                link["questionHash"],
                link["edition"],
                {
                    "page": link["page"],
                    "heading": link["heading"],
                    "anchor": link["anchor"],
                    "paragraphHash": link["paragraphHash"],
                },
                link["source"],
                inferred=link["inferred"],
            ),
            "swift:" + link["source"],
        )

    # Stable order: questionID, page, paragraphHash
    out.sort(key=lambda x: (x["questionID"], x["page"], x["paragraphHash"], x.get("anchor") or ""))
    return out, dict(stats)


def write_inventory(questions: dict, links: list[dict], extra_files: dict[str, str]) -> dict:
    packs = []
    knowledge_total = 0
    for mf in sorted(MAC_BANK.glob("*.manifest")):
        man = json.loads(mf.read_text())
        sqlite = mf.with_suffix(".sqlite")
        sig = mf.with_suffix(".sig")
        con = sqlite3.connect(f"file:{sqlite}?mode=ro", uri=True)
        kcount = con.execute("select count(*) from knowledge_points").fetchone()[0]
        qcount = con.execute("select count(*) from questions").fetchone()[0]
        con.close()
        knowledge_total += kcount
        packs.append(
            {
                "packageID": man["packageID"],
                "file": sqlite.name,
                "manifest": mf.name,
                "signature": sig.name,
                "title": man.get("title"),
                "chapterTitle": man.get("chapterTitle"),
                "catalogEditionID": man.get("catalogEditionID"),
                "contentVersion": man.get("contentVersion"),
                "questionCount": qcount,
                "knowledgeCount": kcount,
                "sha256": sha256_file(OUT_BANK / sqlite.name),
                "manifestSha256": sha256_file(OUT_BANK / mf.name),
                "signatureSha256": sha256_file(OUT_BANK / sig.name),
            }
        )

    names = sorted(p.name for p in OUT_BANK.rglob("*") if p.is_file())
    catalog = hashlib.sha256()
    for name in names:
        rel = (OUT_BANK.joinpath(*name.split("/")) if False else None)
    # catalog pin over relative paths
    rels = sorted(
        str(p.relative_to(OUT_BANK)).replace("\\", "/")
        for p in OUT_BANK.rglob("*")
        if p.is_file()
    )
    catalog = hashlib.sha256()
    for rel in rels:
        catalog.update(f"{rel}={sha256_file(OUT_BANK / rel)}\n".encode())

    inventory = {
        "schema": "medcore-official-bank-1.0.2",
        "productVersion": "1.0.2",
        "build": 229,
        "packCount": len(packs),
        "questionCount": sum(p["questionCount"] for p in packs),
        "knowledgeCount": knowledge_total,
        "verifiedLinkCount": len(links),
        "verifiedQuestionCount": len({x["questionID"] for x in links}),
        "catalogPinSha256": catalog.hexdigest(),
        "trustedPublisherKeys": [
            {"base64": k, "sha256": sha256_bytes(__import__("base64").b64decode(k))} for k in KEYS
        ],
        "packs": packs,
        "files": extra_files,
    }
    return inventory


def main() -> None:
    OUT_BANK.mkdir(parents=True, exist_ok=True)
    # Evidence, catalog, and public knowledge images from the shipping 1.0.2 app only.
    evidence_dir = OUT_BANK / "Evidence"
    evidence_dir.mkdir(exist_ok=True)
    extra = {}
    for name, _ns in JSON_EVIDENCE + [("ReviewedPublicCorrections.json", "")]:
        src = MAC_APP / name
        dst = evidence_dir / name
        shutil.copy2(src, dst)
        extra[f"Evidence/{name}"] = sha256_file(dst)
        if sha256_file(src) != sha256_file(dst):
            raise SystemExit(f"copy mismatch {name}")

    edition_src = MAC_APP / "EditionContents.json"
    edition_dst = OUT_BANK / "EditionContents.json"
    shutil.copy2(edition_src, edition_dst)
    extra["EditionContents.json"] = sha256_file(edition_dst)

    images_src = MAC_APP / "PublicKnowledgeImages"
    images_dst = OUT_BANK / "PublicKnowledgeImages"
    if images_dst.exists():
        shutil.rmtree(images_dst)
    shutil.copytree(images_src, images_dst)
    for p in sorted(images_dst.rglob("*")):
        if p.is_file():
            extra[str(p.relative_to(OUT_BANK))] = sha256_file(p)
            if sha256_file(p) != sha256_file(images_src / p.relative_to(images_dst)):
                raise SystemExit(f"image copy mismatch {p.name}")

    questions = load_official_questions()
    links, stats = compile_links(questions)
    links_path = OUT_BANK / "verified-links.json"
    links_path.write_text(json.dumps(links, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    extra["verified-links.json"] = sha256_file(links_path)

    # inventory is written last so its own hash is not inside the catalog pin...
    # Catalog pin includes all files currently in OfficialBank except a previous inventory.json.
    inv_path = OUT_BANK / "inventory.json"
    if inv_path.exists():
        inv_path.unlink()
    inventory = write_inventory(questions, links, extra)
    inventory["files"] = extra
    inv_path.write_text(json.dumps(inventory, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    # Recompute catalog pin including inventory.json itself? The packager pins inventory.json
    # separately. Keep catalogPinSha256 as the pin of all OfficialBank files except inventory.json
    # (already computed that way).
    report = {
        "questions": len(questions),
        "links": len(links),
        "linkQuestions": len({x["questionID"] for x in links}),
        "inventorySha256": sha256_file(inv_path),
        "catalogPinSha256": inventory["catalogPinSha256"],
        "verifiedLinksSha256": extra["verified-links.json"],
        "stats": stats,
    }
    print(json.dumps(report, ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()
