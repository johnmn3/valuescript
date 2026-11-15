/* spectral-norm — Benchmarks Game task, from the published spec.
 * Lane C Track 1 port. Variant: rules-faithful. REFERENCE.
 *
 * Spectral norm of the matrix A[i][j] = 1 / (((i+j)(i+j+1))/2+i+1)
 * by power iteration: u = ones; 10 times { v = A^T A u; u = A^T A v };
 * print sqrt( (u.v) / (v.v) ) at 9 decimals.
 *
 * FLOAT PROTOCOL (the row rule): every port performs the same
 * operations in the same order — naive double loops, j ascending,
 * no parallelism, no fused or reassociated reductions — so the
 * IEEE-double results agree bit for bit where the platform is
 * IEEE-strict. The plan's documented tolerance for this row
 * (|diff| <= 1e-9 relative on the printed value) is the backstop
 * if a cell deviates; deviations are reported in the README, not
 * hidden.
 */
#include <stdio.h>
#include <stdlib.h>
#include <math.h>

static double A(int i, int j) {
    int ij = i + j;
    return 1.0 / (double)((ij * (ij + 1)) / 2 + i + 1);
}

static void multiply_av(const double *v, double *out, int n) {
    for (int i = 0; i < n; i++) {
        double sum = 0.0;
        for (int j = 0; j < n; j++) sum += A(i, j) * v[j];
        out[i] = sum;
    }
}

static void multiply_atv(const double *v, double *out, int n) {
    for (int i = 0; i < n; i++) {
        double sum = 0.0;
        for (int j = 0; j < n; j++) sum += A(j, i) * v[j];
        out[i] = sum;
    }
}

static void multiply_ata_v(const double *v, double *out, double *tmp, int n) {
    multiply_av(v, tmp, n);
    multiply_atv(tmp, out, n);
}

int main(int argc, char **argv) {
    int n = argc > 1 ? atoi(argv[1]) : 5500;
    double *u = (double *)malloc((size_t)n * sizeof(double));
    double *v = (double *)malloc((size_t)n * sizeof(double));
    double *tmp = (double *)malloc((size_t)n * sizeof(double));
    for (int i = 0; i < n; i++) u[i] = 1.0;

    for (int it = 0; it < 10; it++) {
        multiply_ata_v(u, v, tmp, n);
        multiply_ata_v(v, u, tmp, n);
    }

    double uv = 0.0, vv = 0.0;
    for (int i = 0; i < n; i++) {
        uv += u[i] * v[i];
        vv += v[i] * v[i];
    }
    printf("%.9f\n", sqrt(uv / vv));
    free(u); free(v); free(tmp);
    return 0;
}
