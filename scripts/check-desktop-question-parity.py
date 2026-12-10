#!/usr/bin/env python3
"""Compare the Mac Store's decoded public questions to one or more desktop runtime exports."""
import argparse
from collections import Counter
import gzip
import json
from pathlib import Path


FIELDS = {
    "prompt": "Prompt", "options": "Options", "answer": "SourceAnswer",
    "answerIndices": "SourceAnswerIndices", "answerText": "AnswerText",
    "scoringPoints": "ScoringPoints", "sourceReference": "SourceReference",
    "explanation": "Explanation", "chapter": "Chapter", "knowledge": "Knowledge",
    "kind": "Kind", "difficulty": "Difficulty", "catalogEditionID": "CatalogEditionID",
}
OPTIONAL = {"answerIndices", "answerText", "scoringPoints", "sourceReference", "catalogEditionID"}


def read_rows(path, mac):
    opener = gzip.open if path.suffix == ".gz" else open
    with opener(path, "rt", encoding="utf-8-sig") as stream:
        rows = json.load(stream)
    if not isinstance(rows, list) or not rows:
        raise ValueError(f"{path}: empty or invalid question export")
    result = {}
    for row in rows:
        if mac:
            identity = f"{row['packageNamespace']}:{row['localID']}"
        else:
            identity = row["Id"]
        if identity in result:
            raise ValueError(f"{path}: duplicate question {identity}")
        fields = {}
        for name, desktop_name in FIELDS.items():
            key = name if mac else desktop_name
            fields[name] = row.get(key) if name in OPTIONAL else row[key]
        result[identity] = fields
    return result


def compare(reference, path):
    candidate = read_rows(path, False)
    missing = sorted(reference.keys() - candidate.keys())
    extra = sorted(candidate.keys() - reference.keys())
    changes = Counter()
    first = {}
    for identity in sorted(reference.keys() & candidate.keys()):
        for field, value in reference[identity].items():
            if candidate[identity][field] != value:
                changes[field] += 1
                first.setdefault(field, identity)
    print(json.dumps(dict(file=str(path), questions=len(candidate), fields=len(FIELDS),
                          missing=len(missing), extra=len(extra), differences=dict(changes),
                          firstMissing=missing[:1], firstExtra=extra[:1], firstDifference=first),
                     ensure_ascii=False))
    return not (missing or extra or changes)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("mac_reference", type=Path)
    parser.add_argument("desktop_export", type=Path, nargs="+")
    args = parser.parse_args()
    reference = read_rows(args.mac_reference, True)
    return int(not all([compare(reference, path) for path in args.desktop_export]))


if __name__ == "__main__":
    raise SystemExit(main())
