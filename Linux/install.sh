#!/bin/sh
set -eu
cd "$(dirname "$0")"
[ "$(uname -s)" = Linux ] || exit 1
case "$(uname -m)" in aarch64|arm64) arch=arm64;; x86_64) arch=amd64;; *) echo '此处理器暂不支持'; exit 1;; esac
base=${XDG_DATA_HOME:-"$HOME/.local/share"}
dest="$base/medcore"
mkdir -p "$HOME/.local/bin" "$dest"
install -m 755 medcore-review "$HOME/.local/bin/medcore-review"
install -m 755 "medcore-linux-$arch" "$dest/.medcore-next"
mv -f "$dest/.medcore-next" "$dest/medcore"
for asset in style.css app.js icon.png catalog.js classroom.js backup.js documents.js word-import.js native-backup.js ai.js exam.js study.js cloud.js index.html; do
    install -m 644 "$asset" "$dest/$asset.new"
    mv -f "$dest/$asset.new" "$dest/$asset"
done
cp -R vendor "$dest/"
if [ -d media ]; then cp -R media "$dest/"; fi
ln -sf "$dest/medcore" "$HOME/.local/bin/medcore"
if command -v python3 >/dev/null && command -v xdg-open >/dev/null; then python3 install.py; fi
echo "MedCore 已安装到 $dest"
