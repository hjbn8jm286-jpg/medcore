#!/bin/sh
# 在本机录入两家邮件服务商的密钥，写入临时目录，供上传到服务器。
#
# 用法：sh scripts/setup-mail-secrets.sh
#
# 输入时不会回显（连星号都没有），值只落在本机临时文件里，
# 不会出现在终端历史、也不会进对话。上传后请删除该目录。
set -eu

DIR="$(mktemp -d /tmp/medcore-mail-XXXXXX)"
chmod 700 "$DIR"

printf 'Resend API Key（re_ 开头；先不配可直接回车跳过）: '
stty -echo 2>/dev/null || true
IFS= read -r RESEND_KEY
stty echo 2>/dev/null || true
printf '\n'

printf '阿里云 DirectMail SMTP 密码: '
stty -echo 2>/dev/null || true
IFS= read -r ALIYUN_PW
stty echo 2>/dev/null || true
printf '\n'

if [ -n "$RESEND_KEY" ]; then
    case "$RESEND_KEY" in
        re_*) ;;
        *) echo "⚠️ Resend Key 通常以 re_ 开头，请确认没有粘错" >&2 ;;
    esac
else
    echo "  已跳过 Resend（仅启用阿里云通道）"
fi
[ "${#ALIYUN_PW}" -ge 8 ] || { echo "⚠️ SMTP 密码看起来过短（DirectMail 通常 8 位以上）" >&2; }

[ -n "$RESEND_KEY" ] && printf '%s' "$RESEND_KEY" > "$DIR/resend_api_key" || true
printf '%s' "$ALIYUN_PW" > "$DIR/aliyun_dm_password"
chmod 600 "$DIR"/*
unset RESEND_KEY ALIYUN_PW

echo
echo "已写入：$DIR"
echo "把这个目录路径告诉我，我负责上传到服务器并重启服务。"
echo "上传完成后请删除：rm -rf $DIR"
