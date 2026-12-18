#include <stdint.h>

static void swap_i32(int32_t *a, int32_t *b) {
    int32_t tmp = *a;
    *a = *b;
    *b = tmp;
}

static int partition(int32_t arr[], int low, int high) {
    int32_t pivot = arr[high];
    int i = low - 1;
    for (int j = low; j < high; ++j) {
        if (arr[j] <= pivot) {
            ++i;
            swap_i32(&arr[i], &arr[j]);
        }
    }
    swap_i32(&arr[i + 1], &arr[high]);
    return i + 1;
}

static __attribute__((noinline)) void quicksort(int32_t arr[], int low, int high) {
    if (low < high) {
        int p = partition(arr, low, high);
        quicksort(arr, low, p - 1);
        quicksort(arr, p + 1, high);
    }
}

static int check_sorted(const int32_t arr[], const int32_t gold[], int n) {
    for (int i = 0; i < n; ++i) {
        if (arr[i] != gold[i]) return 0;
        if (i > 0 && arr[i - 1] > arr[i]) return 0;
    }
    return 1;
}

int main(void) {
    int32_t a1[16] = { 42, -7, 100, 0, -128, 19, 42, 3, -1, 77, 8, -33, 55, 1, -7, 99 };
    const int32_t g1[16] = { -128, -33, -7, -7, -1, 0, 1, 3, 8, 19, 42, 42, 55, 77, 99, 100 };

    int32_t a2[8] = { 8, 7, 6, 5, 4, 3, 2, 1 };
    const int32_t g2[8] = { 1, 2, 3, 4, 5, 6, 7, 8 };

    int32_t a3[6] = { 5, 5, 5, 5, 5, 5 };
    const int32_t g3[6] = { 5, 5, 5, 5, 5, 5 };

    quicksort(a1, 0, 15);
    if (!check_sorted(a1, g1, 16)) return 1;

    quicksort(a2, 0, 7);
    if (!check_sorted(a2, g2, 8)) return 2;

    quicksort(a3, 0, 5);
    if (!check_sorted(a3, g3, 6)) return 3;

    /* Unsigned comparison test (exercises BLTU/BGEU) */
    volatile uint32_t u1 = 0x80000001U;
    volatile uint32_t u2 = 0x00000005U;
    if (!(u1 > u2) || (u2 > u1)) return 4;

    return 0;
}
