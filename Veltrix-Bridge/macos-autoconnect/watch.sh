#!/bin/bash
set -eu
cd "$(dirname "$0")"

if [[ ${1:-} == connected ]]; then
    # The SSH local command runs once, after host verification and authentication.
    if /usr/bin/pgrep -u "$UID" -f '^/bin/bash .*/Keep-MacVM[.]command$' >/dev/null; then
        echo "Connected; reusing the running terminal."
    else
        /usr/bin/open -g "$PWD/Keep-MacVM.command"
        echo "Connected; requested a terminal."
    fi
    exit 0
fi

# StartInterval checks again after an exit. launchd runs only one instance.
if ! /usr/bin/pgrep -x -u "$UID" VirtualBuddy >/dev/null; then
    exit 0
fi
exec /usr/bin/ssh -nNT -F "$PWD/ssh_config" \
    -o StrictHostKeyChecking=yes -o BatchMode=yes \
    -o ServerAliveInterval=15 -o ServerAliveCountMax=3 \
    -o PermitLocalCommand=yes -o 'LocalCommand=/bin/bash ./watch.sh connected' \
    macos-vm
