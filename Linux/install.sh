#!/bin/sh
# MedCore Linux 离线版安装脚本
# 用法：sh install.sh
set -eu

APP_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/medcore"
DESKTOP_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/applications"
HERE=$(cd "$(dirname "$0")" && pwd)

mkdir -p "$APP_DIR" "$DESKTOP_DIR"
for f in MedCore.html app.js style.css icon.png; do
  cp "$HERE/$f" "$APP_DIR/$f"
done

cat > "$DESKTOP_DIR/medcore.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=MedCore
Comment=医学题库离线学习
Exec=xdg-open $APP_DIR/MedCore.html
Icon=$APP_DIR/icon.png
Terminal=false
Categories=Education;
EOF

chmod +x "$DESKTOP_DIR/medcore.desktop"
echo "MedCore 已安装到 $APP_DIR"
echo "启动器：$DESKTOP_DIR/medcore.desktop"
echo "现在打开：$APP_DIR/MedCore.html"
