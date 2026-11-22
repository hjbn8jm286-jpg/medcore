# 最小 MMU 验证内核

独立于 0.2 主内核，只做一件事：建页表 → 开 MMU → 写读验证。

## 实测进度（截至 2026-11-22）

```
MMU_TEST start
tables: l0=0000000040004000 l1=0000000040003000
tables_written l2d=0000000040002000 l2r=0000000040001000
before_tcr
before_sctlr
<挂死>
```

**结论：页表对齐正确、写入正确，故障精确发生在使能 MMU（`msr sctlr_el1`）后的第一次取指。**

## 配置

- 4KiB 粒度，T0SZ=25（39 位 VA）
- L0[0] → L1；L1[0] → l2_dev（0-1GB），L1[1] → l2_ram（1-2GB）
- l2_dev[72] = 设备 2MiB 块（0x09000000）
- l2_ram[0] = 普通 2MiB 块（0x40000000）
- MAIR[0]=0x00（Device），MAIR[1]=0xFF（Normal WB WA）
- TCR = T0SZ25 | IRGN0/ORGN0=WB | SH0=inner | TG0=4K | IPS=40bit

## 待排查（下轮）

1. **未设 VBAR** —— 当前异常无向量表，fault 后静默死。应先装最小向量表，才能看到 ESR/FAR 定位 fault 类型。
2. 2MiB 块的 `SH`/`AttrIndx` 组合是否被 QEMU virt 接受
3. `SCTLR_EL1` 除了 M 位，是否需要同时清/置 `I`/`C`/`A`
4. 是否应改用 4KiB 页（L3）而非 2MiB 块

## 最重要的下一步

**先给这个最小内核装异常向量表**，让 fault 能打印 ESR/FAR——否则永远只能靠猜。
