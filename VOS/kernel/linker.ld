/* VOS Native Kernel 0.1 —— QEMU virt 的 RAM 起始 0x40000000 */
ENTRY(_start)
SECTIONS
{
  . = 0x40000000;
  .text : { *(.text.boot) *(.text*) }
  .rodata : { *(.rodata*) }
  .data : { *(.data*) }
  .bss : {
    __bss_start = .;
    *(.bss*) *(COMMON)
    __bss_end = .;
  }
  . = ALIGN(16);
  . = . + 0x40000;       /* 256KB 启动栈 */
  stack_top = .;
}
