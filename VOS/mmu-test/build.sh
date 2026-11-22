#!/bin/sh
set -eu
cd "$(dirname "$0")"
CC=${CC:-gcc}
$CC -ffreestanding -nostdlib -nostartfiles -c boot.S -o boot.o
$CC -ffreestanding -nostdlib -fno-stack-protector -fno-builtin -O2 -c kernel.c -o kernel.o
ld -T linker.ld -o mmu.elf boot.o kernel.o
echo "BUILD_OK"
