#!/usr/bin/env python3
"""Build/validate the B114 difficulty-only stage; reads only audit snapshots."""
import argparse
from collections import Counter
from hashlib import sha256
import json
from pathlib import Path
import re
from unicodedata import normalize

HERE = Path(__file__).resolve().parent
AUDIT = HERE.parent
CORRECTIONS_PATH = Path.home() / "Applications/MedCore.app/Contents/Resources/ReviewedPublicCorrections.json"
CORRECTIONS_SHA = "ca6fd7eec33cbec36426578c8db7930c7557304129657602aafc5e73d1837234"
PINNED = {
    "progress.json": "be5f7b5a6e9a52cf6c8a1ed923cf1220c2a4b9dc1b9c8e0a5ecce564f64edd00",
    "inventory-manifest.json": "0b621e626f68eff5ac5e581676f6906bb6670623723459d399d93c5298d96914",
    "public-effective-difficulty-before.json": "eb67df663750bf513484571694ba2aade26f145c13a832c31236b14a37cfa10d",
}
SHA = re.compile(r"[0-9a-f]{64}\Z")
IDENT = re.compile(r"([0-9A-F]{8}(?:-[0-9A-F]{4}){3}-[0-9A-F]{12}):([1-9][0-9]*)\Z")
CONTENT = ("kind", "prompt", "options", "answer", "answerIndices", "answerText", "explanation", "scoringPoints", "sourceReference")
dist = Counter({1: 904, 2: 810, 3: 69, 4: 12, None: 75})

def must(ok, label):
    if not ok:
        raise ValueError(label)

def duplicate_json_fields(pairs):
    obj = dict(pairs)
    must(len(obj) == len(pairs), "Duplicate JSON fields")
    return obj

def digest(blob):
    return sha256(blob).hexdigest()

def load(path, expected=None):
    raw = path.read_bytes()
    if expected is not None:
        must(digest(raw) == expected, "Seal mismatch: " + path.name)
    return json.loads(raw, object_pairs_hook=duplicate_json_fields)

def blob(obj):
    return (json.dumps(obj, ensure_ascii=False, indent=2, sort_keys=True) + "\n").encode()

def unique(rows, get_id, label):
    out = {}
    for row in rows:
        i = get_id(row)
        must(i not in out, f"Duplicate {label}: {i}")
        out[i] = row
    return out

def native_id(q):
    return f"{q['packageNamespace']}:{q['localID']}"

def content_hash(q):
    # Mirrors B114 ExchangeQuestion.contentHash (not order- or key-sensitive).
    def n(s):
        return normalize("NFKC", s).strip()
    parts = [q.get("kind") or "单选", n(q["prompt"])] + sorted(n(s) for s in q["options"])
    return digest("".join(f"{len(part.encode())}:{part}" for part in parts).encode())

def ordered_hash(q):
    def arr(xs):
        return ["-1"] if xs is None else [str(len(xs)), *map(str, xs)]
    def nullable(x):
        return ["0"] if x is None else ["1", x]
    fields = ["medcore.difficulty.ordered.v1", q.get("kind") or "", q["prompt"],
              *arr(q["options"]), str(q["answer"]), *arr(q.get("answerIndices")),
              *nullable(q.get("answerText")), *nullable(q.get("explanation")), *arr(q.get("scoringPoints"))]
    return digest("".join(f"{len(part.encode())}:{part}" for part in fields).encode())

def nonempty(x):
    return (isinstance(x, str) and bool(x.strip())) or (isinstance(x, list) and bool(x) and all(isinstance(i, str) and i.strip() for i in x))

def reconstruct():
    must(digest(CORRECTIONS_PATH.read_bytes()) == CORRECTIONS_SHA, "Reviewed corrections SHA mismatch")
    progress = load(AUDIT / "progress.json", PINNED["progress.json"])
    inventory = load(AUDIT / "inventory-manifest.json", PINNED["inventory-manifest.json"])
    seals = inventory["sha256"]
    src = {n: load(AUDIT / n, h) for n, h in seals.items()}
    expected_bundles = ["decisions-000-calibration.json"] + [f"decisions-{i:03}.json" for i in range(1, 20)]
    must([b["file"] for b in progress["batches"]] == expected_bundles, "Unexpected tranche list")
    must(progress["build"] == inventory["build"] == 114, "Unexpected build")
    must(tuple(progress[x] for x in ("total", "reviewed", "preciselyGraded", "held", "remaining")) == (1870, 1870, 1795, 75, 0), "Progress count mismatch")
    must(all(inventory[k] == 1870 for k in ("totalPhysical", "totalNativePackageVisible", "canonicalEffectiveContentHashes")) and inventory["crossPackageDuplicateAliases"] == 0, "Inventory totals")
    native_raw = (AUDIT / "public-questions.native.json").read_bytes()
    must((AUDIT / "native-repeat.json").read_bytes() == native_raw, "Native repeat is not byte-identical")
    native = unique(src["public-questions.native.json"], native_id, "native id")
    reviews = unique(src["public-reviewer-input.json"], lambda r: r["id"], "reviewer id")
    pins = src["effective-content-hashes.json"]
    old = load(AUDIT / "public-effective-difficulty-before.json", PINNED["public-effective-difficulty-before.json"])
    pkgs = unique(src["packages.json"], lambda p: p["id"], "package")
    by_title = unique(pkgs.values(), lambda p: p["title"], "package title")
    order = src["installed-order.json"]
    must(len(order) == len(set(order)) == len(pkgs) and set(order) == set(by_title), "Installed package order/census differs")
    must(len(native) == len(pins) == len(set(pins.values())) == 1870 and set(native) == set(pins) == set(old) == set(reviews), "Different question identity sets")
    package_counts = Counter(q["packageNamespace"] for q in native.values())
    must(set(package_counts) <= pkgs.keys(), "Unpinned namespace")
    for p in pkgs.values():
        ns = p["id"]
        must(IDENT.fullmatch(ns + ":1") and SHA.fullmatch(p["sha256"]) and type(p["version"]) is int and p["version"] > 0, "Invalid package pin")
        must(package_counts[ns] == p["physicalCount"], "Package row count drift: " + ns)

    content_projection = []
    for i, q in sorted(native.items()):
        m = IDENT.fullmatch(i)
        must(m and m[1] == q["packageNamespace"] and type(q["localID"]) is int and int(m[2]) == q["localID"], "Invalid native identity: " + i)
        must(type(q.get("developmentOnly")) is bool, "Missing visibility designation")
        r = reviews[i]
        must(r["effectiveContentHash"] == pins[i] == content_hash(q), "Effective-content mismatch: " + i)
        for k in CONTENT:
            must(q.get(k) == r.get(k), f"Ordered content drift {i} {k}")
        must(type(old[i]) is int and q["difficulty"] == old[i], "Old difficulty mismatch: " + i)
        content_projection.append(dict(id=i, **{k: q.get(k) for k in CONTENT}))

    decisions = {}
    for b in progress["batches"]:
        rows = load(AUDIT / b["file"], b["sha256"])
        must(len(rows) == b["dispositioned"], "Unexpected tranche size")
        if "graded" in b:
            held = sum(e["level"] is None for e in rows)
            must(held == b["held"] and len(rows) - held == b["graded"], "Tranche grade/hold mismatch")
        for row in rows:
            i, level = row["id"], row["level"]
            must(i in native and i not in decisions and pins[i] == row["effectiveContentHash"], "Unknown, repeated or stale decision: " + i)
            must(row["officialBefore"] == old[i], "Decision old grade mismatch: " + i)
            must((level is None and row["confidence"] == "hold") or (type(level) is int and 1 <= level <= 5 and row["confidence"] in {"medium", "high"}), "Invalid adjudicated decision: " + i)
            must(nonempty(row["reason"]) and nonempty(row["basis"]), "Empty decision rationale: " + i)
            decisions[i] = row
    must(set(decisions) == set(native), "Incomplete audited identity set")
    must(Counter(d["level"] for d in decisions.values()) == dist == Counter({None if k == "None" else int(k): v for k, v in progress["distribution"].items()}), "Difficulty distribution mismatch")

    source = {
        "progress": PINNED["progress.json"], "inventory": PINNED["inventory-manifest.json"],
        "native": seals["public-questions.native.json"], "contentHashes": seals["effective-content-hashes.json"],
        "packages": seals["packages.json"], "reviewedCorrections": CORRECTIONS_SHA,
    }
    grades, holds = [], []
    for i, d in sorted(decisions.items()):
        if d["level"] is not None:
            grades.append(dict(id=i, effectiveContentHash=pins[i], orderedContentHash=ordered_hash(native[i]), level=d["level"]))
        else:
            holds.append(dict(id=i, effectiveContentHash=pins[i], officialBefore=old[i], reason=d["reason"], basis=d["basis"]))
    overlay = dict(schemaVersion=1, build=114, sourceHashes=source, packages=[dict(namespace=i, version=p["version"], sha256=p["sha256"]) for i, p in sorted(pkgs.items())], rows=grades)
    hold_report = dict(schemaVersion=1, build=114, rows=holds)
    report = dict(schemaVersion=1, build=114, stageOnly=True, graded=len(grades), held=len(holds), localDevelopmentOnlyRows=sum(q["developmentOnly"] for q in native.values()),
                  sourceHashes=source, orderedContentProjectionSHA256=digest(blob(content_projection)),
                  overlaySHA256=digest(blob(overlay)), holdReportSHA256=digest(blob(hold_report)),
                  oldDifficultyBaselineSHA256=PINNED["public-effective-difficulty-before.json"],
                  installedOrderBaselineSHA256=seals["installed-order.json"],
                  decisionSeals={b["file"]: b["sha256"] for b in progress["batches"]})
    return overlay, hold_report, report

def verify(overlay, hold, expected_overlay, expected_hold):
    must(set(overlay) == {"schemaVersion", "build", "sourceHashes", "packages", "rows"}, "Overlay schema drift")
    must(all(set(r) == {"id", "effectiveContentHash", "orderedContentHash", "level"} and type(r["level"]) is int for r in overlay["rows"]), "Row carries non-difficulty fields or invalid level")
    grades = unique(overlay["rows"], lambda r: r["id"], "overlay ID")
    holds = unique(hold["rows"], lambda r: r["id"], "hold ID")
    must(not (grades.keys() & holds.keys()) and len(grades) == 1795 and len(holds) == 75, "HOLD/graded partition mismatch")
    must(overlay == expected_overlay and hold == expected_hold, "Overlay or HOLD report differs from sealed inputs")
    must(all(SHA.fullmatch(r["effectiveContentHash"]) for r in (*grades.values(), *holds.values())), "Malformed effective hash")

def selftest(o, h):
    from copy import deepcopy
    tests = [
        lambda x, y: x["rows"].append(x["rows"][0]),
        lambda x, y: x["rows"][0].__setitem__("answer", 0),
        lambda x, y: x["rows"][0].__setitem__("level", True),
        lambda x, y: x["rows"][0].__setitem__("effectiveContentHash", "0"*64),
        lambda x, y: x["rows"][0].__setitem__("orderedContentHash", "0"*64),
        lambda x, y: x["rows"][0].__setitem__("id", y["rows"][0]["id"]),
        lambda x, y: x["packages"][0].__setitem__("version", 999),
        lambda x, y: x["packages"][0].__setitem__("sha256", "0"*64),
        lambda x, y: x["sourceHashes"].__setitem__("native", "0"*64),
        lambda x, y: y["rows"].pop(),
    ]
    for i, test in enumerate(tests, 1):
        altered_o, altered_h = deepcopy(o), deepcopy(h)
        test(altered_o, altered_h)
        try:
            verify(altered_o, altered_h, o, h)
        except ValueError:
            continue
        raise RuntimeError(f"Negative test {i} unexpectedly accepted")
    sample = next(q for q in load(AUDIT / "public-questions.native.json") if len(q["options"]) > 1 and q["options"][0] != q["options"][1])
    swapped, rekeyed = deepcopy(sample), deepcopy(sample)
    swapped["options"][0], swapped["options"][1] = swapped["options"][1], swapped["options"][0]
    rekeyed["answer"] += 1
    must(content_hash(sample) == content_hash(swapped) == content_hash(rekeyed), "Weak hash control mismatch")
    must(len({ordered_hash(sample), ordered_hash(swapped), ordered_hash(rekeyed)}) == 3, "Ordered fingerprint accepted altered option order or key")
    print(f"Rejected {len(tests)} schema/identity/pin/HOLD mutations plus two ordered-content mutations")

def main():
    args = argparse.ArgumentParser()
    args.add_argument("--write", action="store_true")
    args.add_argument("--self-test", action="store_true")
    cli = args.parse_args()
    o, h, report = reconstruct()
    must(reconstruct() == (o, h, report), "Stage reconstruction was not deterministic")
    files = {"difficulty-overlay.json": o, "difficulty-holds.audit-only.json": h, "difficulty-data-manifest.json": report}
    if cli.write:
        for name, value in files.items():
            (HERE / name).write_bytes(blob(value))
    for name, value in files.items():
        must((HERE / name).read_bytes() == blob(value), "Byte-for-byte stage mismatch: " + name)
    verify(load(HERE / "difficulty-overlay.json"), load(HERE / "difficulty-holds.audit-only.json"), o, h)
    if cli.self_test:
        selftest(o, h)
    print(f"Verified B114: {len(o['rows'])} grades, {len(h['rows'])} HOLD, {len(o['packages'])} pins; SHA256 {report['overlaySHA256']}")

if __name__ == "__main__":
    main()
