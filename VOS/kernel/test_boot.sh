#!/bin/sh
# VOS Native Kernel 0.2 —— 自动化验收（A~G）
# 用法: sh test_boot.sh [build_node] [run_node]
set -eu
BUILD_NODE=${1:-arch}
RUN_NODE=${2:-ubuntu}
HERE=$(cd "$(dirname "$0")" && pwd)
STAMP=$(date -u +%Y%m%dT%H%M%SZ)
LOG=/tmp/vos-boot.log

echo "== package =="
tar -czf /tmp/vos-kernel.tar.gz -C "$HERE" boot.S kernel.c linker.ld build.sh

echo "== build on $BUILD_NODE =="
scp -q /tmp/vos-kernel.tar.gz "$BUILD_NODE":/tmp/vos-kernel.tar.gz
ssh -o BatchMode=yes "$BUILD_NODE" 'rm -rf /tmp/vos-kernel && mkdir -p /tmp/vos-kernel && tar -xzf /tmp/vos-kernel.tar.gz -C /tmp/vos-kernel && cd /tmp/vos-kernel && export PATH="$HOME/.local/bin:$PATH" && sh build.sh' > /tmp/vos-build.log 2>&1
tail -2 /tmp/vos-build.log
grep -q BUILD_OK /tmp/vos-build.log || { echo BUILD_FAILED; exit 1; }

echo "== transfer =="
scp -q "$BUILD_NODE":/tmp/vos-kernel/kernel.elf /tmp/vos-kernel.elf
scp -q /tmp/vos-kernel.elf "$RUN_NODE":/tmp/vos-kernel.elf

echo "== boot on $RUN_NODE =="
ssh -o BatchMode=yes "$RUN_NODE" 'cd /tmp && timeout 8 qemu-system-aarch64 -M virt -cpu cortex-a53 -nographic -kernel vos-kernel.elf 2>&1' > "$LOG" 2>&1 || true
cat "$LOG"

echo "== assertions =="
fail=0
check() {
  if grep -q "$1" "$LOG"; then printf "  %-24s PASS\n" "$2"
  else printf "  %-24s FAIL\n" "$2"; fail=1; fi
}
check BOOT_OK                 A_boot
check SYNC_EXC_OK             B_exception
check EXC_VECTOR_OK           B_vector
check FRAME_ALLOC_OK          C_alloc
check FRAME_FREE_OK           C_free
check FRAME_REUSE_OK          C_reuse
check DOUBLE_FREE_DETECTED    D_double_free
check INVALID_FRAME_DETECTED  D_invalid
check FRAME_EXHAUST_DETECTED  D_exhaust
check TIMER_MONOTONIC_OK      E_timer
check IRQ_NOT_IMPLEMENTED     F_irq_honest
check KERNEL_0.2_READY        G_ready

if [ $fail -eq 0 ]; then echo "TEST_PASS $STAMP"; exit 0; fi
echo "TEST_FAIL $STAMP"; exit 1
