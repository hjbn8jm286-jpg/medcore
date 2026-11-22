# VOS Native Kernel 0.1

独立的 ARM64 裸机内核（不是 Linux 换皮）。QEMU `virt` 机器上启动，串口输出 `BOOT_OK`。

## 构建（需要 aarch64 原生 gcc）

```sh
sh build.sh
# -> kernel.elf
```

`build.sh` 做三件事：汇编 `boot.S`、编译 `kernel.c`、用 `linker.ld` 链接到 `0x40000000`。

## 启动

```sh
qemu-system-aarch64 -M virt -cpu cortex-a53 -nographic -kernel kernel.elf
```

预期输出：

```
VOS Native Kernel 0.1
arch: aarch64
bss: 00000000400002c0 .. 00000000400002c0
stack_top: 00000000400402c0
BOOT_OK
```

## 自动化测试

```sh
sh test_boot.sh arch ubuntu
```

在两个节点间分工（Arch 有原生 aarch64 gcc，Ubuntu 有 qemu-system-aarch64），
最终以 `TEST_PASS` / `TEST_FAIL` 退出。

## 当前实现范围

| 能力 | 状态 |
|---|---|
| ARM64 启动（EL1） | ✅ |
| 栈初始化 | ✅ |
| BSS 清零 | ✅ |
| PL011 串口输出 | ✅ |
| `BOOT_OK` | ✅ |
| 异常向量 | ⬜ 阶段二 |
| MMU / 分页 | ⬜ 阶段二 |
| 中断 / 定时器 | ⬜ 阶段二 |
| 调度器 | ⬜ 阶段二 |
| 用户空间 | ⬜ 阶段二 |

## 已知边界

- 只启 core 0，其它核 `wfe` 停住
- 无异常向量表（异常会挂死，属预期）
- 无 MMU，直接物理地址访问
- 无设备树解析，串口地址硬编码 `0x09000000`
