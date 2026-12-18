/* Linker script for rv32i_core (RV32I + Zicsr)
 * Memory map (standard RISC-V 0x8000_0000 base for Spike/Sail alignment):
 *   I-MEM (Slave 0, RO): 0x8000_0000 .. 0x8000_FFFF (64 KB) -> .text + .rodata
 *   D-MEM (Slave 1, RW): 0x8001_0000 .. 0x8001_FFFF (64 KB) -> .data + .bss + .tohost + stack
 */

OUTPUT_ARCH("riscv")
ENTRY(_start)

MEMORY
{
    IMEM (rx)  : ORIGIN = 0x80000000, LENGTH = 64K
    DMEM (rwx) : ORIGIN = 0x80010000, LENGTH = 64K
}

SECTIONS
{
    .text : ALIGN(4)
    {
        _text_start = .;
        KEEP(*(.text.init))
        *(.text .text.*)
        . = ALIGN(4);
        _text_end = .;
    } > IMEM

    .rodata : ALIGN(4)
    {
        _rodata_start = .;
        *(.rodata .rodata.* .srodata .srodata.*)
        . = ALIGN(4);
        _rodata_end = .;
    } > IMEM

    .data : ALIGN(4)
    {
        _data_start = .;
        *(.data .data.* .sdata .sdata.*)
        . = ALIGN(4);
        _data_end = .;
    } > DMEM

    _data_lma = LOADADDR(.data);

    .bss (NOLOAD) : ALIGN(4)
    {
        __bss_start = .;
        *(.bss .bss.* .sbss .sbss.*)
        *(COMMON)
        . = ALIGN(4);
        __bss_end = .;
    } > DMEM

    .tohost : ALIGN(16)
    {
        KEEP(*(.tohost))
    } > DMEM

    __global_pointer$ = _data_start + 0x800;
    _stack_top = ORIGIN(DMEM) + LENGTH(DMEM);

    /DISCARD/ :
    {
        *(.comment)
        *(.eh_frame*)
        *(.riscv.attributes)
        *(.note*)
    }
}
