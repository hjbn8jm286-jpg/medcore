#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
: "${MEDCORE_SIGNING_IDENTITY:?Set the Developer ID Application certificate name}"
: "${MEDCORE_NOTARY_PROFILE:?Set the notarytool keychain profile name}"
case "$MEDCORE_SIGNING_IDENTITY" in
    "Developer ID Application: "*) ;;
    *) echo "Website downloads require a Developer ID Application identity." >&2; exit 1 ;;
esac
security find-identity -v -p codesigning | grep -F -- "\"$MEDCORE_SIGNING_IDENTITY\"" >/dev/null
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
export MEDCORE_APP_PATH="$stage/MedCore.app" MEDCORE_WEB_RELEASE=1 MEDCORE_CONFIGURATION=release
sh scripts/build-app.sh
lipo -verify_arch arm64 "$MEDCORE_APP_PATH/Contents/MacOS/MedCore"
zip="$stage/MedCore-macOS-arm64.zip"
ditto -c -k --keepParent "$MEDCORE_APP_PATH" "$zip"
xcrun notarytool submit "$zip" --keychain-profile "$MEDCORE_NOTARY_PROFILE" --wait --output-format plist > "$stage/result.plist"
test "$(plutil -extract status raw -o - "$stage/result.plist")" = Accepted
xcrun stapler staple "$MEDCORE_APP_PATH"
rm "$zip"
ditto -c -k --keepParent "$MEDCORE_APP_PATH" "$zip"
ditto -x -k "$zip" "$stage/verify"
app="$stage/verify/MedCore.app"
codesign --verify --deep --strict "$app"
xcrun stapler validate "$app"
spctl --assess --type execute --verbose=2 "$app"
cp "$zip" Web/dist/MedCore-macOS-arm64.zip
python3 - <<'PY'
from pathlib import Path
p = Path('Web/dist/index.html')
pending = '<span id="mac-release">Mac 版等待 Apple 签名与公证</span>'
link = '<a id="mac-release" class="download" href="MedCore-macOS-arm64.zip" download>↓ 下载 Mac 版</a>'
html = p.read_text()
assert pending in html or link in html, 'Missing download control'
p.write_text(html.replace(pending, link))
PY
# Publish the immutable archive before atomically advertising its build.
python3 - "$app" "$zip" <<'PY'
import json, os, plistlib, shutil, sys, tempfile
from pathlib import Path
info = plistlib.loads((Path(sys.argv[1]) / 'Contents/Info.plist').read_bytes())
build = int(info['CFBundleVersion'])
channel = Path('Server/deploy/mac-releases')
channel.mkdir(exist_ok=True)
manifest = channel / 'latest.json'
if manifest.exists() and json.loads(manifest.read_text())['build'] >= build:
    sys.exit('Release build must increase')
with tempfile.TemporaryDirectory(dir=channel) as staging:
    package = Path(staging) / f'MedCore-{build}-arm64.zip'
    shutil.copyfile(sys.argv[2], package)
    os.link(package, channel / package.name)
    listing = Path(staging) / manifest.name
    listing.write_text(json.dumps(dict(version=info['CFBundleShortVersionString'], build=build)))
    os.replace(listing, manifest)
PY
