// 最小 MMU 验证 —— 启动 + 开 FP + 调 kernel_main
.section .text.boot
.global _start
_start:
    msr     daifset, #0xf
    mrs     x0, mpidr_el1
    and     x0, x0, #0xff
    cbz     x0, 1f
2:  wfe
    b       2b
1:  ldr     x0, =stack_top
    mov     sp, x0
    ldr     x0, =__bss_start
    ldr     x1, =__bss_end
3:  cmp     x0, x1
    b.hs    4f
    str     xzr, [x0], #8
    b       3b
4:  mrs     x0, cpacr_el1
    orr     x0, x0, #(3 << 20)
    msr     cpacr_el1, x0
    isb
    bl      kernel_main
5:  wfe
    b       5b
