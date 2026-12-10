#!/bin/sh
# Run on the VM's local console. Only public host keys are read.
set -eu
uname -n
uname -sm
id -un
case "$(uname -s)" in
  Linux) ip -br address; df -Pk /; awk '/MemTotal:|MemAvailable:/' /proc/meminfo ;;
  Darwin) ifconfig | awk '/inet / { print $2 }'; df -Pk /; sysctl -n hw.memsize; vm_stat ;;
esac
pub=/etc/ssh/ssh_host_ed25519_key.pub
if test -r "$pub"; then ssh-keygen -lf "$pub"; else echo "Host public key unavailable"; fi
