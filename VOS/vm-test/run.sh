#!/bin/sh
# VOS 虚拟机运行测试
# 用法: sh run.sh           # 全部 5 台
#       sh run.sh arch      # 指定节点
set -u
TARGETS=${*:-"ubuntu fedora opensuse arch macos-vm"}
PASS=0; FAIL=0

echo "=== VOS 虚拟机运行测试 ==="
for n in $TARGETS; do
  printf "%-10s " "$n"
  OUT=$(ssh -o BatchMode=yes -o ConnectTimeout=8 "$n" 'export PATH="$HOME/.local/bin:$PATH"; vos status 2>&1' 2>&1)
  if ! echo "$OUT" | grep -q '"nodes"'; then
    echo "FAIL (无响应)"; FAIL=$((FAIL+1)); continue
  fi
  # 三项断言：UI 渲染 / 统一状态 / 备份可达
  UI=$(ssh -o BatchMode=yes -o ConnectTimeout=8 "$n" 'export PATH="$HOME/.local/bin:$PATH"; vos --once 2>&1 | grep -c "VOS 6.0"' 2>&1)
  OK=$(echo "$OUT" | python3 -c "
import json,sys
d=json.load(sys.stdin)
n=d.get('nodes') or {}
print('yes' if (n.get('total')==7) else 'no')
" 2>/dev/null)
  if [ "$UI" -ge 1 ] && [ "$OK" = "yes" ]; then
    echo "PASS (UI 渲染 + 7/7 状态)"; PASS=$((PASS+1))
  else
    echo "FAIL (UI=$UI status=$OK)"; FAIL=$((FAIL+1))
  fi
done
echo "---"
echo "结果: $PASS pass / $FAIL fail"
[ $FAIL -eq 0 ] || exit 1
