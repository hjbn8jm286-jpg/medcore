/* 最小 MMU 验证：4KiB 粒度，T0SZ=25（39 位 VA），2MiB 块映射
 * 只映射两块：0x09000000-0x091FFFFF(设备) 与 0x40000000-0x401FFFFF(普通)
 */
typedef unsigned long u64;
typedef unsigned int u32;

#define UART 0x09000000UL
#define UART_DR (*(volatile u32 *)(UART + 0x00))
#define UART_FR (*(volatile u32 *)(UART + 0x18))

static void pc(char c) { while (UART_FR & (1u << 5)) {} UART_DR = (unsigned char)c; }
static void ps(const char *s) { while (*s) pc(*s++); }
static void ph(u64 v) {
    static const char *d = "0123456789abcdef";
    char b[16]; int i;
    for (i = 15; i >= 0; i--) { b[i] = d[v & 0xf]; v >>= 4; }
    for (i = 0; i < 16; i++) pc(b[i]);
}

#define BLOCK_2M   0x1UL
#define ATTR(i)    ((u64)(i) << 2)
#define SH(i)      ((u64)(i) << 8)
#define AF         (1UL << 10)
#define UXN        (1UL << 54)

static u64 l0[512] __attribute__((aligned(4096), section(".pagetables")));
static u64 l1_dev[512] __attribute__((aligned(4096), section(".pagetables")));
static u64 l1_ram[512] __attribute__((aligned(4096), section(".pagetables")));
static u64 l2_dev[512] __attribute__((aligned(4096), section(".pagetables")));
static u64 l2_ram[512] __attribute__((aligned(4096), section(".pagetables")));

/* 异常报告：直接串口打印，不依赖任何映射 */
void exc_report(u64 vec, u64 esr, u64 elr, u64 far, u64 spsr) {
    ps("\n!!! EXCEPTION vector="); ph(vec); ps("\n");
    ps("ESR="); ph(esr); ps("\n");
    ps("ELR="); ph(elr); ps("\n");
    ps("FAR="); ph(far); ps("\n");
    ps("SPSR="); ph(spsr); ps("\n");
    ps("EXC_REPORTED\n");
    for (;;) { __asm__ volatile ("wfe"); }
}

static u64 mmu_on(void) { u64 s; __asm__ volatile ("mrs %0, sctlr_el1" : "=r"(s)); return s & 1UL; }

void kernel_main(void) {
    int i;
    ps("MMU_TEST start\n");
    ps("tables: l0="); ph((u64)l0);
    ps(" l1d="); ph((u64)l1_dev); ps(" l1r="); ph((u64)l1_ram); ps("\n");

    /* 表对齐自检 */
    if (((u64)l0 & 0xFFF) || ((u64)l1_dev & 0xFFF) || ((u64)l1_ram & 0xFFF)) { ps("FAIL table_align\n"); goto halt; }

    for (i = 0; i < 512; i++) { l0[i] = 0; l1_dev[i] = 0; l1_ram[i] = 0; l2_dev[i] = 0; l2_ram[i] = 0; }

    /* 修正（Cursor 确认）：T0SZ=25 即 39 位 VA，翻译从 L1 开始，没有 L0 这一层。
       TTBR0 指向的表索引 = VA[38:30]，条目必须直接指向 L2 表。
       之前多包了一层：(L0[0]|L0[1]) -> (l1_dev|l1_ram) 这两张表被硬件当成 L2，
       于是 l2_ram[0] 的 2MiB 块描述符落进 L3 —— L3 只收 4KB 页，直接 Translation fault，
       所以表现为使能 MMU 后第一次取指静默挂死。 */
    l0[0] = ((u64)l2_dev) | 0x3UL;
    l0[1] = ((u64)l2_ram) | 0x3UL;

    /* 设备块：0x09000000 -> L2 索引 (0x09000000>>21)=72 */
    /* 块描述符的输出地址在 bits[47:21]，必须把物理基地址 OR 进去，
       否则该块映射到 PA 0，使能 MMU 后取指直接跑飞。 */
    l2_dev[72] = 0x09000000UL | BLOCK_2M | ATTR(0) | AF | UXN;
    /* 普通块：0x40000000 -> L2 索引 (0x40000000>>21)&0x1FF = 0 */
    l2_ram[0] = 0x40000000UL | BLOCK_2M | ATTR(1) | SH(3) | AF | UXN;

    ps("tables_written l2d="); ph((u64)l2_dev); ps(" l2r="); ph((u64)l2_ram); ps("\n");
    ps("before_tcr\n");
    /* MAIR: [0]=Device 0x00, [1]=Normal 0xFF */
    __asm__ volatile ("msr mair_el1, %0" :: "r"(0x00UL | (0xFFUL << 8)));
    /* TCR: T0SZ=25, IRGN0=WB, ORGN0=WB, SH0=inner, TG0=4K, IPS=40bit */
    __asm__ volatile ("msr tcr_el1, %0" :: "r"(25UL | (1UL << 8) | (1UL << 10) | (3UL << 12) | (2UL << 32)));
    __asm__ volatile ("msr ttbr0_el1, %0" :: "r"((u64)l0));
    __asm__ volatile ("isb; tlbi vmalle1; dsb sy; isb");

    /* 回读系统寄存器，确认写入生效 */
    {
        u64 ttbr0, tcr_rb, mair_rb;
        __asm__ volatile ("mrs %0, ttbr0_el1" : "=r"(ttbr0));
        __asm__ volatile ("mrs %0, tcr_el1" : "=r"(tcr_rb));
        __asm__ volatile ("mrs %0, mair_el1" : "=r"(mair_rb));
        ps("RB ttbr0="); ph(ttbr0); ps("\n");
        ps("RB tcr  ="); ph(tcr_rb); ps("\n");
        ps("RB mair ="); ph(mair_rb); ps("\n");
        ps("EXPECT ttbr0="); ph((u64)l0); ps(" tcr="); ph(25UL | (1UL << 8) | (1UL << 10) | (3UL << 12) | (2UL << 32)); ps("\n");
    }
    ps("before_sctlr\n");
    /* 开 MMU */
    {
        u64 sctlr;
        __asm__ volatile ("mrs %0, sctlr_el1" : "=r"(sctlr));
        sctlr |= (1UL << 0);
        __asm__ volatile ("msr sctlr_el1, %0" :: "r"(sctlr));
        __asm__ volatile ("isb");
    }

    ps("after_sctlr\n");
    ps("SCTLR_M="); ph(mmu_on()); ps("\n");
    if (!mmu_on()) { ps("FAIL mmu_not_enabled\n"); goto halt; }

    /* 写读验证 */
    {
        volatile u64 *p = (volatile u64 *)0x40080000UL;
        *p = 0xDEADBEEFCAFEBABEUL;
        u64 back = *p;
        *p = 0;
        ps("probe="); ph(back); ps("\n");
        if (back != 0xDEADBEEFCAFEBABEUL) { ps("FAIL probe_mismatch\n"); goto halt; }
    }

    ps("MMU_TEST_OK\n");
halt:
    for (;;) { __asm__ volatile ("wfe"); }
}
