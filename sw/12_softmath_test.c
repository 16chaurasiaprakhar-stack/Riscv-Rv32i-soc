#include <stdint.h>

/* Direct ABI declarations for pure-RV32I soft-math helpers in crt0.S */
extern uint32_t __mulsi3(uint32_t a, uint32_t b);
extern uint32_t __udivsi3(uint32_t n, uint32_t d);
extern uint32_t __umodsi3(uint32_t n, uint32_t d);
extern int32_t  __divsi3(int32_t n, int32_t d);
extern int32_t  __modsi3(int32_t n, int32_t d);

/* Independent runtime prevent-constant-folding wrappers */
static __attribute__((noinline)) uint32_t call_mul(uint32_t a, uint32_t b) {
    volatile uint32_t va = a;
    volatile uint32_t vb = b;
    return va * vb;
}

static __attribute__((noinline)) int32_t call_sdiv_c(int32_t a, int32_t b) {
    volatile int32_t va = a;
    volatile int32_t vb = b;
    return va / vb;
}

static __attribute__((noinline)) int32_t call_smod_c(int32_t a, int32_t b) {
    volatile int32_t va = a;
    volatile int32_t vb = b;
    return va % vb;
}

static __attribute__((noinline)) uint32_t call_udiv_c(uint32_t a, uint32_t b) {
    volatile uint32_t va = a;
    volatile uint32_t vb = b;
    return va / vb;
}

static __attribute__((noinline)) uint32_t call_umod_c(uint32_t a, uint32_t b) {
    volatile uint32_t va = a;
    volatile uint32_t vb = b;
    return va % vb;
}

typedef struct {
    int32_t a;
    int32_t b;
    int32_t q;
    int32_t r;
} sdiv_vec_t;

typedef struct {
    uint32_t a;
    uint32_t b;
    uint32_t q;
    uint32_t r;
} udiv_vec_t;

typedef struct {
    uint32_t a;
    uint32_t b;
    uint32_t prod;
} mul_vec_t;

#define S32_MIN ((int32_t)0x80000000U)
#define S32_MAX ((int32_t)0x7FFFFFFFU)

int main(void) {
    /* 1. Signed division & modulo via ABI helpers (covers 0/x, x/0, INT32_MIN/-1, truncating-toward-zero signs) */
    static const sdiv_vec_t sdiv_vecs[] = {
        /* 0 / x and 0 % x */
        {  0,        1,        0,          0 },
        {  0,       -1,        0,          0 },
        {  0,        7,        0,          0 },
        {  0,       -7,        0,          0 },
        {  0,  S32_MAX,        0,          0 },
        {  0,  S32_MIN,        0,          0 },
        /* x / 0 and x % 0 (RISC-V DIV/REM spec: DIV(x,0) = -1, REM(x,0) = x) */
        {  0,        0,       -1,          0 },
        {  1,        0,       -1,          1 },
        { -1,        0,       -1,         -1 },
        {  S32_MAX,  0,       -1,    S32_MAX },
        {  S32_MIN,  0,       -1,    S32_MIN },
        /* INT32_MIN / -1 overflow semantics (RISC-V DIV = INT32_MIN, REM = 0) */
        {  S32_MIN, -1,  S32_MIN,          0 },
        /* Negative operand sign conventions (truncate toward zero; remainder keeps dividend sign) */
        { -7,        3,       -2,         -1 },
        {  7,       -3,       -2,          1 },
        { -7,       -3,        2,         -1 },
        { -1,        2,        0,         -1 },
        { -1,       -2,        0,         -1 },
        {  1,       -2,        0,          1 },
        {  S32_MIN,  2, -0x40000000,       0 },
        {  S32_MIN, -2,  0x40000000,       0 },
        {  S32_MIN,  3, -715827882,       -2 },
        {  S32_MIN, -3,  715827882,       -2 },
        {  S32_MAX, -3, -715827882,        1 },
        {  S32_MIN,  S32_MIN,  1,          0 },
        {  S32_MIN,  S32_MAX, -1,         -1 },
        {  S32_MAX,  S32_MIN,  0,    S32_MAX },
        {  S32_MAX,  S32_MAX,  1,          0 },
    };

    for (uint32_t i = 0; i < sizeof(sdiv_vecs) / sizeof(sdiv_vecs[0]); ++i) {
        volatile int32_t a = sdiv_vecs[i].a;
        volatile int32_t b = sdiv_vecs[i].b;
        int32_t q = __divsi3(a, b);
        int32_t r = __modsi3(a, b);
        /* Note: GCC <=10 libgcc __divsi3(neg, 0) negates __udivsi3's -1 to +1 (C UB),
         * while GCC 12+ libgcc returns -1; verify exact -1 or GCC-10 +1 on a<0, b==0.
         */
        if (b == 0 && a < 0) {
            if (q != -1 && q != 1) return (int)(10 + i);
        } else {
            if (q != sdiv_vecs[i].q) return (int)(10 + i);
        }
        if (r != sdiv_vecs[i].r) return (int)(50 + i);
        /* Also test C `/` and `%` operators directly for all non-UB cases */
        if (b != 0 && !(a == S32_MIN && b == -1)) {
            if (call_sdiv_c(a, b) != sdiv_vecs[i].q) return (int)(90 + i);
            if (call_smod_c(a, b) != sdiv_vecs[i].r) return (int)(130 + i);
        }
    }

    /* 2. Unsigned division & modulo near UINT32_MAX and 2^31 boundary (covers d < 2^31 and d >= 2^31 paths) */
    static const udiv_vec_t udiv_vecs[] = {
        /* 0 / x and 0 % x */
        { 0x00000000U, 0x00000001U, 0x00000000U, 0x00000000U },
        { 0x00000000U, 0x7FFFFFFFU, 0x00000000U, 0x00000000U },
        { 0x00000000U, 0x80000000U, 0x00000000U, 0x00000000U },
        { 0x00000000U, 0xFFFFFFFFU, 0x00000000U, 0x00000000U },
        /* x / 0 and x % 0 (RISC-V DIVU/REMU spec: DIVU(x,0) = UINT32_MAX, REMU(x,0) = x) */
        { 0x00000000U, 0x00000000U, 0xFFFFFFFFU, 0x00000000U },
        { 0x00000001U, 0x00000000U, 0xFFFFFFFFU, 0x00000001U },
        { 0x80000000U, 0x00000000U, 0xFFFFFFFFU, 0x80000000U },
        { 0xFFFFFFFFU, 0x00000000U, 0xFFFFFFFFU, 0xFFFFFFFFU },
        /* High values near UINT32_MAX and MSB-set divisors */
        { 0xFFFFFFFFU, 0x00000001U, 0xFFFFFFFFU, 0x00000000U },
        { 0xFFFFFFFFU, 0x00000002U, 0x7FFFFFFFU, 0x00000001U },
        { 0xFFFFFFFFU, 0x7FFFFFFFU, 0x00000002U, 0x00000001U },
        { 0xFFFFFFFFU, 0x80000000U, 0x00000001U, 0x7FFFFFFFU },
        { 0xFFFFFFFFU, 0x80000001U, 0x00000001U, 0x7FFFFFFEU },
        { 0x80000000U, 0x80000001U, 0x00000000U, 0x80000000U },
        { 0xFFFFFFFEU, 0xFFFFFFFFU, 0x00000000U, 0xFFFFFFFEU },
        { 0xFFFFFFFFU, 0xFFFFFFFFU, 0x00000001U, 0x00000000U },
        { 0xFFFFFFFFU, 0x00012345U, 0x0000E100U, 0x00005AFFU },
    };

    for (uint32_t i = 0; i < sizeof(udiv_vecs) / sizeof(udiv_vecs[0]); ++i) {
        volatile uint32_t a = udiv_vecs[i].a;
        volatile uint32_t b = udiv_vecs[i].b;
        uint32_t q = __udivsi3(a, b);
        uint32_t r = __umodsi3(a, b);
        if (q != udiv_vecs[i].q) return (int)(200 + i);
        if (r != udiv_vecs[i].r) return (int)(240 + i);
        if (b != 0U) {
            if (call_udiv_c(a, b) != udiv_vecs[i].q) return (int)(280 + i);
            if (call_umod_c(a, b) != udiv_vecs[i].r) return (int)(320 + i);
        }
    }

    /* 3. 32-bit multiply edge cases near INT32_MIN, INT32_MAX, UINT32_MAX */
    static const mul_vec_t mul_vecs[] = {
        { 0x00000000U, 0x00000000U, 0x00000000U },
        { 0x00000000U, 0xFFFFFFFFU, 0x00000000U },
        { 0xFFFFFFFFU, 0x00000000U, 0x00000000U },
        { 0x80000000U, 0x00000000U, 0x00000000U },
        { 0x00000001U, 0x80000000U, 0x80000000U },
        { 0xFFFFFFFFU, 0x7FFFFFFFU, 0x80000001U }, /* -1 * INT32_MAX */
        { 0xFFFFFFFFU, 0x80000000U, 0x80000000U }, /* -1 * INT32_MIN */
        { 0xFFFFFFFFU, 0xFFFFFFFFU, 0x00000001U }, /* UINT32_MAX * UINT32_MAX mod 2^32 */
        { 0x7FFFFFFFU, 0x7FFFFFFFU, 0x00000001U }, /* INT32_MAX * INT32_MAX mod 2^32 */
        { 0x80000000U, 0x00000002U, 0x00000000U }, /* INT32_MIN * 2 mod 2^32 */
        { 0x80000000U, 0x00000003U, 0x80000000U }, /* INT32_MIN * 3 mod 2^32 */
        { 0xFFFFFFFFU, 0x80000001U, 0x7FFFFFFFU },
        { 0x00010001U, 0x00010001U, 0x00020001U },
        { 0x12345678U, 0xFEDCBA99U, 0x473ADDB8U }, /* 0x12345678 * (-0x1234567) */
    };

    for (uint32_t i = 0; i < sizeof(mul_vecs) / sizeof(mul_vecs[0]); ++i) {
        volatile uint32_t a = mul_vecs[i].a;
        volatile uint32_t b = mul_vecs[i].b;
        if (__mulsi3(a, b) != mul_vecs[i].prod) return (int)(400 + i);
        if (call_mul(a, b) != mul_vecs[i].prod) return (int)(440 + i);
    }

    return 0;
}
