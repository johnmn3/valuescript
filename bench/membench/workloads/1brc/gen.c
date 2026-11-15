/* 1brc workload generator — Track 3. Deterministic input for the
 * 1brc same-input references row.
 *
 * The bench's own generate.js draws from Math.random() (a
 * different file every run), so this generator replaces it for
 * the row: the lane's xorshift32 stream (seed 0x9E3779B9) picks
 * the station (draw % 407) and a uniform temperature in integer
 * tenths (draw % 1999 - 999, i.e. -99.9..99.9). The station
 * vocabulary is the bench's own (stations.h, from
 * vs/bench/1brc/stations.js). Output format is the bench's:
 * "Name;T.T\n" per row. The generator prints the row count and
 * the FNV-1a/64 of the exact bytes emitted. */
#include <stdio.h>
#include <stdlib.h>
#include <stdint.h>

#include "stations.h"

static uint32_t s = 0x9E3779B9u;
static uint32_t draw(void) {
    s ^= s << 13; s ^= s >> 17; s ^= s << 5;
    return s;
}

int main(int argc, char **argv) {
    long n = argc > 1 ? atol(argv[1]) : 200000;
    char path[512];
    snprintf(path, sizeof(path), "measurements-%ld.txt", n);
    FILE *f = fopen(path, "wb");
    if (!f) { perror("open"); return 1; }
    uint64_t fnv = 14695981039346656037ULL;
    char line[256];
    for (long i = 0; i < n; i++) {
        const char *name = stations[draw() % N_STATIONS];
        int tenths = (int)(draw() % 1999) - 999;
        int a = tenths < 0 ? -tenths : tenths;
        int len = snprintf(line, sizeof(line), "%s;%s%d.%d\n", name,
                           tenths < 0 ? "-" : "", a / 10, a % 10);
        fwrite(line, 1, (size_t)len, f);
        for (int k = 0; k < len; k++) {
            fnv ^= (unsigned char)line[k];
            fnv *= 1099511628211ULL;
        }
    }
    fclose(f);
    printf("file %s\n", path);
    printf("rows %ld\n", n);
    printf("input_fnv %016llx\n", (unsigned long long)fnv);
    return 0;
}
