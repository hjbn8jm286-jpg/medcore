"""Build the offline Linux edition from the shared MedCore study interface.

结构与 Windows 版一致：单页 HTML + 静态资源 + 安装脚本。
Linux 版使用 install.sh 安装到 ~/.local/share/medcore 并生成 .desktop 启动器。
"""
import json
import shutil
import tarfile
from pathlib import Path

root = Path(__file__).resolve().parents[1]
web = root / "Web/dist"
target = root / "build/MedCore-Linux"
if target.exists():
    shutil.rmtree(target)
target.mkdir(parents=True, exist_ok=True)

# 优先使用从已安装公共题库包导出的完整题库；没有才退回 Web 演示题库
full = root / "Linux/bank-full.json"
bank = json.loads((full if full.exists() else web / "bank.json").read_text())
assert bank and all(q["prompt"] for q in bank)

page = (web / "index.html").read_text().replace(
    "</head>",
    '<script id="bundled-bank" type="application/json">'
    + json.dumps(bank, ensure_ascii=False).replace("<", r"\u003c")
    + "</script></head>",
)
page = page.replace("Mac 版等待 Apple 签名与公证", "Linux 离线版").replace('href="./"', 'href="MedCore.html"')
(target / "MedCore.html").write_text(page, encoding="utf-8")

for name in ("app.js", "style.css", "icon.png"):
    shutil.copyfile(web / name, target / name)

shutil.copyfile(root / "Linux/install.sh", target / "install.sh")
(target / "install.sh").chmod(0o755)

archive = root / "build/MedCore-Linux.tar.gz"
with tarfile.open(archive, "w:gz") as tar:
    for name in ("MedCore.html", "app.js", "style.css", "icon.png", "install.sh"):
        tar.add(target / name, arcname="MedCore-Linux/" + name)

print(f"{len(bank)} bundled questions")
print(f"built {archive} ({archive.stat().st_size} bytes)")
