/*
 * DHAT validation pattern: the identical allocation sequence as
 * pattern.c (1,000 x malloc(4096), free 250, exit holding the rest),
 * minus the interposer lookups, so the program runs plainly under
 * valgrind --tool=dhat. DHAT's totals are compared against the
 * interposer's conformance figures (requested 4,096,000 B in 1,000
 * blocks; live after the frees 3,072,000 B in 750 blocks). DHAT counts
 * the whole process, so its totals also carry small loader/stdio
 * allocations; the comparison reports the raw figures and the delta.
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

int main(void) {
    printf("warmup: stdio initialized\n");
    fflush(stdout);

    enum { N = 1000, SZ = 4096, FREED = 250 };
    static void *blocks[N];

    for (int i = 0; i < N; i++) {
        blocks[i] = malloc(SZ);
        if (!blocks[i])
            return 2;
        memset(blocks[i], i & 0xFF, SZ);
    }
    for (int i = 0; i < FREED; i++) {
        free(blocks[i]);
        blocks[i] = NULL;
    }
    printf("pattern done: allocated %d x %d, freed %d, holding %d\n",
           N, SZ, FREED, N - FREED);
    return 0;
}
