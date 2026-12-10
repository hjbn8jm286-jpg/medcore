#!/bin/zsh
set -eu
cd "${0:A:h}"
swift build -c release
app="$PWD/dist/ClassroomLens.app"
mkdir -p "$app/Contents/MacOS"
cp .build/release/ClassroomLens "$app/Contents/MacOS/ClassroomLens"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>ClassroomLens</string>
<key>CFBundleIdentifier</key><string>local.classroomlens.app</string>
<key>CFBundleName</key><string>课堂扩屏</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSCameraUsageDescription</key><string>用于实时显示课堂摄像头画面。</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
codesign --force --sign - "$app"
printf '%s\n' "$app"
