"""Build the offline Windows edition from the shared MedCore study interface."""
import json
from pathlib import Path
import shutil
import zipfile

root = Path(__file__).resolve().parents[1]
web = root / "Web/dist"
target = root / "build/MedCore-Windows"
target.mkdir(parents=True, exist_ok=True)
bank = json.loads((web / "bank.json").read_text())
assert bank and all(q["prompt"] for q in bank)
page = (web / "index.html").read_text().replace("</head>", '<script id="bundled-bank" type="application/json">' + json.dumps(bank, ensure_ascii=False).replace("<", r"\u003c") + "</script></head>")
page = page.replace("Mac 版等待 Apple 签名与公证", "Windows 离线版").replace('href="./"', 'href="MedCore.html"')
(target / "MedCore.html").write_text(page, encoding="utf-8")
for name in ("app.js", "style.css", "icon.png"):
    shutil.copyfile(web / name, target / name)
shutil.copyfile(root / "Windows/Install.cmd", target / "Install.cmd")
with zipfile.ZipFile(target.with_suffix(".zip"), "w", zipfile.ZIP_DEFLATED) as archive:
    for name in ("MedCore.html", "app.js", "style.css", "icon.png", "Install.cmd"):
        archive.write(target / name, "MedCore-Windows/" + name)
print(len(bank), "bundled questions")
