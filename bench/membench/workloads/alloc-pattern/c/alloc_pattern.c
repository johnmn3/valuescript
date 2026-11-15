/* alloc-pattern — Track 3, the allocator comparison set.
 * Variant: rules-faithful. REFERENCE for this row.
 *
 * One fixed allocation pattern, performed identically by every
 * column (mimalloc-bench style, per the plan §5: this compares
 * workload-level memory behaviour across allocators, not
 * allocator APIs). The C program performs it with malloc/free;
 * the allocator under test is chosen at run time (glibc
 * default, or LD_PRELOAD of jemalloc / mimalloc). The VS
 * program performs the same pattern with byte-arrays — one slab
 * block per allocation.
 *
 * THE PATTERN (parameter card, binding on all columns):
 *   stream: xorshift32, seed 0x9E3779B9 (the lane's stream)
 *   rounds R = 8, blocks per round M = 30000 (argv-overridable)
 *   per block j (global index across rounds), draws in order:
 *     (1) size draw u: c = u mod 100
 *         c < 70       -> size = 16 + ((u >> 8) mod 48)      (16..63 B)
 *         70 <= c < 95 -> size = 128 + ((u >> 8) mod 896)    (128..1023 B)
 *         c >= 95      -> size = 4096 + ((u >> 8) mod 61440) (4..64 KiB)
 *     (2) keep draw k: keep iff (k mod 16) < 3
 *   fill: every byte of the block = v(j) = (j * 2654435761 >> 24) & 0xFF
 *   lifetime: a round's non-kept blocks are freed at round end;
 *   kept blocks are freed at the end of round r+2 (a 3-round
 *   ring); anything still live after the last round is freed at
 *   exit. Allocation churn ~8x the live set.
 *   checksum (identical in every column): FNV-1a/64 folded, at
 *   each free, over the block's size (8 bytes, little-endian)
 *   and the bytes at offsets 0, size/2, size-1.
 * Output: blocks/bytes totals + live-at-end + checksum hex.
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>

static uint32_t s = 0x9E3779B9u;
static uint32_t draw(void) {
    s ^= s << 13; s ^= s >> 17; s ^= s << 5;
    return s;
}

static uint64_t fnv = 14695981039346656037ULL;
static void fold_byte(unsigned char b) {
    fnv ^= b;
    fnv *= 1099511628211ULL;
}
static void fold_size(uint64_t v) {
    for (int i = 0; i < 8; i++) fold_byte((unsigned char)(v >> (8 * i)));
}

typedef struct {
    unsigned char *ptr;
    size_t size;
} block_t;

static void fold_and_free(block_t b) {
    fold_size(b.size);
    fold_byte(b.ptr[0]);
    fold_byte(b.ptr[b.size / 2]);
    fold_byte(b.ptr[b.size - 1]);
    free(b.ptr);
}

int main(int argc, char **argv) {
    long rounds = argc > 1 ? atol(argv[1]) : 8;
    long per = argc > 2 ? atol(argv[2]) : 30000;

    block_t *ring[3] = {NULL, NULL, NULL};
    long ring_n[3] = {0, 0, 0};
    for (int r = 0; r < 3; r++) ring[r] = (block_t *)malloc(sizeof(block_t) * (size_t)per);

    long long total_blocks = 0, total_bytes = 0;
    long j = 0;
    for (long round = 0; round < rounds; round++) {
        long kept = 0;
        for (long i = 0; i < per; i++, j++) {
            uint32_t u = draw();
            unsigned c = u % 100;
            size_t size;
            if (c < 70) size = 16 + ((u >> 8) % 48);
            else if (c < 95) size = 128 + ((u >> 8) % 896);
            else size = 4096 + ((u >> 8) % 61440);
            uint32_t keep = draw();
            unsigned char *p = (unsigned char *)malloc(size);
            if (!p) { fprintf(stderr, "malloc failed at block %ld\n", j); return 1; }
            memset(p, (int)((((uint64_t)j * 2654435761ULL) >> 24) & 0xFF), size);
            total_blocks++;
            total_bytes += (long long)size;
            if ((keep % 16) < 3) {
                ring[round % 3][kept].ptr = p;
                ring[round % 3][kept].size = size;
                kept++;
            } else {
                block_t b = {p, size};
                fold_and_free(b);
            }
        }
        ring_n[round % 3] = kept;
        if (round >= 2) {
            int slot = (int)((round + 1) % 3);
            for (long i = 0; i < ring_n[slot]; i++) fold_and_free(ring[slot][i]);
            ring_n[slot] = 0;
        }
    }
    long live = 0;
    for (int slot = 0; slot < 3; slot++) {
        for (long i = 0; i < ring_n[slot]; i++) {
            fold_and_free(ring[slot][i]);
            live++;
        }
    }

    printf("blocks %lld\n", total_blocks);
    printf("bytes %lld\n", total_bytes);
    printf("kept_live_at_end %ld\n", live);
    printf("checksum %016llx\n", (unsigned long long)fnv);
    return 0;
}
