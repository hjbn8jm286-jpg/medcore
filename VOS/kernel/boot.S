// VOS Native Kernel 0.1 —— ARM64 启动入口（QEMU virt, EL1）
.section .text.boot
.global _start
_start:
    msr     daifset, #0xf          // 关中断
    mrs     x0, mpidr_el1          // 只让 core 0 继续
    and     x0, x0, #0xff
    cbz     x0, 1f
2:  wfe
    b       2b
1:  ldr     x0, =stack_top
    mov     sp, x0
    // 清零 bss
    ldr     x0, =__bss_start
    ldr     x1, =__bss_end
3:  cmp     x0, x1
    b.hs    4f
    str     xzr, [x0], #8
    b       3b
4:  bl      kernel_main
5:  wfe
    b       5b
