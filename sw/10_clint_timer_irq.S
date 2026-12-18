/* 10_clint_timer_irq.S - CLINT timer IRQ, F5 latency sweep & L3 priority test
 * CLINT memory map (0xF000_0000 .. 0xF000_000F):
 *   +0x0: mtime[31:0]
 *   +0x4: mtime[63:32]
 *   +0x8: mtimecmp[31:0]
 *   +0xC: mtimecmp[63:32]
 *
 * Sweeps F5 timer IRQ latency across:
 *   Case 1: Steady-state pipeline (addi stream)
 *   Case 2: Load-use stall window (flush_id_ex injects wb_valid=0)
 *   Case 3: Memory-stall window (lw/sw Wishbone accesses)
 *   Case 4: wb_csr_we holdoff window (IRQ blocked while wb_csr_we=1)
 *   Case 5: L3 simultaneous misaligned load + timer IRQ (exception beats IRQ)
 *   Case 6: Taken Branch (6a) & JALR (6b) + exact-cycle timer IRQ mepc check
 */

    .equ CLINT_BASE,      0xF0000000
    .equ CLINT_MTIME_LO,  0x0
    .equ CLINT_MTIME_HI,  0x4
    .equ CLINT_CMP_LO,    0x8
    .equ CLINT_CMP_HI,    0xC
    .equ TIMER_MCAUSE,    0x80000007

    .section .data
    .align 4
irq_scratch:
    .word 0, 0, 0, 0
irq_count:
    .word 0
irq_log:
    .space 12 * 10       /* 10 entries: {mcause, mepc, mtime_enter} */
f5_latencies:
    .word 0, 0, 0, 0     /* measured (t_enter - t_trigger) for cases 1..4 */
irq_test_buf:
    .word 0x11223344, 0x55667788

    .section .text
    .align 2
irq_handler_10:
    /* Capture mtime_lo immediately on trap entry using s11 as scratch base */
    sw   t0, 0(s11)
    sw   t1, 4(s11)
    sw   t2, 8(s11)
    sw   t3, 12(s11)

    li   t3, CLINT_BASE
    lw   t2, CLINT_MTIME_LO(t3)    /* t_enter */

    la   t0, irq_count
    lw   t1, 0(t0)
    addi t3, t1, 1
    sw   t3, 0(t0)

    /* log_ptr = irq_log + t1 * 12 */
    slli t3, t1, 3
    slli t0, t1, 2
    add  t3, t3, t0
    la   t0, irq_log
    add  t0, t0, t3

    csrr t1, mcause
    sw   t1, 0(t0)
    csrr t3, mepc
    sw   t3, 4(t0)
    sw   t2, 8(t0)

    /* Dispatch on mcause: timer IRQ (MSB=1, code=7) vs misaligned load (4) */
    bltz t1, .Lhandle_timer_irq

    li   t2, 4
    bne  t1, t2, .Lbad_trap

    /* Synchronous misaligned load (Case 5): skip instruction */
    addi t3, t3, 4
    csrw mepc, t3
    j    .Lirq_ret

.Lhandle_timer_irq:
    /* Acknowledge/clear timer IRQ by setting mtimecmp = 0xFFFFFFFF_FFFFFFFF */
    li   t3, CLINT_BASE
    li   t2, -1
    sw   t2, CLINT_CMP_HI(t3)
    sw   t2, CLINT_CMP_LO(t3)

.Lirq_ret:
    lw   t0, 0(s11)
    lw   t1, 4(s11)
    lw   t2, 8(s11)
    lw   t3, 12(s11)
    mret

.Lbad_trap:
    li   a0, 0xBAD
    slli a0, a0, 1
    ori  a0, a0, 1
    la   t0, tohost
    sw   a0, 0(t0)
1:  j    1b

    /* Helper: arm CLINT mtimecmp = current mtime + a0 (delta), returns trigger time in a0 */
    .type arm_timer, @function
arm_timer:
    li   t0, CLINT_BASE
    li   t1, -1
    sw   t1, CLINT_CMP_HI(t0)      /* prevent premature match while updating */
    lw   t2, CLINT_MTIME_HI(t0)
    lw   t3, CLINT_MTIME_LO(t0)
    add  t3, t3, a0
    sltu t4, t3, a0
    add  t2, t2, t4
    sw   t3, CLINT_CMP_LO(t0)
    sw   t2, CLINT_CMP_HI(t0)
    mv   a0, t3
    ret

    .global main
    .type main, @function
main:
    addi sp, sp, -24
    sw   ra, 20(sp)
    sw   s0, 16(sp)
    sw   s1, 12(sp)
    sw   s2, 8(sp)
    sw   s3, 4(sp)
    sw   s11, 0(sp)

    la   s11, irq_scratch
    la   s0, irq_test_buf
    la   s2, f5_latencies

    /* Save mtvec & install irq_handler_10; enable mie.MTIE (0x80) with MIE=0 */
    csrr s1, mtvec
    la   t0, irq_handler_10
    csrw mtvec, t0
    csrci mstatus, 8
    li   t0, 0x80
    csrw mie, t0

    /* --------------------------------------------------------------------- */
    /* Case 1: Steady-state F5 latency (addi stream)                         */
    /* --------------------------------------------------------------------- */
    li   a0, 30
    jal  ra, arm_timer
    mv   s3, a0                    /* s3 = trigger mtime_lo */
    csrsi mstatus, 8               /* enable MIE */
    .rept 64
    addi t0, t0, 1
    .endr
    csrci mstatus, 8

    la   t0, irq_count
    lw   t1, 0(t0)
    li   t6, 1
    li   a0, 1
    bne  t1, t6, .Ldone

    la   t0, irq_log
    lw   t1, 0(t0)
    li   t6, TIMER_MCAUSE
    li   a0, 2
    bne  t1, t6, .Ldone
    lw   t2, 8(t0)                 /* t_enter */
    sub  t3, t2, s3
    sw   t3, 0(s2)                 /* f5_latencies[0] */

    /* --------------------------------------------------------------------- */
    /* Case 2: Load-use stall window                                         */
    /* --------------------------------------------------------------------- */
    li   a0, 30
    jal  ra, arm_timer
    mv   s3, a0
    csrsi mstatus, 8
    li   t2, 40
.Lcase2_loop:
    lw   t0, 0(s0)
    add  t1, t0, t1                /* load-use stall */
    lw   t0, 4(s0)
    xor  t1, t0, t1                /* load-use stall */
    addi t2, t2, -1
    bnez t2, .Lcase2_loop
    csrci mstatus, 8

    la   t0, irq_count
    lw   t1, 0(t0)
    li   t6, 2
    li   a0, 3
    bne  t1, t6, .Ldone

    la   t0, irq_log
    lw   t1, 12(t0)
    li   t6, TIMER_MCAUSE
    li   a0, 4
    bne  t1, t6, .Ldone
    lw   t2, 20(t0)
    sub  t3, t2, s3
    sw   t3, 4(s2)                 /* f5_latencies[1] */

    /* --------------------------------------------------------------------- */
    /* Case 3: Memory-stall / Wishbone access window                         */
    /* --------------------------------------------------------------------- */
    li   a0, 30
    jal  ra, arm_timer
    mv   s3, a0
    csrsi mstatus, 8
    li   t2, 32
    li   t4, CLINT_BASE
.Lcase3_loop:
    sw   t2, 4(s0)
    lw   t0, 4(s0)
    lw   t1, CLINT_MTIME_LO(t4)
    addi t2, t2, -1
    bnez t2, .Lcase3_loop
    csrci mstatus, 8

    la   t0, irq_count
    lw   t1, 0(t0)
    li   t6, 3
    li   a0, 5
    bne  t1, t6, .Ldone

    la   t0, irq_log
    lw   t1, 24(t0)
    li   t6, TIMER_MCAUSE
    li   a0, 6
    bne  t1, t6, .Ldone
    lw   t2, 32(t0)
    sub  t3, t2, s3
    sw   t3, 8(s2)                 /* f5_latencies[2] */

    /* --------------------------------------------------------------------- */
    /* Case 4: wb_csr_we holdoff window                                      */
    /* Set mtimecmp = 0 while MIE=0 so timer_irq_i=1 immediately,            */
    /* then run back-to-back CSR writes where wb_csr_we=1 blocks IRQ.        */
    /* --------------------------------------------------------------------- */
    li   t0, CLINT_BASE
    sw   zero, CLINT_CMP_HI(t0)
    sw   zero, CLINT_CMP_LO(t0)
    lw   s3, CLINT_MTIME_LO(t0)
    li   t4, 0x1888                /* mstatus: MPP=11, MPIE=1, MIE=1 */

    csrsi mstatus, 8               /* wb_csr_we=1, enables MIE on commit */
    csrw  mstatus, t4              /* wb_csr_we=1 -> blocks IRQ */
    csrw  mstatus, t4              /* wb_csr_we=1 -> blocks IRQ */
    csrw  mstatus, t4              /* wb_csr_we=1 -> blocks IRQ */
.Lcase4_first_non_csr:
    addi  t0, zero, 1              /* wb_csr_we=0 -> IRQ MUST fire here! */
.Lcase4_next_pc:
    addi  t0, zero, 2
    csrci mstatus, 8

    la   t0, irq_count
    lw   t1, 0(t0)
    li   t6, 4
    li   a0, 7
    bne  t1, t6, .Ldone

    la   t0, irq_log
    lw   t1, 36(t0)
    lw   t2, 40(t0)                /* mepc */
    lw   t3, 44(t0)                /* t_enter */
    li   t6, TIMER_MCAUSE
    li   a0, 8
    bne  t1, t6, .Ldone
    la   t5, .Lcase4_next_pc       /* wb_next_pc of .Lcase4_first_non_csr */
    li   a0, 9
    bne  t2, t5, .Ldone
    sub  t3, t3, s3
    sw   t3, 12(s2)                /* f5_latencies[3] */

    /* --------------------------------------------------------------------- */
    /* Case 5: L3 simultaneous misaligned load + timer IRQ                   */
    /* Sync exception (mcause=4) MUST beat Timer IRQ (mcause=0x80000007).    */
    /* --------------------------------------------------------------------- */
    li   t0, CLINT_BASE
    sw   zero, CLINT_CMP_HI(t0)
    sw   zero, CLINT_CMP_LO(t0)

    csrsi mstatus, 8               /* commits MIE=1 right as lw reaches WB */
.Lcase5_mis_lw:
    lw    t5, 1(s0)                /* misaligned load in WB when MIE==1 */
.Lcase5_after_lw:
    nop
    nop
    csrci mstatus, 8

    /* Must now have 6 total traps: entry 4 == mcause 4, entry 5 == TIMER_MCAUSE */
    la   t0, irq_count
    lw   t1, 0(t0)
    li   t6, 6
    li   a0, 10
    bne  t1, t6, .Ldone

    la   t0, irq_log
    /* Entry 4: misaligned load */
    lw   t1, 48(t0)
    lw   t2, 52(t0)
    li   t6, 4
    li   a0, 11
    bne  t1, t6, .Ldone
    la   t5, .Lcase5_mis_lw
    li   a0, 12
    bne  t2, t5, .Ldone

    /* Entry 5: timer IRQ immediately after mret */
    lw   t1, 60(t0)
    li   t6, TIMER_MCAUSE
    li   a0, 13
    bne  t1, t6, .Ldone

    /* --------------------------------------------------------------------- */
    /* Case 6a: Taken branch + exact-cycle timer IRQ (mepc == branch target) */
    /* --------------------------------------------------------------------- */
    li   t0, CLINT_BASE
    sw   zero, CLINT_CMP_HI(t0)
    sw   zero, CLINT_CMP_LO(t0)
    li   t4, 0x1888                /* mstatus: MPP=11, MPIE=1, MIE=1 */

    csrsi mstatus, 8               /* wb_csr_we=1, enables MIE on commit */
    csrw  mstatus, t4              /* wb_csr_we=1 -> blocks IRQ */
    csrw  mstatus, t4              /* wb_csr_we=1 -> blocks IRQ */
    csrw  mstatus, t4              /* wb_csr_we=1 -> blocks IRQ */
    beq   zero, zero, .Lcase6a_target
    li    a0, 14
    j     .Ldone
.Lcase6a_target:
    csrci mstatus, 8

    la   t0, irq_count
    lw   t1, 0(t0)
    li   t6, 7
    li   a0, 15
    bne  t1, t6, .Ldone

    la   t0, irq_log
    lw   t1, 72(t0)                /* entry 6 mcause */
    lw   t2, 76(t0)                /* entry 6 mepc */
    li   t6, TIMER_MCAUSE
    li   a0, 16
    bne  t1, t6, .Ldone
    la   t5, .Lcase6a_target
    li   a0, 17
    bne  t2, t5, .Ldone

    /* --------------------------------------------------------------------- */
    /* Case 6b: JALR + exact-cycle timer IRQ (mepc == target, ra == pc+4)    */
    /* --------------------------------------------------------------------- */
    li   t0, CLINT_BASE
    sw   zero, CLINT_CMP_HI(t0)
    sw   zero, CLINT_CMP_LO(t0)
    li   t4, 0x1888
    la   t0, .Lcase6b_target

    csrsi mstatus, 8               /* wb_csr_we=1, enables MIE on commit */
    csrw  mstatus, t4              /* wb_csr_we=1 -> blocks IRQ */
    csrw  mstatus, t4              /* wb_csr_we=1 -> blocks IRQ */
    csrw  mstatus, t4              /* wb_csr_we=1 -> blocks IRQ */
.Lcase6b_jalr:
    jalr  ra, 0(t0)
.Lcase6b_link_ret:
    li    a0, 18
    j     .Ldone
.Lcase6b_target:
    csrci mstatus, 8

    /* Verify ra == .Lcase6b_link_ret (jalr_pc + 4) */
    la   t5, .Lcase6b_link_ret
    li   a0, 19
    bne  ra, t5, .Ldone

    la   t0, irq_count
    lw   t1, 0(t0)
    li   t6, 8
    li   a0, 20
    bne  t1, t6, .Ldone

    la   t0, irq_log
    lw   t1, 84(t0)                /* entry 7 mcause */
    lw   t2, 88(t0)                /* entry 7 mepc */
    li   t6, TIMER_MCAUSE
    li   a0, 21
    bne  t1, t6, .Ldone
    la   t5, .Lcase6b_target
    li   a0, 22
    bne  t2, t5, .Ldone

    /* --------------------------------------------------------------------- */
    /* Case 7: CLINT mtimecmp readback (+0x8/+0xC) & mtime write (+0x0/+0x4)  */
    /* Executed with MIE=0; restores mtimecmp=0xFFFF...FFFF & mtime_hi=0.    */
    /* --------------------------------------------------------------------- */
    li   t0, CLINT_BASE
    li   t1, 0x12345678
    li   t2, 0x00000100
    sw   t1, CLINT_CMP_LO(t0)
    sw   t2, CLINT_CMP_HI(t0)
    lw   t3, CLINT_CMP_LO(t0)
    lw   t4, CLINT_CMP_HI(t0)
    li   a0, 23
    bne  t3, t1, .Ldone
    li   a0, 24
    bne  t4, t2, .Ldone

    li   t5, -1
    sw   t5, CLINT_CMP_HI(t0)
    sw   t5, CLINT_CMP_LO(t0)

    lw   t5, CLINT_MTIME_LO(t0)
    sw   t1, CLINT_MTIME_LO(t0)
    sw   t2, CLINT_MTIME_HI(t0)
    lw   t3, CLINT_MTIME_LO(t0)
    lw   t4, CLINT_MTIME_HI(t0)
    li   a0, 25
    bltu t3, t1, .Ldone
    li   a0, 26
    bne  t4, t2, .Ldone

    sw   zero, CLINT_MTIME_HI(t0)
    sw   t5, CLINT_MTIME_LO(t0)

    li   a0, 0                     /* PASS */

.Ldone:
    csrci mstatus, 8
    csrw  mie, zero
    csrw  mtvec, s1
    lw    s11, 0(sp)
    lw    s3, 4(sp)
    lw    s2, 8(sp)
    lw    s1, 12(sp)
    lw    s0, 16(sp)
    lw    ra, 20(sp)
    addi  sp, sp, 24
    ret
