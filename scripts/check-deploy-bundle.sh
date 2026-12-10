#!/bin/sh
# 部署包自检：不联网、不需要 Docker，验证容器启动所需的一切。
#
#  1) 顶层模块能被完整 import（漏拷文件会在容器启动时 ImportError）
#  2) Dockerfile 的 COPY 覆盖所有非测试模块
#  3) production.env.resend + 占位密钥能通过 preflight
#
# 用法：sh scripts/check-deploy-bundle.sh
set -u
cd "$(dirname "$0")/.."
VENV="${MEDCORE_SERVER_VENV:-/private/tmp/medcore-server-venv2}"
[ -x "$VENV/bin/python" ] || { echo "缺少服务端 venv：$VENV" >&2; exit 1; }
fail=0

echo "=== 1) 模块导入 ==="
TMPDB=$(mktemp /tmp/medcore-import-XXXX.sqlite)
rm -f "$TMPDB"
if (cd Server && MEDCORE_AUTH_SECRET=$(openssl rand -hex 32) MEDCORE_AUTH_DB="$TMPDB" \
      "$VENV/bin/python" - <<'PY'
import importlib, sys
for name in ("account", "email_delivery", "verification", "mail_policy", "mail_admin"):
    importlib.import_module(name)
print("全部模块导入成功")
PY
   ); then
    echo "  ✅ account / email_delivery / verification / mail_policy / mail_admin"
else
    echo "  ❌ 导入失败（容器启动会同样失败）"; fail=1
fi

echo "=== 2) Dockerfile 覆盖检查 ==="
missing=""
for f in Server/*.py; do
    base=$(basename "$f")
    case "$base" in test_*) continue ;; esac
    if ! grep -q "COPY \*\.py\|COPY .*$base" Server/deploy/Dockerfile; then
        missing="$missing $base"
    fi
done
if [ -z "$missing" ]; then
    echo "  ✅ 所有非测试模块都会被拷入镜像"
else
    echo "  ❌ Dockerfile 未覆盖:$missing"; fail=1
fi
if grep -q "COPY \*\.py" Server/deploy/Dockerfile; then
    echo "  ✅ 使用通配 COPY，新增模块无需改 Dockerfile"
fi

echo "=== 3) preflight 校验 ==="
mkdir -p /tmp/pf-bundle && printf 'dm-password-123456' > /tmp/pf-bundle/aliyun && printf 're_abcdefghijklmn' > /tmp/pf-bundle/resend
if (cd Server/deploy && set -a && . ./production.env.resend && set +a && \
    MEDCORE_AUTH_SECRET=$(openssl rand -hex 32) ACME_EMAIL=ops@getmedcore.com \
    ALIYUN_DM_PASSWORD_FILE=/tmp/pf-bundle/aliyun RESEND_API_KEY_FILE=/tmp/pf-bundle/resend \
    "$VENV/bin/python" preflight.py >/tmp/preflight-bundle.log 2>&1); then
    echo "  ✅ $(tail -1 /tmp/preflight-bundle.log)"
else
    echo "  ❌ preflight 失败"; tail -5 /tmp/preflight-bundle.log; fail=1
fi

echo "=== 4) gunicorn 启动冒烟（模拟容器 CMD）==="
PORT=$(python3 -c 'import socket;s=socket.socket();s.bind(("127.0.0.1",0));print(s.getsockname()[1]);s.close()')
DB2=$(mktemp /tmp/medcore-smoke-XXXX.sqlite); rm -f "$DB2"
(cd Server && MEDCORE_AUTH_SECRET=$(openssl rand -hex 32) MEDCORE_AUTH_DB="$DB2" \
   ACME_EMAIL=ops@getmedcore.com MEDCORE_DOMAIN=api.getmedcore.com SMTP_FROM=verify@getmedcore.com \
   ALIYUN_DM_PASSWORD_FILE=/tmp/pf-bundle/aliyun RESEND_API_KEY_FILE=/tmp/pf-bundle/resend \
   "$VENV/bin/gunicorn" --bind 127.0.0.1:$PORT --workers 1 --threads 2 --timeout 20 \
   --error-logfile - account:app >/tmp/gunicorn-smoke.log 2>&1) &
GPID=$!
trap 'kill $GPID 2>/dev/null' EXIT INT TERM
ok_health=0
i=0
while [ $i -lt 30 ]; do
    if body=$(curl -fsS -m 2 "http://127.0.0.1:$PORT/healthz" 2>/dev/null); then ok_health=1; break; fi
    i=$((i+1)); sleep 0.5
done
if [ "$ok_health" = 1 ] && echo "$body" | grep -q '"status"'; then
    echo "  ✅ /healthz -> $body"
else
    echo "  ❌ /healthz 未就绪"; tail -5 /tmp/gunicorn-smoke.log; fail=1
fi
code=$(curl -sS -m 3 -o /dev/null -w '%{http_code}' -X POST "http://127.0.0.1:$PORT/v1/private-sync/pull" -H 'Content-Type: application/json' -d '{}' || echo 000)
if [ "$code" = "401" ]; then
    echo "  ✅ 未鉴权同步请求被拒（401）"
else
    echo "  ❌ 未鉴权请求返回 ${code}（预期 401）"; fail=1
fi
kill $GPID 2>/dev/null; wait $GPID 2>/dev/null

echo
[ "$fail" -eq 0 ] && echo "部署包自检通过。" || { echo "存在问题，先修复再部署。" >&2; exit 1; }
