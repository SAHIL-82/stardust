// 8x8 integer matrix multiply, C = A * B.
// Returns 0 if the result is right.

#include <stdint.h>

#define N 8

static int32_t a[N][N], b[N][N], c[N][N];

static void matmul(void)
{
    for (int i = 0; i < N; i++)
        for (int j = 0; j < N; j++) {
            int32_t sum = 0;
            for (int k = 0; k < N; k++)
                sum += a[i][k] * b[k][j];
            c[i][j] = sum;
        }
}

// out = m * v
static void apply(int32_t m[N][N], const int32_t *v, int32_t *out)
{
    for (int i = 0; i < N; i++) {
        int32_t sum = 0;
        for (int j = 0; j < N; j++)
            sum += m[i][j] * v[j];
        out[i] = sum;
    }
}

int main(void)
{
    int32_t x[N], bx[N], abx[N], cx[N];

    for (int i = 0; i < N; i++) {
        x[i] = i + 1;
        for (int j = 0; j < N; j++) {
            a[i][j] = i * N + j - 30;
            b[i][j] = 7 * i - 5 * j + 3;
        }
    }

    matmul();

    // If C = A * B, then C * x and A * (B * x) are the same for any vector x.
    apply(b, x, bx);
    apply(a, bx, abx);
    apply(c, x, cx);
    for (int i = 0; i < N; i++)
        if (abx[i] != cx[i])
            return 1;
    return 0;
}
