#!/usr/bin/env python3
"""Package per-language offline translation packs (.jsonl.zlib) for Cloudflare R2 (dl.getmedcore.com).

Usage:
    python3 scripts/package-translation-packs.py \
        --input <dir_with_lang_jsonl_files> \
        --output <output_dir> \
        --version 1 \
        --base-url https://dl.getmedcore.com/translation-packs

Input directory convention:
    One JSONL file per target language (e.g. en.jsonl, ja.jsonl, zh-Hant.jsonl),
    where each line is {"key": "<64-hex-sha256>", "output": "<translated text>"}.
"""
from __future__ import annotations

import argparse
from datetime import datetime, timezone
import hashlib
import json
from pathlib import Path
import re
import zlib

ALLOWED_LANGUAGES = {"zh-Hant", "en", "fr", "ar", "ru", "es", "pt", "ja", "ko", "de", "bo"}
KEY_RE = re.compile(r"^[0-9a-f]{64}$")
MAX_OUTPUT_BYTES = 96_000


def pack_language(source: Path, dest_dir: Path, language: str, version: int, base_url: str) -> dict:
    seen: set[str] = set()
    lines: list[bytes] = []
    with source.open("r", encoding="utf-8") as fh:
        for lineno, raw in enumerate(fh, 1):
            raw = raw.strip()
            if not raw:
                continue
            item = json.loads(raw)
            key = item.get("key")
            output = item.get("output")
            if not isinstance(key, str) or not KEY_RE.fullmatch(key):
                raise ValueError(f"{source.name}:{lineno}: invalid cache key")
            if not isinstance(output, str) or not output.strip() or len(output.encode("utf-8")) > MAX_OUTPUT_BYTES:
                raise ValueError(f"{source.name}:{lineno}: invalid translation output")
            if key in seen:
                continue
            seen.add(key)
            lines.append(json.dumps({"key": key, "output": output}, ensure_ascii=False, separators=(",", ":")).encode("utf-8"))

    payload = b"\n".join(lines) + (b"\n" if lines else b"")
    # Apple's NSData.CompressionAlgorithm.zlib expects raw RFC 1951 deflate (wbits=-15).
    compressor = zlib.compressobj(level=9, wbits=-zlib.MAX_WBITS)
    compressed = compressor.compress(payload) + compressor.flush()
    filename = f"{language}-v{version}.jsonl.zlib"
    out_file = dest_dir / filename
    out_file.write_bytes(compressed)
    digest = hashlib.sha256(compressed).hexdigest()
    method = "script" if language == "zh-Hant" else "machine"
    return {
        "language": language,
        "version": version,
        "url": f"{base_url.rstrip('/')}/{filename}",
        "sha256": digest,
        "bytes": len(compressed),
        "entryCount": len(lines),
        "method": method,
    }


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--input", required=True, type=Path, help="Directory with <lang>.jsonl files")
    parser.add_argument("--output", required=True, type=Path, help="Output directory for packs and manifest")
    parser.add_argument("--version", type=int, default=1)
    parser.add_argument("--base-url", default="https://dl.getmedcore.com/translation-packs")
    args = parser.parse_args()

    packs_dir = args.output / "translation-packs"
    packs_dir.mkdir(parents=True, exist_ok=True)
    descriptors = []
    for path in sorted(args.input.glob("*.jsonl")):
        language = path.stem
        if language not in ALLOWED_LANGUAGES:
            continue
        desc = pack_language(path, packs_dir, language, args.version, args.base_url)
        descriptors.append(desc)
        print(f"Packed {language}: {desc['entryCount']} entries, {desc['bytes'] / (1024 * 1024):.2f} MB, sha256={desc['sha256'][:12]}...")

    manifest = {
        "schemaVersion": 1,
        "generatedAt": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "packs": descriptors,
    }
    manifest_path = args.output / "translation-packs.json"
    manifest_path.write_text(json.dumps(manifest, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    print(f"Wrote {manifest_path} ({len(descriptors)} language packs)")


if __name__ == "__main__":
    main()
