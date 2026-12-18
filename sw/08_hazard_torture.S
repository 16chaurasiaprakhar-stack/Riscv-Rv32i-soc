/* 08_hazard_torture.S - Pipeline hazard & forwarding torture test (RV32I + Zicsr)
 * Covers:
 *  - L1 simultaneous FWD_EX + FWD_MEM (both rs1=MEM/rs2=EX and rs1=EX/rs2=MEM)
 *  - WB_SRC_CSR forwarding (0-apart, 1-apart, 2-apart regfile WB bypass)
 *  - WB_SRC_PC4 forwarding (0-apart, 1-apart, 2-apart regfile WB bypass)
 *  - Load-use stalls across ALL 5 load widths (LB, LBU, LH, LHU, LW)
 *    into ALU rs1/rs2/both, Branch, Store data, and JALR
 *  - x0 non-forwarding (ALU and LW targeting x0)
 *  - Branch taken/not-taken preceded by ALU, Load, JAL, CSR, Store
 */

    .section .data
    .align 4
hz_buf:
    .word 0x80017F80   /* +0: bytes 80, 7F, 01, 80 */
    .word 0x12345678   /* +4 */
    .word 0x00000000   /* +8 */
    .word 0x00000000   /* +12 */

    .section .text
    .global main
    .type main, @function
main:
    addi sp, sp, -16
    sw   ra, 12(sp)
    sw   s0, 8(sp)
    sw   s1, 4(sp)

    la   s0, hz_buf
    li   s1, 0           /* diagnostic pass bitmap */

    /* --------------------------------------------------------------------- */
    /* 1. L1 simultaneous FWD_EX + FWD_MEM                                   */
    /* --------------------------------------------------------------------- */
    li   t0, 10
    li   t1, 20
    li   t2, 30
    add  t3, t0, t1      /* t3 = 30 -> in WB when t5 in EX (FWD_MEM) */
    add  t4, t1, t2      /* t4 = 50 -> in MEM when t5 in EX (FWD_EX) */
    add  t5, t3, t4      /* t5 = 80 (rs1=FWD_MEM, rs2=FWD_EX) */
    li   t6, 80
    li   a0, 1
    bne  t5, t6, .Ldone

    add  t3, t0, t2      /* t3 = 40 -> FWD_MEM */
    add  t4, t0, t1      /* t4 = 30 -> FWD_EX */
    sub  t5, t4, t3      /* t5 = -10 (rs1=FWD_EX, rs2=FWD_MEM) */
    li   t6, -10
    li   a0, 2
    bne  t5, t6, .Ldone
    ori  s1, s1, 0x01

    /* --------------------------------------------------------------------- */
    /* 2. WB_SRC_CSR forwarding (0-apart, 1-apart, 2-apart WB bypass)        */
    /* --------------------------------------------------------------------- */
    csrr t5, mtvec       /* save default mtvec */
    li   t0, 0x00012000
    csrw mtvec, t0
    li   t1, 0x00012004
    csrrw t2, mtvec, t1  /* t2 = 0x00012000 */
    addi t3, t2, 1       /* 0-apart -> FWD_EX */
    li   t6, 0x00012001
    li   a0, 3
    bne  t3, t6, .Lrestore_mtvec_fail

    csrrw t2, mtvec, t0  /* t2 = 0x00012004 */
    nop
    addi t3, t2, 2       /* 1-apart -> FWD_MEM */
    li   t6, 0x00012006
    li   a0, 4
    bne  t3, t6, .Lrestore_mtvec_fail

    csrr t2, mtvec       /* t2 = 0x00012000 */
    nop
    nop
    addi t3, t2, 3       /* 2-apart -> regfile WB bypass */
    li   t6, 0x00012003
    li   a0, 5
    bne  t3, t6, .Lrestore_mtvec_fail

    csrw mtvec, t5       /* restore default mtvec */
    ori  s1, s1, 0x02

    /* --------------------------------------------------------------------- */
    /* 3. WB_SRC_PC4 forwarding (0-apart, 1-apart, 2-apart WB bypass)        */
    /* --------------------------------------------------------------------- */
    li   t6, 8
    auipc t0, 0
    jal  t1, .Lpc4_a
.Lpc4_a:
    sub  t2, t1, t0      /* 0-apart FWD_EX */
    li   a0, 6
    bne  t2, t6, .Ldone

    auipc t0, 0
    jal  t1, .Lpc4_b
.Lpc4_b:
    nop
    sub  t2, t1, t0      /* 1-apart FWD_MEM */
    li   a0, 7
    bne  t2, t6, .Ldone

    auipc t0, 0
    jal  t1, .Lpc4_c
.Lpc4_c:
    nop
    nop
    sub  t2, t1, t0      /* 2-apart WB bypass */
    li   a0, 8
    bne  t2, t6, .Ldone
    ori  s1, s1, 0x04

    /* --------------------------------------------------------------------- */
    /* 4. Load-use stalls across LB, LBU, LH, LHU, LW                        */
    /* --------------------------------------------------------------------- */
    lb   t0, 0(s0)       /* -128 (0xFFFFFF80) */
    addi t1, t0, 128     /* load-use rs1 */
    li   a0, 9
    bnez t1, .Ldone

    lbu  t0, 0(s0)       /* 0x00000080 */
    addi t1, zero, 1
    add  t2, t1, t0      /* load-use rs2 -> 0x81 */
    li   t6, 0x81
    li   a0, 10
    bne  t2, t6, .Ldone

    lh   t0, 2(s0)       /* -32767 (0xFFFF8001) */
    addi t1, t0, 1       /* -> 0xFFFF8002 */
    li   t6, -32766
    li   a0, 11
    bne  t1, t6, .Ldone

    lhu  t0, 2(s0)       /* 0x00008001 */
    addi t1, t0, 1       /* -> 0x00008002 */
    li   t6, 0x8002
    li   a0, 12
    bne  t1, t6, .Ldone

    lw   t0, 4(s0)       /* 0x12345678 */
    add  t1, t0, t0      /* load-use both rs1 & rs2 -> 0x2468ACF0 */
    li   t6, 0x2468ACF0
    li   a0, 13
    bne  t1, t6, .Ldone

    /* Load-use into branch */
    lw   t0, 4(s0)
    li   t6, 0x12345678
    li   a0, 14
    bne  t0, t6, .Ldone

    /* Load-use into store data */
    lw   t0, 4(s0)
    sw   t0, 12(s0)
    lw   t1, 12(s0)
    li   a0, 15
    bne  t1, t6, .Ldone

    /* Load-use into JALR */
    la   t1, .Ljalr_ok
    sw   t1, 8(s0)
    lw   t0, 8(s0)
    jalr t2, t0, 0
    li   a0, 16
    j    .Ldone
.Ljalr_ok:
    ori  s1, s1, 0x08

    /* --------------------------------------------------------------------- */
    /* 5. x0 non-forwarding & branch x preceding-inst matrix                 */
    /* --------------------------------------------------------------------- */
    li   t0, 0x1234
    li   t1, 0x5678
    add  zero, t0, t1
    add  t2, zero, zero
    li   a0, 17
    bnez t2, .Ldone

    lw   zero, 4(s0)
    addi t2, zero, 5
    li   t6, 5
    li   a0, 18
    bne  t2, t6, .Ldone

    /* Branch taken/not-taken preceded by ALU, Load, JAL, CSR, Store */
    li   t0, 1
    li   t1, 2
    add  t2, t0, t1
    beq  t2, t0, .Lfail_19   /* ALU -> Branch not-taken */
    add  t2, t0, t1
    bne  t2, t0, .Lbr_alu_t  /* ALU -> Branch taken */
.Lfail_19:
    li   a0, 19
    j    .Ldone
.Lbr_alu_t:

    lw   t2, 4(s0)
    beq  t2, zero, .Lfail_20 /* Load -> Branch not-taken */
    lw   t2, 4(s0)
    bne  t2, zero, .Lbr_ld_t /* Load -> Branch taken */
.Lfail_20:
    li   a0, 20
    j    .Ldone
.Lbr_ld_t:

    jal  t2, .Lbr_jal_1
.Lbr_jal_1:
    beq  t2, zero, .Lfail_21 /* JAL -> Branch not-taken */
    jal  t2, .Lbr_jal_2
.Lbr_jal_2:
    bne  t2, zero, .Lbr_jal_t /* JAL -> Branch taken */
.Lfail_21:
    li   a0, 21
    j    .Ldone
.Lbr_jal_t:

    csrr t2, mtvec
    beq  t2, zero, .Lfail_22 /* CSR -> Branch not-taken (if mtvec!=0; fallback ok) */
    j    .Lbr_csr_2
.Lfail_22:
    li   a0, 22
    j    .Ldone
.Lbr_csr_2:
    csrr t2, mtvec
    bne  t2, t0, .Lbr_csr_t  /* CSR -> Branch taken */
    li   a0, 22
    j    .Ldone
.Lbr_csr_t:

    sw   t0, 8(s0)
    beq  t0, t1, .Lfail_23   /* Store -> Branch not-taken */
    sw   t0, 8(s0)
    bne  t0, t1, .Lbr_st_t   /* Store -> Branch taken */
.Lfail_23:
    li   a0, 23
    j    .Ldone
.Lbr_st_t:

    ori  s1, s1, 0x10
    li   t6, 0x1F
    li   a0, 24
    bne  s1, t6, .Ldone

    li   a0, 0               /* PASS */
    j    .Ldone

.Lrestore_mtvec_fail:
    csrw mtvec, t5

.Ldone:
    lw   s1, 4(sp)
    lw   s0, 8(sp)
    lw   ra, 12(sp)
    addi sp, sp, 16
    ret
