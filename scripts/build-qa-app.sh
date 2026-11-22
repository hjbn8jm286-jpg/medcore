#!/bin/sh
# Native signed QA build in an isolated output path. Does not install over the everyday app.
set -eu
cd "$(dirname "$0")/.."
export MEDCORE_QA_PROFILE=1
export MEDCORE_APP_VERSION="${MEDCORE_APP_VERSION:-0.2.47}"
export MEDCORE_APP_BUILD="${MEDCORE_APP_BUILD:-64}"
export MEDCORE_APP_PATH="${MEDCORE_QA_APP_PATH:-/private/tmp/MedCoreQA/MedCore.app}"
export MEDCORE_BUILD_PATH="${MEDCORE_QA_BUILD_PATH:-/private/tmp/medcore-qa-verified}"
export MEDCORE_CONFIGURATION="${MEDCORE_CONFIGURATION:-release}"
sh scripts/build-app.sh
printf 'QA app: %s\n' "$MEDCORE_APP_PATH"
/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$MEDCORE_APP_PATH/Contents/Info.plist"
/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$MEDCORE_APP_PATH/Contents/Info.plist"
/usr/libexec/PlistBuddy -c 'Print CFBundleVersion' "$MEDCORE_APP_PATH/Contents/Info.plist"
codesign --verify --strict --verbose=2 "$MEDCORE_APP_PATH"
