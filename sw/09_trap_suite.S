/* 09_trap_suite.S - Comprehensive synchronous trap & CSR suite (RV32I + Zicsr)
 * Covers:
 *  - mcause=11 (ecall) + mstatus.MIE/MPIE stacking & mret restoration
 *  - mcause=2  (illegal instruction: 0x00000000, 0xFFFFFFFF)
 *  - mcause=4  (load address misaligned: LH +1, LW +2)
 *  - mcause=6  (store address misaligned: SH +1, SW +2)
 *  - mcause=0  (instruction address misaligned: JALR target | 2)
 *  - mcause=5  (load access fault at unmapped 0x4000_0000)
 *  - mcause=7  (store access fault at unmapped 0x4000_0000)
 *  - Priority: misaligned load at unmapped 0x4000_0002 -> mcause=4 beats 5
 *  - Rule F1 (CSR RAW interlock) & Rule F2 (rs1=x0 / uimm=0 no-side-effect)
 *  - rd & memory untouched on trapping instructions
 */

    .section .data
    .align 4
trap_scratch:
    .word 0, 0, 0, 0     /* saved t0, t1, t2, t3 */
trap_count:
    .word 0
trap_log:
    .space 12 * 16       /* up to 16 entries of {mcause, mepc, mstatus} */
test_data:
    .word 0xAABBCCDD
    .word 0x11223344

    .section .text
    .align 2
trap_handler_09:
    /* Save t0..t3 using gp-independent la via scratch pointer in t0?
     * We can safely clobber nothing if we swap via mstatus? No mscratch!
     * Use dedicated callee-saved register s11 as scratch base pointer! */
    sw   t0, 0(s11)
    sw   t1, 4(s11)
    sw   t2, 8(s11)

    la   t0, trap_count
    lw   t1, 0(t0)
    addi t2, t1, 1
    sw   t2, 0(t0)

    /* Compute log entry address: trap_log + t1 * 12 */
    slli t2, t1, 3
    slli t0, t1, 2
    add  t2, t2, t0
    la   t0, trap_log
    add  t0, t0, t2

    csrr t1, mcause
    sw   t1, 0(t0)
    csrr t2, mepc
    sw   t2, 4(t0)
    csrr t1, mstatus
    sw   t1, 8(t0)

    /* Synchronous trap: advance mepc by 4 */
    addi t2, t2, 4
    csrw mepc, t2

    lw   t0, 0(s11)
    lw   t1, 4(s11)
    lw   t2, 8(s11)
    mret

    .global main
    .type main, @function
main:
    addi sp, sp, -16
    sw   ra, 12(sp)
    sw   s0, 8(sp)
    sw   s1, 4(sp)
    sw   s11, 0(sp)

    la   s11, trap_scratch
    la   s0, test_data

    /* Install custom trap vector and enable mstatus.MIE (bit 3 = 8) */
    csrr s1, mtvec
    la   t0, trap_handler_09
    csrw mtvec, t0
    csrsi mstatus, 8

    /* 1. ECALL (mcause=11) */
.Lpc_ecall:
    ecall

    /* Verify mstatus.MIE restored to 1 after mret */
    csrr t0, mstatus
    andi t0, t0, 8
    li   a0, 1
    beqz t0, .Ldone

    /* 2. Illegal instruction 0x00000000 (mcause=2) */
.Lpc_ill1:
    .word 0x00000000

    /* 3. Illegal instruction 0xFFFFFFFF (mcause=2) */
.Lpc_ill2:
    .word 0xFFFFFFFF

    /* 4. Load address misaligned: LH +1 and LW +2 (mcause=4) */
    li   t5, 0xCAFEBABE
.Lpc_mis_lh:
    lh   t5, 1(s0)
    li   t6, 0xCAFEBABE
    li   a0, 2
    bne  t5, t6, .Ldone

.Lpc_mis_lw:
    lw   t5, 2(s0)
    li   a0, 3
    bne  t5, t6, .Ldone

    /* 5. Store address misaligned: SH +1 and SW +2 (mcause=6) */
    li   t1, 0xDEADBEEF
.Lpc_mis_sh:
    sh   t1, 1(s0)
.Lpc_mis_sw:
    sw   t1, 2(s0)
    lw   t2, 0(s0)
    li   t6, 0xAABBCCDD
    li   a0, 4
    bne  t2, t6, .Ldone

    /* 6. Instruction address misaligned: JALR to odd-halfword target (mcause=0) */
    la   t0, .Lafter_mis_jalr
    addi t0, t0, 2
    li   t5, 0xCAFEBABE
.Lpc_mis_jalr:
    jalr t5, t0, 0
.Lafter_mis_jalr:
    li   t6, 0xCAFEBABE
    li   a0, 5
    bne  t5, t6, .Ldone

    /* 7. Load access fault on unmapped address 0x4000_0000 (mcause=5) */
    li   t0, 0x40000000
    li   t5, 0xCAFEBABE
.Lpc_ld_fault:
    lw   t5, 0(t0)
    li   a0, 6
    bne  t5, t6, .Ldone

    /* 8. Store access fault on unmapped address 0x4000_0000 (mcause=7) */
.Lpc_st_fault:
    sw   t1, 0(t0)

    /* 9. Priority: misaligned load on unmapped 0x4000_0002 -> mcause=4 beats 5 */
    li   t0, 0x40000002
    li   t5, 0xCAFEBABE
.Lpc_prio:
    lw   t5, 0(t0)
    li   a0, 7
    bne  t5, t6, .Ldone

    /* 10. Rule F1 (RAW CSR interlock) & Rule F2 (zero-mask no-write) */
    li   t0, 0x00001234
    csrw mepc, t0
    csrr t1, mepc        /* 0-apart CSR RAW */
    li   a0, 8
    bne  t1, t0, .Ldone

    li   t0, 0x00005678
    csrw mepc, t0
    nop
    csrr t1, mepc        /* 1-apart CSR RAW */
    li   a0, 9
    bne  t1, t0, .Ldone

    csrr t0, mstatus
    csrrsi t1, mstatus, 0
    csrrci t2, mstatus, 0
    csrrs  t3, mstatus, zero
    csrrc  t4, mstatus, zero
    csrr   t5, mstatus
    li   a0, 10
    bne  t1, t0, .Ldone
    bne  t2, t0, .Ldone
    bne  t3, t0, .Ldone
    bne  t4, t0, .Ldone
    bne  t5, t0, .Ldone

    /* --------------------------------------------------------------------- */
    /* Verify trap_count == 11 and every logged (mcause, mepc) pair           */
    /* --------------------------------------------------------------------- */
    la   t0, trap_count
    lw   t1, 0(t0)
    li   t6, 11
    li   a0, 11
    bne  t1, t6, .Ldone

    la   t0, trap_log

    /* Entry 0: ecall (11) */
    lw   t1, 0(t0)
    lw   t2, 4(t0)
    lw   t3, 8(t0)
    la   t4, .Lpc_ecall
    li   t6, 11
    li   a0, 20
    bne  t1, t6, .Ldone
    bne  t2, t4, .Ldone
    /* On trap entry, MIE=0 (bit3=0) and MPIE=1 (bit7=1) */
    andi t3, t3, 0x88
    li   t6, 0x80
    bne  t3, t6, .Ldone

    /* Entry 1: ill1 (2) */
    lw   t1, 12(t0)
    lw   t2, 16(t0)
    la   t4, .Lpc_ill1
    li   t6, 2
    li   a0, 21
    bne  t1, t6, .Ldone
    bne  t2, t4, .Ldone

    /* Entry 2: ill2 (2) */
    lw   t1, 24(t0)
    lw   t2, 28(t0)
    la   t4, .Lpc_ill2
    li   a0, 22
    bne  t1, t6, .Ldone
    bne  t2, t4, .Ldone

    /* Entry 3: mis_lh (4) */
    lw   t1, 36(t0)
    lw   t2, 40(t0)
    la   t4, .Lpc_mis_lh
    li   t6, 4
    li   a0, 23
    bne  t1, t6, .Ldone
    bne  t2, t4, .Ldone

    /* Entry 4: mis_lw (4) */
    lw   t1, 48(t0)
    lw   t2, 52(t0)
    la   t4, .Lpc_mis_lw
    li   a0, 24
    bne  t1, t6, .Ldone
    bne  t2, t4, .Ldone

    /* Entry 5: mis_sh (6) */
    lw   t1, 60(t0)
    lw   t2, 64(t0)
    la   t4, .Lpc_mis_sh
    li   t6, 6
    li   a0, 25
    bne  t1, t6, .Ldone
    bne  t2, t4, .Ldone

    /* Entry 6: mis_sw (6) */
    lw   t1, 72(t0)
    lw   t2, 76(t0)
    la   t4, .Lpc_mis_sw
    li   a0, 26
    bne  t1, t6, .Ldone
    bne  t2, t4, .Ldone

    /* Entry 7: mis_jalr (0) */
    lw   t1, 84(t0)
    lw   t2, 88(t0)
    la   t4, .Lpc_mis_jalr
    li   t6, 0
    li   a0, 27
    bne  t1, t6, .Ldone
    bne  t2, t4, .Ldone

    /* Entry 8: ld_fault (5) */
    lw   t1, 96(t0)
    lw   t2, 100(t0)
    la   t4, .Lpc_ld_fault
    li   t6, 5
    li   a0, 28
    bne  t1, t6, .Ldone
    bne  t2, t4, .Ldone

    /* Entry 9: st_fault (7) */
    lw   t1, 108(t0)
    lw   t2, 112(t0)
    la   t4, .Lpc_st_fault
    li   t6, 7
    li   a0, 29
    bne  t1, t6, .Ldone
    bne  t2, t4, .Ldone

    /* Entry 10? Wait: trap_count == 11! (0..10 = 11 entries!) */
    /* Wait: let's check entry count! 1 ecall + 2 ill + 2 mis_ld + 2 mis_st + 1 jalr + 2 fault + 1 prio = 11! */
    j    .Lfix_count

.Lfix_count:
    /* Re-verify prio entry (Entry 10) */
    la   t0, trap_log
    lw   t1, 120(t0)
    lw   t2, 124(t0)
    la   t4, .Lpc_prio
    li   t6, 4
    li   a0, 30
    bne  t1, t6, .Ldone
    bne  t2, t4, .Ldone

    /* 11. Option A CSR coverage: mscratch, misa, mtval, mcause SW R/W, mip RO write */
    li   t0, 0x12345678
    csrw mscratch, t0
    csrr t1, mscratch
    li   a0, 31
    bne  t1, t0, .Ldone

    csrr t0, misa
    li   t1, 0x40000100
    li   a0, 32
    bne  t0, t1, .Ldone

    li   t0, 0xA5A55A5A
    csrw mtval, t0
    csrr t1, mtval
    li   a0, 33
    bne  t1, t0, .Ldone
    csrw mtval, zero

    csrr t2, mcause
    li   t0, 0x0000000B
    csrw mcause, t0
    csrr t1, mcause
    li   a0, 34
    bne  t1, t0, .Ldone
    csrw mcause, t2

    csrw mip, zero
    csrw mscratch, zero

    li   a0, 0           /* PASS */

.Ldone:
    csrci mstatus, 8
    csrw  mtvec, s1
    lw    s11, 0(sp)
    lw    s1, 4(sp)
    lw    s0, 8(sp)
    lw    ra, 12(sp)
    addi  sp, sp, 16
    ret
