#!/bin/sh
# 部署前校验：下载页引用的每个安装包都必须真实存在且摘要一致。
#
# 安装包不进 git（由 scripts/release.sh 产出），因此从干净 clone 部署时
# 必须先上传产物；这个脚本让"缺文件"在部署前就失败，而不是上线后 404。
set -eu
cd "$(dirname "$0")/.."

DEPLOY="Server/deploy/public-mac"
missing=0
checked=0

for path in $(grep -oE '^path /downloads/.+' "$DEPLOY/downloads.caddy" | awk '{print $2}'); do
    name="$(basename "$path")"
    file="$DEPLOY/downloads/$name"
    checked=$((checked + 1))
    if [ ! -f "$file" ]; then
        echo "缺失: ${name}（页面引用了但文件不存在；见 docs/Release-Checklist.md 的产物上传步骤）"
        missing=$((missing + 1))
        continue
    fi
    actual="$(shasum -a 256 "$file" | awk '{print $1}')"
    expected="$(python3 - "$name" <<'PY'
import json, re, sys
name = sys.argv[1]
match = re.match(r"MedCore-([0-9.]+)-([0-9]+)", name)
if not match:
    print("")
else:
    version, build = match.group(1), int(match.group(2))
    for entry in json.load(open("Server/deploy/website/releases.json")):
        if entry.get("version") == version and int(entry.get("build", 0)) == build:
            print(entry.get("sha256", ""))
            break
    else:
        print("")
PY
)"
    if [ -n "$expected" ] && [ "$expected" != "$actual" ]; then
        echo "摘要不一致: ${name}（页面 $(echo "$expected" | cut -c1-12)… / 文件 $(echo "$actual" | cut -c1-12)…）"
        missing=$((missing + 1))
        continue
    fi
    echo "OK: ${name}（$(( $(du -sk "$file" | awk '{print $1}') / 1024 )) MB）"
done

echo "共检查 $checked 个安装包，问题 $missing 个"
[ "$missing" -eq 0 ] || exit 1
