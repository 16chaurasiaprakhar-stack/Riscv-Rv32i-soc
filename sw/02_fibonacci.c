#include <stdint.h>

static __attribute__((noinline)) uint32_t fib_iter(uint32_t n) {
    if (n <= 1U) return n;
    uint32_t a = 0U, b = 1U;
    for (uint32_t i = 2U; i <= n; ++i) {
        uint32_t c = a + b;
        a = b;
        b = c;
    }
    return b;
}

static __attribute__((noinline)) uint32_t fib_rec(uint32_t n) {
    if (n <= 1U) return n;
    return fib_rec(n - 1U) + fib_rec(n - 2U);
}

typedef uint32_t (*fib_fn_t)(uint32_t);
static volatile fib_fn_t fn_iter_ptr = fib_iter;
static volatile fib_fn_t fn_rec_ptr  = fib_rec;

static const uint32_t expected_fib[21] = {
    0U, 1U, 1U, 2U, 3U, 5U, 8U, 13U, 21U, 34U, 55U,
    89U, 144U, 233U, 377U, 610U, 987U, 1597U, 2584U, 4181U, 6765U
};

int main(void) {
    fib_fn_t f_iter = fn_iter_ptr;
    fib_fn_t f_rec  = fn_rec_ptr;

    for (uint32_t n = 0U; n <= 14U; ++n) {
        uint32_t vi = f_iter(n);
        uint32_t vr = f_rec(n);
        if (vi != expected_fib[n]) return (int)(10U + n);
        if (vr != vi) return (int)(40U + n);
    }

    for (uint32_t n = 15U; n <= 20U; ++n) {
        if (f_iter(n) != expected_fib[n]) return (int)(70U + n);
    }

    return 0;
}
