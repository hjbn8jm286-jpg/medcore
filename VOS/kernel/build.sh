#!/bin/sh
# VOS Native Kernel 0.1 构建脚本（aarch64 原生 gcc，裸机）
set -eu
cd "$(dirname "$0")"
CC=${CC:-gcc}
echo "== toolchain =="
$CC --version | head -1
echo "== assemble =="
$CC -ffreestanding -nostdlib -nostartfiles -c boot.S -o boot.o
$CC -ffreestanding -nostdlib -fno-stack-protector -fno-builtin -O2 -c kernel.c -o kernel.o
echo "== link =="
ld -T linker.ld -o kernel.elf boot.o kernel.o
echo "== artifacts =="
ls -l kernel.elf
echo "BUILD_OK"
