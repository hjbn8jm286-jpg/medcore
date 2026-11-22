#!/bin/sh
# Finish an existing Developer ID submission made by Xcode.
set -eu
archive=${1:?Pass the submitted xcarchive}
output=${2:?Pass the output directory}
mkdir -p "$output"
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
until xcodebuild -exportNotarizedApp -archivePath "$archive" -exportPath "$stage/export" >"$stage/export.log" 2>&1; do
    if ! grep -Fq 'processing and not ready' "$stage/export.log"; then
        cat "$stage/export.log" >&2
        exit 1
    fi
    sleep 55
done
app="$stage/export/MedCore.app"
xcrun stapler validate "$app" || xcrun stapler staple "$app"
version=$(plutil -extract CFBundleShortVersionString raw -o - "$app/Contents/Info.plist")
build=$(plutil -extract CFBundleVersion raw -o - "$app/Contents/Info.plist")
name="MedCore-$version-$build-universal.zip"
ditto -c -k --keepParent --sequesterRsrc "$app" "$stage/$name"
ditto -x -k "$stage/$name" "$stage/verify"
app="$stage/verify/MedCore.app"
lipo -verify_arch arm64 x86_64 "$app/Contents/MacOS/MedCore"
codesign --verify --deep --strict --all-architectures "$app"
xcrun stapler validate "$app"
spctl --assess --type execute --verbose=2 "$app"
mv "$stage/$name" "$output/$name"
shasum -a 256 "$output/$name"
