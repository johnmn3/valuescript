/* kostya-matmul — Track 2 port of vs/bench/kostya/matmul.js.
 * Lane C. Variant: rules-faithful — the original's algorithm
 * verbatim (flat row-major matrices, B transposed before the
 * multiply, dot products k ascending). REFERENCE for this row.
 *
 * matGen(n, seed): tmp = seed / n / n; m[i][j] = tmp*(i-j)*(i+j)
 * evaluated as ((tmp * (i-j)) * (i+j)).
 * calc(n): n forced even (n>>1<<1); result = c[n/2][n/2] of
 * gen(1.0) x gen(2.0).
 *
 * Output: the center value and the row-major sum of all result
 * elements, both at 10 decimals — the sum catches layout errors
 * the single element would miss. The original's own verification
 * (calc(101) = -18.67 within 0.1) holds for this reference.
 */
#include <stdio.h>
#include <stdlib.h>

static double *mat_gen(int n, double seed) {
    double *m = (double *)malloc((size_t)n * n * sizeof(double));
    double tmp = seed / n / n;
    for (int i = 0; i < n; i++) {
        for (int j = 0; j < n; j++) {
            m[i * n + j] = tmp * (i - j) * (i + j);
        }
    }
    return m;
}

static double *mat_mul(const double *a, const double *b, int n) {
    double *c = (double *)malloc((size_t)n * n * sizeof(double));
    double *bt = (double *)malloc((size_t)n * n * sizeof(double));
    for (int i = 0; i < n; i++) {
        for (int j = 0; j < n; j++) {
            bt[i * n + j] = b[j * n + i];
        }
    }
    for (int i = 0; i < n; i++) {
        int row_a = i * n;
        for (int j = 0; j < n; j++) {
            int row_bt = j * n;
            double sum = 0.0;
            for (int k = 0; k < n; k++) {
                sum += a[row_a + k] * bt[row_bt + k];
            }
            c[row_a + j] = sum;
        }
    }
    free(bt);
    return c;
}

static double calc(int n, double *sum_out) {
    n = n >> 1 << 1;
    double *a = mat_gen(n, 1.0);
    double *b = mat_gen(n, 2.0);
    double *c = mat_mul(a, b, n);
    double sum = 0.0;
    for (int i = 0; i < n * n; i++) sum += c[i];
    *sum_out = sum;
    double center = c[(n / 2) * n + (n / 2)];
    free(a); free(b); free(c);
    return center;
}

int main(int argc, char **argv) {
    int n = argc > 1 ? atoi(argv[1]) : 1500;
    double sum = 0.0;
    double center = calc(n, &sum);
    printf("center %.10f\n", center);
    printf("sum %.10f\n", sum);
    return 0;
}
