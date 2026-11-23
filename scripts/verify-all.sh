#!/bin/sh
# 一键验收：构建 → macOS 自检 → 服务端测试 → 端到端同步 → 站点产物。
# 用法：sh scripts/verify-all.sh [--fast|--full]
#   --fast（默认）跳过 iOS 模拟器测试，约 1 分钟
#   --full          含 iOS 构建 + UI 测试，约 3-5 分钟
set -u
cd "$(dirname "$0")/.."

MODE="${1:---fast}"
SCRATCH="${MEDCORE_SCRATCH:-/private/tmp/medcore-upgrade}"
CHECKS="$SCRATCH/debug/MedCoreChecks"
SERVER_VENV="${MEDCORE_SERVER_VENV:-/private/tmp/medcore-server-venv2}"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"

fail=0
step() { printf '\n=== %s ===\n' "$1"; }
ok()   { echo "  ✅ $1"; }
bad()  { echo "  ❌ $1"; fail=1; }

step "1/6 构建"
if swift build --scratch-path "$SCRATCH" -c debug >/tmp/verify-build.log 2>&1; then
    warnings=$(grep -c "was deprecated" /tmp/verify-build.log || true)
    ok "构建通过（弃用警告 ${warnings:-0} 条）"
else
    bad "构建失败，见 /tmp/verify-build.log"; tail -5 /tmp/verify-build.log
fi

step "2/6 macOS 自检套件"
if "$CHECKS" --offline-regression >/tmp/verify-macos.log 2>&1; then
    ok "PASS 组数 $(grep -c '^PASS' /tmp/verify-macos.log)"
else
    bad "自检失败"; tail -5 /tmp/verify-macos.log
fi

step "3/6 服务端测试"
if [ -x "$SERVER_VENV/bin/python" ]; then
    if (cd Server && "$SERVER_VENV/bin/python" -m unittest discover -p "test_*.py" >/tmp/verify-server.log 2>&1); then
        ok "$(tail -3 /tmp/verify-server.log | grep -oE 'Ran [0-9]+ tests' || echo '服务端测试') 通过"
    else
        bad "服务端测试失败"; tail -5 /tmp/verify-server.log
    fi
else
    echo "  ⚠️ 跳过：找不到服务端 venv（见 docs/Sync-Verification.md）"
fi

step "4/6 端到端同步"
if sh scripts/e2e-sync.sh 8799 >/tmp/verify-e2e.log 2>&1; then
    ok "$(tail -1 /tmp/verify-e2e.log)"
else
    bad "端到端同步失败"; tail -5 /tmp/verify-e2e.log
fi

step "5/6 站点产物"
if sh scripts/check-site-artifacts.sh >/tmp/verify-site.log 2>&1; then
    ok "$(tail -1 /tmp/verify-site.log)"
else
    bad "站点产物校验失败"; tail -5 /tmp/verify-site.log
fi

if [ "$MODE" = "--full" ]; then
    step "6/6 iOS 构建 + UI 测试"
    if xcodebuild test -project Mobile/MedCore.xcodeproj -scheme MedCoreMobile \
         -destination 'platform=iOS Simulator,name=iPhone 18 Pro' \
         -derivedDataPath /private/tmp/medcore-ios-verify \
         -only-testing:MedCoreUITests/LibraryUITests/testSignedOutLoginMethods \
         CODE_SIGNING_ALLOWED=NO >/tmp/verify-ios.log 2>&1; then
        ok "iOS UI 测试通过"
    else
        bad "iOS 测试失败"; tail -8 /tmp/verify-ios.log
    fi
else
    step "6/6 iOS 测试已跳过（--fast）"
fi

printf '\n'
if [ "$fail" -eq 0 ]; then
    echo "全部通过。"
else
    echo "存在失败项，详见 /tmp/verify-*.log" >&2
    exit 1
fi
