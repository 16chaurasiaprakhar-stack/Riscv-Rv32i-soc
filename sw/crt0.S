/* Startup code for rv32i_core (RV32I + Zicsr only)
 * - Resets at PC = 0x8000_0000
 * - Initializes sp = 0x8002_0000, gp, and default mtvec -> _trap_handler (weak)
 * - Copies .data if LMA != VMA, zeroes .bss, calls main()
 * - Writes (ret == 0 ? 1 : (ret << 1) | 1) to tohost and loops forever
 * - Does NOT touch mhartid, misa, mscratch, or ebreak (unsupported by decoder.v)
 */

    .section .text.init, "ax", @progbits
    .global _start
    .type _start, @function
_start:
    /* Initialize stack pointer and global pointer */
    la   sp, _stack_top
    .option push
    .option norelax
    la   gp, __global_pointer$
    .option pop

    /* Clear caller/callee registers for deterministic lockstep state */
    li   ra, 0
    li   tp, 0
    li   t0, 0
    li   t1, 0
    li   t2, 0
    li   s0, 0
    li   s1, 0
    li   a0, 0
    li   a1, 0
    li   a2, 0
    li   a3, 0
    li   a4, 0
    li   a5, 0
    li   a6, 0
    li   a7, 0
    li   s2, 0
    li   s3, 0
    li   s4, 0
    li   s5, 0
    li   s6, 0
    li   s7, 0
    li   s8, 0
    li   s9, 0
    li   s10, 0
    li   s11, 0
    li   t3, 0
    li   t4, 0
    li   t5, 0
    li   t6, 0

    /* Set default trap vector (weakly overridable by ASM trap/IRQ tests) */
    la   t0, _trap_handler
    csrw mtvec, t0

    /* Copy .data if LMA != VMA */
    la   t0, _data_lma
    la   t1, _data_start
    la   t2, _data_end
    beq  t0, t1, .Lbss_init
.Ldata_copy:
    bgeu t1, t2, .Lbss_init
    lw   t3, 0(t0)
    sw   t3, 0(t1)
    addi t0, t0, 4
    addi t1, t1, 4
    j    .Ldata_copy

    /* Zero .bss */
.Lbss_init:
    la   t0, __bss_start
    la   t1, __bss_end
.Lbss_loop:
    bgeu t0, t1, .Lcall_main
    sw   zero, 0(t0)
    addi t0, t0, 4
    j    .Lbss_loop

.Lcall_main:
    li   a0, 0
    li   a1, 0
    jal  ra, main

    /* Encode exit status for tohost: 0 -> 1 (PASS), nonzero -> (ret << 1) | 1 (FAIL) */
    beqz a0, .Lpass
    slli a0, a0, 1
    ori  a0, a0, 1
    j    .Lwrite_tohost
.Lpass:
    li   a0, 1
.Lwrite_tohost:
    la   t0, tohost
    sw   a0, 0(t0)
.Lhalt:
    j    .Lhalt

    /* Default weak trap handler: report unexpected trap as FAIL (never writes 1) */
    .weak _trap_handler
    .align 2
    .type _trap_handler, @function
_trap_handler:
    csrr a0, mcause
    addi a0, a0, 0x100
    slli a0, a0, 1
    ori  a0, a0, 1
    la   t0, tohost
    sw   a0, 0(t0)
.Ltrap_halt:
    j    .Ltrap_halt

    /* Minimal freestanding memcpy / memset / memmove for GCC struct/array init */
    .weak memcpy
    .type memcpy, @function
memcpy:
    mv   t0, a0
    beqz a2, 2f
1:
    lbu  t1, 0(a1)
    sb   t1, 0(t0)
    addi a1, a1, 1
    addi t0, t0, 1
    addi a2, a2, -1
    bnez a2, 1b
2:
    ret

    .weak memset
    .type memset, @function
memset:
    mv   t0, a0
    beqz a2, 2f
1:
    sb   a1, 0(t0)
    addi t0, t0, 1
    addi a2, a2, -1
    bnez a2, 1b
2:
    ret

    .weak memmove
    .type memmove, @function
memmove:
    mv   t0, a0
    beqz a2, 3f
    bltu a0, a1, 1f
    add  t1, t0, a2
    add  t2, a1, a2
2:
    addi t1, t1, -1
    addi t2, t2, -1
    lbu  t3, 0(t2)
    sb   t3, 0(t1)
    addi a2, a2, -1
    bnez a2, 2b
    ret
1:
    lbu  t3, 0(a1)
    sb   t3, 0(t0)
    addi a1, a1, 1
    addi t0, t0, 1
    addi a2, a2, -1
    bnez a2, 1b
3:
    ret

    /* Host communication symbols in D-MEM */
    .section .tohost, "aw", @progbits
    .align 4
    .global tohost
    .global fromhost
tohost:
    .word 0
    .word 0
fromhost:
    .word 0
    .word 0
