#!/bin/sh
# Launch only the isolated QA bundle. Never opens the everyday installed app or its container.
set -eu
APP_PATH="${MEDCORE_QA_APP_PATH:-/private/tmp/MedCoreQA/MedCore.app}"
if [ ! -d "$APP_PATH" ]; then
    printf 'QA app not found: %s\nBuild it with scripts/build-qa-app.sh first.\n' "$APP_PATH" >&2
    exit 1
fi
ID=$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$APP_PATH/Contents/Info.plist")
if [ "$ID" != "app.medcore.mac.qa" ]; then
    printf 'Refusing to launch %s because CFBundleIdentifier is %s, not app.medcore.mac.qa\n' "$APP_PATH" "$ID" >&2
    exit 1
fi
# Do not inject tokens or defaults. A later GUI login in this isolated app is a real UI login.
MEDCORE_QA_PROFILE=1 open -n "$APP_PATH" --args --qa-profile
printf 'Launched isolated QA app at %s\n' "$APP_PATH"
