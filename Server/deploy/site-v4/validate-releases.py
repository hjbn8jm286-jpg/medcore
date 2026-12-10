#!/usr/bin/env python3
"""发布清单校验：对照生产服务器，检查文件是否存在、大小与 SHA-256 是否一致。

用法：python3 validate-releases.py [base_url]
返回非 0 表示有发布项不可用，此时不应开放该下载。
"""
import json, sys, hashlib, urllib.request, ssl
from pathlib import Path

BASE = sys.argv[1] if len(sys.argv) > 1 else "https://getmedcore.com"
REL = json.loads((Path(__file__).parent / "content/releases.json").read_text(encoding="utf-8"))
ctx = ssl.create_default_context()

def head_size(url):
    req = urllib.request.Request(url, method="HEAD")
    with urllib.request.urlopen(req, timeout=25, context=ctx) as r:
        return int(r.headers.get("Content-Length", 0))

def sha256(url, limit=None):
    h = hashlib.sha256(); n = 0
    req = urllib.request.Request(url)
    with urllib.request.urlopen(req, timeout=180, context=ctx) as r:
        while True:
            chunk = r.read(1 << 20)
            if not chunk: break
            h.update(chunk); n += len(chunk)
            if limit and n >= limit: break
    return h.hexdigest(), n

bad = []
print(f"对照 {BASE}")
for plat, pf in REL["platforms"].items():
    for r in pf["releases"]:
        url = BASE + r["file"]
        label = f"{plat} build {r['build']}"
        try:
            size = head_size(url)
            if size != r["size"]:
                print(f"  FAIL {label} 大小不符 清单 {r['size']:,} / 实际 {size:,}")
                bad.append(label); continue
            if r.get("sha256"):
                digest, n = sha256(url)
                if digest != r["sha256"]:
                    print(f"  FAIL {label} SHA-256 不符")
                    bad.append(label); continue
                print(f"  PASS {label} {size:,} bytes · SHA 匹配")
            else:
                print(f"  PASS {label} {size:,} bytes · 未提供 SHA（跳过比对）")
        except Exception as e:
            print(f"  FAIL {label} 无法访问：{e}")
            bad.append(label)

print()
if bad:
    print(f"不可用发布项 {len(bad)} 个，应禁止开放对应下载：")
    for b in bad: print("  -", b)
    sys.exit(1)
print("全部发布项可用")
