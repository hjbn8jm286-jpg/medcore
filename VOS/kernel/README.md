# VOS Native Kernel 0.2

独立的 ARM64 裸机内核（不是 Linux 换皮）。QEMU `virt` 上启动，串口输出诊断与测试标记。

## 能力

| 子系统 | 实现 |
|---|---|
| 启动 | EL1、core 0、栈初始化、BSS 清零、**FP/SIMD 使能** |
| 异常 | VBAR_EL1 向量表（16 项）、保存/恢复 x0-x30、记录 ESR/ELR/FAR/SPSR、SVC 可控返回 |
| 诊断 | BOOT / INFO / WARN / ERROR / PANIC / TEST 六级串口日志 |
| 内存 | 4KiB 页帧 bitmap 分配器（256 帧），alloc/free、重复释放/非法地址/耗尽检测 |
| 计时 | CNTFRQ_EL0、CNTPCT_EL0 单调计时 |
| 中断 | ❌ 未实现（无 GIC 驱动，如实标记） |

## 构建

```sh
sh build.sh          # -> kernel.elf
```

需要 aarch64 原生 gcc。

## 启动

```sh
qemu-system-aarch64 -M virt -cpu cortex-a53 -nographic -kernel kernel.elf
```

## 自动化验收

```sh
sh test_boot.sh arch ubuntu
```

Arch 编译 → Ubuntu QEMU 启动 → 断言 A~G → `TEST_PASS` / `TEST_FAIL`。

## 当前实测输出

```
BOOT_OK
[TEST] TIMER_MONOTONIC_OK
[TEST] FRAME_ALLOC_OK
[TEST] FRAME_FREE_OK
[TEST] DOUBLE_FREE_DETECTED
[TEST] INVALID_FRAME_DETECTED
[TEST] FRAME_REUSE_OK
[TEST] FRAME_EXHAUST_DETECTED
[TEST] triggering SVC #0
[ERROR] exception: SYNC vector=4
[ERROR] ESR_EL1 =0000000056000000
[ERROR] ELR_EL1 =00000000400018e4
[ERROR] SPSR_EL1=00000000600003c5
[TEST] SYNC_EXC_OK
[TEST] EXC_VECTOR_OK
[WARN] IRQ_NOT_IMPLEMENTED (no GIC driver yet)
[INFO] MS_SINCE_BOOT=0000000000000003
[BOOT] KERNEL_0.2_READY
```

## 开发中修掉的真实问题

1. **FP/SIMD 未使能** —— 编译器用 `movi v31.4s` 清零 bitmap，CPACR_EL1.FPEN 未开 → EC=0x07 陷阱。这是 0.2 最关键的 bug。
2. **异常处理未保存寄存器** —— SVC 返回后上下文损坏，输出乱码。
3. **SVC 返回多加了 4** —— ELR_EL1 已指向下一条指令，不该再偏移。

## 已知边界

- 无 MMU、无 GIC、无调度器、无用户空间
- 内存池固定 `0x40200000` + 1MiB，未解析设备树
- 串口地址硬编码 `0x09000000`

## 下一步（0.3）

1. GICv2/v3 初始化 + 定时器 IRQ（F 项）
2. MMU / 页表（把页帧分配器接上）
3. 简单轮转调度器
