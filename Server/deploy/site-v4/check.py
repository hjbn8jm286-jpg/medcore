#!/usr/bin/env python3
"""官网质量门禁：链接、发布清单、i18n、a11y、体积。

用法：python3 check.py        # 全部检查，失败返回非 0
"""
import json, os, re, sys, glob
from pathlib import Path

ROOT = Path(__file__).parent
DIST = ROOT / "dist"
REL = json.loads((ROOT / "content/releases.json").read_text(encoding="utf-8"))
fail = []

def ok(name, cond, detail=""):
    print(("  PASS " if cond else "  FAIL ") + name + (("  " + detail) if detail else ""))
    if not cond: fail.append(name)

print("== 1. 页面与链接 ==")
pages = sorted(glob.glob(str(DIST / "**/*.html"), recursive=True))
ok("生成页面 >= 60", len(pages) >= 60, f"{len(pages)} 页")
broken = []
for f in pages:
    txt = open(f, encoding="utf-8").read()
    for href in re.findall(r'href="(/[^"#]*)"', txt):
        if href.startswith("/downloads/"): continue
        t = DIST / href.lstrip("/")
        if href.endswith("/"): t = t / "index.html"
        if not t.exists(): broken.append((f.replace(str(DIST)+"/",""), href))
ok("站内无死链", not broken, f"{len(set(broken))} 条" if broken else "")

print("== 2. 发布清单校验 ==")
for k, pf in REL["platforms"].items():
    for r in pf["releases"]:
        ok(f"{k} build {r['build']} 必填字段",
           all(x in r for x in ("file","size","date","version","channel")),
           r["file"])
        ok(f"{k} build {r['build']} SHA-256 格式",
           (len(r.get("sha256","")) in (0, 64)) and
           all(c in "0123456789abcdef" for c in r.get("sha256","")),
           "64 位十六进制" if r.get("sha256") else "未提供（允许）")
        ok(f"{k} build {r['build']} 文件大小 > 0", r["size"] > 0, f"{r['size']:,}")

print("== 3. 多语言 ==")
zh = [p for p in pages if "/en/" not in p and "/variants/" not in p]
en = [p for p in pages if "/en/" in p]
ok("中英文页面数量一致", len(zh) == len(en), f"zh {len(zh)} / en {len(en)}")
missing = []
for p in zh:
    rel = os.path.relpath(p, DIST)
    if not (DIST / "en" / rel).exists(): missing.append(rel)
ok("每个中文页有英文对应", not missing, f"{len(missing)} 缺失" if missing else "")
for p in pages[:20]:
    h = open(p, encoding="utf-8").read()
    if 'lang="' not in h: fail.append("lang 缺失: " + p)

print("== 4. 无障碍结构 ==")
home = (DIST / "index.html").read_text(encoding="utf-8")
for name, cond in [
    ("lang 属性", 'lang="zh-CN"' in home),
    ("跳转链接", 'class="skip"' in home),
    ("main 地标", '<main id="main"' in home),
    ("唯一 h1", home.count("<h1") == 1),
    ("图片 alt", all("alt=" in m for m in re.findall(r"<img[^>]*>", home))),
    ("语义 header", "<header" in home),
    ("语义 footer", "<footer" in home),
]:
    ok(name, cond)

print("== 5. 体积预算 ==")
sizes = {p: os.path.getsize(p) for p in pages}
big = {p: s for p, s in sizes.items() if s > 80_000}
ok("单页 < 80KB", not big, f"{len(big)} 页超标" if big else f"最大 {max(sizes.values())/1024:.0f}KB")
css = (DIST / "assets/ds.css").stat().st_size
ok("CSS < 80KB", css < 80_000, f"{css/1024:.1f}KB")

print("== 6. 搜索索引 ==")
for idx in ["search-index.json", "en/search-index.json"]:
    p = DIST / idx
    ok(idx + " 存在", p.exists())
    if p.exists():
        d = json.loads(p.read_text(encoding="utf-8"))
        ok(idx + " 条数 > 0", len(d) > 0, f"{len(d)} 条")
        lang = "en" if idx.startswith("en/") else "zh"
        n = len([x for x in pages if (("/en/" in x) == (lang == "en")) and "/variants/" not in x])
        ok(idx + " 覆盖全部页面", len(d) >= n, f"{len(d)} 条 / {n} 页")

print("== 7. SEO 与 404 ==")
ok("sitemap.xml 存在", (DIST/"sitemap.xml").exists())
ok("robots.txt 存在", (DIST/"robots.txt").exists())
ok("404 页存在", (DIST/"404.html").exists() and (DIST/"en/404.html").exists())
sm = (DIST/"sitemap.xml").read_text(encoding="utf-8")
site_pages = [x for x in pages if "/variants/" not in x]
ok("sitemap 覆盖全部站点页面", sm.count("<url>") >= len(site_pages),
   f"{sm.count('<url>')} 条 / {len(site_pages)} 页")

print()
if fail:
    print(f"门禁未通过：{len(fail)} 项")
    for f in fail[:10]: print("  -", f)
    sys.exit(1)
print("门禁通过")
