#include <stdint.h>

/* Prevent -Os from constant-folding ALU test vectors */
static __attribute__((noinline)) uint32_t op_add(uint32_t a, uint32_t b)  { return a + b; }
static __attribute__((noinline)) uint32_t op_sub(uint32_t a, uint32_t b)  { return a - b; }
static __attribute__((noinline)) uint32_t op_and(uint32_t a, uint32_t b)  { return a & b; }
static __attribute__((noinline)) uint32_t op_or(uint32_t a, uint32_t b)   { return a | b; }
static __attribute__((noinline)) uint32_t op_xor(uint32_t a, uint32_t b)  { return a ^ b; }
static __attribute__((noinline)) uint32_t op_sll(uint32_t a, uint32_t b)  { return a << (b & 31U); }
static __attribute__((noinline)) uint32_t op_srl(uint32_t a, uint32_t b)  { return a >> (b & 31U); }
static __attribute__((noinline)) int32_t  op_sra(int32_t a, uint32_t b)   { return a >> (b & 31U); }
static __attribute__((noinline)) uint32_t op_slt(int32_t a, int32_t b)    { return (a < b) ? 1U : 0U; }
static __attribute__((noinline)) uint32_t op_sltu(uint32_t a, uint32_t b) { return (a < b) ? 1U : 0U; }

static volatile uint32_t v_zero = 0x00000000U;
static volatile uint32_t v_all1 = 0xFFFFFFFFU;
static volatile uint32_t v_smin = 0x80000000U;
static volatile uint32_t v_smax = 0x7FFFFFFFU;
static volatile uint32_t v_pat1 = 0xA5A55A5AU;
static volatile uint32_t v_pat2 = 0x5A5AA5A5U;

int main(void) {
    uint32_t z = v_zero;
    uint32_t f = v_all1;
    uint32_t smin = v_smin;
    uint32_t smax = v_smax;
    uint32_t p1 = v_pat1;
    uint32_t p2 = v_pat2;

    /* ADD / SUB edge cases */
    if (op_add(smax, 1U) != smin) return 1;
    if (op_add(f, 1U) != z) return 2;
    if (op_sub(smin, 1U) != smax) return 3;
    if (op_sub(z, 1U) != f) return 4;
    if (op_add(p1, p2) != 0xFFFFFFFFU) return 5;

    /* Logic ops */
    if (op_and(p1, p2) != 0U) return 6;
    if (op_or(p1, p2) != 0xFFFFFFFFU) return 7;
    if (op_xor(p1, f) != p2) return 8;
    if (op_xor(p1, p1) != 0U) return 9;

    /* Shifts: SLL, SRL, SRA across 0, 1, 15, 31, and masked >=32 */
    if (op_sll(1U, 0U) != 1U) return 10;
    if (op_sll(1U, 31U) != 0x80000000U) return 11;
    if (op_sll(0x12345678U, 36U) != 0x23456780U) return 12; /* shamt & 31 == 4 */
    if (op_srl(0x80000000U, 1U) != 0x40000000U) return 13;
    if (op_srl(0x80000000U, 31U) != 1U) return 14;
    if (op_sra((int32_t)0x80000000U, 1U) != (int32_t)0xC0000000U) return 15;
    if (op_sra((int32_t)0x80000000U, 31U) != (int32_t)0xFFFFFFFFU) return 16;
    if (op_sra((int32_t)0x40000000U, 4U) != (int32_t)0x04000000U) return 17;

    /* SLT vs SLTU */
    if (op_slt((int32_t)0xFFFFFFFFU, 1) != 1U) return 18;
    if (op_sltu(0xFFFFFFFFU, 1U) != 0U) return 19;
    if (op_slt((int32_t)smin, (int32_t)smax) != 1U) return 20;
    if (op_sltu(smin, smax) != 0U) return 21;
    if (op_slt(5, 5) != 0U || op_sltu(5U, 5U) != 0U) return 22;

    /* LUI + ADDI immediate reconstruction & AUIPC range check */
    uint32_t hi_lo = ((p1 & 0xFFFFF000U) + ((p1 & 0x800U) ? 0x1000U : 0U)) + (uint32_t)(int32_t)((int16_t)(p1 << 4) >> 4);
    if (hi_lo != p1) return 23;

    uint32_t pc_here = 0;
    __asm__ volatile ("auipc %0, 0" : "=r"(pc_here));
    if (pc_here < 0x80000000U || pc_here >= 0x80010000U) return 24;

    return 0;
}
