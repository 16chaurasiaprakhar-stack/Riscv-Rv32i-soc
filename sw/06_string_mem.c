#include <stdint.h>
#include <stddef.h>

static __attribute__((noinline)) void *my_memcpy(void *dst, const void *src, size_t n) {
    uint8_t *d = (uint8_t *)dst;
    const uint8_t *s = (const uint8_t *)src;
    for (size_t i = 0; i < n; ++i) d[i] = s[i];
    return dst;
}

static __attribute__((noinline)) void *my_memmove(void *dst, const void *src, size_t n) {
    uint8_t *d = (uint8_t *)dst;
    const uint8_t *s = (const uint8_t *)src;
    if (d < s) {
        for (size_t i = 0; i < n; ++i) d[i] = s[i];
    } else if (d > s) {
        for (size_t i = n; i > 0; --i) d[i - 1U] = s[i - 1U];
    }
    return dst;
}

static __attribute__((noinline)) void *my_memset(void *dst, int val, size_t n) {
    uint8_t *d = (uint8_t *)dst;
    for (size_t i = 0; i < n; ++i) d[i] = (uint8_t)val;
    return dst;
}

static __attribute__((noinline)) int my_strcmp(const char *a, const char *b) {
    while (*a && (*a == *b)) {
        ++a;
        ++b;
    }
    return (int)(uint8_t)*a - (int)(uint8_t)*b;
}

static __attribute__((noinline)) int test_byte_half_lanes(void) {
    volatile uint32_t words[2] = { 0x11223344U, 0x80FF7F01U };
    volatile uint8_t  *bp = (volatile uint8_t *)words;
    volatile uint16_t *hp = (volatile uint16_t *)words;
    volatile int8_t   *sbp = (volatile int8_t *)words;
    volatile int16_t  *shp = (volatile int16_t *)words;

    /* LBU across all 4 byte offsets */
    if (bp[0] != 0x44U || bp[1] != 0x33U || bp[2] != 0x22U || bp[3] != 0x11U) return 10;

    /* LB sign-extension across offsets 4..7 */
    if (sbp[4] != 1) return 11;
    if (sbp[5] != 127) return 12;
    if (sbp[6] != -1) return 13;
    if (sbp[7] != -128) return 14;

    /* LH / LHU across halfword offsets */
    if (hp[0] != 0x3344U || hp[1] != 0x1122U) return 15;
    if (hp[2] != 0x7F01U || hp[3] != 0x80FFU) return 16;
    if (shp[2] != 0x7F01 || shp[3] != (int16_t)-32513) return 17;

    /* SB preserves neighboring bytes */
    bp[1] = 0xAAU;
    bp[2] = 0xBBU;
    if (words[0] != 0x11BBAA44U) return 18;

    /* SH preserves neighboring halfword */
    hp[1] = 0xCAFEU;
    if (words[0] != 0xCAFEAA44U) return 19;

    return 0;
}

int main(void) {
    uint8_t buf[32];
    const char *msg = "RV32I_Core_Test";

    my_memset(buf, 0x5A, sizeof(buf));
    for (size_t i = 0; i < sizeof(buf); ++i) {
        if (buf[i] != 0x5AU) return 1;
    }

    my_memcpy(buf, msg, 16U);
    if (my_strcmp((const char *)buf, "RV32I_Core_Test") != 0) return 2;
    if (my_strcmp((const char *)buf, "RV32I_Core_Tesu") >= 0) return 3;
    if (my_strcmp((const char *)buf, "RV32I_Core_Tess") <= 0) return 4;

    /* Overlapping forward & backward memmove */
    my_memmove(buf + 4, buf, 16U);
    if (my_strcmp((const char *)(buf + 4), "RV32I_Core_Test") != 0) return 5;
    my_memmove(buf, buf + 4, 16U);
    if (my_strcmp((const char *)buf, "RV32I_Core_Test") != 0) return 6;

    return test_byte_half_lanes();
}
