/* VOS Native Kernel 0.2 —— 异常 + 诊断 + 物理页帧 + 计时 */
typedef unsigned long u64;
typedef unsigned int u32;

#define PL011_BASE 0x09000000UL
#define PL011_DR   (*(volatile u32 *)(PL011_BASE + 0x00))
#define PL011_FR   (*(volatile u32 *)(PL011_BASE + 0x18))

/* ---------- 串口 ---------- */
static void putc_(char c) {
    while (PL011_FR & (1u << 5)) { }
    PL011_DR = (unsigned char)c;
}
static void puts_(const char *s) {
    while (*s) { if (*s == '\n') putc_('\r'); putc_(*s++); }
}
static void puthex_(u64 v) {
    static const char *d = "0123456789abcdef";
    char b[16]; int i;
    for (i = 15; i >= 0; i--) { b[i] = d[v & 0xf]; v >>= 4; }
    for (i = 0; i < 16; i++) putc_(b[i]);
}
static void putdec_(u64 v) {
    char b[24]; int i = 0;
    if (!v) { putc_('0'); return; }
    while (v && i < 24) { b[i++] = '0' + (v % 10); v /= 10; }
    while (i--) putc_(b[i]);
}

/* ---------- 诊断 ---------- */
enum { L_BOOT, L_INFO, L_WARN, L_ERROR, L_PANIC, L_TEST };
static const char *LEVEL[] = { "BOOT", "INFO", "WARN", "ERROR", "PANIC", "TEST" };
static u64 g_ticks = 0;

static void log_(int level, const char *msg) {
    puts_("[");
    puts_(LEVEL[level]);
    puts_("] ");
    puts_(msg);
    puts_("\n");
}
static void log_hex_(int level, const char *label, u64 v) {
    puts_("[");
    puts_(LEVEL[level]);
    puts_("] ");
    puts_(label);
    puts_("=");
    puthex_(v);
    puts_("\n");
}

void panic_(const char *msg) {
    log_(L_PANIC, msg);
    for (;;) { __asm__ volatile ("wfe"); }
}

/* ---------- 计时（ARM Generic Timer） ---------- */
static u64 cntfrq(void) { u64 v; __asm__ volatile ("mrs %0, cntfrq_el0" : "=r"(v)); return v; }
static u64 cntpct(void) { u64 v; __asm__ volatile ("mrs %0, cntpct_el0" : "=r"(v)); return v; }

static u64 ms_since_boot(u64 boot_count) {
    u64 f = cntfrq();
    if (!f) return 0;
    return (cntpct() - boot_count) * 1000 / f;
}

/* ---------- 物理页帧分配器（bitmap，4KiB） ---------- */
#define FRAME_SIZE   4096UL
#define FRAME_BASE   0x40200000UL      /* 内核镜像与栈之后 */
#define FRAME_COUNT  256UL             /* 1 MiB 池 */
static u64 g_bitmap[(FRAME_COUNT + 63) / 64];
static u64 g_used = 0;

static int bitmap_test(u64 i) { return (g_bitmap[i >> 6] >> (i & 63)) & 1UL; }
static void bitmap_set(u64 i) { g_bitmap[i >> 6] |= (1UL << (i & 63)); }
static void bitmap_clr(u64 i) { g_bitmap[i >> 6] &= ~(1UL << (i & 63)); }

static void frames_init(void) {
    u64 i;
    for (i = 0; i < (FRAME_COUNT + 63) / 64; i++) g_bitmap[i] = 0;
    g_used = 0;
    log_(L_INFO, "frames pool ready (256 x 4KiB)");
}

/* 返回 0 表示失败 */
static u64 frame_alloc(void) {
    u64 i;
    for (i = 0; i < FRAME_COUNT; i++) {
        if (!bitmap_test(i)) {
            bitmap_set(i);
            g_used++;
            return FRAME_BASE + i * FRAME_SIZE;
        }
    }
    return 0;
}

/* 返回 0 成功；-1 非法地址；-2 重复释放 */
static int frame_free(u64 addr) {
    u64 off, idx;
    if (addr < FRAME_BASE || addr >= FRAME_BASE + FRAME_COUNT * FRAME_SIZE) return -1;
    off = addr - FRAME_BASE;
    if (off % FRAME_SIZE) return -1;
    idx = off / FRAME_SIZE;
    if (!bitmap_test(idx)) return -2;
    bitmap_clr(idx);
    g_used--;
    return 0;
}

static u64 frame_used(void) { return g_used; }
static u64 frame_free_count(void) { return FRAME_COUNT - g_used; }

/* ---------- 异常 ---------- */
struct exc_ctx {
    u64 vector, esr, elr, far, spsr;
};
static volatile u64 g_last_exc_count = 0;
static struct exc_ctx g_last_exc;

static const char *exc_kind(u64 vec) {
    switch (vec) {
        case 0: case 4:  return "SYNC";
        case 1: case 5:  return "IRQ";
        case 2: case 6:  return "FIQ";
        case 3: case 7:  return "SError";
        default:         return "LOWER_EL";
    }
}

u64 exception_handler(u64 vec, u64 esr, u64 elr, u64 far, u64 spsr) {
    g_last_exc.vector = vec; g_last_exc.esr = esr; g_last_exc.elr = elr;
    g_last_exc.far = far; g_last_exc.spsr = spsr;
    g_last_exc_count++;

    puts_("[ERROR] exception: ");
    puts_(exc_kind(vec));
    puts_(" vector="); putdec_(vec);
    puts_("\n");
    log_hex_(L_ERROR, "ESR_EL1 ", esr);
    log_hex_(L_ERROR, "ELR_EL1 ", elr);
    log_hex_(L_ERROR, "FAR_EL1 ", far);
    log_hex_(L_ERROR, "SPSR_EL1", spsr);

    if (vec == 4) {
        log_(L_TEST, "SYNC_EXC_OK");
        return 0;   /* 0 = 恢复上下文继续执行 */
    }
    log_(L_PANIC, "unhandled exception class");
    return 1;       /* 1 = halt */
}

static void trigger_svc(void) {
    log_(L_TEST, "triggering SVC #0");
    __asm__ volatile ("svc #0");
}

/* ---------- 主入口 ---------- */
void kernel_main(void) {
    u64 t0 = cntpct();
    u64 freq = cntfrq();

    log_(L_BOOT, "VOS Native Kernel 0.2");
    log_(L_BOOT, "arch aarch64, EL1, qemu virt");
    puts_("BOOT_OK\n");

    /* 计时 */
    log_hex_(L_INFO, "CNTFRQ_EL0", freq);
    if (!freq) panic_("CNTFRQ_EL0 is zero");
    {
        u64 a = cntpct();
        u64 b = cntpct();
        log_hex_(L_TEST, "CNTPCT_A", a);
        log_hex_(L_TEST, "CNTPCT_B", b);
        if (b >= a) log_(L_TEST, "TIMER_MONOTONIC_OK");
        else log_(L_ERROR, "TIMER_REGRESSION");
    }

    /* 物理页帧 */
    frames_init();
    {
        u64 f1 = frame_alloc(), f2 = frame_alloc(), f3 = frame_alloc();
        log_hex_(L_TEST, "FRAME_1", f1);
        log_hex_(L_TEST, "FRAME_2", f2);
        log_hex_(L_TEST, "FRAME_3", f3);
        if (f1 && f2 && f3 && f1 != f2 && f2 != f3) log_(L_TEST, "FRAME_ALLOC_OK");
        else log_(L_ERROR, "FRAME_ALLOC_FAIL");

        int rc = frame_free(f2);
        if (rc == 0) log_(L_TEST, "FRAME_FREE_OK");
        else log_(L_ERROR, "FRAME_FREE_FAIL");

        int dup = frame_free(f2);
        if (dup == -2) log_(L_TEST, "DOUBLE_FREE_DETECTED");
        else log_(L_ERROR, "DOUBLE_FREE_MISSED");

        int bad = frame_free(0x12345000UL);
        if (bad == -1) log_(L_TEST, "INVALID_FRAME_DETECTED");
        else log_(L_ERROR, "INVALID_FRAME_MISSED");

        /* 重新分配刚释放的帧 */
        u64 again = frame_alloc();
        log_hex_(L_TEST, "FRAME_REUSED", again);
        if (again == f2) log_(L_TEST, "FRAME_REUSE_OK");
        else log_(L_ERROR, "FRAME_REUSE_FAIL");

        /* 耗尽测试：把剩余全部吃掉 */
        while (frame_alloc()) { }
        u64 exhausted = frame_alloc();
        if (exhausted == 0) log_(L_TEST, "FRAME_EXHAUST_DETECTED");
        else log_(L_ERROR, "FRAME_EXHAUST_MISSED");
        log_hex_(L_INFO, "FRAME_USED", frame_used());
        log_hex_(L_INFO, "FRAME_FREE", frame_free_count());
    }

    /* 异常 */
    trigger_svc();
    log_hex_(L_TEST, "EXC_COUNT", g_last_exc_count);
    if (g_last_exc_count == 1) log_(L_TEST, "EXC_VECTOR_OK");
    else log_(L_ERROR, "EXC_VECTOR_FAIL");

    /* F 项：中断控制器未实现 */
    log_(L_WARN, "IRQ_NOT_IMPLEMENTED (no GIC driver yet)");

    log_(L_TEST, "MS_SINCE_BOOT_REPORTED");
    log_hex_(L_INFO, "MS_SINCE_BOOT", ms_since_boot(t0));
    log_(L_BOOT, "KERNEL_0.2_READY");
    for (;;) { __asm__ volatile ("wfe"); }
}
