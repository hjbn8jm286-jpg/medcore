#!/bin/sh
# 录入阿里云 DirectMail（可选 Resend）密钥，并在本机验证 SMTP 能否登录。
#
# 用法：sh scripts/setup-mail-secrets.sh
#
# 输入不回显；写入临时目录；上传后请删除该目录。
set -eu

DIR="$(mktemp -d /tmp/medcore-mail-XXXXXX)"
chmod 700 "$DIR"

printf '发信地址（直接回车用 noreply@mail.getmedcore.com）: '
IFS= read -r SENDER
[ -n "$SENDER" ] || SENDER='noreply@mail.getmedcore.com'

printf '该地址的 SMTP 密码: '
stty -echo 2>/dev/null || true
IFS= read -r ALIYUN_PW
stty echo 2>/dev/null || true
printf '\n'

[ "${#ALIYUN_PW}" -ge 8 ] || { echo "❌ 密码过短（DirectMail 要求 8 位以上），未写入" >&2; exit 1; }

echo "正在向 smtpdm.aliyun.com 验证登录…"
if /usr/bin/python3 - "$SENDER" "$ALIYUN_PW" <<'PY'
import smtplib, ssl, sys
user, password = sys.argv[1], sys.argv[2]
try:
    with smtplib.SMTP_SSL("smtpdm.aliyun.com", 465, context=ssl.create_default_context(), timeout=20) as s:
        s.login(user, password)
    print("  认证成功")
except smtplib.SMTPAuthenticationError as e:
    print(f"  认证失败：{e.smtp_code} {str(e.smtp_error)[:60]}", file=sys.stderr)
    print("  常见原因：密码不是该发信地址的 SMTP 密码；或发信地址与已验证域名不一致。", file=sys.stderr)
    sys.exit(1)
except Exception as e:
    print(f"  连接异常：{type(e).__name__} {str(e)[:60]}", file=sys.stderr)
    sys.exit(1)
PY
then
    printf '%s' "$ALIYUN_PW" > "$DIR/aliyun_dm_password"
    printf '%s' "$SENDER" > "$DIR/sender"
    chmod 600 "$DIR"/*
    echo "✅ 已写入 ${DIR}（发信地址 $SENDER，密码 ${#ALIYUN_PW} 位）"
    echo "把这个路径告诉我，我上传并启用阿里云通道。"
    echo "Resend 暂不配置；要配的话以后再跑一次。"
else
    echo "❌ 未写入任何文件。请到 DirectMail 控制台 → 发信地址 → SMTP 设置，确认地址并重置密码后重试。" >&2
    rmdir "$DIR" 2>/dev/null || rm -rf "$DIR"
    exit 1
fi
unset ALIYUN_PW
