#include <stdint.h>

/* 4x4 matrix multiply exercising libgcc soft-multiply (__mulsi3) */
static __attribute__((noinline)) void matmul_4x4(
    const int32_t A[4][4],
    const int32_t B[4][4],
    int32_t C[4][4])
{
    for (int i = 0; i < 4; ++i) {
        for (int j = 0; j < 4; ++j) {
            int32_t sum = 0;
            for (int k = 0; k < 4; ++k) {
                sum += A[i][k] * B[k][j];
            }
            C[i][j] = sum;
        }
    }
}

static volatile int32_t mat_A[4][4] = {
    {  1,  -2,   3,  -4 },
    {  5,   6,  -7,   8 },
    { -9,  10,  11, -12 },
    { 13, -14,  15,  16 }
};

static volatile int32_t mat_B[4][4] = {
    {  2,  0, -1,  3 },
    { -4,  5,  6, -2 },
    {  7, -8,  9,  1 },
    { 10, 11, -3,  4 }
};

static const int32_t golden_C[4][4] = {
    {  -9, -78,  26,  -6 },
    {  17, 174, -56,  28 },
    {-101, -170, 204, -84 },
    { 347, -14, -10, 146 }
};

int main(void) {
    int32_t A_local[4][4];
    int32_t B_local[4][4];
    int32_t C_local[4][4];

    for (int i = 0; i < 4; ++i) {
        for (int j = 0; j < 4; ++j) {
            A_local[i][j] = mat_A[i][j];
            B_local[i][j] = mat_B[i][j];
        }
    }

    matmul_4x4(A_local, B_local, C_local);

    for (int i = 0; i < 4; ++i) {
        for (int j = 0; j < 4; ++j) {
            if (C_local[i][j] != golden_C[i][j]) {
                return 1 + i * 4 + j;
            }
        }
    }

    return 0;
}
