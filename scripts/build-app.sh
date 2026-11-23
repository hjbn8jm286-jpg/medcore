#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
BUILD_PATH="${MEDCORE_BUILD_PATH:-/private/tmp/medcore-verified}"
APP_VERSION="${MEDCORE_APP_VERSION:-0.2.90}"
APP_BUILD="${MEDCORE_APP_BUILD:-107}"
REQUIRE_REVIEWED="${MEDCORE_REQUIRE_REVIEWED_LOCALIZATIONS:-0}"
APP_PATH="${MEDCORE_APP_PATH:-/private/tmp/MedCoreNative/MedCore.app}"
printf '%s\n' "$APP_VERSION" | grep -Eq '^[0-9]+[.][0-9]+[.][0-9]+$'
case "$APP_BUILD" in ''|*[!0-9]*) echo 'MEDCORE_APP_BUILD must be numeric' >&2; exit 1 ;; esac
case "$REQUIRE_REVIEWED" in 0|1) ;; *) echo 'Invalid MEDCORE_REQUIRE_REVIEWED_LOCALIZATIONS' >&2; exit 1 ;; esac
check_reviewed() {
    src="Resources/$1"
    expected="$2"
    if [ ! -f "$src" ]; then
        if [ "$REQUIRE_REVIEWED" = 1 ] || [ -n "$expected" ] || [ -e "$APP_PATH/Contents/Resources/$1" ]; then
            printf 'Missing %s; use a clean stage or provide the reviewed resource.\n' "$src" >&2
            exit 1
        fi
        return
    fi
    if [ -n "$expected" ]; then
        actual=$(shasum -a 256 "$src" | awk '{ print $1 }')
        if [ "$actual" != "$expected" ]; then
            printf 'SHA-256 mismatch for %s\n' "$src" >&2
            exit 1
        fi
    fi
}
check_reviewed ReviewedQuizLocalizations.json "${MEDCORE_REVIEWED_QUIZ_SHA256:-430811808cd441d4794d7843e5d7a13f086ab2c73542df380aa7ed5461975397}"
check_reviewed ReviewedTextbookTranslations.json "${MEDCORE_REVIEWED_TEXTBOOK_SHA256:-dca2601273618f1b3b8c6a6d4d097724eddae7eafa346a1c4c4e6f254e5b57f5}"
# Optional approved local artwork; reject changed or stale staged copies.
if [ -d Resources/PublicKnowledgeImages ]; then
    python3 scripts/check-public-images.py Resources/PublicKnowledgeImages
elif [ -e "$APP_PATH/Contents/Resources/PublicKnowledgeImages" ]; then
    printf 'Missing source public images; use a clean stage.\n' >&2
    exit 1
fi
if [ -n "${MEDCORE_PREBUILT_BIN:-}" ]; then
    # 使用预编译的通用二进制（arm64 + x86_64），跳过单架构编译
    BIN_PATH="$(cd "$(dirname "$MEDCORE_PREBUILT_BIN")" && pwd)"
    test -f "$MEDCORE_PREBUILT_BIN"
else
    if [ "${MEDCORE_CONFIGURATION:-debug}" = release ] && [ "${MEDCORE_BATCH_OPTIMIZATION:-0}" = 1 ]; then
        swift build -c release --jobs 4 --scratch-path "$BUILD_PATH" --product MedCore -Xswiftc -no-whole-module-optimization
    else
        swift build -c "${MEDCORE_CONFIGURATION:-debug}" --jobs 2 --scratch-path "$BUILD_PATH" --product MedCore
    fi
    BIN_PATH="$(swift build -c "${MEDCORE_CONFIGURATION:-debug}" --jobs 2 --scratch-path "$BUILD_PATH" --show-bin-path)"
fi
mkdir -p "$APP_PATH/Contents/MacOS" "$APP_PATH/Contents/Resources"
cp "$BIN_PATH/MedCore" "$APP_PATH/Contents/MacOS/MedCore"
ditto "$BIN_PATH/MedCore_MedCoreCore.bundle" "$APP_PATH/Contents/Resources/MedCore_MedCoreCore.bundle"
cp Resources/GoogleSignInMark.png "$APP_PATH/Contents/Resources/"
cp Resources/MedCore.icns "$APP_PATH/Contents/Resources/MedCore.icns"
cp -R Resources/IconThemes "$APP_PATH/Contents/Resources/"
cat > "$APP_PATH/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleDevelopmentRegion</key><string>zh-Hans</string>
<key>CFBundleExecutable</key><string>MedCore</string>
<key>CFBundleIdentifier</key><string>app.medcore.mac</string>
<key>CFBundleName</key><string>MedCore</string>
<key>CFBundleIconFile</key><string>MedCore.icns</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.2.90</string>
<key>CFBundleVersion</key><string>107</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSHighResolutionCapable</key><true/>
<key>CFBundleURLTypes</key><array><dict><key>CFBundleURLName</key><string>app.medcore.mac.navigation</string><key>CFBundleURLSchemes</key><array><string>medcore</string></array></dict></array>
<key>CFBundleDocumentTypes</key><array><dict><key>CFBundleTypeName</key><string>题库与试卷</string><key>CFBundleTypeRole</key><string>Viewer</string><key>LSHandlerRank</key><string>Alternate</string><key>LSItemContentTypes</key><array><string>com.microsoft.word.doc</string><string>org.openxmlformats.wordprocessingml.document</string><string>public.rtf</string><string>com.adobe.pdf</string><string>public.plain-text</string><string>public.comma-separated-values-text</string><string>public.tab-separated-values-text</string><string>public.json</string><string>org.medcore.jsonl</string><string>org.apache.parquet</string><string>org.medcore.protobuf</string><string>net.daringfireball.markdown</string><string>org.moodle.gift</string><string>org.tug.tex</string></array><key>CFBundleTypeExtensions</key><array><string>doc</string><string>docx</string><string>rtf</string><string>pdf</string><string>txt</string><string>csv</string><string>tsv</string><string>json</string><string>jsonl</string><string>parquet</string><string>pb</string><string>md</string><string>gift</string><string>tex</string></array></dict></array>
<key>UTImportedTypeDeclarations</key><array><dict><key>UTTypeIdentifier</key><string>org.medcore.jsonl</string><key>UTTypeConformsTo</key><array><string>public.text</string></array><key>UTTypeTagSpecification</key><dict><key>public.filename-extension</key><array><string>jsonl</string></array></dict></dict><dict><key>UTTypeIdentifier</key><string>org.apache.parquet</string><key>UTTypeConformsTo</key><array><string>public.data</string></array><key>UTTypeTagSpecification</key><dict><key>public.filename-extension</key><array><string>parquet</string></array></dict></dict><dict><key>UTTypeIdentifier</key><string>org.medcore.protobuf</string><key>UTTypeConformsTo</key><array><string>public.data</string></array><key>UTTypeTagSpecification</key><dict><key>public.filename-extension</key><array><string>pb</string></array></dict></dict><dict><key>UTTypeIdentifier</key><string>net.daringfireball.markdown</string><key>UTTypeConformsTo</key><array><string>public.text</string></array><key>UTTypeTagSpecification</key><dict><key>public.filename-extension</key><array><string>md</string></array></dict></dict><dict><key>UTTypeIdentifier</key><string>org.moodle.gift</string><key>UTTypeConformsTo</key><array><string>public.text</string></array><key>UTTypeTagSpecification</key><dict><key>public.filename-extension</key><array><string>gift</string></array></dict></dict><dict><key>UTTypeIdentifier</key><string>org.tug.tex</string><key>UTTypeConformsTo</key><array><string>public.text</string></array><key>UTTypeTagSpecification</key><dict><key>public.filename-extension</key><array><string>tex</string></array></dict></dict></array>
<key>NSLocalNetworkUsageDescription</key><string>接收同一 Wi-Fi 或热点内手机、平板拍摄的题目或知识点照片。</string>
<key>NSCameraUsageDescription</key><string>拍摄课本习题或试卷，在本机识别后导入私人题库。</string>
<key>NSCameraUseContinuityCameraDeviceType</key><true/>
<key>NSMicrophoneUsageDescription</key><string>通过麦克风输入要搜索的医学术语。</string>
<key>NSSpeechRecognitionUsageDescription</key><string>在本机将中文语音转换为搜索文字。</string>
<key>NSServices</key><array><dict>
<key>NSMenuItem</key><dict><key>default</key><string>存入 MedCore 私人知识点</string></dict>
<key>NSMessage</key><string>importStudyNote</string>
<key>NSPortName</key><string>MedCore</string>
<key>NSSendTypes</key><array><string>public.utf8-plain-text</string><string>NSStringPboardType</string></array>
</dict></array>
<key>NSPrincipalClass</key><string>NSApplication</string>
</dict></plist>
PLIST
# Public Desktop client ID only. Missing configuration leaves Google sign-in disabled.
if [ -n "${MEDCORE_GOOGLE_DESKTOP_CLIENT_ID:-}" ]; then
    printf '%s\n' "$MEDCORE_GOOGLE_DESKTOP_CLIENT_ID" | grep -Eq '^[0-9]+-[A-Za-z0-9_-]+[.]apps[.]googleusercontent[.]com$'
    plutil -insert MedCoreGoogleClientID -string "$MEDCORE_GOOGLE_DESKTOP_CLIENT_ID" "$APP_PATH/Contents/Info.plist"
fi
plutil -replace CFBundleShortVersionString -string "$APP_VERSION" "$APP_PATH/Contents/Info.plist"
plutil -replace CFBundleVersion -string "$APP_BUILD" "$APP_PATH/Contents/Info.plist"
if [ "${MEDCORE_QA_PROFILE:-0}" = 1 ]; then
    plutil -replace CFBundleIdentifier -string "${MEDCORE_BUNDLE_IDENTIFIER:-app.medcore.mac.qa}" "$APP_PATH/Contents/Info.plist"
    plutil -replace CFBundleName -string "${MEDCORE_BUNDLE_NAME:-MedCore QA}" "$APP_PATH/Contents/Info.plist"
    plutil -replace CFBundleURLTypes.0.CFBundleURLName -string "app.medcore.mac.qa.navigation" "$APP_PATH/Contents/Info.plist"
    plutil -replace CFBundleURLTypes.0.CFBundleURLSchemes.0 -string "medcore-qa" "$APP_PATH/Contents/Info.plist"
    plutil -replace MedCoreQAProfile -bool true "$APP_PATH/Contents/Info.plist" 2>/dev/null || plutil -insert MedCoreQAProfile -bool true "$APP_PATH/Contents/Info.plist"
fi
if [ -n "${MEDCORE_BUNDLE_IDENTIFIER:-}" ] && [ "${MEDCORE_QA_PROFILE:-0}" != 1 ]; then
    plutil -replace CFBundleIdentifier -string "$MEDCORE_BUNDLE_IDENTIFIER" "$APP_PATH/Contents/Info.plist"
fi
for reviewed in ReviewedQuizLocalizations.json ReviewedTextbookTranslations.json; do
    if [ -f "Resources/$reviewed" ]; then
        cp "Resources/$reviewed" "$APP_PATH/Contents/Resources/$reviewed"
        cmp -s "Resources/$reviewed" "$APP_PATH/Contents/Resources/$reviewed"
    fi
done
check_reviewed ReviewedQuizLocalizations.json "${MEDCORE_REVIEWED_QUIZ_SHA256:-430811808cd441d4794d7843e5d7a13f086ab2c73542df380aa7ed5461975397}"
check_reviewed ReviewedTextbookTranslations.json "${MEDCORE_REVIEWED_TEXTBOOK_SHA256:-dca2601273618f1b3b8c6a6d4d097724eddae7eafa346a1c4c4e6f254e5b57f5}"
if [ -d Resources/PublicKnowledgeImages ]; then
    mkdir -p "$APP_PATH/Contents/Resources/PublicKnowledgeImages"
    cp Resources/PublicKnowledgeImages/* "$APP_PATH/Contents/Resources/PublicKnowledgeImages/"
    python3 scripts/check-public-images.py "$APP_PATH/Contents/Resources/PublicKnowledgeImages"
fi
xattr -d com.apple.FinderInfo "$APP_PATH" 2>/dev/null || true
cp Resources/StudyEnglish.lzfse "$APP_PATH/Contents/Resources/"
cp Resources/EditionContents.json Resources/CatalogEnglish.json Resources/MedicalTerms.json Resources/QuestionTranslations.json "$APP_PATH/Contents/Resources/"
# Check actual lookups: plist lint alone accepts trailing text after an XML dictionary.
HANT_TABLE=Resources/Locales/zh-Hant.lproj/Localizable.strings
test "$(plutil -extract '通过 Apple 登录' raw -o - "$HANT_TABLE")" = "使用 Apple 登入"
test "$(plutil -extract '已载入 %lld 题' raw -o - "$HANT_TABLE")" = "已載入 %lld 題"
cp -R Resources/Locales/*.lproj "$APP_PATH/Contents/Resources/"
if [ "${MEDCORE_QA_PROFILE:-0}" = 1 ]; then
    echo "Skipping container-migration.plist for QA so the production sandbox is not imported."
else
    cp Resources/container-migration.plist "$APP_PATH/Contents/Resources/"
fi
if [ "${MEDCORE_REQUIRE_APPLE_SIGNIN:-0}" = 1 ] && [ -z "${MEDCORE_APPLE_PROFILE:-}" ]; then
    echo 'Sign in with Apple requires a Mac provisioning profile for app.medcore.mac' >&2
    exit 1
fi
if [ -n "${MEDCORE_APPLE_PROFILE:-}" ]; then
    : "${MEDCORE_SIGNING_IDENTITY:?Apple signing identity required}"
    ENTITLEMENTS="$BUILD_PATH/MedCoreApple.entitlements"
    cp Resources/MedCore.entitlements "$ENTITLEMENTS"
    security cms -D -i "$MEDCORE_APPLE_PROFILE" -o "$BUILD_PATH/MedCoreProfile.plist"
    APP_ID=$(/usr/libexec/PlistBuddy -c 'Print Entitlements:com.apple.application-identifier' "$BUILD_PATH/MedCoreProfile.plist")
    TEAM_ID=$(/usr/libexec/PlistBuddy -c 'Print TeamIdentifier:0' "$BUILD_PATH/MedCoreProfile.plist")
    test "$APP_ID" = "$TEAM_ID.app.medcore.mac"
    /usr/libexec/PlistBuddy -c "Add com.apple.application-identifier string $APP_ID" -c "Add com.apple.developer.team-identifier string $TEAM_ID" "$ENTITLEMENTS"
    if [ "$(/usr/libexec/PlistBuddy -c 'Print Entitlements:com.apple.developer.applesignin:0' "$BUILD_PATH/MedCoreProfile.plist" 2>/dev/null || true)" = Default ]; then
        /usr/libexec/PlistBuddy -c 'Add com.apple.developer.applesignin array' -c 'Add com.apple.developer.applesignin:0 string Default' "$ENTITLEMENTS"
    fi
    if [ "${MEDCORE_REQUIRE_APPLE_SIGNIN:-0}" = 1 ]; then
        /usr/libexec/PlistBuddy -c 'Print com.apple.developer.applesignin:0' "$ENTITLEMENTS" | grep -qx Default || {
            echo 'Profile does not authorize Sign in with Apple' >&2
            exit 1
        }
    fi
    PUSH_ENV=$(/usr/libexec/PlistBuddy -c 'Print Entitlements:com.apple.developer.aps-environment' "$BUILD_PATH/MedCoreProfile.plist" 2>/dev/null || true)
    case "$PUSH_ENV" in
        development|production) /usr/libexec/PlistBuddy -c "Add com.apple.developer.aps-environment string $PUSH_ENV" "$ENTITLEMENTS" ;;
        "") ;;
        *) echo 'Unknown APS environment in provisioning profile' >&2; exit 1 ;;
    esac
    cp "$MEDCORE_APPLE_PROFILE" "$APP_PATH/Contents/embedded.provisionprofile"

else
    rm -f "$APP_PATH/Contents/embedded.provisionprofile"
    ENTITLEMENTS=Resources/MedCore.entitlements
fi
if [ "${MEDCORE_REQUIRE_PUBLIC_KNOWLEDGE_ORDINALS:-0}" = 1 ]; then
    ordinal_file=PublicKnowledgeSourceOrdinals.json
    ordinal_pin=4242f95b65c0cd1e1a251615e980acdef4d4115b4215e597bbe78727b13e12b1
    test "$(shasum -a 256 "Resources/$ordinal_file" | awk '{print $1}')" = "$ordinal_pin"
    cp "Resources/$ordinal_file" "$APP_PATH/Contents/Resources/$ordinal_file"
    cmp -s "Resources/$ordinal_file" "$APP_PATH/Contents/Resources/$ordinal_file"
fi
if [ "${MEDCORE_REQUIRE_TCM_BANK_EVIDENCE:-0}" = 1 ]; then
    evidence_file=ReviewedTCMBankEvidence.json
    evidence_pin=32df807a9c16370f1f25c687ec1bba877bd378b6b350ea08d053189924aad21b
    test "$(shasum -a 256 "Resources/$evidence_file" | awk '{print $1}')" = "$evidence_pin"
    cp "Resources/$evidence_file" "$APP_PATH/Contents/Resources/$evidence_file"
    cmp -s "Resources/$evidence_file" "$APP_PATH/Contents/Resources/$evidence_file"
fi
test "$(shasum -a 256 Resources/ReviewedAnatomyIntakeEvidence.json | awk '{print $1}')" = "c538cb6b318a9cea21dd4c926901ccf7f5c2e5bdcf1994202c3144b464cf9fb8"
cp Resources/ReviewedAnatomyIntakeEvidence.json "$APP_PATH/Contents/Resources/ReviewedAnatomyIntakeEvidence.json"
cmp -s Resources/ReviewedAnatomyIntakeEvidence.json "$APP_PATH/Contents/Resources/ReviewedAnatomyIntakeEvidence.json"
test "$(shasum -a 256 Resources/ReviewedPublicCorrections.json | awk '{print $1}')" = "ca6fd7eec33cbec36426578c8db7930c7557304129657602aafc5e73d1837234"
cp Resources/ReviewedPublicCorrections.json "$APP_PATH/Contents/Resources/ReviewedPublicCorrections.json"
cmp -s Resources/ReviewedPublicCorrections.json "$APP_PATH/Contents/Resources/ReviewedPublicCorrections.json"
if [ "${MEDCORE_WEB_RELEASE:-0}" = 1 ]; then
    xattr -dr com.apple.FinderInfo "$APP_PATH"
    xattr -dr com.apple.ResourceFork "$APP_PATH"
    plutil -replace MedCoreAppleWebLogin -bool YES "$APP_PATH/Contents/Info.plist"
    plutil -replace MedCoreAppleWebClient -string "${MEDCORE_APPLE_WEB_CLIENT:-app.medcore.web}" "$APP_PATH/Contents/Info.plist"
    codesign --force --options runtime --timestamp --entitlements "$ENTITLEMENTS" --sign "${MEDCORE_SIGNING_IDENTITY:?Developer ID Application identity required}" "$APP_PATH"
else
    identity="${MEDCORE_SIGNING_IDENTITY:-}"
    if [ -z "$identity" ]; then
        # Reuse the local development identity so Keychain can recognize subsequent builds.
        identity=$(security find-identity -v -p codesigning | awk '/"Apple Development:/ { found=$2; n++ } END { if (n == 1) print found }')
    fi
    # 公证要求加固运行时；ad-hoc 签名（"-"）无法打时间戳。
    if [ -z "$identity" ]; then
        codesign --force --options runtime --entitlements "$ENTITLEMENTS" --sign - "$APP_PATH"
    else
        codesign --force --options runtime --timestamp --entitlements "$ENTITLEMENTS" --sign "$identity" "$APP_PATH"
    fi
fi
plutil -lint "$APP_PATH/Contents/Info.plist"
codesign --verify --strict "$APP_PATH"
printf 'Built %s\n' "$APP_PATH"
