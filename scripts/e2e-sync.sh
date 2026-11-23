#!/bin/sh
# 真客户端 ↔ 本地服务端的同步联测。
#
# 用法：sh scripts/e2e-sync.sh [端口]
# 需要：Server/requirements.txt 的 venv（见 docs/Sync-Verification.md）、已构建的 MedCoreChecks。
set -eu
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PORT="${1:-${PORT:-8791}}"
VENV="${MEDCORE_SERVER_VENV:-/private/tmp/medcore-server-venv2}"
CHECKS="${MEDCORE_CHECKS_BIN:-/private/tmp/medcore-upgrade/debug/MedCoreChecks}"
DB="/tmp/medcore-e2e-$PORT.sqlite"

[ -x "$VENV/bin/python" ] || { echo "缺少服务端 venv：${VENV}（用 /usr/bin/python3 建 venv 并安装 Server/requirements.txt）" >&2; exit 1; }
[ -x "$CHECKS" ] || { echo "缺少 MedCoreChecks 可执行文件：${CHECKS}（先 swift build）" >&2; exit 1; }
rm -f "$DB"
cd "$ROOT/Server"

# 仅联测环境：验证码回显、临时密钥与数据库。生产部署绝不设置 MEDCORE_TEST_LOGIN。
MEDCORE_AUTH_SECRET="$(openssl rand -hex 32)" \
MEDCORE_AUTH_DB="$DB" \
MEDCORE_TEST_LOGIN=1 \
  "$VENV/bin/python" -m flask --app account run --host 127.0.0.1 --port "$PORT" \
  > "/tmp/medcore-e2e-server-$PORT.log" 2>&1 &
SERVER_PID=$!
trap 'kill $SERVER_PID 2>/dev/null || true' EXIT INT TERM

attempt=0
while [ "$attempt" -lt 100 ]; do
  if curl -fsS -m 1 -o /dev/null 2>/dev/null -X POST "http://127.0.0.1:$PORT/v1/auth/email/code/request" \
       -H 'Content-Type: application/json' -d '{"email":"ready-probe@example.com"}'; then
    break
  fi
  attempt=$((attempt + 1)); sleep 0.1
done
[ "$attempt" -lt 100 ] || { echo "服务端未在 10 秒内就绪，见 /tmp/medcore-e2e-server-$PORT.log" >&2; exit 1; }

MEDCORE_E2E_SYNC_URL="http://127.0.0.1:$PORT" \
MEDCORE_SYNC_ALLOW_INSECURE_LOOPBACK=1 \
  "$CHECKS" --e2e-sync-only
