#!/bin/sh
# 从构建机部署到已初始化的服务器。
#
# 前置：服务器已装 Docker、已放行 22/80/443、已加入部署公钥、
#       deploy/secrets/ 下三个密钥已就位（脚本不会替你生成密码）。
#
# 用法：MEDCORE_ACME_EMAIL=ops@getmedcore.com sh scripts/deploy-server.sh root@43.131.245.138
set -eu
cd "$(dirname "$0")/.."

HOST="${1:-}"
[ -n "$HOST" ] || { echo "用法: MEDCORE_ACME_EMAIL=... sh scripts/deploy-server.sh user@host" >&2; exit 64; }
: "${MEDCORE_ACME_EMAIL:?请设置 MEDCORE_ACME_EMAIL（证书通知邮箱）}"
KEY="${MEDCORE_SSH_KEY:-$HOME/.ssh/medcore_deploy}"
SSH="ssh -i $KEY -o StrictHostKeyChecking=accept-new"
REMOTE=/srv/medcore

echo "==> 检查 SSH 与 Docker"
$SSH "$HOST" 'docker --version && docker compose version' || { echo "SSH 或 Docker 不可用" >&2; exit 1; }

echo "==> 同步代码（排除产物与密钥）"
rsync -az --delete \
  --exclude '.git' --exclude 'build' --exclude '.build' --exclude 'Validation' \
  --exclude 'Server/deploy/secrets' --exclude 'Server/deploy/production.env' \
  --exclude 'Server/deploy/mac-releases' --exclude 'Server/deploy/public-mac/downloads' \
  -e "ssh -i $KEY -o StrictHostKeyChecking=accept-new" \
  ./ "$HOST:$REMOTE/"

echo "==> 校验服务器上的密钥文件"
$SSH "$HOST" "cd $REMOTE/Server/deploy && for f in secrets/auth_secret secrets/resend_api_key secrets/aliyun_dm_password; do
  [ -s \"\$f\" ] || { echo \"缺少 \$f\"; exit 1; }
done; chmod 600 secrets/*; chown 10001:10001 secrets/*; echo '密钥就位'"

echo "==> 写入 production.env（仅非敏感项）"
$SSH "$HOST" "cd $REMOTE/Server/deploy && cp -f production.env.resend production.env && \
  sed -i 's/^ACME_EMAIL=.*/ACME_EMAIL=$MEDCORE_ACME_EMAIL/' production.env && \
  docker compose --env-file production.env config >/dev/null && echo '配置 OK'"

echo "==> 构建并启动"
$SSH "$HOST" "cd $REMOTE/Server/deploy && docker compose --env-file production.env up -d --build"

echo "==> 健康检查"
sleep 8
$SSH "$HOST" "curl -fsS https://api.getmedcore.com/healthz && echo" || {
    echo "健康检查未通过，查看日志：" >&2
    $SSH "$HOST" "cd $REMOTE/Server/deploy && docker compose logs --tail=40 api caddy" >&2
    exit 1
}

echo "完成。下一步："
echo "  1) 上传下载页：rsync -av Server/deploy/public-mac/ $HOST:/srv/medcore-public/"
echo "  2) 邮件通道验证：$SSH \"cd $REMOTE/Server/deploy && docker compose exec api flask --app account mail-policy\""
