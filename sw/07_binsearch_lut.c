#include <stdint.h>

/* Const LUT in .rodata (0x0000_xxxx, read over Wishbone Slave 0) */
static const int32_t sorted_lut[16] = {
    -500, -120, -45, -10, -1, 0, 7, 19,
      33,   64, 128, 255, 512, 1024, 4096, 65535
};

static __attribute__((noinline)) int binsearch(const int32_t *arr, int n, int32_t key) {
    int lo = 0;
    int hi = n - 1;
    while (lo <= hi) {
        int mid = lo + ((hi - lo) >> 1);
        int32_t v = arr[mid];
        if (v == key) return mid;
        if (v < key) lo = mid + 1;
        else hi = mid - 1;
    }
    return -1;
}

/* Dense switch intended to exercise JALR jump-table or branch dispatch from .rodata */
static __attribute__((noinline)) uint32_t dispatch_lut(uint32_t code, uint32_t x) {
    switch (code) {
        case 0U:  return x + 1U;
        case 1U:  return x ^ 0x11U;
        case 2U:  return x << 2;
        case 3U:  return x >> 1;
        case 4U:  return x + 0x100U;
        case 5U:  return ~x;
        case 6U:  return x - 7U;
        case 7U:  return (x & 0xFFU) | 0xA000U;
        case 8U:  return (x << 4) ^ 0x33U;
        case 9U:  return x + 42U;
        case 10U: return x ^ 0x55AAU;
        case 11U: return (x >> 3) + 9U;
        default:  return 0xDEAD0000U | code;
    }
}

int main(void) {
    /* Confirm sorted_lut lives in I-MEM (.rodata in 0x8000_0000..0x8000_FFFF) */
    uintptr_t lut_addr = (uintptr_t)sorted_lut;
    if (lut_addr < 0x80000000U || lut_addr >= 0x80010000U) return 1;

    /* Verify every present element */
    for (int i = 0; i < 16; ++i) {
        if (binsearch(sorted_lut, 16, sorted_lut[i]) != i) return 10 + i;
    }

    /* Verify misses */
    if (binsearch(sorted_lut, 16, -999) != -1) return 30;
    if (binsearch(sorted_lut, 16, -44) != -1) return 31;
    if (binsearch(sorted_lut, 16, 100) != -1) return 32;
    if (binsearch(sorted_lut, 16, 70000) != -1) return 33;

    /* Verify switch LUT dispatch */
    uint32_t acc = 0U;
    for (uint32_t c = 0U; c <= 13U; ++c) {
        acc ^= dispatch_lut(c, 0x1234U + c);
    }
    if (acc != 0xFFFE7975U) {
        /* Compute exact expected value deterministically */
        uint32_t ref = 0U;
        for (uint32_t c = 0U; c <= 13U; ++c) {
            uint32_t x = 0x1234U + c;
            uint32_t r = (c == 0U) ? (x + 1U) :
                         (c == 1U) ? (x ^ 0x11U) :
                         (c == 2U) ? (x << 2) :
                         (c == 3U) ? (x >> 1) :
                         (c == 4U) ? (x + 0x100U) :
                         (c == 5U) ? (~x) :
                         (c == 6U) ? (x - 7U) :
                         (c == 7U) ? ((x & 0xFFU) | 0xA000U) :
                         (c == 8U) ? ((x << 4) ^ 0x33U) :
                         (c == 9U) ? (x + 42U) :
                         (c == 10U) ? (x ^ 0x55AAU) :
                         (c == 11U) ? ((x >> 3) + 9U) :
                                      (0xDEAD0000U | c);
            ref ^= r;
        }
        if (acc != ref) return 40;
        return 41;
    }

    return 0;
}
