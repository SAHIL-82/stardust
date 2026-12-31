// Insertion sort of 64 pseudo-random numbers, positive and negative.
// Returns 0 if the result is in order and still holds the same numbers.

#include <stdint.h>

#define N 64

static int32_t a[N];

static void sort(int32_t *v, int n)
{
    for (int i = 1; i < n; i++) {
        const int32_t x = v[i];
        int j = i;
        for (; j > 0 && v[j - 1] > x; j--)
            v[j] = v[j - 1];
        v[j] = x;
    }
}

int main(void)
{
    uint32_t seed = 1, sum = 0;
    for (int i = 0; i < N; i++) {
        seed = seed * 1103515245u + 12345u;
        a[i] = (int32_t)seed;
        sum += seed;
    }

    sort(a, N);

    for (int i = 0; i < N; i++)
        sum -= (uint32_t)a[i];
    if (sum != 0)
        return 1;                 // a number was lost or changed
    for (int i = 1; i < N; i++)
        if (a[i - 1] > a[i])
            return 2;             // not in order
    return 0;
}
