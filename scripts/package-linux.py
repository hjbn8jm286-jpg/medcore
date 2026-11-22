"""Build the offline Linux application from the same study UI as the website."""
import hashlib
import os
import subprocess
import argparse
import io
from linux_bank import export
import json
from pathlib import Path
import re
import tarfile
import shlex

root = Path(__file__).resolve().parents[1]
web = root / 'Web/dist'
linux = root / 'Linux'
args = argparse.ArgumentParser()
args.add_argument('--store', type=Path, default=Path.home() / 'Library/Containers/app.medcore.mac/Data/Library/Application Support/MedCore')
settings = args.parse_args()
questions, points = export(settings.store.resolve(), root)
page = (web / 'index.html').read_text()
page = re.sub(r'<(?:span|a) id="mac-release".*?</(?:span|a)>', '<span>Linux 离线版</span>', page)
page = page.replace('href="./" class="brand"', 'href="index.html" class="brand"')
page = re.sub(r'<footer>.*?</footer>', '<footer>学习记录保存在当前浏览器的用户资料中。</footer>', page)
catalog = """<details><summary>教材目录</summary>
<label>选择教材 <select id="books"></select></label><div id="chapters"></div></details>"""
originals = settings.store.resolve().parent / 'MedCoreTextbookOriginals'
readers, media = [], {}
for edition,title in [('9787524700302','人体解剖学'),('9787524703235','中医基础理论')]:
    for manifest in originals.glob(edition+'-*/manifest.json'):
        m = json.loads(manifest.read_text())
        candidates = list(originals.rglob(edition+'-clean-reading-final.txt'))
        if len(candidates) != 1:
            raise ValueError('教材原文缺失或重复')
        textfile = candidates[0]
        assets = [(textfile,m['textSHA256'])]
        figures = []
        for figure in m['figures']:
            f = (manifest.parent / figure['file']).resolve()
            if originals.resolve() not in f.parents:
                raise ValueError('插图路径无效')
            assets.append((f,figure['sha256']))
            figures.append(dict(figure,file='media/'+edition+'/'+f.name))
        for f,sha in assets:
            key = 'media/'+edition+'/'+f.name
            if key in media or hashlib.sha256(f.read_bytes()).hexdigest()!=sha:
                raise ValueError('教材资源重复或校验失败 '+key)
            media[key] = f
        readers.append(dict(title=title,text='media/'+edition+'/'+textfile.name,figures=figures))
extra = (linux / 'cloud.html').read_text() + catalog + '''
<details><summary>学习资料备份与恢复</summary><p>备份文件含当前身份的私人学习记录，请妥善保存。</p>
<button id="backup-save">下载学习备份</button><label>恢复 Linux 学习备份<input id="backup-open" type="file" accept=".json"></label><button id="new-recovery">打开独立的空白恢复窗口</button><button id="mac-save">导出 Mac SQLite 备份</button><label>导入 Mac SQLite 备份（空白访客资料）<input id="mac-open" type="file" accept=".sqlite,.db,.medcorebackup"></label><p id="backup-status" role="status"></p></details>
<details><summary>Word / PDF 文档</summary><label>选择文档<input id="doc-file" type="file" accept=".pdf,.docx,.doc"></label>
<label>校对题目文字<textarea id="doc-preview" rows="12"></textarea></label><button id="doc-import">确认导入私人题库</button>
<button id="doc-docx">导出当前题 Word</button><button id="doc-pdf">导出当前题 PDF</button><p id="doc-status" role="status"></p></details>
<details><summary>DeepSeek 学习讲解</summary><label>API Key（本次打开有效）<input type="password" id="ai-key" autocomplete="off"></label>
<label>模型<input id="ai-model" value="deepseek-flash"></label><button id="ai-prepare">填入当前题目</button>
<label>发送给 DeepSeek 的内容<textarea id="ai-text" maxlength="48000"></textarea></label><button id="ai-send">发送到 DeepSeek</button><button id="ai-clear">清除本次内容和密钥</button>
<p id="ai-status" role="status"></p><pre id="ai-result"></pre></details>
<details id="classroom"><summary>课堂扩屏</summary>
<button id="classroom-start">打开摄像头</button><button id="classroom-stop">关闭画面</button>
<label>打开课堂图片<input id="classroom-image" type="file" accept="image/*"></label>
<label>显示倍率（1 至 5 倍）<input id="classroom-zoom" type="range" min="1" max="5" step=".25" value="1"></label>
<button id="classroom-freeze">冻结 / 恢复</button><button id="classroom-save">保存原图 PNG</button><button id="classroom-copy">复制原图</button>
<div class="classroom-frame"><video id="classroom-video" muted playsinline hidden></video><canvas id="classroom-still" width="0" height="0" hidden></canvas></div>
<button id="classroom-ocr">识别画面文字</button><label>识别结果<textarea id="ocr-text"></textarea></label><button id="ocr-copy">复制文字</button><p id="classroom-status" role="status"></p></details>
<details id="reader"><summary>教材原文与插图</summary></details>
<details id="linux-resources"><summary>知识点</summary></details>
<details><summary>组卷与已存试卷</summary><label>卷名 <input id="paper-name"></label>
<label>从当前筛选抽取 <input id="paper-size" type="number" min="1" value="10"> 题</label>
<label>考试时长（分钟）<input id="paper-minutes" type="number" min="1" max="1440" value="30"></label>
<button id="generate">生成并保存</button><div id="paper-shelf"></div><div id="paper-preview"></div></details>'''
page = page.replace('<section>', '<section>' + extra)

def embedded(name, value):
    data = json.dumps(value, ensure_ascii=False).replace('<', r'\u003c')
    return f'<script type="application/json" id="{name}">{data}</script>'

page = page.replace('</body>', embedded('bundled-bank', questions) + embedded('knowledge-data', points)
                    + embedded('bundled-catalog', json.loads((root / 'Resources/EditionContents.json').read_text()))
                    + embedded('reader-index',readers)
                    + '<script defer src="catalog.js"></script><script defer src="cloud.js"></script><script defer src="exam.js"></script><script defer src="classroom.js"></script><script defer src="study.js"></script><script defer src="backup.js"></script><script defer src="ai.js"></script><script defer src="word-import.js"></script><script defer src="documents.js"></script><script defer src="native-backup.js"></script></body>')
target = root / 'build/MedCore-Linux.tar.gz'
target.parent.mkdir(exist_ok=True)
binaries = []
for arch in ('arm64','amd64'):
    binary = target.parent / ('medcore-linux-'+arch)
    subprocess.run([os.environ.get('GO','go'),'build','-trimpath','-ldflags=-s -w','-o',str(binary),str(linux/'desktop.go')],
                   check=True,env=dict(os.environ,GOOS='linux',GOARCH=arch,CGO_ENABLED='0'))
    binaries.append(binary)
with tarfile.open(target.with_suffix('.tmp'), 'w:gz', compresslevel=3) as archive:
    archive.add(linux / "vendor", "MedCore/vendor")
    for key, file in media.items():
        archive.add(file,'MedCore/'+key)
    for binary in binaries:
        archive.add(binary,'MedCore/'+binary.name)
    data = page.encode()
    entry = tarfile.TarInfo('MedCore/index.html')
    entry.size = len(data)
    archive.addfile(entry, io.BytesIO(data))
    # Generate a text-console entry point for minimal images with no Python or desktop.
    lines = ['#!/bin/sh', 'pause() { IFS= read -r reply && [ "$reply" != q ]; }']
    for number, question in enumerate(questions, 1):
        prompt = [f"{number}/{len(questions)}　{question['prompt']}"]
        prompt.extend(f'{chr(65 + i)}. {option}' for i, option in enumerate(question['options']))
        answer = question.get('answerText') or '、'.join(chr(65 + i) for i in question['answerIndices'])
        for content in ['\n'.join(prompt + ['回车查看答案，q 退出']),
                        '\n'.join(['参考答案 ' + answer, question['explanation'], '回车继续，q 退出'])]:
            lines.extend(["printf '%s\\n' " + shlex.quote(content), 'pause || exit 0'])
    console = ('\n'.join(lines) + '\n').encode()
    entry = tarfile.TarInfo('MedCore/medcore-review')
    entry.mode, entry.size = 0o755, len(console)
    archive.addfile(entry, io.BytesIO(console))
    for source in [web / 'style.css', web / 'app.js', web / 'icon.png',
                   linux / '使用说明.txt', linux / 'install.sh', linux / 'catalog.js', linux / 'install.py', linux / 'word-import.js', linux / 'documents.js', linux / 'native-backup.js', linux / 'ai.js', linux / 'backup.js', linux / 'classroom.js', linux / 'exam.js', linux / 'study.js', linux / 'cloud.js']:
        archive.add(source, 'MedCore/' + source.name)
target.with_suffix('.tmp').replace(target)
print(target)
