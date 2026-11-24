#!/usr/bin/env python3
"""MedCore 官网 4.0 静态站生成器。

内容（content/*.json）与展示（本文件的模板）分离：
发新版本时只改 content/releases.json，无需改动页面代码。
输出：dist/（zh 默认）+ dist/en/（英文）
"""
import json, os, shutil, html, re
from pathlib import Path

ROOT = Path(__file__).parent
DIST = ROOT / "dist"
SITE = json.loads((ROOT / "content/site.json").read_text(encoding="utf-8"))
REL = json.loads((ROOT / "content/releases.json").read_text(encoding="utf-8"))

T = {
 "zh": dict(
   html_lang="zh-CN", nav="导航", skip="跳到主要内容", switch="English",
   download="下载 MedCore", learn="了解产品", read_more="了解更多",
   req="系统要求", size="文件大小", version="版本", build="构建", date="发布日期",
   sha="SHA-256", signing="签名状态", arch="处理器架构", install="安装方式",
   download_btn="下载", history="历史版本", stable="正式版", preview="预览版", planned="规划中",
   footer_note="本站不收集与学习无关的个人信息。", rights="保留所有权利。",
   search="搜索", search_ph="搜索功能、文档、帮助…", toc="本页内容",
 ), 
 "en": dict(
   html_lang="en", nav="Navigation", skip="Skip to content", switch="中文",
   download="Download MedCore", learn="Explore the product", read_more="Learn more",
   req="Requirements", size="Size", version="Version", build="Build", date="Released",
   sha="SHA-256", signing="Signing", arch="Architecture", install="Install",
   download_btn="Download", history="Previous builds", stable="Stable", preview="Preview", planned="Planned",
   footer_note="This site does not collect personal data unrelated to study.", rights="All rights reserved.",
   search="Search", search_ph="Search features, docs, help…", toc="On this page",
 ),
}

def esc(s): return html.escape(str(s), quote=True)
def fmt_size(n):
    if not n: return "—"
    return f"{n:,}"

def rel_suffix(lang):
    return "" if lang == "zh" else "/en"

def p(path, lang):
    """把站点绝对路径转为当前语言下的相对链接"""
    if path.startswith("http") or path.startswith("#"): return path
    if lang == "en": return "/en" + path
    return path

def status_badge(st, t):
    m = {"stable": ("badge-ok", t["stable"]), "preview": ("badge-beta", t["preview"]), "planned": ("badge-wip", t["planned"])}
    cls, label = m.get(st, ("badge-wip", st))
    return f'<span class="badge {cls}">{esc(label)}</span>'

def head(lang, title, desc, path):
    t = T[lang]
    canonical = "https://getmedcore.com" + p(path, lang)
    other = ("/en" + path) if lang == "zh" else path[3:] if path.startswith("/en") else path
    return f"""<!DOCTYPE html>
<html lang="{t['html_lang']}" data-theme="light">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>{esc(title)} — MedCore</title>
<meta name="description" content="{esc(desc)}">
<meta property="og:type" content="website">
<meta property="og:title" content="{esc(title)} — MedCore">
<meta property="og:description" content="{esc(desc)}">
<meta property="og:image" content="/assets/img/og.png">
<meta property="og:url" content="{esc(canonical)}">
<meta name="theme-color" content="#2F6BFF">
<link rel="alternate" hreflang="{'en' if lang=='zh' else 'zh-CN'}" href="{esc(other)}">
<link rel="icon" href="/assets/img/icon.png">
<link rel="stylesheet" href="/assets/ds.css">
</head>
<body>
<a class="skip" href="#main">{esc(t['skip'])}</a>
"""

def header(lang, active):
    t = T[lang]
    items = []
    for n in SITE["nav"]:
        label = n[lang] if lang in n else n["zh"]
        href = p(n["href"], lang)
        cls = ' class="active"' if n["key"] == active else ""
        if "mega" in n:
            links = "".join(
                f'<a href="{esc(p(m["href"], lang))}"><span class="mlabel">{esc(m[lang] if lang in m else m["zh"])}</span>'
                + (f'<span class="mdesc">{esc(m["desc"])}</span>' if m.get("desc") else "")
                + "</a>"
                for m in n["mega"])
            items.append(f'<div class="navitem"><a href="{esc(href)}"{cls}>{esc(label)}</a>'
                         f'<div class="mega">{links}</div></div>')
        else:
            items.append(f'<a href="{esc(href)}"{cls}>{esc(label)}</a>')
    switch = p("/", "en" if lang == "zh" else "zh")
    switch_href = ("/en" + (active_path or "/")) if lang == "zh" else (active_path or "/")
    return f"""<header class="site-header"><div class="wrap">
<a class="brand" href="{esc(p('/', lang))}"><img src="/assets/img/icon.png" alt="" width="26" height="26"><span>MedCore</span></a>
<nav class="nav" id="site-nav" aria-label="{esc(t['nav'])}">{''.join(items)}</nav>
<a class="langswitch" href="{esc(switch_href)}">{esc(t['switch'])}</a>
<button class="iconbtn" id="search-open" type="button" aria-label="{esc(t['search'])}" title="{esc(t['search'])}">⌕</button>
<button class="iconbtn" id="theme-toggle" type="button" aria-label="theme">◐</button>
<button class="iconbtn nav-toggle" id="nav-toggle" type="button" aria-label="menu">☰</button>
</div></header>
"""

def footer(lang):
    t = T[lang]
    cols = []
    for g in SITE["footer"]:
        title = g["title_en"] if lang == "en" else g["title_zh"]
        links = "".join(f'<a href="{esc(p(h, lang))}">{esc(lbl)}</a>' for lbl, h in g["links"])
        cols.append(f'<div><h4>{esc(title)}</h4>{links}</div>')
    return f"""<footer class="site-footer"><div class="wrap">
<div class="footer-grid"><div>
<a class="brand" href="{esc(p('/', lang))}"><img src="/assets/img/icon.png" alt="" width="26" height="26"><span>MedCore</span></a>
<p class="muted" style="font-size:13px;margin-top:10px;max-width:32ch">{esc(SITE['brand']['desc_zh'] if lang=='zh' else SITE['brand']['desc_en'])}</p>
</div>{''.join(cols)}</div>
<div class="footer-bottom"><span>© {2026} MedCore. {esc(t['rights'])}</span><span>{esc(t['footer_note'])}</span></div>
</div></footer>
<div class="searchbox" id="searchbox" role="dialog" aria-modal="true" aria-label="{esc(t['search'])}">
<div class="panel">
<input id="search-input" type="search" placeholder="{esc(t['search_ph'])}" autocomplete="off">
<div class="results" id="search-results"></div>
</div></div>
<script src="/assets/site.js"></script>
</body></html>
"""

active_path = "/"
SEARCH_INDEX = {"zh": [], "en": []}

def write(lang, path, title, desc, body, active=""):
    global active_path
    active_path = path
    full = DIST / (("en" + path) if lang == "en" else path.lstrip("/"))
    if path.endswith("/"):
        full = full / "index.html"
    full.parent.mkdir(parents=True, exist_ok=True)
    doc = head(lang, title, desc, path) + header(lang, active) + f'<main id="main">{body}</main>' + footer(lang)
    full.write_text(doc, encoding="utf-8")
    # 采集搜索索引：标练 + 纯文本摘要
    text = re.sub(r"<script.*?</script>", " ", body, flags=re.S)
    text = re.sub(r"<style.*?</style>", " ", text, flags=re.S)
    text = re.sub(r"<[^>]+>", " ", text)
    text = re.sub(r"\s+", " ", html.unescape(text)).strip()
    SEARCH_INDEX[lang].append({
        "p": path if path.startswith("/") else "/" + path,
        "t": title,
        "b": text[:400],
    })
    return str(full.relative_to(DIST))

def latest(pkey):
    rs = REL["platforms"][pkey]["releases"]
    return rs[0] if rs else None

def dl_card(lang, pkey, primary=False):
    t = T[lang]
    pf = REL["platforms"][pkey]
    name = pf[lang] if lang in pf else pf["name_zh"]
    r = latest(pkey)
    badge = status_badge(pf["status"], t)
    if not r:
        return f"""<div class="dl-card" data-os="{pkey}"><div class="os"><h3>{esc(name)}</h3>{badge}</div>
<p class="muted">{esc(pf['arch_zh'] if lang=='zh' else pf['arch_en'])}</p>
<p class="muted" style="font-size:13px">{'移动端适配尚未开始。' if lang=='zh' else 'Mobile adaptation has not started.'}</p></div>"""
    cls = "dl-card recommended" if primary else "dl-card"
    notes = "".join(f"<li>{esc(x)}</li>" for x in (r["notes_en"] if lang=="en" else r["notes_zh"]))
    sha = r["sha256"]
    sha_block = (f'<dt>{esc(t["sha"])}</dt><dd><code style="word-break:break-all;font-size:11.5px">{esc(sha)}</code></dd>' if sha else "")
    return f"""<div class="{cls}" data-os="{pkey}">
<div class="os"><h3>{esc(name)}</h3>{badge}</div>
<dl class="dl-meta">
<dt>{esc(t['version'])}</dt><dd>{esc(r['version'])} · {esc(t['build'])} {r['build']}</dd>
<dt>{esc(t['date'])}</dt><dd>{esc(r['date'])}</dd>
<dt>{esc(t['arch'])}</dt><dd>{esc(pf['arch_zh'] if lang=='zh' else pf['arch_en'])}</dd>
<dt>{esc(t['req'])}</dt><dd>{esc(pf['min_os'])}</dd>
<dt>{esc(t['size'])}</dt><dd>{fmt_size(r['size'])} bytes</dd>
<dt>{esc(t['signing'])}</dt><dd>{esc(pf['signing_zh'] if lang=='zh' else pf['signing_en'])}</dd>
{sha_block}
</dl>
<ul class="feature-list" style="font-size:13px">{notes}</ul>
<a class="btn btn-primary" href="{esc(r['file'])}" download>{esc(t['download_btn'])} {esc(name)}</a>
</div>"""

def page_head(lang, eyebrow, title, lead):
    return f'<div class="page-head"><div class="wrap"><div class="eyebrow">{esc(eyebrow)}</div><h1>{esc(title)}</h1><p class="lead">{esc(lead)}</p></div></div>'

def build_home(lang):
    b = SITE["brand"]; t = T[lang]
    L_ = lambda zh, en: en if lang == "en" else zh
    tag = b["tagline_zh"] if lang == "zh" else b["tagline_en"]
    desc = b["desc_zh"] if lang == "zh" else b["desc_en"]
    py = "/assets/img/app-practice.jpg"
    body = f"""
<section><div class="wrap hero-text">
<p class="hero-brand">MedCore</p>
<h1>{esc(tag)}</h1>
<p class="lead">{esc(desc)}</p>
<div class="hero-actions">
<a class="btn btn-primary btn-lg" href="{esc(p('/download.html', lang))}">{esc(t['download'])}</a>
<a class="btn btn-ghost btn-lg" href="{esc(p('/experience.html', lang))}">{L_('查看产品界面','See the product')}</a>
</div>
<div class="hero-badges">
<span class="pill"><span class="dot"></span>macOS 1.0.0 · 219</span>
<span class="pill"><span class="dot"></span>Windows 1.0.0</span>
<span class="pill">{L_('离线可用','Works offline')}</span>
<span class="pill">{L_('数据存本机','Data stays local')}</span>
</div>
</div>
<div class="wrap hero-shot">
<div class="shot"><img src="{py}" alt="{esc(L_('MedCore 题库练习界面','MedCore practice screen'))}" width="2386" height="1496"></div>
</div></section>

<section style="padding-top:0"><div class="wrap">
<div class="metrics">
<div class="metric"><div class="v">2034</div><div class="k">{L_('内置练目','Built-in questions')}</div></div>
<div class="metric"><div class="v">2</div><div class="k">{L_('本教材原文','Textbooks included')}</div></div>
<div class="metric"><div class="v">8</div><div class="k">{L_('种练型','Question types')}</div></div>
<div class="metric"><div class="v">4</div><div class="k">{L_('个技术引擎','Engines')}</div></div>
</div>
</div></section>

<section><div class="wrap">
<div class="center section-intro">
<div class="eyebrow">{L_('学习工作流','Workflow')}</div>
<h2>{L_('一次完整的复习，是这样走完的','One complete review, end to end')}</h2>
<p class="lead">{L_('从读到练到复盘，四步走完一章。','Read, practise, review, trace back. One chapter in four steps.')}</p>
</div>
<div class="steps">
<div class="step"><h3>{L_('按章读原文','Read by chapter')}</h3><p>{L_('教材原文按纸书页码分页，章节目录直接跳转。','Pages match the printed book; chapters jump straight there.')}</p></div>
<div class="step"><h3>{L_('对着章节练','Practise the chapter')}</h3><p>{L_('从章节目录直接进入练习，只做这一章。','Enter practice from the chapter list and get only that chapter.')}</p></div>
<div class="step"><h3>{L_('错练回原文','Trace back to source')}</h3><p>{L_('答错自动入错练本，教材依据跳到对应段落。','Misses are logged; the reference jumps to the paragraph.')}</p></div>
<div class="step"><h3>{L_('看薄弱在哪','Find the weak spots')}</h3><p>{L_('按章节统计正确率，最薄弱的排最上面。','Accuracy per chapter, weakest first.')}</p></div>
</div>
</div></section>

<section class="section-soft"><div class="wrap">
<div class="center section-intro">
<div class="eyebrow">{L_('产品能力','Capabilities')}</div>
<h2>{L_('产品能力','Capabilities')}</h2>
</div>
<div class="featuregrid">
<div class="fg-item"><div class="fg-icon">读</div><div><h3>{L_('教材阅读','Reading')}</h3><p>{L_('原文分页，章节定位，字号可调。','Paged originals, chapter jumps, adjustable type.')}</p></div></div>
<div class="fg-item"><div class="fg-icon">练</div><div><h3>{L_('练库练习','Practice')}</h3><p>{L_('八种练型，客观练即时判分。','Eight types; objective items graded instantly.')}</p></div></div>
<div class="fg-item"><div class="fg-icon">错</div><div><h3>{L_('错练复习','Mistakes')}</h3><p>{L_('答错自动记录，可反复重做。','Misses logged automatically and redoable.')}</p></div></div>
<div class="fg-item"><div class="fg-icon">藏</div><div><h3>{L_('收藏','Favourites')}</h3><p>{L_('与掌握状态分开记录。','Tracked separately from mastery.')}</p></div></div>
<div class="fg-item"><div class="fg-icon">卷</div><div><h3>{L_('组卷模考','Exams')}</h3><p>{L_('按考点轮转抽练，可导出 PDF。','Questions rotate across points; PDF export.')}</p></div></div>
<div class="fg-item"><div class="fg-icon">点</div><div><h3>{L_('知识点','Knowledge')}</h3><p>{L_('多对多关联，按练量排序。','Many-to-many links ranked by volume.')}</p></div></div>
<div class="fg-item"><div class="fg-icon">据</div><div><h3>{L_('教材依据','References')}</h3><p>{L_('人工审核的页码，无依据时标注。','Human-reviewed pages; missing ones are labelled.')}</p></div></div>
<div class="fg-item"><div class="fg-icon">析</div><div><h3>{L_('学习统计','Analytics')}</h3><p>{L_('章节正确率与薄弱点排序。','Accuracy per chapter, weakest first.')}</p></div></div>
<div class="fg-item"><div class="fg-icon">AI</div><div><h3>{L_('AI 辅助','AI assistance')}</h3><p>{L_('七种用途，仅上送你选中的片段。','Seven uses; only the excerpt you select is sent.')}</p></div></div>
</div>
</div></section>

<section><div class="wrap">
<div class="center section-intro">
<div class="eyebrow">{L_('核心技术','Technology')}</div>
<h2>{L_('四个已实现的引擎','Four engines, already shipped')}</h2>
<p class="lead">{L_('每个引擎都有独立页面，写清原理、已验证能力和当前限制。','Each engine has its own page covering how it works, what is verified, and current limits.')}</p>
</div>
<div class="grid g2">
<div class="techcard"><div class="no">01</div><h3>KnowledgeLink</h3>
<p>{L_('练目与知识点多对多关联，按关联练量排序，直接指出哪里练得多、哪里是盲区。','Many-to-many links between questions and points, ranked by volume to expose blind spots.')}</p>
<div class="tags"><span class="tag">{L_('多对多','Many-to-many')}</span><span class="tag">{L_('聚合统计','Aggregation')}</span></div>
<a href="{esc(p('/technology/knowledgelink.html', lang))}">{L_('了解原理','How it works')} →</a></div>
<div class="techcard"><div class="no">02</div><h3>SmartDedup</h3>
<p>{L_('内容哈希判完全相同，归一化编辑距离判近似重复；扫描结果只作线索，不自动删除。','Content hash for exact matches, normalised edit distance for near duplicates; results are leads only.')}</p>
<div class="tags"><span class="tag">SHA-256</span><span class="tag">Levenshtein</span></div>
<a href="{esc(p('/technology/smartdedup.html', lang))}">{L_('了解原理','How it works')} →</a></div>
<div class="techcard"><div class="no">03</div><h3>IntelliLevel</h3>
<p>{L_('依据练型、选项数与练干长度给出 L1–L5 初始等级，组卷可按区间抽取。','L1–L5 initial levels from type, option count and stem length; exams draw within a range.')}</p>
<div class="tags"><span class="tag">L1–L5</span><span class="tag">{L_('可人工覆盖','Manual override')}</span></div>
<a href="{esc(p('/technology/intellilevel.html', lang))}">{L_('了解原理','How it works')} →</a></div>
<div class="techcard"><div class="no">04</div><h3>Textbook Reference</h3>
<p>{L_('练目到教材页码的映射来自人工审核数据，三种显示口径，绝不编造页码。','Page mapping comes from reviewed data with three display states; pages are never invented.')}</p>
<div class="tags"><span class="tag">{L_('三种口径','Three states')}</span><span class="tag">{L_('离线可用','Offline')}</span></div>
<a href="{esc(p('/technology/textbook-reference.html', lang))}">{L_('了解原理','How it works')} →</a></div>
</div>
</div></section>

<section class="section-soft"><div class="wrap"><div class="hero-split">
<div>
<div class="eyebrow">{L_('专业学习工作台','Workspace')}</div>
<h2>{L_('多窗口、分栏、快捷键','Multi-window, split view, shortcuts')}</h2>
<p class="lead">{L_('练目可以在独立窗口打开，与教材原文并排放置，对照阅读不必来回切换。','Open a question in its own window beside the textbook, so you compare without switching.')}</p>
<ul class="feature-list">
<li>{L_('从练习页或章节目录打开独立窗口，主窗口保持不变','Detach a window from practice or the chapter list')}</li>
<li>{L_('Ctrl+1..5 切换主导航，Ctrl+N 新窗口，F5 刷新','Ctrl+1..5 switch sections, Ctrl+N opens a window, F5 refreshes')}</li>
<li>{L_('深浅色主练跟随系统，也可手动切换','Light/dark follows the system or a manual toggle')}</li>
</ul>
<p style="margin-top:var(--s3)"><a class="btn btn-ghost" href="{esc(p('/experience.html', lang))}">{L_('进入产品体验中心','Open the experience centre')}</a></p>
</div>
<div class="hero-visual">
<div class="shot"><img src="/assets/img/app-library.jpg" alt="{esc(L_('教材与章节目录','Library and chapters'))}" width="2386" height="1496" loading="lazy"></div>
<div class="caption">{L_('教材资源库 · 教材与章节目录两级浏览','Library · two-level browse')}</div>
</div>
</div></div></section>

<section><div class="wrap">
<div class="center section-intro">
<div class="eyebrow">{L_('跨平台','Platforms')}</div>
<h2>{L_('同一个账号，同一份进度','One account, one progress')}</h2>
</div>
<div class="platgrid">
<div class="plat"><h3>macOS {status_badge('stable', t)}</h3><div class="os-ver">1.0.0 · build 219</div>
<ul><li>{L_('通用版','Universal')}</li><li>{L_('已公证','Notarized')}</li><li>{L_('功能最完整','Most complete')}</li></ul>
<p style="margin-top:12px"><a href="{esc(p('/platforms/macos.html', lang))}">{L_('查看','View')} →</a></p></div>
<div class="plat"><h3>Windows {status_badge('stable', t)}</h3><div class="os-ver">1.0.0 · x64</div>
<ul><li>{L_('原生桌面','Native')}</li><li>{L_('免装 .NET','No .NET needed')}</li><li>{L_('x64 / ARM64','x64 / ARM64')}</li></ul>
<p style="margin-top:12px"><a href="{esc(p('/platforms/windows.html', lang))}">{L_('查看','View')} →</a></p></div>
<div class="plat"><h3>Linux {status_badge('preview', t)}</h3><div class="os-ver">1.0.0 preview</div>
<ul><li>{L_('离线阅读','Offline reading')}</li><li>{L_('2034 练','2034 questions')}</li><li>{L_('迁移进行中','Migration ongoing')}</li></ul>
<p style="margin-top:12px"><a href="{esc(p('/platforms/linux.html', lang))}">{L_('查看','View')} →</a></p></div>
<div class="plat"><h3>iPad / iPhone {status_badge('planned', t)}</h3><div class="os-ver">—</div>
<ul><li>{L_('未开始适配','Not started')}</li><li>{L_('数据可延续','Data continues')}</li></ul>
<p style="margin-top:12px"><a href="{esc(p('/platforms/ios.html', lang))}">{L_('查看','View')} →</a></p></div>
</div>
</div></section>

<section class="section-soft"><div class="wrap">
<div class="center section-intro">
<div class="eyebrow">{L_('隐私与数据','Privacy')}</div>
<h2>{L_('数据在本机','Your data stays on your machine')}</h2>
</div>
<div class="featuregrid">
<div class="fg-item"><div class="fg-icon">本</div><div><h3>{L_('本机优先','Local first')}</h3><p>{L_('练库、教材、练习记录保存在本机用户目录。','Banks, textbooks and records live in your user directory.')}</p></div></div>
<div class="fg-item"><div class="fg-icon">同</div><div><h3>{L_('同步可选','Optional sync')}</h3><p>{L_('只有登录并同步时，记录才与会话服务器交换。','Records reach the server only when you sign in and sync.')}</p></div></div>
<div class="fg-item"><div class="fg-icon">密</div><div><h3>{L_('Key 不外传','Keys stay local')}</h3><p>{L_('AI API Key 只存本机，不随同步传输。','AI keys stay on the device and are never synced.')}</p></div></div>
</div>
<div class="callout" style="margin-top:var(--s4)">
<p>{L_('不出售、不出租、不交易用户数据。站内没有第三方广告或行为追踪脚本。','No user data is sold, rented or traded. No third-party ads or tracking scripts on this site.')}</p>
</div>
<p class="center" style="margin-top:var(--s4)"><a class="btn btn-ghost" href="{esc(p('/trust.html', lang))}">{L_('进入信任中心','Visit the trust centre')}</a></p>
</div></section>

<section><div class="wrap center">
<div class="eyebrow">{L_('开始使用','Get started')}</div>
<h2>{L_('下载并在一分钟内开始','Download and start in a minute')}</h2>
<p class="lead" style="margin:0 auto var(--s4)">{L_('安装包自带练库与两本教材，无需额外配置。','The installer bundles the bank and two textbooks. No extra setup.')}</p>
<div class="hero-actions" style="justify-content:center">
<a class="btn btn-primary btn-lg" href="{esc(p('/download.html', lang))}">{L_('前往下载中心','Go to downloads')}</a>
<a class="btn btn-ghost btn-lg" href="{esc(p('/docs/getting-started.html', lang))}">{L_('查看快速入门','Read getting started')}</a>
</div>
</div></section>
"""
    return write(lang, "/", "MedCore", SITE["brand"]["desc_zh" if lang=="zh" else "desc_en"], body, "home")

def L(lang, zh, en):
    return en if lang == "en" else zh

def build_product(lang):
    t = T[lang]
    body = page_head(lang, "Product", L(lang,"产品总览","Product"), L(lang,"下面每一项都对应产品中真实存在的功能，不是示意。","Every item below exists in the product today.")) + f"""
<section><div class="wrap"><div class="grid g2">
<div class="card"><div class="kicker">{L(lang,'教材阅读','Reading')}</div><h3>{L(lang,'读到哪一页，心里有数','Know exactly which page you are on')}</h3>
<p>{L(lang,'教材原文按页呈现，章节目录直接跳转。解剖学 244 页、中医基础理论 194 页随应用离线携带。','Textbook pages render in order; the chapter list jumps straight there. 244 and 194 pages ship offline with the app.')}</p></div>
<div class="card"><div class="kicker">{L(lang,'练库与练习','Question bank')}</div><h3>{L(lang,'一个入口，八种练型','One entry, eight question types')}</h3>
<p>{L(lang,'单选、多选、判断、填空、名词解释、简答、论述、配伍。客观练即时判分，主观练给出参考答案。','Single/multiple choice, true-false, fill-in, terminology, short answer, essay, matching. Objective items are graded instantly.')}</p></div>
<div class="card"><div class="kicker">{L(lang,'错练与收藏','Review')}</div><h3>{L(lang,'错练不是终点，是入口','A miss is an entry point')}</h3>
<p>{L(lang,'答错自动记录，收藏与掌握状态分开保存，跨设备同步。','Misses are logged automatically; favourites and mastery are stored separately and sync across devices.')}</p></div>
<div class="card"><div class="kicker">{L(lang,'组卷模考','Exams')}</div><h3>{L(lang,'按考点组一张自己的卷子','Build your own paper')}</h3>
<p>{L(lang,'按知识点轮转抽练，优先未做过的练，交卷后统计客观练得分并导出 PDF。','Questions rotate across knowledge points, unseen items first; objective score is computed and the paper exports to PDF.')}</p></div>
<div class="card"><div class="kicker">{L(lang,'知识点','Knowledge')}</div><h3>{L(lang,'看到知识点的形状','See the shape of a topic')}</h3>
<p>{L(lang,'知识点按教材与章节组织，每个知识点显示关联练量，可直接进入专项练习。','Knowledge points are grouped by textbook and chapter, each showing how many questions link to it.')}</p></div>
<div class="card"><div class="kicker">{L(lang,'AI 辅助','AI assistance')}</div><h3>{L(lang,'七种用途，限定在你选中的内容','Seven uses, limited to what you select')}</h3>
<p>{L(lang,'问答、出练、解析、组卷建议、章节匹配、审稿、证据核查。仅点击发送后才上送当前片段。','Ask, generate, explain, blueprint advice, chapter matching, review, evidence check. Only the visible excerpt is sent, on send.')}</p></div>
</div></div></section>
<section class="section-soft"><div class="wrap center">
<h2>{L(lang,'想逐项核对？','Verify each item')}</h2>
<p class="lead" style="margin:0 auto var(--s4)">{L(lang,'进入产品体验中心，按功能查看真实界面。','Open the product experience centre to see the real screens.')}</p>
<a class="btn btn-primary" href="{esc(p('/experience.html', lang))}">{L(lang,'产品体验中心','Experience centre')}</a>
</div></section>"""
    return write(lang, "/product.html", L(lang,"产品","Product"), L(lang,"MedCore 产品功能总览","MedCore product overview"), body, "product")

def build_experience(lang):
    L_ = lambda zh, en: L(lang, zh, en)
    body = page_head(lang, "Product Experience", L_( "产品体验中心","Product Experience"),
        L_("按功能查看真实界面。截图来自实际运行的客户端，未经合成。","Real screens from the running app, not mock-ups.")) + f"""
<section><div class="wrap">
<div class="demo-note card" style="border-color:var(--brand-600)">
<h3>{L_('说明','Note')}</h3>
<p>{L_('本页是静态截图展示，不是在线试用版。如需实际操作，请下载客户端。','This page shows static screenshots, not a live demo. Download the client to try it.')}</p>
</div>
<div class="gallery" style="margin-top:var(--s4)">
<figure style="margin:0"><div class="shot"><img src="/assets/img/app-practice.jpg" alt="{esc(L_('练库练习','Practice'))}" width="2386" height="1496" loading="lazy"></div>
<figcaption class="shot-cap">{L_('练库练习：八种练型，按教材与章节筛选','Practice: eight question types, filtered by textbook and chapter')}</figcaption></figure>
<figure style="margin:0"><div class="shot"><img src="/assets/img/app-library.jpg" alt="{esc(L_('教材资源库','Library'))}" width="2386" height="1496" loading="lazy"></div>
<figcaption class="shot-cap">{L_('教材资源库：教材与章节目录两级浏览','Library: two-level browse by textbook and chapter')}</figcaption></figure>
<figure style="margin:0"><div class="shot"><img src="/assets/img/app-textbook.jpg" alt="{esc(L_('教材阅读','Reading'))}" width="2386" height="1496" loading="lazy"></div>
<figcaption class="shot-cap">{L_('教材阅读：按纸书页码分页，章节目录定位','Reading: page-accurate rendering with chapter jumps')}</figcaption></figure>
<figure style="margin:0"><div class="shot"><img src="/assets/img/app-knowledge.jpg" alt="{esc(L_('知识点','Knowledge'))}" width="2926" height="1443" loading="lazy"></div>
<figcaption class="shot-cap">{L_('知识点：按关联练量排序','Knowledge points ranked by linked question count')}</figcaption></figure>
<figure style="margin:0"><div class="shot"><img src="/assets/img/app-exam.jpg" alt="{esc(L_('组卷模考','Exams'))}" width="2386" height="1496" loading="lazy"></div>
<figcaption class="shot-cap">{L_('组卷模考：按考点轮转抽练','Exams: questions rotate across knowledge points')}</figcaption></figure>
<figure style="margin:0"><div class="shot"><img src="/assets/img/app-stats.jpg" alt="{esc(L_('学习统计','Analytics'))}" width="2386" height="1496" loading="lazy"></div>
<figcaption class="shot-cap">{L_('学习统计：章节正确率由低到高','Analytics: accuracy per chapter, weakest first')}</figcaption></figure>
</div></div></section>"""
    return write(lang, "/experience.html", L_("产品体验中心","Product Experience"), L_("MedCore 真实界面截图","Real MedCore screenshots"), body, "product")

TECH = [
 ("knowledgelink","KnowledgeLink", "知识点关联引擎","Knowledge-point linking",
  "在练目与知识点之间建立多对多关联，让「练什么」和「考什么」对上。","Many-to-many links between questions and knowledge points.",
  ["知识点以「教材 + 章节 + 知识点名」生成稳定标识","练目与知识点关联持久化在本机数据库","按知识点聚合统计练量"],["Stable IDs from textbook + chapter + name","Links persisted in the local database","Aggregated question counts per point"],
  ["知识点与练目多对多关联","按关联练量排序","知识点搜索"],["Many-to-many linking","Ranking by linked volume","Knowledge search"],
  ["知识点间关系类型（前置、鉴别等）"],["Typed relations between points"]),
 ("smartdedup","SmartDedup", "智能练目去重","Duplicate detection",
  "避免同一道练反复出现，也避免重复录入。","Avoid duplicates in the bank and on import.",
  ["第一级：练型 + 规范化练干 + 排序选项的 SHA-256 内容哈希","第二级：归一化后计算 Levenshtein 距离找近似重复","扫描结果只作线索，不自动删除"],["Level 1: SHA-256 over type, normalised stem and sorted options","Level 2: Levenshtein distance after normalisation","Scan results are leads only; nothing is deleted automatically"],
  ["内容哈希判完全相同","近似匹配可调阈值，默认 86%"],["Exact-match hashing","Tunable near-match threshold, default 86%"],
  ["同义改写但结构差异大的练目"],["Heavy paraphrases with different structure"]),
 ("intellilevel","IntelliLevel", "练目难度分级","Difficulty levels",
  "给每道练一个 L1–L5 等级，用于组卷时按难度区间抽取。","Assign L1–L5 to each question for range-based paper building.",
  ["依据练型、选项数量与练干长度给出初始等级","写入本机 question_level 表","人工可覆盖为 manual 来源"],["Initial level from type, option count and stem length","Stored in the local question_level table","Manual override supported"],
  ["五级难度分级","组卷按难度区间抽取","难度随练目同步"],["Five levels","Range-based selection","Synced with questions"],
  ["难度未根据实际作答数据自适应"],["Levels are not yet adapted from answer statistics"]),
 ("textbook-reference","Textbook Reference", "教材依据定位","Textbook reference",
  "把练目连回教材原文的具体页与段落。","Link a question back to a specific page and paragraph.",
  ["教材原文以「第 N 页」分页解析","练目到页码的映射来自人工审核的链接数据","每条链接含页码、标练、锚点原文与段落哈希"],["Pages parsed from per-page markers","Mapping comes from human-reviewed link data","Each link carries page, heading, anchor and paragraph hash"],
  ["三种显示口径：已核实、推断待核实、无定位","不编造页码"],["Three display states: verified, inferred, none","Pages are never invented"],
  ["覆盖范围与练库不完全重合"],["Coverage does not yet match the whole bank"]),
 ("learning-analytics","Learning Analytics", "学习分析","Learning analytics",
  "把作答记录变成可读的薄弱点清单。","Turn answer records into a readable list of weak spots.",
  ["统计每次作答的正确与否与耗时","按章节聚合正确率并升序排列","错练、收藏、掌握状态分开记录"],["Records correctness and elapsed time per attempt","Aggregates accuracy per chapter, ascending","Misses, favourites and mastery tracked separately"],
  ["章节正确率排序","错练与收藏独立统计"],["Accuracy ranking by chapter","Separate miss and favourite statistics"],
  ["尚未提供跨教材的长期趋势图"],["No long-term cross-textbook trend charts yet"]),
]

def build_tech_index(lang):
    L_ = lambda zh, en: L(lang, zh, en)
    cards = "".join(
      f'<a class="card" href="{esc(p("/technology/"+slug+".html", lang))}"><div class="kicker">{name}</div>'
      f'<h3>{esc(L_("知识" if False else zh, en))}</h3><p>{esc(desc if lang=="zh" else desc_en)}</p></a>'
      for slug,name,zh,en,desc,desc_en,_,_,_,_,_,_ in TECH)
    body = page_head(lang, "Technology", L_("核心技术","Technology"),
      L_("五个已在产品中运行的引擎。只写已经实现并能演示的部分。","Five engines shipped in the product. Only what is implemented and demonstrable.")) + f"""
<section><div class="wrap"><div class="grid g2">{cards}</div></div></section>"""
    return write(lang, "/technology.html", L_("核心技术","Technology"), L_("MedCore 技术架构","MedCore technology"), body, "tech")

def build_tech_page(lang, item):
    slug,name,zh,en,desc,desc_en,how,how_en,did,did_en,lim,lim_en = item
    L_ = lambda a, b: L(lang, a, b)
    howl = "".join(f"<li>{esc(x)}</li>" for x in (how if lang=="zh" else how_en))
    didl = "".join(f"<li>{esc(x)}</li>" for x in (did if lang=="zh" else did_en))
    liml = "".join(f"<li>{esc(x)}</li>" for x in (lim if lang=="zh" else lim_en))
    body = page_head(lang, name, L_(zh,en), L_(desc,desc_en)) + f"""
<section><div class="wrap" style="max-width:860px">
<h2>{L_('技术定位','Positioning')}</h2><p>{esc(L_(desc,desc_en))}</p>
<h2>{L_('工作原理','How it works')}</h2><ul class="feature-list">{howl}</ul>
<h2>{L_('已验证能力','Verified capabilities')}</h2><ul class="feature-list">{didl}</ul>
<h2>{L_('当前限制','Current limitations')}</h2><ul class="feature-list">{liml}</ul>
<p class="muted" style="margin-top:var(--s4);font-size:13px">{L_('本页不提供准确率或性能指标，这些数据需以实际测试为依据后才能公布。','No accuracy or performance figures are published here; such numbers require real measurements first.')}</p>
<div class="docs-nav"><a href="{esc(p('/technology.html', lang))}">← {L_('技术总览','Technology overview')}</a></div>
</div></section>"""
    return write(lang, f"/technology/{slug}.html", L_(zh,en), L_(desc,desc_en), body, "tech")

PLAT = [
 ("macos", "macOS", "正式版", "Stable", "功能最完整的版本。教材阅读、练库练习、知识点、组卷模考、AI 辅助、导入导出、账号与同步均已上线。",
  "The most complete edition. Reading, practice, knowledge points, exams, AI assistance, import/export, account and sync are all live."),
 ("windows", "Windows", "正式版", "Stable", "原生桌面应用，不是网页封装。功能与 macOS 版对齐：八种练型、教材阅读、知识点、组卷模考、教材依据、去重、统计、同步、AI 辅助、社区投稿。",
  "A native desktop app, not a web wrapper. Aligned with macOS: eight question types, reading, knowledge points, exams, references, dedup, analytics, sync, AI and community submissions."),
 ("linux", "Linux", "预览版", "Preview", "离线阅读版，提供练库浏览与教材阅读。完整功能迁移仍在进行，因此以预览版提供。",
  "Offline reading edition with question browsing and textbook reading. Full migration is still in progress, hence preview status."),
 ("ios", "iPad / iPhone", "规划中", "Planned", "移动端尚未开始适配，当前不在发布范围内。账号与学习记录已支持跨设备同步，未来接入可直接延续现有数据。",
  "Mobile adaptation has not started and is out of the current release scope. Account and records already sync, so future clients can continue the same data."),
]

def build_platform_index(lang):
    L_ = lambda zh, en: L(lang, zh, en)
    cards = "".join(
      f'<a class="card" href="{esc(p("/platforms/"+slug+".html", lang))}"><h3>{esc(name)} {status_badge(REL["platforms"][slug]["status"], T[lang])}</h3>'
      f'<p>{esc(zh_desc if lang=="zh" else en_desc)}</p></a>'
      for slug,name,_,_,zh_desc,en_desc in PLAT)
    rows = "".join(
      f'<tr><td>{esc(name)}</td><td>{status_badge(REL["platforms"][slug]["status"], T[lang])}</td>'
      f'<td>{esc(REL["platforms"][slug]["min_os"])}</td><td>{esc(REL["platforms"][slug]["arch_zh"] if lang=="zh" else REL["platforms"][slug]["arch_en"])}</td></tr>'
      for slug,name,_,_,_,_ in PLAT)
    body = page_head(lang, "Platforms", L_("跨平台产品矩阵","Platforms"),
      L_("只标注实际达到的状态。未完成的功能不会以正式版名义提供下载。","Only real status is shown. Unfinished features are never offered as stable.")) + f"""
<section><div class="wrap"><div class="grid g4">{cards}</div>
<div class="table-wrap" style="margin-top:var(--s5)"><table>
<thead><tr><th>{L_('平台','Platform')}</th><th>{L_('状态','Status')}</th><th>{L_('系统要求','Requirements')}</th><th>{L_('架构','Architecture')}</th></tr></thead>
<tbody>{rows}</tbody></table></div></div></section>"""
    return write(lang, "/platforms.html", L_("平台","Platforms"), L_("MedCore 跨平台产品矩阵","MedCore platforms"), body, "platforms")

def build_platform_page(lang, item):
    slug,name,st,st_en,zh_desc,en_desc = item
    L_ = lambda a, b: L(lang, a, b)
    pf = REL["platforms"][slug]
    body = page_head(lang, name, f"MedCore for {name} {status_badge(pf['status'], T[lang])}",
      L_(zh_desc, en_desc)) + f"""
<section><div class="wrap"><div class="grid12">
<div class="col-8">{dl_card(lang, slug, primary=(pf['status']=='stable'))}</div>
<div class="col-4"><div class="card"><h3>{L_('安装说明','Installation')}</h3>
<p>{esc(L_('下载对应安装包，按页面内说明操作。安装包自带练库与两本教材。','Download the package and follow the instructions on the download page. The bank and two textbooks are bundled.') )}</p>
<p style="margin-top:10px"><a href="{esc(p('/docs/installation.html', lang))}">{L_('完整安装指南','Full installation guide')} →</a></p>
<p style="margin-top:6px"><a href="{esc(p('/releases.html', lang))}">{L_('更新记录','Release history')} →</a></p></div></div>
</div></div></section>"""
    return write(lang, f"/platforms/{slug}.html", f"MedCore for {name}", L_(zh_desc,en_desc), body, "platforms")

def build_download(lang):
    L_ = lambda zh, en: L(lang, zh, en)
    cards = "".join(dl_card(lang, k, primary=(k=="macos")) for k in ("macos","windows","linux","ios"))
    hist = []
    for k in ("macos","windows","linux"):
        for r in REL["platforms"][k]["releases"][1:]:
            hist.append(f'<tr><td>{esc(REL["platforms"][k]["name_zh"])}</td><td>{r["build"]}</td><td>{esc(r["date"])}</td><td>{fmt_size(r["size"])}</td><td><a href="{esc(r["file"])}" download>下载</a></td></tr>')
    body = page_head(lang, "Download", L_("下载中心","Download Center"),
      L_("检测到你的系统：","Detected system: ")) + f"""
<section><div class="wrap">
<p class="lead" id="detected-os">—</p>
<div class="grid g2" style="margin-top:var(--s4)">{cards}</div>
<div id="requirements" style="margin-top:var(--s5)"><h2>{L_('系统要求','Requirements')}</h2>
<div class="table-wrap"><table><thead><tr><th>{L_('平台','Platform')}</th><th>{L_('系统','OS')}</th><th>{L_('架构','Architecture')}</th><th>{L_('状态','Status')}</th></tr></thead><tbody>
{''.join(f"<tr><td>{esc(v['name_zh'])}</td><td>{esc(v['min_os'])}</td><td>{esc(v['arch_zh'] if lang=='zh' else v['arch_en'])}</td><td>{status_badge(v['status'], T[lang])}</td></tr>" for v in REL['platforms'].values())}
</tbody></table></div></div>
<div style="margin-top:var(--s5)"><h2>{L_('历史版本','Previous builds')}</h2>
<div class="table-wrap"><table><thead><tr><th>{L_('平台','Platform')}</th><th>{L_('构建','Build')}</th><th>{L_('日期','Date')}</th><th>{L_('大小','Size')}</th><th></th></tr></thead>
<tbody>{''.join(hist) or '<tr><td colspan="5" class="muted">—</td></tr>'}</tbody></table></div></div>
<div style="margin-top:var(--s5)"><h2>{L_('签名与完整性','Signing and integrity')}</h2>
<div class="grid g2">
<div class="card"><h3>{L_('签名状态','Signing')}</h3><p>{L_('macOS 安装包已通过 Apple 公证。Windows 安装包目前未做代码签名，首次运行可能提示未知发布者，这不会绕过系统安全机制。','macOS builds are notarized. Windows builds are not code-signed yet; the first run may warn about an unknown publisher. This does not bypass system security.')}</p></div>
<div class="card"><h3>{L_('校验下载完整性','Verify integrity')}</h3><p>{L_('下载后可用 shasum -a 256（macOS）或 Get-FileHash（Windows）与页面给出的 SHA-256 比对。','After downloading, compare the SHA-256 with shasum -a 256 on macOS or Get-FileHash on Windows.')}</p></div>
</div></div></div></section>"""
    return write(lang, "/download.html", L_("下载","Download"), L_("下载 MedCore 各平台版本","Download MedCore"), body, "download")

def build_releases(lang):
    L_ = lambda zh, en: L(lang, zh, en)
    blocks = []
    for k in ("macos","windows","linux","ios"):
        pf = REL["platforms"][k]
        if not pf["releases"]: continue
        for r in pf["releases"]:
            notes = "".join(f"<li>{esc(x)}</li>" for x in (r["notes_en"] if lang=="en" else r["notes_zh"]))
            badge = status_badge("stable" if r["channel"]=="stable" else "preview", T[lang])
            blocks.append(f"""<details {"open" if r is pf['releases'][0] else ""}>
<summary>{esc(pf['name_zh'])} · {esc(r['version'])} · {esc(T[lang]['build'])} {r['build']} · {esc(r['date'])} {badge}</summary>
<div class="body"><ul class="feature-list">{notes}</ul>
<p style="font-size:13px"><a href="{esc(r['file'])}" download>{L_('下载此版本','Download this build')}</a>
{f' · SHA-256 <code style="word-break:break-all;font-size:11px">{esc(r["sha256"])}</code>' if r['sha256'] else ''}</p></div></details>""")
    body = page_head(lang, "Releases", L_("发布记录","Release Center"),
      L_("按平台归档的真实发布记录。没有发布的版本不会出现在这里。","Real release history by platform. Unreleased builds never appear here.")) + f"""
<section><div class="wrap" style="max-width:900px">{''.join(blocks)}</div></section>"""
    return write(lang, "/releases.html", L_("发布记录","Releases"), L_("MedCore 版本发布记录","MedCore releases"), body, "releases")

DOCS = [
 ("getting-started","快速入门","Getting Started",
  [("下载与安装","Download and install","按平台下载安装包。macOS 拖入应用程序文件夹；Windows 运行安装程序，会自动创建桌面快捷方式。","Download for your platform. On macOS drag to Applications; on Windows run the installer, which creates a desktop shortcut."),
   ("选择教材与章节","Pick a textbook and chapter","打开教材资源库，左侧选择教材，右侧显示该教材的章节目录。","Open the library, choose a textbook on the left, and the chapter list appears on the right."),
   ("开始练习","Start practising","点击章节右侧的「练习」进入该章专项练习。提交后即时判分。","Press Practice next to a chapter. Submissions are graded instantly."),
   ("查看薄弱点","Find weak spots","打开个人管理中的学习统计，章节正确率由低到高排列。","Open analytics under Personal; chapters are ordered by accuracy, weakest first.")]),
 ("installation","安装指南","Installation",
  [("macOS","macOS","下载 zip 解压，把 MedCore 拖入「应用程序」。首次打开若被拦截，到系统设置 → 隐私与安全性点「仍要打开」。","Download the zip, drag MedCore into Applications. If blocked, allow it under System Settings → Privacy & Security."),
   ("Windows","Windows","下载 zip 解压，双击「安装 MedCore.exe」。安装程序会复制到 %LOCALAPPDATA%\MedCore\App 并创建快捷方式。卸载时删除该文件夹即可。","Unzip, run the installer. It copies to %LOCALAPPDATA%\MedCore\App and creates shortcuts. Delete that folder to uninstall."),
   ("Linux","Linux","下载 tar.gz 解压后运行 sh install.sh，或用浏览器打开 MedCore.html。","Extract the tar.gz and run sh install.sh, or open MedCore.html in a browser.")]),
 ("textbook-import","教材导入","Textbook Import",
  [("两种教材来源","Two sources","随应用发布的两本公共教材无需导入。私人教材可通过导入功能加入。","The two public textbooks ship with the app. Private textbooks can be added through import."),
   ("章节与页码","Chapters and pages","教材按「第 N 页」标记分页，章节目录自动识别，可在阅读界面直接跳转。","Pages are parsed from per-page markers; chapters are detected automatically and can be jumped to.")]),
 ("question-bank","练库管理","Question Bank",
  [("公共练库","Public bank","按教材与章节组织，不可直接编辑，但你的笔记、收藏与掌握状态可以修改。","Organised by textbook and chapter. Not editable, but your notes, favourites and mastery are."),
   ("私人练库","Private bank","用于补充自己的练目，按「教材 + 练干」去重，可导出与导入。","For your own questions, deduplicated by textbook and stem, exportable and importable."),
   ("导入格式","Import format","支持 JSON 练目数组，字段含 textbook、prompt、options、answer、explanation。","JSON arrays with textbook, prompt, options, answer and explanation fields.")]),
 ("knowledge","知识点","Knowledge Points",
  [("知识点列表","Point list","按关联练量排序，可搜索，点击可进入该考点的专项练习。","Ranked by linked question count, searchable, with one-click practice."),
   ("掌握度","Mastery","每个知识点可标记掌握状态，与收藏分开记录。","Each point can be marked as mastered, tracked separately from favourites.")]),
 ("account-sync","账号与同步","Account and Sync",
  [("两种登录方式","Two sign-in methods","邮箱验证码登录与邮箱密码登录。不登录也可完整使用本机功能。","Email code and email password. All local features work without signing in."),
   ("同步范围","What syncs","练习记录、错练、收藏、私人练目与私人知识点。教材与公共练库不传输。","Attempts, misses, favourites, private questions and private knowledge points. Textbooks and the public bank are never uploaded."),
   ("换设备恢复","Restore on a new device","在新设备登录同一邮箱后，应用自动拉取云端记录并写回本机数据库。","Sign in with the same email on a new device; the app pulls records and writes them into the local database.")]),
 ("troubleshooting","故障排查","Troubleshooting",
  [("首次运行被系统拦截","Blocked on first run","macOS 在隐私与安全性中允许；Windows 点「更多信息 → 仍要运行」。","Allow on macOS under Privacy & Security; on Windows choose More info → Run anyway."),
   ("同步失败","Sync fails","确认已登录且网络正常；如提示版本冲突，应用会自动按最新版本重试。","Check that you are signed in and online. On conflicts the app retries with the latest version."),
   ("数据在哪","Where is my data","macOS 与 Windows 均保存在本机用户目录下的 MedCore 文件夹，卸载应用不会自动删除。","On both platforms, data lives in a MedCore folder in your user directory and is not removed on uninstall.")]),
]

def build_docs_index(lang):
    L_ = lambda zh, en: L(lang, zh, en)
    cards = "".join(f'<a class="card" href="{esc(p("/docs/"+slug+".html", lang))}"><h3>{esc(zh if lang=="zh" else en)}</h3></a>' for slug,zh,en,_ in DOCS)
    body = page_head(lang, "Documentation", L_("文档中心","Documentation"),
      L_("面向实际操作的文档。每一节都对应产品中的一个真实界面。","Practical documentation. Each section maps to a real screen.")) + f"""
<section><div class="wrap"><div class="grid g3">{cards}</div></div></section>"""
    return write(lang, "/docs/index.html", L_("文档","Documentation"), L_("MedCore 文档中心","MedCore documentation"), body, "docs")

def build_doc_page(lang, idx):
    slug,zh,en,sections = DOCS[idx]
    L_ = lambda a, b: L(lang, a, b)
    parts = []
    for s2, z2, e2, _ in DOCS:
        cls = ' class="active"' if s2 == slug else ""
        parts.append('<a href="' + esc(p("/docs/" + s2 + ".html", lang)) + '"' + cls + '>' + esc(z2 if lang == "zh" else e2) + "</a>")
    side = "".join(parts)
    toc = "".join(f'<a href="#s{i}">{esc(h[0] if lang=="zh" else h[1])}</a>' for i,h in enumerate(sections))
    content = "".join(f'<h2 id="s{i}">{esc(h[0] if lang=="zh" else h[1])}</h2><p>{esc(h[2] if lang=="zh" else h[3])}</p>' for i,h in enumerate(sections))
    prev = DOCS[idx-1] if idx > 0 else None
    nxt = DOCS[idx+1] if idx+1 < len(DOCS) else None
    nav = '<div class="docs-nav">'
    nav += f'<a href="{esc(p("/docs/"+prev[0]+".html", lang))}">← {esc(prev[1] if lang=="zh" else prev[2])}</a>' if prev else '<span></span>'
    nav += f'<a href="{esc(p("/docs/"+nxt[0]+".html", lang))}">{esc(nxt[1] if lang=="zh" else nxt[2])} →</a>' if nxt else '<span></span>'
    nav += '</div>'
    body = f"""<div class="page-head"><div class="wrap"><div class="eyebrow">Docs</div>
<h1>{esc(zh if lang=="zh" else en)}</h1></div></div>
<section><div class="wrap"><div class="docs">
<aside class="docs-side">{side}</aside>
<article class="docs-body">{content}{nav}</article>
<aside class="docs-toc"><strong>{esc(T[lang]['toc'])}</strong>{toc}</aside>
</div></div></section>"""
    return write(lang, f"/docs/{slug}.html", zh if lang=="zh" else en, zh, body, "docs")

def build_support(lang):
    L_ = lambda zh, en: L(lang, zh, en)
    faq = [
      ("教材页码显示「待核实」是什么意思？","What does “unverified” mean for a page?","表示该练尚未与教材原文逐条核对，应用明确标注，不编造页码。","The question has not been checked against the source text yet; the app labels it instead of inventing a page."),
      ("为什么有些练没有教材依据？","Why do some questions have no reference?","依据来自人工审核的链接数据，覆盖范围与练库不完全重合。","References come from human-reviewed link data and do not yet cover the whole bank."),
      ("公共练库的练可以修改吗？","Can I edit public questions?","不能直接编辑；笔记、收藏与掌握状态是可改的。补充练目请用私人练库或社区投稿。","Not editable. Notes, favourites and mastery are. Use the private bank or submissions for additions."),
      ("AI 功能会把我的数据传出去吗？","Does AI send my data anywhere?","只有点击发送后，当前显示的片段与问练会被发往模型服务商。不上传整本教材、历史或账号身份。","Only the visible excerpt and your question are sent, on send. Never the whole book, history or account identity."),
      ("同步冲突怎么处理？","How are sync conflicts handled?","同步采用版本号比对，冲突时按服务端最新版本重试，删除也基于最新版本提交。","Sync compares versions and retries with the latest; deletions are submitted against the latest version."),
      ("Windows 版和 macOS 版功能一样吗？","Are Windows and macOS feature-identical?","核心学习功能已对齐，平台差异见平台页的功能对照表。","Core learning features are aligned; see the platform comparison table."),
    ]
    items = "".join(
        '<details><summary>' + esc(q1 if lang == "zh" else q2) + '</summary>'
        + "<div class='body'><p>" + esc(a1 if lang == "zh" else a2) + "</p></div></details>"
        for q1, q2, a1, a2 in faq)
    body = page_head(lang, "Support", L_("帮助与支持","Support"),
      L_("按顺序读完文档中心的入门章节，多数问练即可解决。","Most questions are answered by the getting-started chapter.")) + f"""
<section><div class="wrap"><div class="grid g3">
<div class="card"><h3>{L_('文档中心','Documentation')}</h3><p>{L_('安装、导入、同步与故障排查的完整说明。','Full guides for installation, import, sync and troubleshooting.')}</p><p style="margin-top:10px"><a href="{esc(p('/docs/index.html', lang))}">{L_('打开文档','Open docs')} →</a></p></div>
<div class="card"><h3>{L_('下载与版本','Downloads')}</h3><p>{L_('各平台下载、系统要求与历史版本。','Platform downloads, requirements and previous builds.')}</p><p style="margin-top:10px"><a href="{esc(p('/download.html', lang))}">{L_('前往下载','Go to downloads')} →</a></p></div>
<div class="card"><h3>{L_('问练反馈','Feedback')}</h3><p>{L_('通过邮件反馈，请附平台、版本与复现步骤。','Email us with platform, version and reproduction steps.')}</p><p style="margin-top:10px"><a href="mailto:support@getmedcore.com">support@getmedcore.com</a></p></div>
</div>
<h2 style="margin-top:var(--s5)" id="faq">{L_('常见问练','FAQ')}</h2>
<div style="margin-top:var(--s2)">{items}</div>
<div style="margin-top:var(--s5)" id="feedback"><h2>{L_('问练反馈','Feedback')}</h2>
<p class="lead">{L_('请尽量附上平台与版本、复现步骤、出现的提示文字。不要附带账号密码或 API Key。','Include platform, version, reproduction steps and any message text. Never include passwords or API keys.')}</p>
<p style="margin-top:var(--s3)"><a class="btn btn-primary" href="mailto:support@getmedcore.com">support@getmedcore.com</a></p></div>
</div></section>"""
    return write(lang, "/support.html", L_("帮助与支持","Support"), L_("MedCore 帮助与支持","MedCore support"), body, "support")

def build_trust(lang):
    L_ = lambda zh, en: L(lang, zh, en)
    body = page_head(lang, "Trust Center", L_("信任与安全中心","Trust Center"),
      L_("隐私、协议与安全机制。只描述现有措施，不虚构认证。","Privacy, terms and security. Only what exists today, no invented certifications.")) + f"""
<section><div class="wrap"><div class="grid g2">
<div class="card"><h3>{L_('隐私政策','Privacy Policy')}</h3><p>{L_('收集哪些数据、为什么收集、如何删除。','What is collected, why, and how to delete it.')}</p><p style="margin-top:10px"><a href="{esc(p('/trust/privacy.html', lang))}">{L_('阅读全文','Read')} →</a></p></div>
<div class="card"><h3>{L_('用户协议','Terms of Service')}</h3><p>{L_('使用许可、内容版权与免责声明。','Licence scope, content rights and disclaimers.')}</p><p style="margin-top:10px"><a href="{esc(p('/trust/terms.html', lang))}">{L_('阅读全文','Read')} →</a></p></div>
<div class="card"><h3>{L_('安全与验证','Security and Verification')}</h3><p>{L_('签名状态、完整性校验与数据存放位置。','Signing status, integrity checks and where data lives.')}</p><p style="margin-top:10px"><a href="{esc(p('/trust/security.html', lang))}">{L_('查看说明','Read')} →</a></p></div>
<div class="card"><h3>{L_('版权与许可','Copyright and Licences')}</h3><p>{L_('内置教材与练库的版权归各自权利人所有，仅限个人学习使用。','Bundled textbooks and banks remain the property of their rights holders, for personal study only.')}</p></div>
</div>
<h2 style="margin-top:var(--s5)" id="license">{L_('数据安全说明','Data security')}</h2>
<ul class="feature-list">
<li>{L_('核心功能离线运行，教材与公共练库不以任何形式上传。','Core features run offline; textbooks and the public bank are never uploaded.')}</li>
<li>{L_('登录后仅同步练习记录、错练、收藏、私人练目与私人知识点。','After sign-in only attempts, misses, favourites, private questions and private knowledge sync.')}</li>
<li>{L_('AI API Key 仅保存在本机，不随同步传输。','AI API keys stay on the device and are never synced.')}</li>
</ul>
</div></section>"""
    return write(lang, "/trust.html", L_("信任中心","Trust Center"), L_("MedCore 信任与安全","MedCore trust"), body, "about")

def build_about(lang):
    L_ = lambda zh, en: L(lang, zh, en)
    body = page_head(lang, "About", L_("关于 MedCore","About MedCore"),
      L_("一个面向医学学习的桌面工作台。","A desktop workspace for medical study.")) + f"""
<section><div class="wrap"><div class="grid g2">
<div><h2>{L_('产品理念','Philosophy')}</h2>
<p>{L_('医学学习的特点是内容量大、体系性强、需要反复回到原文。多数工具只解决「刷练」一环，练目与教材之间是断开的。','Medical study is large, systematic, and needs repeated return to the source. Most tools only cover practice, leaving questions detached from the textbook.')}</p>
<p>{L_('MedCore 把教材原文、练库、知识点和学习记录组织成一张互相引用的网：做错的练能回到原文，原文的章节能直接进入练习。','MedCore links textbooks, banks, knowledge points and records into one referencing network: a missed question leads back to the source, and a chapter leads into practice.')}</p></div>
<div><h2>{L_('技术方向','Direction')}</h2>
<p>{L_('客户端优先：核心功能完全离线，网络只用于账号与同步。','Client first: core features are fully offline; the network is only for account and sync.')}</p>
<p>{L_('跨平台共用一套数据结构与同步协议，同一账号在 macOS 与 Windows 上读到同一份进度。','One data model and sync protocol across platforms, so the same account reads the same progress on macOS and Windows.')}</p></div>
</div>
<div class="grid g3" style="margin-top:var(--s5)">
<div class="card"><h3>{L_('不虚构数据','No invented data')}</h3><p>{L_('没有用户数量、机构合作、奖项或医疗资质宣称。','No user counts, partnerships, awards or medical credentials are claimed.')}</p></div>
<div class="card"><h3>{L_('不伪造界面','No fake screens')}</h3><p>{L_('产品截图来自实际运行的客户端。','Screenshots come from the running client.')}</p></div>
<div class="card"><h3>{L_('不催促注册','No forced sign-up')}</h3><p>{L_('不登录也能完整使用，登录只用于同步。','Fully usable without an account; sign-in is only for sync.')}</p></div>
</div>
<h2 style="margin-top:var(--s5)" id="contact">{L_('联系我们','Contact')}</h2>
<div class="grid g2"><div class="card"><h3>{L_('技术支持','Support')}</h3><p><a href="mailto:support@getmedcore.com">support@getmedcore.com</a></p></div>
<div class="card"><h3>{L_('内容与投稿','Content')}</h3><p><a href="mailto:content@getmedcore.com">content@getmedcore.com</a></p></div></div>
</div></section>"""
    return write(lang, "/about.html", L_("关于","About"), L_("关于 MedCore","About MedCore"), body, "about")

def build_legal(lang, slug, zh, en, paras):
    body = page_head(lang, zh if lang=="zh" else en, zh if lang=="zh" else en,
      L(lang,"最后更新：2026-11-24","Last updated 2026-11-24")) + f"""
<section><div class="wrap" style="max-width:820px">{''.join(f'<h2>{esc(h)}</h2><p>{esc(t)}</p>' for h,t in paras)}</div></section>"""
    return write(lang, f"/trust/{slug}.html", zh if lang=="zh" else en, zh, body, "about")

if __name__ == "__main__":
    built = []
    for lang in ("zh", "en"):
        built.append(build_home(lang))
        built.append(build_product(lang))
        built.append(build_experience(lang))
        built.append(build_tech_index(lang))
        for item in TECH: built.append(build_tech_page(lang, item))
        built.append(build_platform_index(lang))
        for item in PLAT: built.append(build_platform_page(lang, item))
        built.append(build_download(lang))
        built.append(build_releases(lang))
        built.append(build_docs_index(lang))
        for i in range(len(DOCS)): built.append(build_doc_page(lang, i))
        built.append(build_support(lang))
        built.append(build_trust(lang))
        built.append(build_about(lang))
        built.append(build_legal(lang, "privacy", "隐私政策", "Privacy Policy", [
          ("一、核心原则" if lang=="zh" else "1. Principles",
           "MedCore 的核心功能完全离线，教材与公共练库不上传服务器。" if lang=="zh" else "Core features are fully offline; textbooks and the public bank are never uploaded."),
          ("二、收集范围" if lang=="zh" else "2. What we collect",
           "仅在登录后同步练习记录、错练、收藏、私人练目与私人知识点，以及用于区分设备的标识。" if lang=="zh" else "After sign-in we sync attempts, misses, favourites, private questions and private knowledge points, plus a device identifier."),
          ("三、AI 传输" if lang=="zh" else "3. AI transfer",
           "仅在你点击发送后，当前显示的教材片段与问练会发往模型服务商；不上传整本教材、历史或账号身份。" if lang=="zh" else "Only the visible excerpt and your question are sent to the model provider after you press send."),
          ("四、删除" if lang=="zh" else "4. Deletion",
           "本机数据可直接删除 MedCore 文件夹；服务器数据可在应用内删除账号，或通过邮件申请。" if lang=="zh" else "Delete the local MedCore folder for local data; delete your account in-app or by email for server data."),
        ]))
        built.append(build_legal(lang, "terms", "用户协议", "Terms of Service", [
          ("一、许可" if lang=="zh" else "1. Licence",
           "授予个人、非独占、不可转让的使用许可，仅限个人学习。" if lang=="zh" else "A personal, non-exclusive, non-transferable licence for personal study."),
          ("二、内容版权" if lang=="zh" else "2. Content rights",
           "内置教材与练库版权归各自权利人，不得复制、传播或商用。" if lang=="zh" else "Bundled textbooks and banks remain with their rights holders; no copying, redistribution or commercial use."),
          ("三、免责" if lang=="zh" else "3. Disclaimer",
           "本产品为学习辅助工具，不构成医学建议、诊断或治疗方案。AI 生成内容须人工核对。" if lang=="zh" else "This is a study aid, not medical advice, diagnosis or treatment. AI output must be verified."),
        ]))
        built.append(build_legal(lang, "security", "安全与验证", "Security", [
          ("签名状态" if lang=="zh" else "Signing",
           "macOS 安装包已通过 Apple 公证；Windows 安装包尚未代码签名。" if lang=="zh" else "macOS builds are notarized; Windows builds are not code-signed yet."),
          ("完整性校验" if lang=="zh" else "Integrity",
           "下载页给出 SHA-256，可用 shasum -a 256 或 Get-FileHash 比对。" if lang=="zh" else "Download pages list SHA-256; verify with shasum -a 256 or Get-FileHash."),
          ("数据位置" if lang=="zh" else "Data location",
           "所有本机数据保存在用户目录下的 MedCore 文件夹，卸载不会自动删除。" if lang=="zh" else "Local data lives in a MedCore folder in your user directory and survives uninstall."),
        ]))
    import json as _json
    for lg, items in SEARCH_INDEX.items():
        target = DIST / ("en" if lg == "en" else "") / "search-index.json"
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text(_json.dumps(items, ensure_ascii=False), encoding="utf-8")
        print(f"  索引 {lg}: {len(items)} 条 → {target.relative_to(DIST)}")
    print(f"生成 {len(built)} 个页面")

