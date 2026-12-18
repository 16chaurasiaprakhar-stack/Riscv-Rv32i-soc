OUTPUT_ARCH( "riscv" )
ENTRY(rvtest_entry_point)

SECTIONS
{
  . = 0x80000000;
  .text.init : { *(.text.init) }
  . = ALIGN(64);
  .text : { *(.text) }
  . = ALIGN(64);
  .rodata : { *(.rodata) *(.rodata.*) }
  . = ALIGN(64);
  .data : { *(.data) *(.data.*) }
  .data.string : { *(.data.string) }
  . = ALIGN(64);
  .tohost : { *(.tohost) }
  . = ALIGN(64);
  .bss : { *(.bss) *(COMMON) }
  _end = .;
}
