/* VOS Native Kernel 0.1 —— 最小可启动内核：PL011 串口输出 BOOT_OK */
typedef unsigned long u64;

#define PL011_BASE 0x09000000UL
#define PL011_DR   (*(volatile unsigned int *)(PL011_BASE + 0x00))
#define PL011_FR   (*(volatile unsigned int *)(PL011_BASE + 0x18))

static void uart_putc(char c) {
    while (PL011_FR & (1u << 5)) { }   /* TX FIFO full */
    PL011_DR = (unsigned char)c;
}

static void uart_puts(const char *s) {
    while (*s) {
        if (*s == '\n') uart_putc('\r');
        uart_putc(*s++);
    }
}

static void uart_hex(u64 v) {
    static const char *digits = "0123456789abcdef";
    char buf[16];
    int i;
    for (i = 15; i >= 0; i--) { buf[i] = digits[v & 0xf]; v >>= 4; }
    for (i = 0; i < 16; i++) uart_putc(buf[i]);
}

/* 由链接脚本提供 */
extern char __bss_start[];
extern char __bss_end[];
extern char stack_top[];

void kernel_main(void) {
    uart_puts("VOS Native Kernel 0.1\n");
    uart_puts("arch: aarch64\n");
    uart_puts("bss: ");
    uart_hex((u64)__bss_start);
    uart_puts(" .. ");
    uart_hex((u64)__bss_end);
    uart_puts("\nstack_top: ");
    uart_hex((u64)stack_top);
    uart_puts("\n");
    uart_puts("BOOT_OK\n");
    for (;;) { __asm__ volatile ("wfe"); }
}
