#!/bin/sh
# 生成 Mac 下载页与下载白名单。
#
# 用法：sh scripts/build-download-site.sh <版本> <构建号> <zip 路径>
#   例：sh scripts/build-download-site.sh 1.0.0 200 /private/tmp/MedCoreRelease/MedCore-1.0.0-200.zip
#
# 产物：
#   Server/deploy/public-mac/index.html          下载页（由 website/index.template.html 渲染）
#   Server/deploy/public-mac/downloads.caddy     下载路径白名单（Caddy @installer 使用）
#   Server/deploy/public-mac/downloads/<zip>     安装包副本（部署时随目录一起上传）
#   Server/deploy/website/releases.json          版本历史（供页面生成与对外查询）
set -eu

VERSION="${1:-}"; BUILD="${2:-}"; ZIP="${3:-}"
[ -n "$VERSION" ] && [ -n "$BUILD" ] && [ -n "$ZIP" ] || {
    echo "用法: sh scripts/build-download-site.sh <版本> <构建号> <zip 路径>" >&2; exit 64; }
[ -f "$ZIP" ] || { echo "找不到安装包：$ZIP" >&2; exit 66; }
printf '%s' "$VERSION" | grep -Eq '^[0-9]+[.][0-9]+[.][0-9]+$' || { echo "版本必须形如 1.0.0" >&2; exit 64; }
case "$BUILD" in ''|*[!0-9]*) echo "构建号必须是数字" >&2; exit 64 ;; esac

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DEPLOY="$ROOT/Server/deploy"
DOWNLOADS="$DEPLOY/public-mac/downloads"
NAME="$(basename "$ZIP")"
mkdir -p "$DOWNLOADS"

# 架构标签：展开 zip 后用 lipo 读真实架构，避免页面写错平台支持。
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
ditto -x -k "$ZIP" "$STAGE"
EXE="$(find "$STAGE" -type f -name MedCore -perm -u+x | head -1)"
[ -n "$EXE" ] || { echo "zip 里找不到 MedCore 可执行文件" >&2; exit 65; }
ARCHS="$(lipo -archs "$EXE")"
case "$ARCHS" in
    *arm64*x86_64*|*x86_64*arm64*) ARCH="Apple 芯片和 Intel 处理器" ;;
    *arm64*) ARCH="Apple 芯片（arm64）" ;;
    *x86_64*) ARCH="Intel 处理器（x86_64）" ;;
    *) ARCH="$ARCHS" ;;
esac
echo "架构：$ARCHS → $ARCH"

cp -f "$ZIP" "$DOWNLOADS/$NAME"

python3 - "$VERSION" "$BUILD" "$NAME" "$ARCH" "$ROOT" <<'PY'
import hashlib, json, pathlib, re, sys

version, build, name, arch, root = sys.argv[1], int(sys.argv[2]), sys.argv[3], sys.argv[4], pathlib.Path(sys.argv[5])
deploy = root / "Server/deploy"
downloads = deploy / "public-mac/downloads"
artifact = downloads / name
digest = hashlib.sha256(artifact.read_bytes()).hexdigest()
size = artifact.stat().st_size

# 1. 版本历史：读现有列表，去重后把本版插到最前。
history_file = deploy / "website/releases.json"
entries = json.loads(history_file.read_text()) if history_file.exists() else []
entries = [e for e in entries if not (e.get("version") == version and int(e.get("build", 0)) == build)]
entries.insert(0, {
    "version": version,
    "build": build,
    "published": __import__("datetime").date.today().isoformat(),
    "architectures": arch,
    "format": "zip",
    "minimum_macos": "14.0",
    "sha256": digest,
    "bytes": size,
    "notes": "正式版 1.0：修复空闲 CPU 占用、检索与组卷大幅提速，新增相似题预检、iPad 分栏与 PDF 导出。",
})
history_file.write_text(json.dumps(entries, ensure_ascii=False, indent=2) + "\n")

# 2. 渲染下载页。
template = (deploy / "website/index.template.html").read_text()
items = []
for entry in entries[:12]:
    items.append(f'    <article><h3>Mac {entry["version"]} · 构建 {entry["build"]}</h3>'
                 f'<p>{entry.get("notes", "")}</p></article>')
html = (template
        .replace("$version", version)
        .replace("$build", str(build))
        .replace("$architectures", arch)
        .replace("$url", f"/downloads/{name}")
        .replace("$minimum_macos", "14.0")
        .replace("$sha256", digest)
        .replace("$history", "\n".join(items)))
# arm64 专用包要明确提示，避免 Intel 用户下载后用不了。
if "Intel" not in arch:
    note = ('  <p class="note">此版本仅支持 Apple 芯片。Intel 机型请继续使用 0.2.93（通用版）。</p>\n')
    html = html.replace('  <details><summary>核对安装包 SHA-256</summary>', note + '  <details><summary>核对安装包 SHA-256</summary>')
(deploy / "public-mac/index.html").write_text(html)

# 3. 下载白名单：保留历史条目，确保当前版本在列。
caddy = deploy / "public-mac/downloads.caddy"
lines = [line.strip() for line in caddy.read_text().splitlines() if line.strip()] if caddy.exists() else []
current = f"path /downloads/{name}"
if current not in lines:
    lines.insert(0, current)
caddy.write_text("\n".join(dict.fromkeys(lines)) + "\n")

print(f"页面: {deploy / 'public-mac/index.html'}")
print(f"白名单: {len(lines)} 条")
print(f"sha256: {digest}")
print(f"bytes: {size}")
PY

echo "完成：$DEPLOY/public-mac/（部署时把整个目录同步到服务器 /srv/medcore-public）"
