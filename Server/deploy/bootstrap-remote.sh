#!/bin/sh
# 在服务器上直接执行（不经过 SSH）：解包已上传的 bundle 并启动服务。
#
# 位置：/srv/Server/deploy/bootstrap-remote.sh
# 前提：/srv/Server 已就位（tar 解包），Docker 已安装。
set -eu
cd "$(dirname "$0")"

[ "$(id -u)" = "0" ] || { echo "请用 root 执行" >&2; exit 1; }
command -v docker >/dev/null || { echo "缺少 Docker" >&2; exit 1; }

echo "== 生成密钥（已存在则保留）=="
mkdir -p secrets && chmod 700 secrets
[ -s secrets/auth_secret ] || { openssl rand -hex 32 > secrets/auth_secret; echo "  auth_secret 已生成"; }
chmod 600 secrets/* 2>/dev/null || true

echo "== 准备 production.env =="
[ -f production.env ] || cp production.env.resend production.env
if grep -q '^ACME_EMAIL=REPLACE_WITH_OPERATIONS_EMAIL' production.env; then
    sed -i 's/^ACME_EMAIL=.*/ACME_EMAIL=jueshiqinyin@qq.com/' production.env
fi

echo "== 检查邮件密钥 =="
missing=""
for f in resend_api_key aliyun_dm_password; do
    [ -s "secrets/$f" ] || missing="$missing $f"
done
if [ -n "$missing" ]; then
    echo "  ⚠️ 缺少:$missing"
    echo "     邮件登录会返回 503，账号与同步功能不受影响。"
    echo "     补上后执行：docker compose --env-file production.env up -d --force-recreate api"
fi

echo "== 校验 compose 配置 =="
docker compose --env-file production.env config >/dev/null && echo "  配置 OK"

echo "== 构建并启动 =="
docker compose --env-file production.env up -d --build

echo "== 等待启动 =="
sleep 10
docker compose --env-file production.env ps
echo
echo "== 健康检查 =="
curl -fsS https://api.getmedcore.com/healthz && echo || {
    echo "健康检查失败，最近日志：" >&2
    docker compose --env-file production.env logs --tail=30 api caddy >&2
    exit 1
}
