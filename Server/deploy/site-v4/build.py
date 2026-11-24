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

def toc_for(sections):
    """从 (title, html) 列表生成页内目录"""
    if len(sections) < 3: return ""
    links = "".join('<a href="#' + sid + '">' + esc(t) + "</a>" for sid, t in sections)
    return '<nav class="pagetoc" aria-label="On this page"><strong>本页内容</strong>' + links + "</nav>"

def page_head(lang, eyebrow, title, lead, crumbs=None):
    L_ = lambda zh, en: L(lang, zh, en)
    bc = ""
    if crumbs:
        parts = [f'<a href="{esc(p("/", lang))}">{L_("首页","Home")}</a>']
        for label, href in crumbs:
            if href:
                parts.append(f'<a href="{esc(p(href, lang))}">{esc(label)}</a>')
            else:
                parts.append(f'<span aria-current="page">{esc(label)}</span>')
        bc = '<nav class="crumbs" aria-label="Breadcrumb">' + " / ".join(parts) + "</nav>"
    return f'<div class="page-head"><div class="wrap">{bc}<div class="eyebrow">{esc(eyebrow)}</div><h1>{esc(title)}</h1><p class="lead">{esc(lead)}</p></div></div>'

def build_home(lang):
    b = SITE["brand"]; t = T[lang]
    L_ = lambda zh, en: en if lang == "en" else zh
    tag = b["tagline_zh"] if lang == "zh" else b["tagline_en"]
    desc = b["desc_zh"] if lang == "zh" else b["desc_en"]
    body = f"""
<section><div class="wrap hero-text">
<p class="hero-brand">MedCore</p>
<h1>{esc(tag)}</h1>
<p class="lead">{esc(desc)}</p>
<div class="hero-actions">
<a class="btn btn-primary btn-lg" href="{esc(p('/download.html', lang))}">{esc(t['download'])}</a>
<a class="btn btn-ghost btn-lg" href="{esc(p('/product.html', lang))}">{L_('查看功能','See features')}</a>
</div>
<div class="hero-badges">
<span class="pill"><span class="dot"></span>macOS 1.0.0 · 219</span>
<span class="pill"><span class="dot"></span>Windows 1.0.0</span>
<span class="pill">{L_('离线可用','Works offline')}</span>
<span class="pill">{L_('数据存本机','Data stays local')}</span>
</div>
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
<div class="callout"><p>{L_('教材资源库按「教材 → 章节」两级组织，选中章节右侧直接给出练习入口。','The library is organised textbook → chapter, with a practice entry beside each chapter.')}</p></div>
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


<section class="section-soft"><div class="wrap">
<div class="center section-intro"><div class="eyebrow">{L_('支持','Support')}</div>
<h2>{L_('遇到问题从哪里开始','Where to start when something breaks')}</h2></div>
<div class="grid g3">
<div class="card"><h3>{L_('快速入门','Getting started')}</h3><p>{L_('安装、选教材、开始练习，三步走完。','Install, pick a textbook, start practising.')}</p><p style="margin-top:10px"><a href="{esc(p('/docs/getting-started.html', lang))}">{L_('阅读','Read')} →</a></p></div>
<div class="card"><h3>{L_('安装指南','Installation')}</h3><p>{L_('三个平台的安装、卸载与首次运行提示。','Install, uninstall and first-run prompts for all three platforms.')}</p><p style="margin-top:10px"><a href="{esc(p('/docs/installation.html', lang))}">{L_('阅读','Read')} →</a></p></div>
<div class="card"><h3>{L_('问题反馈','Feedback')}</h3><p>{L_('邮件反馈，请附平台、版本与复现步骤。','Email us with platform, version and reproduction steps.')}</p><p style="margin-top:10px"><a href="mailto:support@getmedcore.com">support@getmedcore.com</a></p></div>
</div></div></section>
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
    rows = [
      ("教材阅读", "Textbook reading", "按纸书页码分页，章节目录跳转，字号可调。", "Pages match the printed book; chapters jump; type size adjustable."),
      ("题库练习", "Practice", "八种题型；客观题即时判分，主观题给参考答案。", "Eight types; objective items graded instantly, subjective items show references."),
      ("错题复习", "Mistakes", "答错自动记录，可重做；与收藏分开统计。", "Misses logged automatically and redoable, counted separately from favourites."),
      ("我的收藏", "Favourites", "独立列表，与掌握状态分开保存。", "A separate list, stored independently of mastery."),
      ("组卷模考", "Exams", "按知识点轮转抽题，交卷统计客观题得分，可导出 PDF。", "Questions rotate across knowledge points; objective score computed; PDF export."),
      ("知识点", "Knowledge", "按关联题量排序，可搜索，可进入专项练习。", "Ranked by linked volume, searchable, with one-click practice."),
      ("教材依据", "References", "三种显示口径：已核实页码、推断待核实、无定位。", "Three states: verified page, inferred, or none."),
      ("智能去重", "Deduplication", "内容哈希判完全相同，编辑距离判近似重复。", "Content hash for exact matches, edit distance for near duplicates."),
      ("学习统计", "Analytics", "按章节正确率升序排列，薄弱项在前。", "Accuracy per chapter in ascending order, weakest first."),
      ("导入导出", "Import / export", "JSON 题库导入导出，PDF 试卷导出。", "JSON bank import/export and PDF paper export."),
      ("账号与同步", "Account and sync", "邮箱验证码或密码登录；登录后自动拉取云端记录。", "Email code or password; records pulled automatically after sign-in."),
      ("AI 辅助", "AI assistance", "七种用途；仅在你点击发送后上送当前片段。", "Seven uses; only the visible excerpt is sent, on send."),
    ]
    trs = "".join(
      "<tr><td><strong>" + esc(zh if lang == "zh" else en) + "</strong></td><td>"
      + esc(d1 if lang == "zh" else d2) + "</td></tr>" for zh, en, d1, d2 in rows)
    body = page_head(lang, "Product Tour", L_("功能巡检", "Product Tour"),
        L_("逐项列出产品中存在的功能与它的实际行为。本页不放界面截图。",
           "Every feature that exists and what it actually does. No interface screenshots on this page.")) + f"""
<section><div class="wrap" style="max-width:940px">
<div class="callout"><p>{L_('需要看界面请下载客户端试用。本页只作功能说明，不提供在线演示，也不冒充在线客户端。','Download the client to see the interface. This page documents features only; it is not an online demo.')}</p></div>
<div class="table-wrap" style="margin-top:var(--s4)"><table>
<thead><tr><th>{L_('功能','Feature')}</th><th>{L_('实际行为','What it does')}</th></tr></thead>
<tbody>{trs}</tbody></table></div>
</div></section>"""
    return write(lang, "/experience.html", L_("功能巡检", "Product Tour"), L_("MedCore 功能说明", "MedCore feature tour"), body, "product")


DIAGRAMS = {
 "knowledgelink": """
<svg viewBox="0 0 720 300" role="img" aria-label="KnowledgeLink 架构">
<rect x="20" y="30" width="150" height="54" rx="8" fill="none" stroke="currentColor"/>
<text x="95" y="62" text-anchor="middle" font-size="14" fill="currentColor">题目 Question</text>
<rect x="20" y="180" width="150" height="54" rx="8" fill="none" stroke="currentColor"/>
<text x="95" y="212" text-anchor="middle" font-size="14" fill="currentColor">知识点 Point</text>
<rect x="270" y="100" width="170" height="64" rx="8" fill="none" stroke="currentColor" stroke-width="2"/>
<text x="355" y="128" text-anchor="middle" font-size="14" fill="currentColor">关联表</text>
<text x="355" y="148" text-anchor="middle" font-size="11" fill="currentColor" opacity=".65">question × point</text>
<rect x="530" y="70" width="160" height="54" rx="8" fill="none" stroke="currentColor"/>
<text x="610" y="102" text-anchor="middle" font-size="14" fill="currentColor">按题量排序</text>
<rect x="530" y="160" width="160" height="54" rx="8" fill="none" stroke="currentColor"/>
<text x="610" y="192" text-anchor="middle" font-size="14" fill="currentColor">专项练习入口</text>
<path d="M170 57 L270 120" stroke="currentColor" fill="none"/>
<path d="M170 207 L270 148" stroke="currentColor" fill="none"/>
<path d="M440 120 L530 97" stroke="currentColor" fill="none"/>
<path d="M440 148 L530 182" stroke="currentColor" fill="none"/>
</svg>""",
 "smartdedup": """
<svg viewBox="0 0 720 300" role="img" aria-label="SmartDedup 架构">
<rect x="20" y="110" width="130" height="60" rx="8" fill="none" stroke="currentColor"/>
<text x="85" y="145" text-anchor="middle" font-size="13" fill="currentColor">题库条目</text>
<rect x="220" y="30" width="200" height="66" rx="8" fill="none" stroke="currentColor"/>
<text x="320" y="56" text-anchor="middle" font-size="13" fill="currentColor">一级：内容哈希</text>
<text x="320" y="76" text-anchor="middle" font-size="11" fill="currentColor" opacity=".65">题型+题干+排序选项 → SHA-256</text>
<rect x="220" y="180" width="200" height="66" rx="8" fill="none" stroke="currentColor"/>
<text x="320" y="206" text-anchor="middle" font-size="13" fill="currentColor">二级：相似度</text>
<text x="320" y="226" text-anchor="middle" font-size="11" fill="currentColor" opacity=".65">归一化 + Levenshtein</text>
<rect x="500" y="30" width="190" height="66" rx="8" fill="none" stroke="currentColor" stroke-width="2"/>
<text x="595" y="70" text-anchor="middle" font-size="14" fill="currentColor">判为重复</text>
<rect x="500" y="180" width="190" height="66" rx="8" fill="none" stroke="currentColor" stroke-width="2"/>
<text x="595" y="210" text-anchor="middle" font-size="14" fill="currentColor">疑似重复</text>
<text x="595" y="230" text-anchor="middle" font-size="11" fill="currentColor" opacity=".65">仅作线索，不自动删除</text>
<path d="M150 130 L220 63" stroke="currentColor" fill="none"/>
<path d="M150 150 L220 213" stroke="currentColor" fill="none"/>
<path d="M420 63 L500 63" stroke="currentColor" fill="none"/>
<path d="M420 213 L500 213" stroke="currentColor" fill="none"/>
</svg>""",
 "intellilevel": """
<svg viewBox="0 0 720 300" role="img" aria-label="IntelliLevel 架构">
<rect x="20" y="110" width="150" height="70" rx="8" fill="none" stroke="currentColor"/>
<text x="95" y="140" text-anchor="middle" font-size="13" fill="currentColor">题目元数据</text>
<text x="95" y="160" text-anchor="middle" font-size="11" fill="currentColor" opacity=".65">题型/选项数/长度</text>
<rect x="240" y="110" width="170" height="70" rx="8" fill="none" stroke="currentColor" stroke-width="2"/>
<text x="325" y="140" text-anchor="middle" font-size="13" fill="currentColor">初始等级</text>
<text x="325" y="160" text-anchor="middle" font-size="11" fill="currentColor" opacity=".65">L1 – L5</text>
<rect x="470" y="40" width="200" height="60" rx="8" fill="none" stroke="currentColor"/>
<text x="570" y="76" text-anchor="middle" font-size="13" fill="currentColor">question_level 表</text>
<rect x="470" y="190" width="200" height="60" rx="8" fill="none" stroke="currentColor"/>
<text x="570" y="218" text-anchor="middle" font-size="13" fill="currentColor">组卷按区间抽取</text>
<text x="570" y="236" text-anchor="middle" font-size="11" fill="currentColor" opacity=".65">可与人工覆盖共存</text>
<path d="M170 145 L240 145" stroke="currentColor" fill="none"/>
<path d="M410 130 L470 80" stroke="currentColor" fill="none"/>
<path d="M410 160 L470 210" stroke="currentColor" fill="none"/>
</svg>""",
 "textbook-reference": """
<svg viewBox="0 0 720 300" role="img" aria-label="Textbook Reference 架构">
<rect x="20" y="110" width="150" height="66" rx="8" fill="none" stroke="currentColor"/>
<text x="95" y="148" text-anchor="middle" font-size="13" fill="currentColor">题目</text>
<rect x="230" y="30" width="230" height="66" rx="8" fill="none" stroke="currentColor"/>
<text x="345" y="56" text-anchor="middle" font-size="13" fill="currentColor">人工审核链接数据</text>
<text x="345" y="76" text-anchor="middle" font-size="11" fill="currentColor" opacity=".65">页码 · 标题 · 锚点 · 段落哈希</text>
<rect x="230" y="180" width="230" height="66" rx="8" fill="none" stroke="currentColor"/>
<text x="345" y="206" text-anchor="middle" font-size="13" fill="currentColor">教材分页解析</text>
<text x="345" y="226" text-anchor="middle" font-size="11" fill="currentColor" opacity=".65">按「第 N 页」标记切分</text>
<rect x="520" y="105" width="170" height="76" rx="8" fill="none" stroke="currentColor" stroke-width="2"/>
<text x="605" y="133" text-anchor="middle" font-size="13" fill="currentColor">三种显示口径</text>
<text x="605" y="153" text-anchor="middle" font-size="11" fill="currentColor" opacity=".65">已核实 / 待核实 / 无</text>
<path d="M170 133 L230 70" stroke="currentColor" fill="none"/>
<path d="M170 155 L230 213" stroke="currentColor" fill="none"/>
<path d="M460 63 L520 125" stroke="currentColor" fill="none"/>
<path d="M460 213 L520 160" stroke="currentColor" fill="none"/>
</svg>""",
 "learning-analytics": """
<svg viewBox="0 0 720 300" role="img" aria-label="Learning Analytics 架构">
<rect x="20" y="110" width="150" height="70" rx="8" fill="none" stroke="currentColor"/>
<text x="95" y="140" text-anchor="middle" font-size="13" fill="currentColor">作答记录</text>
<text x="95" y="160" text-anchor="middle" font-size="11" fill="currentColor" opacity=".65">对错 / 耗时 / 章节</text>
<rect x="240" y="110" width="170" height="70" rx="8" fill="none" stroke="currentColor" stroke-width="2"/>
<text x="325" y="140" text-anchor="middle" font-size="13" fill="currentColor">按章节聚合</text>
<text x="325" y="160" text-anchor="middle" font-size="11" fill="currentColor" opacity=".65">正确率升序</text>
<rect x="480" y="40" width="210" height="60" rx="8" fill="none" stroke="currentColor"/>
<text x="585" y="76" text-anchor="middle" font-size="13" fill="currentColor">薄弱章节列表</text>
<rect x="480" y="190" width="210" height="60" rx="8" fill="none" stroke="currentColor"/>
<text x="585" y="218" text-anchor="middle" font-size="13" fill="currentColor">错题与收藏统计</text>
<text x="585" y="236" text-anchor="middle" font-size="11" fill="currentColor" opacity=".65">两套独立记录</text>
<path d="M170 145 L240 145" stroke="currentColor" fill="none"/>
<path d="M410 130 L480 80" stroke="currentColor" fill="none"/>
<path d="M410 160 L480 210" stroke="currentColor" fill="none"/>
</svg>""",
}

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
 ("cross-platform-data","Cross-Platform Data","跨平台数据架构","Cross-platform data architecture",
  "同一套表结构与同步协议，让 macOS 与 Windows 读写同一份学习数据。","One schema and sync protocol so macOS and Windows share the same study data.",
  ["两端使用同构的本地表：attempts、mistakes、annotations、private_questions、private_knowledge",
   "同步记录含 entity / id / modifiedAt / syncVersion / payload / revision",
   "新记录以 syncVersion 0 提交，冲突按服务端最新版本重试，删除基于最高版本提交"],
  ["Both clients use the same tables: attempts, mistakes, annotations, private_questions, private_knowledge",
   "Records carry entity, id, modifiedAt, syncVersion, payload and revision",
   "New records submit with syncVersion 0; conflicts retry against the latest version"],
  ["跨设备恢复已端到端验证","增量同步，不重传全量","删除操作有版本保护"],
  ["Cross-device restore verified end to end","Incremental sync, no full re-upload","Deletions are version-protected"],
  ["暂不支持多端同时编辑同一条记录的自动合并"],["No automatic merge when two devices edit the same record"]),
 ("ai-assistance","AI Assistance","AI 学习辅助","AI assistance",
  "把模型能力限定在用户选中的片段内，用于出题、解析与审稿。","Model assistance bounded to the excerpt you select.",
  ["请求只包含当前显示的片段与问题，不含整本教材、历史或身份",
   "system prompt 要求「只依据片段回答，缺依据时明说」",
   "API Key 仅存本机，不参与同步"],
  ["Requests contain only the visible excerpt and your question",
   "The system prompt requires answers grounded in the excerpt only",
   "API keys stay on the device and are never synced"],
  ["七种用途：问答、出题、解析、组卷建议、章节匹配、审稿、证据核查","用户自备 Key，不产生服务端成本"],
  ["Seven uses: ask, generate, explain, blueprint, chapter match, review, evidence check","User-supplied keys; no server-side cost"],
  ["输出仅供参考，必须人工核对","依赖第三方模型可用性"],["Output is advisory and must be verified","Depends on third-party model availability"]),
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
    body = page_head(lang, "Technology", L_("核心技术","Technology"), crumbs=None, lead=
      L_("五个已在产品中运行的引擎。只写已经实现并能演示的部分。","Five engines shipped in the product. Only what is implemented and demonstrable.")) + f"""
<section><div class="wrap"><div class="grid g2">{cards}</div></div></section>"""
    return write(lang, "/technology.html", L_("核心技术","Technology"), L_("MedCore 技术架构","MedCore technology"), body, "tech")

def build_tech_page(lang, item):
    slug,name,zh,en,desc,desc_en,how,how_en,did,did_en,lim,lim_en = item
    L_ = lambda a, b: L(lang, a, b)
    howl = "".join(f"<li>{esc(x)}</li>" for x in (how if lang=="zh" else how_en))
    didl = "".join(f"<li>{esc(x)}</li>" for x in (did if lang=="zh" else did_en))
    liml = "".join(f"<li>{esc(x)}</li>" for x in (lim if lang=="zh" else lim_en))
    body = page_head(lang, name, L_(zh,en), L_(desc,desc_en),
        [(L_("核心技术","Technology"), "/technology.html"), (name, None)]) + f"""
<section><div class="wrap" style="max-width:860px">
<h2>{L_('技术定位','Positioning')}</h2><p>{esc(L_(desc,desc_en))}</p>
<h2>{L_('架构示意','Architecture')}</h2>
<div class="diagram">{DIAGRAMS.get(slug,'')}</div>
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
      L_(zh_desc, en_desc),
      [(L_("平台","Platforms"), "/platforms.html"), (name, None)]) + f"""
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
      L_("选择你的平台。下面的版本号、校验值与签名状态都来自真实发布记录。",
         "Pick your platform. Version, checksum and signing status come from the real release manifest.")) + f"""
<section><div class="wrap" style="max-width:900px">
<div class="dl-hero">
<div>
<div class="dl-os" id="detected-os">—</div>
<p class="dl-hint">{L_('已根据浏览器识别。处理器架构无法从浏览器可靠判断，请手动选择。','Detected from your browser. CPU architecture cannot be detected reliably, so choose manually.')}</p>
</div>
</div>
<div class="archpick" role="group" aria-label="{L_('处理器架构','CPU architecture')}">
<button type="button" data-arch="all" aria-pressed="true">{L_('全部','All')}</button>
<button type="button" data-arch="arm64" aria-pressed="false">ARM64 / Apple 芯片</button>
<button type="button" data-arch="x64" aria-pressed="false">x64 / Intel</button>
</div>
<div id="arch-note" class="dl-hint" style="margin-bottom:var(--s3)"></div>
<div style="margin-top:var(--s4)">{dl_card(lang, "macos", primary=True)}</div>
<div class="grid g2" style="margin-top:var(--s3)">{dl_card(lang, "windows")}{dl_card(lang, "linux")}</div>
<div style="margin-top:var(--s3)">{dl_card(lang, "ios")}</div>

<div style="margin-top:var(--s6)"><h2>{L_('其他平台与架构','Other platforms and architectures')}</h2>
<p class="muted" style="margin-bottom:var(--s3)">{L_('所有下载地址与上方的当前版本一致，仅架构不同。','Same version as above, different architecture.')}</p>
<div class="table-wrap"><table>
<thead><tr><th>{L_('平台','Platform')}</th><th>{L_('架构','Architecture')}</th><th>{L_('大小','Size')}</th><th></th></tr></thead><tbody>
<tr><td>Windows</td><td>ARM64</td><td>{fmt_size(45991108)}</td><td><a href="/downloads/MedCore-1.0.0-arm64-portable.zip" download>{L_('下载','Download')}</a></td></tr>
<tr><td>Windows</td><td>x64（免安装）</td><td>{fmt_size(48280347)}</td><td><a href="/downloads/MedCore-1.0.0-x64-portable.zip" download>{L_('下载','Download')}</a></td></tr>
<tr><td>macOS</td><td>{L_('通用版','Universal')}</td><td>{fmt_size(27453581)}</td><td><a href="/downloads/MedCore-1.0.0-219.zip" download>{L_('下载','Download')}</a></td></tr>
</tbody></table></div></div>

<div style="margin-top:var(--s6)" id="requirements"><h2>{L_('系统要求','Requirements')}</h2>
<div class="table-wrap" style="margin-top:var(--s2)"><table><thead><tr><th>{L_('平台','Platform')}</th><th>{L_('系统','OS')}</th><th>{L_('架构','Architecture')}</th><th>{L_('状态','Status')}</th></tr></thead><tbody>
{''.join(f"<tr><td>{esc(v['name_zh'])}</td><td>{esc(v['min_os'])}</td><td>{esc(v['arch_zh'] if lang=='zh' else v['arch_en'])}</td><td>{status_badge(v['status'], T[lang])}</td></tr>" for v in REL['platforms'].values())}
</tbody></table></div></div>

<div style="margin-top:var(--s6)"><h2>{L_('安装与卸载','Install and uninstall')}</h2>
<details><summary>{L_('macOS','macOS')}</summary><div class="body"><p>{L_('解压后把 MedCore 拖入「应用程序」。首次打开若被拦截，到系统设置 → 隐私与安全性点「仍要打开」。','Unzip and drag into Applications. If blocked, allow it under Privacy & Security.')}</p></div></details>
<details><summary>{L_('Windows','Windows')}</summary><div class="body"><p>{L_('解压后双击「安装 MedCore.exe」，自动安装到 本地应用目录 并创建桌面快捷方式。卸载时删除该文件夹。','Unzip and run the installer; it installs to 本地应用目录 and creates shortcuts. Delete the folder to uninstall.')}</p></div></details>
<details><summary>{L_('Linux','Linux')}</summary><div class="body"><p>{L_('解压后运行 sh install.sh，或用浏览器打开 MedCore.html。','Extract and run sh install.sh, or open MedCore.html in a browser.')}</p></div></details>
</div>

<div style="margin-top:var(--s6)"><h2>{L_('技术参数','Technical details')}</h2>
<details><summary>{L_('签名与校验值','Signing and checksums')}</summary><div class="body">
<p>{L_('macOS 安装包已通过 Apple 公证。Windows 安装包尚未代码签名，首次运行可能提示未知发布者。','macOS builds are notarized. Windows builds are not code-signed yet.')}</p>
<p style="margin-top:10px">{L_('校验方法：','Verify with:')} <code>shasum -a 256</code> / <code>Get-FileHash -Algorithm SHA256</code></p>
<p style="margin-top:10px;font-size:12px;word-break:break-all">macOS 219 · <code>305e30cee7dd68fe4670524a446147828531db2229042b24ebd3ced4ca99fa87</code></p>
</div></details>
<details><summary>{L_('历史版本','Previous builds')}</summary><div class="body">
{''.join(f'<p style="margin:6px 0"><a href="{esc(r["file"])}" download>{esc(REL["platforms"][k]["name_zh"])} · {esc(T[lang]["build"])} {r["build"]} · {esc(r["date"])}</a> · {fmt_size(r["size"])} bytes</p>' for k in ("macos","windows","linux") for r in REL["platforms"][k]["releases"][1:])}
</div></details>
</div>
</div></section>"""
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
            blocks.append(f"""<details data-os="{k}" data-chan="{r['channel']}" {"open" if r is pf['releases'][0] else ""}>
<summary>{esc(pf['name_zh'])} · {esc(r['version'])} · {esc(T[lang]['build'])} {r['build']} · {esc(r['date'])} {badge}</summary>
<div class="body"><ul class="feature-list">{notes}</ul>
<p style="font-size:13px"><a href="{esc(r['file'])}" download>{L_('下载此版本','Download this build')}</a>
{f' · SHA-256 <code style="word-break:break-all;font-size:11px">{esc(r["sha256"])}</code>' if r['sha256'] else ''}</p></div></details>""")
    body = page_head(lang, "Releases", L_("发布记录","Release Center"),
      L_("按平台归档的真实发布记录。没有发布的版本不会出现在这里。","Real release history by platform. Unreleased builds never appear here.")) + f"""
<section><div class="wrap" style="max-width:900px">
<div class="filterbar" role="group" aria-label="{L_('按平台筛选','Filter by platform')}">
<button type="button" data-filter="all" aria-pressed="true">{L_('全部','All')}</button>
<button type="button" data-filter="macos" aria-pressed="false">macOS</button>
<button type="button" data-filter="windows" aria-pressed="false">Windows</button>
<button type="button" data-filter="linux" aria-pressed="false">Linux</button>
</div>
<div class="filterbar" data-mode="chan" role="group" aria-label="{L_('按版本通道筛选','Filter by channel')}">
<button type="button" data-filter="all" aria-pressed="true">{L_('全部版本','All versions')}</button>
<button type="button" data-filter="stable" aria-pressed="false">{L_('正式版','Stable')}</button>
<button type="button" data-filter="preview" aria-pressed="false">{L_('预览版','Preview')}</button>
</div>
<div id="rel-list">{''.join(blocks)}</div>
</div></section>"""
    return write(lang, "/releases.html", L_("发布记录","Releases"), L_("MedCore 版本发布记录","MedCore releases"), body, "releases")

DOCS = [
 ("getting-started","快速入门","Getting Started",
  [("下载与安装","Download and install",
    "按平台下载安装包。macOS 版下载后解压，把 MedCore 拖入「应用程序」文件夹。Windows 版解压后双击「安装 MedCore.exe」，安装程序会复制到 本地应用目录 并创建桌面快捷方式。\n两个平台的安装包都是自包含的，不需要另外安装 .NET 或其他运行时。题库与两本教材随包发布，安装后即可离线使用。",
    "Download the package for your platform. On macOS, unzip and drag MedCore into Applications. On Windows, unzip and run the installer, which copies to 本地应用目录 and creates a desktop shortcut.\nBoth installers are self-contained; no extra runtime is required. The question bank and two textbooks ship with the app and work offline immediately."),
   ("选择教材与章节","Pick a textbook and chapter",
    "打开「教材资源库」。左侧是教材列表，每个安装包对应一本教材；右侧显示所选教材的章节目录，按绪论、第一章、第二章的顺序排列。\n每个章节右侧显示该章的题目数量与知识点数量，并有一个「练习」按钮。点击后会在独立窗口中打开该章的专项练习，只包含这一章的题目。",
    "Open the Library. The left column lists textbooks, one per package; the right column shows the chapter list in reading order.\nEach chapter shows its question and knowledge-point counts, with a Practice button that opens a chapter-only practice window."),
   ("开始练习","Start practising",
    "练习窗口中，题干在上，选项或作答区在下。客观题（单选、多选、判断）提交后立即判分；主观题（填空、名词解释、简答、论述、配伍）显示参考答案，由你自己比对。\n答错的客观题会自动进入错题本，不需要手动标记。生疏但没做错的题可以点收藏。",
    "In the practice window the stem is on top and the answer area below. Objective items are graded instantly; subjective items show a reference answer for self-checking.\nObjective misses are logged automatically. Questions that felt uncertain can be favourited."),
   ("查看薄弱点","Find weak spots",
    "打开「个人管理」中的学习统计。统计按章节聚合正确率，并从低到高排列，最薄弱的章节排在最前面。\n这一页只使用你自己的作答记录计算，不做任何跨用户比较，也没有「击败了百分之多少的人」这类表述。",
    "Open analytics under Personal. Accuracy is aggregated per chapter and sorted ascending, so the weakest chapters come first.\nStatistics are computed only from your own records; there is no cross-user comparison.")]),
 ("installation","安装指南","Installation",
  [("macOS","macOS",
    "下载 zip 并解压，把 MedCore 拖入「应用程序」文件夹。安装包已通过 Apple 公证，正常情况下直接可以打开。\n如果首次打开被系统拦下，到「系统设置 → 隐私与安全性」，在页面下方找到 MedCore 的提示，点「仍要打开」。这只需要做一次。\n卸载：把 MedCore 从应用程序中删除。学习数据保存在用户目录下的 MedCore 文件夹，卸载不会自动删除，需要手动清理。",
    "Unzip and drag MedCore into Applications. The build is notarized, so it normally opens directly.\nIf macOS blocks the first launch, go to System Settings → Privacy & Security and choose Open Anyway for MedCore. This is a one-time step.\nTo uninstall, delete the app. Study data lives in a MedCore folder in your user directory and is not removed automatically."),
   ("Windows","Windows",
    "下载 zip 并解压。压缩包内只有两项：MedCore 文件夹与「安装 MedCore.exe」。双击安装程序即可。\n安装程序会把应用复制到 本地应用目录，在桌面和开始菜单创建快捷方式，然后自动启动。整个过程不需要管理员权限，也不写注册表。\n安装包目前未做代码签名，首次运行时 Windows 可能提示「未知发布者」。点「更多信息 → 仍要运行」即可，这不会绕过系统安全机制。\n卸载：删除桌面快捷方式，并删除 %LOCALAPPDATA%\\MedCore 文件夹。",
    "Unzip. The archive contains exactly two items: a MedCore folder and the installer. Run the installer.\nIt copies to 本地应用目录, creates desktop and Start menu shortcuts, then launches the app. No administrator rights and no registry writes are needed.\nThe build is not code-signed yet, so Windows may warn about an unknown publisher. Choose More info → Run anyway.\nTo uninstall, delete the shortcut and the %LOCALAPPDATA%\\MedCore folder."),
   ("Linux","Linux",
    "当前为预览版，只覆盖阅读与浏览。下载 tar.gz 解压后运行 sh install.sh，或用浏览器直接打开 MedCore.html。\n完整功能迁移仍在进行，Linux 版暂不计入正式版功能对照。",
    "The current build is a preview covering reading and browsing only. Extract the tar.gz and run sh install.sh, or open MedCore.html in a browser.\nFull feature migration is in progress; the Linux build is not counted in the stable feature matrix.")]),
 ("textbook-import","教材导入","Textbook Import",
  [("两种教材来源","Two sources",
    "随应用发布的两本公共教材（人体解剖学 244 页、中医基础理论 194 页）无需导入，安装后即可阅读。\n私人教材需要通过导入功能加入。导入后与公共教材在同一个阅读界面中呈现。",
    "The two public textbooks (244 and 194 pages) ship with the app and need no import.\nPrivate textbooks are added through the import function and appear in the same reader."),
   ("章节与页码","Chapters and pages",
    "教材正文按「第 N 页」标记分页，解析器据此切分页面，因此阅读界面的页码与纸书一致。\n章节目录从页面结构中自动识别，点击可直接跳到该章起始页。",
    "The text is split on per-page markers, so page numbers match the printed book.\nChapters are detected from the structure and can be jumped to directly.")]),
 ("question-bank","题库管理","Question Bank",
  [("公共题库","Public bank",
    "公共题库按教材与章节组织，覆盖八种题型。题目本身不可编辑，但你的笔记、收藏、掌握状态与作答记录都是可改的，并且会随账号同步。",
    "The public bank is organised by textbook and chapter across eight question types. Questions themselves are not editable, but your notes, favourites, mastery and attempts are, and they sync with your account."),
   ("私人题库","Private bank",
    "私人题库用于补充自己的题目，按「教材 + 题干」去重，避免重复录入。\n私人题目与公共题目在练习与统计中一起使用，不会因为来源不同而被区别对待。",
    "The private bank holds your own questions, deduplicated by textbook and stem.\nPrivate and public questions are used together in practice and analytics."),
   ("导入格式","Import format",
    "题库导入使用 JSON 数组，每条包含 textbook、chapter、prompt、options、answer、explanation、knowledge 字段。\n导入时会先做去重检查，重复项默认跳过并在结果中列出。",
    "Imports use a JSON array with textbook, chapter, prompt, options, answer, explanation and knowledge fields.\nDeduplication runs first; duplicates are skipped and reported.")]),
 ("knowledge","知识点","Knowledge Points",
  [("知识点列表","Point list",
    "知识点按教材与章节分组，每个知识点显示关联的题目数量，并支持按名称搜索。\n点击知识点可以直接进入该考点的专项练习，只包含关联到它的题目。",
    "Knowledge points are grouped by textbook and chapter, each showing how many questions link to it, and are searchable.\nClicking a point opens practice containing only its linked questions."),
   ("掌握度","Mastery",
    "每个知识点可以标记掌握状态。掌握状态与收藏是两套独立记录：收藏表示「想再看」，掌握表示「已经会了」。\n两者在统计中分别呈现，不会互相覆盖。",
    "Each point can be marked as mastered. Mastery and favourites are separate records: favourite means revisit, mastered means understood.\nThey are reported separately and never overwrite each other.")]),
 ("account-sync","账号与同步","Account and Sync",
  [("两种登录方式","Two sign-in methods",
    "邮箱验证码登录：填写邮箱，收到六位验证码后填入。验证码单次有效，同一邮箱 60 秒内只能请求一次。\n邮箱密码登录：适用于已经设置密码的账号。\n不登录也可以完整使用本机的全部学习功能，登录只用于跨设备同步与数据恢复。",
    "Email code: enter your address, receive a six-digit code, then enter it. Codes are single-use and limited to one request per 60 seconds.\nEmail password is available for accounts that have set one.\nAll local features work without signing in; an account is only for cross-device sync and restore."),
   ("同步范围","What syncs",
    "会同步：练习记录、错题、收藏与掌握状态、私人题目、私人知识点。\n不会同步：教材原文、公共题库、以及本机的 AI API Key。",
    "Synced: attempts, misses, favourites and mastery, private questions, private knowledge points.\nNot synced: textbook text, the public bank, and the local AI API key."),
   ("换设备恢复","Restore on a new device",
    "在新设备上登录同一邮箱后，应用会从云端拉取记录并写回本机数据库。整个过程不需要手动导入。\n如果两台设备同时修改同一条记录，同步按版本号比对，冲突时以服务端最新版本重试；删除操作也基于最新版本提交，避免互相覆盖。",
    "Sign in with the same email on a new device and the app pulls records into the local database automatically.\nConcurrent edits are resolved by version comparison; conflicts retry against the latest server version, and deletions are submitted against the latest version too.")]),
 ("troubleshooting","故障排查","Troubleshooting",
  [("首次运行被系统拦截","Blocked on first run",
    "macOS：系统设置 → 隐私与安全性 → 仍要打开。\nWindows：提示窗口点「更多信息 → 仍要运行」。\n这两步都是系统对未签名或首次运行程序的常规提示，不是文件损坏。",
    "macOS: System Settings → Privacy & Security → Open Anyway.\nWindows: More info → Run anyway.\nBoth are standard prompts for unsigned or first-run binaries, not signs of a corrupt file."),
   ("同步失败","Sync fails",
    "先确认已登录且网络正常。若提示版本冲突，应用会自动按服务端最新版本重试，通常不需要手动处理。\n如果反复失败，退出登录后重新登录会触发一次完整拉取。",
    "Check that you are signed in and online. On version conflicts the app retries against the latest server version automatically.\nIf it keeps failing, sign out and back in to trigger a full pull."),
   ("数据在哪","Where is my data",
    "macOS 与 Windows 都把数据保存在用户目录下的 MedCore 文件夹。卸载应用不会删除这个文件夹。\n备份时直接复制该文件夹即可；恢复时放回同一位置。",
    "On both platforms data lives in a MedCore folder in your user directory. Uninstalling the app does not delete it.\nCopy that folder to back up, and put it back in place to restore.")]),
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
    rel_idx = [j for j in range(len(DOCS)) if j != idx][:2]
    related = "".join(
        '<li><a href="' + esc(p("/docs/" + DOCS[j][0] + ".html", lang)) + '">'
        + esc(DOCS[j][1] if lang == "zh" else DOCS[j][2]) + "</a></li>" for j in rel_idx)
    content = ""
    for i, h in enumerate(sections):
        title = h[0] if lang == "zh" else h[1]
        text = h[2] if lang == "zh" else h[3]
        paras = [x.strip() for x in text.split("\n") if x.strip()]
        if not paras: paras = [text]
        content += '<h2 id="s' + str(i) + '" data-docsec="1">' + esc(title) + "</h2>"
        for tp in paras:
            if tp.startswith("- "):
                content += "<ul class=\"feature-list\"><li>" + esc(tp[2:]) + "</li></ul>"
            else:
                content += "<p>" + esc(tp) + "</p>"
    prev = DOCS[idx-1] if idx > 0 else None
    nxt = DOCS[idx+1] if idx+1 < len(DOCS) else None
    nav = '<div class="docs-nav">'
    nav += f'<a href="{esc(p("/docs/"+prev[0]+".html", lang))}">← {esc(prev[1] if lang=="zh" else prev[2])}</a>' if prev else '<span></span>'
    nav += f'<a href="{esc(p("/docs/"+nxt[0]+".html", lang))}">{esc(nxt[1] if lang=="zh" else nxt[2])} →</a>' if nxt else '<span></span>'
    nav += '</div>'
    body = f"""<div class="page-head"><div class="wrap">
<nav class="crumbs" aria-label="Breadcrumb"><a href="{esc(p("/", lang))}">{L_("首页","Home")}</a> / <a href="{esc(p("/docs/index.html", lang))}">{L_("文档","Docs")}</a> / <span aria-current="page">{esc(zh if lang=="zh" else en)}</span></nav>
<div class="eyebrow">Docs</div>
<h1>{esc(zh if lang=="zh" else en)}</h1></div></div>
<section><div class="wrap"><div class="docs">
<aside class="docs-side">{side}</aside>
<article class="docs-body">
<div class="docver"><span>{L_('适用版本','Applies to')}</span>
<select aria-label="{L_('适用版本','Applies to')}"><option>1.0.0</option></select>
<span>{L_('（当前仅有 1.0.0 正式版）','(1.0.0 is the only stable release)')}</span></div>
{content}{nav}
<div class="related"><h3>{L_('相关内容','Related')}</h3><ul>{related}</ul></div>
</article>
<aside class="docs-toc"><strong>{esc(T[lang]['toc'])}</strong>{toc}</aside>
</div></div></section>"""
    return write(lang, f"/docs/{slug}.html", zh if lang=="zh" else en, zh, body, "docs")


JOURNAL = [
 ("2026-11-24", "Windows 客户端首发", "Windows client ships",
  "Windows 原生客户端 1.0.0 发布，Avalonia + .NET 自包含发布，八种题型与 macOS 版对齐。",
  "The native Windows client 1.0.0 is out, built on Avalonia and self-contained .NET, with the same eight question types as macOS.",
  "release"),
 ("2026-11-24", "教材依据的三种显示口径", "Three states for textbook references",
  "为什么有的题显示「第 N 页」，有的是「待核实」，有的没有依据。这篇文章说明这三种情况的来源与判定方式。",
  "Why some questions show a page number, some say pending, and some have no reference at all.",
  "engineering"),
 ("2026-11-23", "组卷时为什么要按知识点轮转", "Why papers rotate across knowledge points",
  "如果按题号顺序抽题，一张卷子可能集中在两三个考点。按知识点轮转能让有限的题量覆盖更多考点。",
  "Drawing by question order concentrates a paper on a few topics. Rotating across knowledge points spreads coverage.",
  "method"),
]

def build_journal_index(lang):
    L_ = lambda zh, en: L(lang, zh, en)
    CAT = {"release": ("发布", "Release"), "engineering": ("技术", "Engineering"), "method": ("方法", "Method")}
    items = "".join(
      f'<a class="card" data-cat="{tag}" href="{esc(p("/journal/"+slug+".html", lang))}" style="display:block">'
      f'<div class="kicker">{esc(d)} · {esc(CAT[tag][0] if lang=="zh" else CAT[tag][1])}</div>'
      f'<h3>{esc(zh if lang=="zh" else en)}</h3>'
      f'<p>{esc((d1 if lang=="zh" else d2)[:72])}…</p></a>'
      for d, zh, en, d1, d2, tag in JOURNAL
      for slug in [tag + "-" + d.replace("-", "")])
    body = page_head(lang, "Journal", L_("产品动态","Journal"),
      L_("发布说明、技术文章与使用方法。只写真实发生的事。","Release notes, engineering posts and study methods. Only what actually happened.")) + f"""
<section><div class="wrap">
<div class="filterbar" role="group" aria-label="{L_('按分类筛选','Filter by category')}">
<button type="button" data-filter="all" aria-pressed="true">{L_('全部','All')}</button>
<button type="button" data-filter="release" aria-pressed="false">{L_('发布','Release')}</button>
<button type="button" data-filter="engineering" aria-pressed="false">{L_('技术','Engineering')}</button>
<button type="button" data-filter="method" aria-pressed="false">{L_('方法','Method')}</button>
</div>
<div class="grid g3" id="journal-list">{items}</div>
</div></section>"""
    return write(lang, "/journal/index.html", L_("产品动态","Journal"), L_("MedCore 产品动态","MedCore journal"), body, "journal")


ARTICLES = {
 "release-20261124": {
   "date": "2026-11-24",
   "zh": ("Windows 客户端首发", [
     ("Windows 版上线了", "Windows 原生客户端 1.0.0 发布。它不是网页封装，而是用 Avalonia 与 .NET 写成的桌面程序，采用自包含发布，安装后不需要另外装运行时。"),
     ("功能对齐", "题库练习支持八种题型，教材阅读按纸书页码分页，知识点、组卷模考、教材依据、智能去重、学习统计、账号与云端同步都已具备。AI 辅助的七项能力也在这一版中。"),
     ("已知限制", "安装包目前没有代码签名，首次运行时 Windows 可能提示未知发布者，选择「更多信息 → 仍要运行」即可。Apple 登录与 Google 登录在 Windows 版中没有提供。"),
     ("怎么装", "下载解压后双击「安装 MedCore.exe」，程序会装到本地应用目录并创建桌面快捷方式，然后自动启动。卸载时删除该目录即可。"),
   ]),
   "en": ("Windows client ships", [
     ("Windows is here", "The native Windows client 1.0.0 is out. It is not a web wrapper: it is a desktop program built with Avalonia and .NET, published self-contained so no runtime install is needed."),
     ("Feature parity", "Eight question types, page-accurate textbook reading, knowledge points, paper generation, textbook references, deduplication, analytics, account and cloud sync. All seven AI capabilities are included."),
     ("Known limits", "The build is not code-signed yet, so Windows may warn about an unknown publisher on first run. Apple and Google sign-in are not offered on Windows."),
     ("Installing", "Unzip and run the installer. It installs into your local app folder, creates a desktop shortcut and launches. Delete that folder to uninstall."),
   ]),
 },
 "engineering-20261124": {
   "date": "2026-11-24",
   "zh": ("教材依据的三种显示口径", [
     ("问题从哪来", "题目与教材之间不是天然连着的。一道题问的是教材第 80 页某一段的内容，但题库里只存了题干和选项，没有任何指向原文的信息。"),
     ("我们补的是什么", "我们维护了一份链接数据，每条把一个题目关联到教材的具体页码、所在标题与锚点原文，并记录段落哈希用于校验。这份数据经过人工审核，不是自动抓取。"),
     ("为什么有三种状态", "审核进度不统一。有的题已经逐条核对过，显示「第 N 页」；有的只是推断出页码但还没核对，显示「教材第 N 页（待核实）」；有的完全没有依据，显示「待核实（无教材定位）」。"),
     ("为什么不干脆都补上", "因为编造页码比没有页码更有害。学生按错误页码翻过去什么都找不到，会浪费更多时间，也会失去对工具的信任。三种口径是诚实的代价。"),
   ]),
   "en": ("Three states for textbook references", [
     ("Where the problem starts", "Questions and textbooks are not naturally connected. A question tests a paragraph on page 80, but the bank only stores the stem and options."),
     ("What we add", "We maintain link data mapping each question to a specific page, heading and anchor text, with a paragraph hash for verification. It is human-reviewed, not scraped."),
     ("Why three states", "Review progress differs. Some questions are verified and show a page number; some have an inferred page marked as pending; some have no reference at all. Each state is shown honestly."),
     ("Why not fill them all in", "Inventing a page is worse than having none. Students turn to the wrong page, waste time and stop trusting the tool. The three states are the honest cost."),
   ]),
 },
 "method-20261123": {
   "date": "2026-11-23",
   "zh": ("组卷时为什么要按知识点轮转", [
     ("按题号抽会怎样", "如果从题库里按顺序随机抽 50 道题，很可能集中在少数几个考点上。因为题库本身分布不均，某些章节题目多，某些章节题目少。"),
     ("轮转的做法", "组卷时先按知识点分组，再在组之间轮流抽取，直到题量满足。这样有限的题目数量能覆盖更多考点，而不是把 50 道题堆在三个章节里。"),
     ("代价是什么", "代价是无法保证某个重点章节的题量占比。如果考试中某章占 30%，轮转法给出的比例可能偏低。"),
     ("怎么取舍", "当前版本选择覆盖面优先，因为复习阶段的主要风险是盲区，不是某个考点练得不够。如果目标是模拟真实考试的配比，可以手动调整章节再组卷。"),
   ]),
   "en": ("Why papers rotate across knowledge points", [
     ("What sequential drawing does", "If you randomly draw 50 questions in order, they often cluster in a few topics, because the bank itself is unevenly distributed."),
     ("How rotation works", "Questions are grouped by knowledge point first, then drawn round-robin across groups until the count is filled, so limited questions cover more topics."),
     ("The cost", "Rotation cannot guarantee a topic's share. If a chapter carries 30% of the exam, rotation may under-weight it."),
     ("The trade-off", "This version prioritises coverage, because blind spots are the bigger risk during revision. If you need an exam-like distribution, filter by chapter before generating."),
   ]),
 },
}

def build_journal_article(lang, slug):
    art = ARTICLES[slug]
    title, sections = art[lang]
    L_ = lambda zh, en: L(lang, zh, en)
    paras = "".join("<h2>" + esc(h) + "</h2><p>" + esc(t) + "</p>" for h, t in sections)
    body = f"""<div class="page-head"><div class="wrap" style="max-width:760px">
<div class="eyebrow">{esc(art['date'])}</div>
<h1>{esc(title)}</h1></div></div>
<section><div class="wrap" style="max-width:760px">
<article class="docs-body">{paras}</article>
<div class="docs-nav"><a href="{esc(p('/journal/index.html', lang))}">← {L_('返回动态','Back to journal')}</a></div>
</div></section>"""
    return write(lang, f"/journal/{slug}.html", title, title, body, "journal")

def build_404(lang):
    L_ = lambda zh, en: L(lang, zh, en)
    body = f"""<section><div class="wrap center" style="padding:var(--s8) 0">
<div class="eyebrow">404</div>
<h1>{L_('找不到这个页面','Page not found')}</h1>
<p class="lead" style="margin:16px auto var(--s4)">{L_('链接可能已失效，或地址输入有误。','The link may be outdated, or the address mistyped.')}</p>
<div class="hero-actions" style="justify-content:center">
<a class="btn btn-primary" href="{esc(p('/', lang))}">{L_('返回首页','Back to home')}</a>
<a class="btn btn-ghost" href="{esc(p('/docs/index.html', lang))}">{L_('查看文档','Browse docs')}</a>
</div></div></section>"""
    return write(lang, "/404.html", "404", L_("页面不存在","Not found"), body, "")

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
        built.append(build_journal_index(lang))
        for slug in ARTICLES: built.append(build_journal_article(lang, slug))
        built.append(build_docs_index(lang))
        for i in range(len(DOCS)): built.append(build_doc_page(lang, i))
        built.append(build_404(lang))
        built.append(build_support(lang))
        built.append(build_trust(lang))
        built.append(build_about(lang))
        built.append(build_legal(lang, "privacy", "隐私政策", "Privacy Policy", [
          ("一、核心原则" if lang=="zh" else "1. Principles",
           "MedCore 的核心功能完全离线运行。教材原文、公共题库与练习记录默认保存在你的本机，不上传服务器。" if lang=="zh" else "Core features run fully offline. Textbooks, the public bank and practice records stay on your machine by default."),
          ("二、我们收集什么" if lang=="zh" else "2. What we collect",
           "登录时收集邮箱地址，用于账号识别与发送验证码；登录并同步时收集练习记录、错题、收藏、私人题目与私人知识点，用于跨设备恢复；同时记录一个设备标识，用于区分多台设备、避免同步互相覆盖。" if lang=="zh" else "We collect your email at sign-in for account identification and codes; attempts, misses, favourites, private questions and private knowledge points when you sync, for cross-device restore; and a device identifier to distinguish devices and prevent sync overwrites."),
          ("三、我们不收集什么" if lang=="zh" else "3. What we do not collect",
           "不收集通讯录、位置、剪贴板、相册、麦克风或摄像头数据，也不采集用于广告的设备指纹。站内与客户端均不含第三方广告或行为追踪脚本。" if lang=="zh" else "We do not collect contacts, location, clipboard, photos, microphone or camera data, nor advertising device fingerprints. Neither the site nor the client contains third-party ads or tracking scripts."),
          ("四、AI 功能的第三方传输" if lang=="zh" else "4. AI third-party transfer",
           "AI 辅助需要你自行配置 API Key。只有在你点击发送后，当前显示的教材片段与你的问题会被发送到模型服务商（DeepSeek，api.deepseek.com）。不会发送整本教材、未选中的内容、练习历史、账号身份或 API Key 本身。Key 仅保存在本机，不随同步传输。服务商可能按其自身政策留存请求内容，这不在本项目控制范围内。" if lang=="zh" else "AI features require your own API key. Only the visible excerpt and your question are sent to the provider (DeepSeek) after you press send. The full textbook, unselected content, history, account identity and the key itself are never sent. The key stays on the device and is not synced. The provider may retain requests under its own policy."),
          ("五、本机数据与删除" if lang=="zh" else "5. Local data and deletion",
           "本机数据保存在用户目录下的 MedCore 文件夹。你可以直接删除该文件夹清除本机数据。卸载应用不会自动删除这个文件夹。" if lang=="zh" else "Local data lives in a MedCore folder in your user directory. Delete that folder to clear it. Uninstalling the app does not remove it."),
          ("六、服务器数据与删除" if lang=="zh" else "6. Server data and deletion",
           "服务器端只保存与你账号关联的同步记录。你可以在应用中删除账号，服务器会一并删除关联记录且不可恢复；也可以通过 support@getmedcore.com 申请删除。" if lang=="zh" else "The server stores only sync records tied to your account. Deleting your account in-app removes them permanently; you may also request deletion by email."),
          ("七、儿童隐私" if lang=="zh" else "7. Children",
           "本产品面向医学专业学习者，不面向儿童设计，也不会有意收集儿童个人信息。" if lang=="zh" else "This product targets medical learners, is not designed for children, and does not knowingly collect their data."),
          ("八、政策变更与联系" if lang=="zh" else "8. Changes and contact",
           "本政策更新时会在本页标注新的更新日期。涉及数据使用方式的重大变更会在应用内提示。隐私问题请联系 support@getmedcore.com。" if lang=="zh" else "Updates are dated on this page. Material changes to data use are announced in the app. Contact support@getmedcore.com."),
        ]))
        built.append(build_legal(lang, "terms", "用户协议", "Terms of Service", [
          ("一、许可范围" if lang=="zh" else "1. Licence",
           "授予你个人的、非独占的、不可转让的使用许可，仅限个人学习。安装包可在你拥有的设备上安装使用。" if lang=="zh" else "A personal, non-exclusive, non-transferable licence for personal study, installable on devices you own."),
          ("二、使用限制" if lang=="zh" else "2. Restrictions",
           "不得对软件进行反向工程、反编译或拆解；不得移除版权标识；不得批量抓取或导出内置题库与教材用于分发；不得将软件或其内容用于商业用途；不得通过技术手段绕过账号或同步机制。" if lang=="zh" else "No reverse engineering, decompilation or disassembly; no removal of copyright notices; no bulk extraction of the bundled bank or textbooks for redistribution; no commercial use; no bypassing account or sync mechanisms."),
          ("三、内容与版权" if lang=="zh" else "3. Content rights",
           "内置教材原文、公共题库与教材依据数据，版权归各自权利人所有，仅限个人学习使用。你自行录入的私人题目归你所有。通过社区投稿提交的内容，视为授权本项目在公共题库中审核、编辑与使用。" if lang=="zh" else "Bundled textbook text, the public bank and reference data remain with their rights holders, for personal study only. Private questions you enter are yours. Content submitted via community submissions may be reviewed, edited and used in the public bank."),
          ("四、账号" if lang=="zh" else "4. Accounts",
           "账号仅用于跨设备同步与数据恢复。你应妥善保管登录凭据，因凭据泄露导致的损失由你自行承担。你可以随时删除账号，删除后服务器端记录一并清除且不可恢复。" if lang=="zh" else "Accounts are for cross-device sync and restore only. You are responsible for your credentials. You may delete your account at any time; server records are removed permanently."),
          ("五、免责声明" if lang=="zh" else "5. Disclaimer",
           "本产品为学习辅助工具，不构成医学建议、诊断或治疗方案。题库内容与解析仅供学习参考，不能替代教材、临床指南或专业医师判断。AI 生成内容由第三方模型产生，可能不准确，必须经人工核对后方可作为学习依据。软件按「现状」提供，我们会尽力保证稳定性，但不承诺完全无错误或不中断。" if lang=="zh" else "This is a study aid, not medical advice, diagnosis or treatment. Bank content and explanations are for reference only and do not replace textbooks, guidelines or professional judgement. AI output comes from third-party models, may be inaccurate, and must be verified. The software is provided as is; we aim for stability but do not promise it is error-free or uninterrupted."),
          ("六、协议变更与联系" if lang=="zh" else "6. Changes and contact",
           "本协议更新时会在本页标注新的更新日期，继续使用即视为接受更新后的条款。协议问题请联系 support@getmedcore.com。" if lang=="zh" else "Updates are dated on this page; continued use means acceptance. Contact support@getmedcore.com."),
        ]))
        built.append(build_legal(lang, "license", "版权与许可", "Copyright and Licences", [
          ("教材与题库版权" if lang=="zh" else "Textbook and bank copyright",
           "应用内置的《人体解剖学》与《中医基础理论》教材原文、公共题库与教材依据数据，版权归各自权利人所有。这些内容仅授权你在本产品内用于个人学习，不得复制、导出分发或用于任何商业用途。" if lang=="zh" else "The bundled textbook text, public question bank and reference data remain the property of their rights holders. They are licensed for personal study inside this product only, and may not be copied, redistributed or used commercially."),
          ("你创建的内容" if lang=="zh" else "Content you create",
           "你自行录入的私人题目、私人知识点、笔记与收藏归你所有。你可以随时通过导入导出功能取回这些数据的 JSON 副本。" if lang=="zh" else "Private questions, private knowledge points, notes and favourites you create are yours. You can export them as JSON at any time."),
          ("社区投稿" if lang=="zh" else "Community submissions",
           "你通过社区投稿提交的题目，视为授权本项目在公共题库中审核、编辑与使用。投稿内容必须是你的原创，或你拥有相应授权。" if lang=="zh" else "Questions submitted through community submission may be reviewed, edited and used in the public bank. Submissions must be your own work or properly licensed."),
          ("开源组件" if lang=="zh" else "Open source components",
           "客户端使用 Avalonia、SkiaSharp、Microsoft.Data.Sqlite 等开源组件，各组件遵循其各自的许可证。完整许可证清单随安装包一同发布，也可通过邮件索取。" if lang=="zh" else "The client uses open source components including Avalonia, SkiaSharp and Microsoft.Data.Sqlite, each under its own licence. The full licence list ships with the installer and is available on request."),
          ("商标" if lang=="zh" else "Trademarks",
           "MedCore 名称与标识为本项目所有。文中出现的其他产品名称与商标归各自所有者所有，仅用于说明用途。" if lang=="zh" else "The MedCore name and mark belong to this project. Other product names and trademarks belong to their owners and are used for identification only."),
        ]))
        built.append(build_legal(lang, "security", "安全与验证", "Security", [
          ("签名与公证状态" if lang=="zh" else "Signing and notarization",
           "macOS 安装包已通过 Apple 公证。Windows 安装包目前未做代码签名，首次运行时系统可能提示未知发布者。我们不会要求你关闭系统安全机制，只提供「更多信息 → 仍要运行」这一常规路径。" if lang=="zh" else "macOS builds are notarized. Windows builds are not code-signed yet, so the system may warn on first run. We never ask you to disable system security; only the standard More info → Run anyway path."),
          ("安装包完整性验证" if lang=="zh" else "Integrity verification",
           "每个下载条目都给出 SHA-256。macOS 可用 shasum -a 256 文件名，Windows 可用 Get-FileHash 文件名 -Algorithm SHA256，与页面数值逐字符比对。不一致说明下载被截断或被篡改，请重新下载。" if lang=="zh" else "Every download lists a SHA-256. Compare with shasum -a 256 on macOS or Get-FileHash on Windows. A mismatch means a truncated or tampered download; download again."),
          ("数据存放位置" if lang=="zh" else "Data location",
           "所有本机数据保存在用户目录下的 MedCore 文件夹，卸载不会自动删除。备份时复制该文件夹即可。" if lang=="zh" else "All local data lives in a MedCore folder in your user directory and survives uninstall. Copy that folder to back up."),
          ("传输安全" if lang=="zh" else "Transport",
           "账号与同步请求全部通过 HTTPS 传输。客户端不包含任何明文凭据。AI Key 仅保存在本机，不参与同步。" if lang=="zh" else "Account and sync traffic uses HTTPS only. The client embeds no plaintext credentials. AI keys stay on the device and are not synced."),
          ("安全问题报告" if lang=="zh" else "Reporting a vulnerability",
           "如果你发现安全漏洞，请发送邮件至 security@getmedcore.com，说明复现步骤与影响范围。请不要公开披露，也不要附带真实用户数据。我们会在确认后回复处理计划。" if lang=="zh" else "If you find a vulnerability, email security@getmedcore.com with reproduction steps and impact. Please do not disclose publicly, and do not include real user data. We will reply with a plan once confirmed."),
          ("第三方服务" if lang=="zh" else "Third parties",
           "本项目仅使用两个第三方服务：邮件发送（用于登录验证码）与模型推理（用于 AI 功能，需你自备 Key）。除此之外不接入第三方统计、广告或追踪服务。" if lang=="zh" else "Only two third parties are used: email delivery for sign-in codes, and model inference for AI features with your own key. No third-party analytics, advertising or tracking."),
        ]))
    # 全部页面生成后扫描 dist 重建搜索索引
    import json as _json
    for lg in ("zh", "en"):
        base = DIST / ("en" if lg == "en" else "")
        items = []
        for f in sorted(base.rglob("*.html")):
            if "variants" in f.parts:
                continue
            if lg == "zh" and "en" in f.relative_to(DIST).parts:
                continue
            txt = f.read_text(encoding="utf-8")
            m = re.search(r"<title>(.*?) — MedCore</title>", txt, re.S)
            title = html.unescape(m.group(1)).strip() if m else f.stem
            bodym = re.search(r'<main id="main">(.*?)</main>', txt, re.S)
            body = bodym.group(1) if bodym else txt
            body = re.sub(r"<script.*?</script>", " ", body, flags=re.S)
            body = re.sub(r"<[^>]+>", " ", body)
            body = re.sub(r"\s+", " ", html.unescape(body)).strip()
            rel = "/" + str(f.relative_to(base))
            if rel.endswith("/index.html"):
                rel = rel[: -len("index.html")]
            items.append({"p": rel, "t": title, "b": body[:400]})
            if "/docs/" in rel:
                for sm2 in re.finditer(r'<h2 id="(s\d+)"[^>]*>(.*?)</h2>(.*?)(?=<h2 |<div class="docs-nav"|</article>)', txt, re.S):
                    sid, htitle, hbody = sm2.group(1), sm2.group(2), sm2.group(3)
                    ttext = re.sub(r"<[^>]+>", " ", htitle).strip()
                    btext = re.sub(r"<[^>]+>", " ", hbody)
                    btext = re.sub(r"\s+", " ", html.unescape(btext)).strip()
                    if ttext:
                        items.append({"p": rel + "#" + sid, "t": ttext, "b": btext[:260], "s": 1})
            # 文档页额外拆出小节，供全文搜索跳锚点
            if "/docs/" in rel:
                for sm2 in re.finditer(r'<h2 id="(s\d+)"[^>]*>(.*?)</h2>(.*?)(?=<h2 |<div class="docs-nav"|</article>)', txt, re.S):
                    sid, htitle, hbody = sm2.group(1), sm2.group(2), sm2.group(3)
                    ttext = re.sub(r"<[^>]+>", " ", htitle).strip()
                    btext = re.sub(r"<[^>]+>", " ", hbody)
                    btext = re.sub(r"\s+", " ", html.unescape(btext)).strip()
                    if ttext:
                        items.append({"p": rel + "#" + sid, "t": ttext,
                                      "b": btext[:260], "s": 1})
        (base / "search-index.json").write_text(
            _json.dumps(items, ensure_ascii=False), encoding="utf-8")
        print(f"  索引 {lg}: {len(items)} 条")

    # sitemap.xml 与 robots.txt
    urls = sorted({"/" + str(f.relative_to(DIST)).replace("\\", "/").replace("/index.html", "/")
                   for f in DIST.rglob("*.html") if "variants" not in f.parts})
    sm = ['<?xml version="1.0" encoding="UTF-8"?>',
          '<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">']
    for u in urls:
        sm.append(f"  <url><loc>https://getmedcore.com{u}</loc></url>")
    sm.append("</urlset>")
    (DIST / "sitemap.xml").write_text("\n".join(sm), encoding="utf-8")
    (DIST / "robots.txt").write_text(
        "User-agent: *\nAllow: /\nSitemap: https://getmedcore.com/sitemap.xml\n",
        encoding="utf-8")
    print(f"  sitemap: {len(urls)} 条")
    print(f"生成 {len(built)} 个页面")

