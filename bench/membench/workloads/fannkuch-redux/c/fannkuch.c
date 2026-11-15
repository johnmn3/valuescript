/* fannkuch-redux — Track 1 (the brief's last, optional row).
 * Variant: rules-faithful. REFERENCE for this row.
 *
 * The Benchmarks Game task: for the permutations of [1..n]
 * generated in the task's rotation order, repeatedly take the
 * first element k and "flip" the prefix of length k (reverse
 * it) until the first element is 1, counting the flips; report
 * the alternating checksum of the per-permutation flip counts
 * (first permutation positive) and the maximum flips seen.
 *
 * Permutation generation is the task's standard one: an array
 * of rotation counters — at each step, rotate the prefix of
 * length i+1 left by one for the smallest i whose counter has
 * not rolled over.
 *
 * Output (the game's format):
 *   checksum = <n>
 *   Pfannkuchen(<n>) = <maxflips>
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

int main(int argc, char **argv) {
    int n = argc > 1 ? atoi(argv[1]) : 7;
    int *perm = (int *)malloc(sizeof(int) * (size_t)n);
    int *work = (int *)malloc(sizeof(int) * (size_t)n);
    int *count = (int *)calloc((size_t)n, sizeof(int));
    for (int i = 0; i < n; i++) perm[i] = i;

    long checksum = 0;
    int maxflips = 0;
    int sign = 1;
    for (;;) {
        int first = perm[0];
        if (first != 0) {
            memcpy(work, perm, sizeof(int) * (size_t)n);
            int flips = 0;
            int f = first;
            while (f != 0) {
                /* reverse work[0..f] */
                for (int lo = 0, hi = f; lo < hi; lo++, hi--) {
                    int t = work[lo]; work[lo] = work[hi]; work[hi] = t;
                }
                flips++;
                f = work[0];
            }
            checksum += sign * flips;
            if (flips > maxflips) maxflips = flips;
        }
        sign = -sign;

        /* next permutation: rotate prefixes by the counter array */
        int i = 1;
        for (;;) {
            int head = perm[0];
            for (int k = 0; k < i; k++) perm[k] = perm[k + 1];
            perm[i] = head;
            count[i]++;
            if (count[i] <= i) break;
            count[i] = 0;
            i++;
            if (i >= n) {
                printf("checksum = %ld\n", checksum);
                printf("Pfannkuchen(%d) = %d\n", n, maxflips);
                return 0;
            }
        }
    }
}
