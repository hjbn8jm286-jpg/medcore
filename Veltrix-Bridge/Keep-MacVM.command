#!/bin/bash
# Interactive launcher for the VirtualBuddy guest.
set -u
cd "$(dirname "$0")" || exit 1
if [[ ! -t 0 || ! -t 1 ]]; then
    echo "请从主机的终端打开此入口。"
    exit 2
fi

log=$(mktemp -t veltrix-ssh) || exit 1
trap 'rm -f "$log"' EXIT
trap 'exit 130' INT TERM HUP
delay=2
while :; do
    : > "$log"
    started=$SECONDS
    /usr/bin/ssh -F ./ssh_config -tt -E "$log" \
        -o ServerAliveInterval=15 -o ServerAliveCountMax=3 macos-vm \
        'exec /usr/bin/screen -S veltrix-mac -D -R'
    result=$?
    cat "$log" >&2
    if [[ $result != 255 ]]; then
        exit "$result"
    fi
    if ! grep -Eiq 'timed out|timeout|broken pipe|connection (reset|closed|refused)|network is (down|unreachable)|no route to host|host is down|network is down' "$log"; then
        exit "$result"
    fi
    if (( SECONDS - started >= 45 )); then delay=2; fi
    echo "连接中断，${delay} 秒后重连。等待时按 Control-C 可停止。"
    sleep "$delay" || exit 130
    if (( delay < 30 )); then
        delay=$((delay * 2))
        if (( delay > 30 )); then delay=30; fi
    fi
done
