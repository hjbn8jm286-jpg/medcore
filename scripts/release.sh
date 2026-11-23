#!/bin/sh
# MedCore 发布流水线：构建 → 签名校验 → 打包 → 摘要 → 清单。
#
# 用法：
#   sh scripts/release.sh 1.0.0 200
#   MEDCORE_NOTARY_PROFILE=medcore sh scripts/release.sh 1.0.0 200   # 额外公证 + 装订
#
# 环境变量：
#   MEDCORE_SIGNING_IDENTITY  默认 "Developer ID Application: Zihao Dang (3P3Y8A46T6)"
#   MEDCORE_OUTPUT_DIR        默认 /private/tmp/MedCoreRelease
#   MEDCORE_NOTARY_PROFILE    notarytool keychain profile 名；缺失则跳过公证并提示
#   DEVELOPER_DIR             有完整 Xcode 时请指向 /Applications/Xcode.app/Contents/Developer
set -eu

VERSION="${1:-}"
BUILD="${2:-}"
[ -n "$VERSION" ] && [ -n "$BUILD" ] || { echo "用法: sh scripts/release.sh <版本> <构建号>，例如 1.0.0 200" >&2; exit 64; }
printf '%s' "$VERSION" | grep -Eq '^[0-9]+[.][0-9]+[.][0-9]+$' || { echo "版本必须形如 1.0.0" >&2; exit 64; }
case "$BUILD" in ''|*[!0-9]*) echo "构建号必须是数字" >&2; exit 64 ;; esac

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
IDENTITY="${MEDCORE_SIGNING_IDENTITY:-Developer ID Application: Zihao Dang (3P3Y8A46T6)}"
OUT="${MEDCORE_OUTPUT_DIR:-/private/tmp/MedCoreRelease}"
APP="$OUT/MedCore.app"
ZIP="$OUT/MedCore-$VERSION-$BUILD.zip"
MANIFEST="$OUT/MedCore-$VERSION-$BUILD.json"

rm -rf "$OUT/MedCore.app" "$ZIP" "$MANIFEST"
mkdir -p "$OUT"

echo "==> 构建 $VERSION ($BUILD) · $IDENTITY"
MEDCORE_APP_PATH="$APP" \
MEDCORE_APP_VERSION="$VERSION" \
MEDCORE_APP_BUILD="$BUILD" \
MEDCORE_SIGNING_IDENTITY="$IDENTITY" \
  sh "$ROOT/scripts/build-app.sh"

echo "==> 校验签名"
codesign --verify --strict --deep "$APP"
codesign -dv --verbose=2 "$APP" 2>&1 | grep -E "Authority=|TeamIdentifier|flags=" | sed 's/^/    /'
if ! codesign -d --verbose=4 "$APP" 2>&1 | grep -q "runtime"; then
    echo "    警告：未启用加固运行时，无法公证" >&2
fi

echo "==> 打包"
ditto -c -k --sequesterRsrc --keepParent "$APP" "$ZIP"

echo "==> 摘要"
SHA="$(shasum -a 256 "$ZIP" | awk '{print $1}')"
BYTES="$(stat -f%z "$ZIP")"
echo "    sha256=$SHA"
echo "    bytes=$BYTES"

echo "==> 生成清单"
cat > "$MANIFEST" <<JSON
{
  "product": "MedCore",
  "version": "$VERSION",
  "build": $BUILD,
  "minimumOS": "14.0",
  "sha256": "$SHA",
  "bytes": $BYTES,
  "builtAt": "$(date -u +%Y-%m-%dT%H:%M:%SZ)",
  "signingIdentity": "$IDENTITY",
  "notarized": false
}
JSON

if [ -n "${MEDCORE_NOTARY_PROFILE:-}" ]; then
    echo "==> 公证（${MEDCORE_NOTARY_PROFILE}）"
    xcrun notarytool submit "$ZIP" --keychain-profile "$MEDCORE_NOTARY_PROFILE" --wait
    xcrun stapler staple "$APP"
    xcrun stapler validate "$APP"
    spctl -a -vvv -t exec "$APP"
    # 装订后需要重新打包，摘要与清单随之更新。
    rm -f "$ZIP"
    ditto -c -k --sequesterRsrc --keepParent "$APP" "$ZIP"
    SHA="$(shasum -a 256 "$ZIP" | awk '{print $1}')"
    BYTES="$(stat -f%z "$ZIP")"
    python3 - "$MANIFEST" "$SHA" "$BYTES" <<'PY'
import json, sys
path, sha, size = sys.argv[1], sys.argv[2], int(sys.argv[3])
data = json.load(open(path))
data.update(sha256=sha, bytes=size, notarized=True)
json.dump(data, open(path, "w"), ensure_ascii=False, indent=2)
PY
    echo "    公证完成，已重新打包并更新清单"
else
    echo "==> 跳过公证（未设置 MEDCORE_NOTARY_PROFILE）"
    echo "    先执行一次：xcrun notarytool store-credentials medcore --apple-id <ID> --team-id 3P3Y8A46T6 --password <App 专用密码>"
fi

echo
echo "产物："
echo "  $APP"
echo "  $ZIP"
echo "  $MANIFEST"
