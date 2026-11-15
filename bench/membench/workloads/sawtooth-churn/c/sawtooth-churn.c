/* sawtooth-churn — Lane C Track 3 port. Variant: rules-faithful
 * (to the parameter card in ../README.md, also published in the lane
 * STATUS 2026-10-25).
 *
 * Rounds of: burst-allocate short-lived objects from one shared
 * xorshift32 stream, keep a pseudo-random slice (k mod 16 < 3) as the
 * round's retained structure, checksum it, then drop the PREVIOUS
 * round's retained structure whole. The pathology under study must
 * come from the runtime, so every port follows the card's draw order
 * exactly: size draw, payload draws, keep draw.
 */
#include <stdio.h>
#include <stdlib.h>
#include <stdint.h>

static uint32_t rng_state;
static uint32_t next_u32(void) {
    rng_state ^= rng_state << 13;
    rng_state ^= rng_state >> 17;
    rng_state ^= rng_state << 5;
    return rng_state;
}

typedef struct {
    uint32_t n;
    uint32_t *words;
} Obj;

int main(int argc, char *argv[]) {
    const long rounds = (argc > 1) ? atol(argv[1]) : 24;
    const long burst = (argc > 2) ? atol(argv[2]) : 200000;
    rng_state = 0x9E3779B9u;

    Obj *prev = NULL;
    long prev_count = 0;

    for (long r = 0; r < rounds; r++) {
        Obj *retained = (Obj *)malloc(sizeof(Obj) * (size_t)burst);
        long kept = 0;
        long total_words = 0;
        for (long i = 0; i < burst; i++) {
            uint32_t u = next_u32();
            uint32_t c = u % 100;
            uint32_t words;
            if (c < 70)       words = 2 + ((u >> 8) % 3);
            else if (c < 95)  words = 8 + ((u >> 8) % 24);
            else              words = 64 + ((u >> 8) % 64);
            uint32_t *payload = (uint32_t *)malloc(sizeof(uint32_t) * words);
            for (uint32_t j = 0; j < words; j++) payload[j] = next_u32();
            uint32_t k = next_u32();
            if ((k & 15u) < 3u) {           /* k mod 16 < 3 */
                retained[kept].n = words;
                retained[kept].words = payload;
                kept++;
                total_words += words;
            } else {
                free(payload);
            }
        }
        uint32_t h = 2166136261u;
        for (long i = 0; i < kept; i++) {
            for (uint32_t j = 0; j < retained[i].n; j++) {
                h ^= retained[i].words[j];
                h *= 16777619u;
            }
        }
        printf("round %ld retained %ld words %ld checksum %08x\n",
               r, kept, total_words, h);
        /* drop the previous round's retained slice whole */
        for (long i = 0; i < prev_count; i++) free(prev[i].words);
        free(prev);
        prev = retained;
        prev_count = kept;
    }
    for (long i = 0; i < prev_count; i++) free(prev[i].words);
    free(prev);
    printf("done rounds=%ld objects=%ld\n", rounds, rounds * burst);
    return 0;
}
