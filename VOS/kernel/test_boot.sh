#!/bin/sh
# VOS Native Kernel —— 自动化启动测试
# 用法: sh test_boot.sh [build_node] [run_node]
#   默认在 arch 编译、ubuntu 上用 QEMU 启动（两节点分工：Arch 有原生 gcc，Ubuntu 有 qemu）
set -eu
BUILD_NODE=${1:-arch}
RUN_NODE=${2:-ubuntu}
HERE=$(cd "$(dirname "$0")" && pwd)
STAMP=$(date -u +%Y%m%dT%H%M%SZ)

echo "== 1/4 打包源码 =="
tar -czf /tmp/vos-kernel.tar.gz -C "$HERE" boot.S kernel.c linker.ld build.sh
echo "   $(ls -l /tmp/vos-kernel.tar.gz | awk '{print $5}') bytes"

echo "== 2/4 在 $BUILD_NODE 编译 =="
scp -q /tmp/vos-kernel.tar.gz "$BUILD_NODE":/tmp/vos-kernel.tar.gz
ssh -o BatchMode=yes "$BUILD_NODE" 'rm -rf /tmp/vos-kernel && mkdir -p /tmp/vos-kernel && tar -xzf /tmp/vos-kernel.tar.gz -C /tmp/vos-kernel && cd /tmp/vos-kernel && export PATH="$HOME/.local/bin:$PATH" && sh build.sh' > /tmp/vos-build.log 2>&1
tail -3 /tmp/vos-build.log
grep -q BUILD_OK /tmp/vos-build.log || { echo "BUILD_FAILED"; exit 1; }

echo "== 3/4 取回内核并送到 $RUN_NODE =="
scp -q "$BUILD_NODE":/tmp/vos-kernel/kernel.elf /tmp/vos-kernel.elf
scp -q /tmp/vos-kernel.elf "$RUN_NODE":/tmp/vos-kernel.elf
echo "   kernel.elf $(ls -l /tmp/vos-kernel.elf | awk '{print $5}') bytes"

echo "== 4/4 在 $RUN_NODE 用 QEMU 启动 =="
ssh -o BatchMode=yes "$RUN_NODE" 'cd /tmp && timeout 8 qemu-system-aarch64 -M virt -cpu cortex-a53 -nographic -kernel vos-kernel.elf 2>&1' > /tmp/vos-boot.log 2>&1 || true
cat /tmp/vos-boot.log

if grep -q BOOT_OK /tmp/vos-boot.log; then
  echo "TEST_PASS $STAMP"
  exit 0
else
  echo "TEST_FAIL $STAMP"
  exit 1
fi
