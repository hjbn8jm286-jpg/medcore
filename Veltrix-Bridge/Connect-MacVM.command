#!/bin/bash
set -euo pipefail
umask 077
cd "$(dirname "$0")"
pub="$HOME/.ssh/medcore-mesh/id_ed25519.pub"
expected='SHA256:uZA3Wt/LJc7BskK5CmZuoCi3GDKkzk18BFNni5fU6vU'
actual=$(ssh-keygen -lf "$pub" | awk '{print $2}')
[[ $actual == "$expected" ]] || { echo "公钥指纹不符，已停止。"; exit 1; }
report_dir="$HOME/Veltrix-Workspace/reports"
mkdir -p "$report_dir"
progress=$(mktemp "$report_dir/macvm-connect-XXXXXX")
phase() {
    printf '%s %s\n' "$(date '+%F %T %z')" "$1" >> "$progress"
}
trap 'rc=$?; phase "exit=$rc"' EXIT
phase started
echo "本次连接记录：$progress"
conn=(/usr/bin/ssh -F "$PWD/ssh_config" -o GlobalKnownHostsFile=/dev/null -o StrictHostKeyChecking=yes)
if ! "${conn[@]}" -o BatchMode=yes macos-vm true; then
    phase awaiting_password
    echo "请输入虚拟 Mac 用户 stanciu 的登录密码。输入时屏幕不显示字符。"
    "${conn[@]}" -o BatchMode=no -o NumberOfPasswordPrompts=1 -o PreferredAuthentications=password macos-vm '
        set -eu
        umask 077
        test "$(id -un)" = stanciu
        cd "$HOME"
        test ! -L .ssh
        mkdir -p .ssh
        test ! -L .ssh/authorized_keys
        test ! -e .ssh/authorized_keys || test -f .ssh/authorized_keys
        read -r kind key label
        test "$kind" = ssh-ed25519
        test "$label" = medcore-mac
        if test -f .ssh/authorized_keys && grep -Fq " $key " .ssh/authorized_keys; then
            echo "公钥已存在，保留原有设置。"
        else
            printf "\nno-port-forwarding,no-agent-forwarding,no-X11-forwarding %s %s %s\n" "$kind" "$key" "$label" >> .ssh/authorized_keys
        fi
    ' < "$pub"
    phase authorized_keys_checked
fi
"${conn[@]}" -o BatchMode=yes macos-vm 'set -e; id -un; uname -sm; sw_vers -productVersion'
phase public_key_login_verified
./bridge status macos-vm
./bridge test macos-vm
probe=$(mktemp "$HOME/Veltrix-Workspace/shared/macvm-test-XXXXXX")
printf 'Veltrix Mac file round trip\n' > "$probe"
sent=$(./bridge send macos-vm --file "$probe" | tee /dev/tty | tail -n 1)
./bridge fetch macos-vm --receipt "$(basename "$sent" .json)"
phase file_roundtrip_verified
echo "虚拟 Mac 的免密登录、任务与文件往返校验均已通过。"
