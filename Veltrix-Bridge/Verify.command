#!/bin/bash
set -eu -o pipefail
cd "$(dirname "$0")"
workspace=${VELTRIX_WORKSPACE:-"$HOME/Veltrix-Workspace"}
bridge=(./bridge --workspace "$workspace")
nodes=(ubuntu fedora opensuse arch windows macos-vm)
"${bridge[@]}" init
summary=$(mktemp "$workspace/reports/verification-XXXXXX")
probe=$(mktemp "$workspace/shared/verification-XXXXXX")
printf 'Veltrix file exchange verification\n' > "$probe"
step() {
  "${bridge[@]}" "$@" | tee -a "$summary"
}
echo "本次验收记录 $summary"
step status "${nodes[@]}"
step resources "${nodes[@]}"
step test "${nodes[@]}"
step send "${nodes[@]}" --file "$probe"
receipt=$(tail -n 1 "$summary")
step fetch "${nodes[@]}" --receipt "$(basename "$receipt" .json)"
echo "六台来宾通过资源查询、相同任务分发和文件往返校验。" | tee -a "$summary"
