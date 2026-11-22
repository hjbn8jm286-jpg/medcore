ENTRY(_start)
SECTIONS
{
  . = 0x40000000;
  .text : { *(.text.boot) *(.text*) }
  .rodata : { *(.rodata*) }
  .data : { *(.data*) }
  .pagetables : ALIGN(4096) { *(.pagetables) }
  .bss : ALIGN(4096) {
    __bss_start = .;
    *(.bss*) *(COMMON)
    __bss_end = .;
  }
  . = ALIGN(16);
  . = . + 0x20000;
  stack_top = .;
}
