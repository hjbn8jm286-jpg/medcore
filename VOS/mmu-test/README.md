# 最小 MMU 验证内核

**状态：2026-11-29 已通过。`MMU_TEST_OK`**（两个 bug，见文末）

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

## 已做的尝试（第二轮）

1. **装了异常向量表**（16 项 + exc_report 打印 ESR/ELR/FAR/SPSR）
   → 结果：**连异常都没报**，说明向量表本身也翻不了页（双重故障 → 静默死）
2. **修正 39 位 VA 的页表索引**
   - 正确：`0x40000000` → L0[1] → L1[0] → L2[0]
   - 之前错写成 L0[0] / L1[1]
   → 结果：仍然在 `msr sctlr_el1` 后静默死

## 当前状态

```
tables: l0=0x40006000 l1d=0x40005000 l1r=0x40004000
tables_written l2d=0x40003000 l2r=0x40002000
before_tcr
before_sctlr
<静默死，无异常输出>
```

## 尚未排除的可能（按优先级）

1. **`.pagetables` 段是否真的被加载到打印的地址** —— 需要 `objdump -h` 对比 VMA/LMA
2. **TTBR0_EL1 / TCR 的写入是否生效** —— 可在开 MMU 前 `mrs` 回读校验
3. **SCTLR_EL1 其他位** —— 开启 M 前是否需要同时清 `A`/`SA`/`WXN`，或先设 `I`/`C`
4. **QEMU virt 的 0x40000000 是否真是普通 RAM** —— 用 `-machine dumpdtb` 解析设备树确认
5. **是否该改用 4KB 页（L3 级）** 而非 2MB 块

## 第三轮：寄存器回读（关键证据）

```
.pagetables   00005000  0000000040002000  2**12     ← 段 VMA 正确
RB ttbr0=0000000040006000   EXPECT 0000000040006000   ✅ 写入生效
RB tcr  =0000000200003519   EXPECT 0000000200003519   ✅ 写入生效
RB mair =000000000000ff00                             ✅ 写入生效
before_sctlr
<静默死>
```

**结论：页表地址正确、TTBR0/TCR/MAIR 全部写入生效，但使能 MMU 后仍立即 fault。**

这把范围压到两处：
1. **页表描述符编码** —— L2 块描述符的 `SH`/`AttrIndx`/`AF` 位
2. **QEMU virt / cortex-a53 的特定约束**

## 建议的下一步

在开 MMU 前，**回读并打印 TTBR0_EL1 / TCR_EL1 / MAIR_EL1 的值**，确认写入生效；
再用 `objdump -h mmu.elf` 确认 `.pagetables` 的实际 VMA。
这两条如果都正常，再怀疑描述符编码。


## 已解决（2026-11-29）

两个独立 bug，必须同时修：

1. **层级错误**：T0SZ=25（39 位 VA）翻译从 L1 开始，原代码多包了一层 L0。
   修法：`l0[0]=l2_dev|3`、`l0[1]=l2_ram|3`。
2. **块描述符缺物理基地址**：输出地址在 bits[47:21]，原来只写 `BLOCK_2M|ATTR|...`，
   VA 0x40000000 因此映射到 PA 0，取指跑飞。
   修法：`0x40000000UL | BLOCK_2M | ...`、`0x09000000UL | BLOCK_2M | ...`。

隔离验证：只修 1 → 挂；只修 2 → 挂；同时修 → `MMU_TEST_OK`。

验收输出：
```
after_sctlr
SCTLR_M=0000000000000001
probe=deadbeefcafebabe
MMU_TEST_OK
```
