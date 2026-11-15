/* json workload generator — Track 2. Deterministic input for the
 * json-parse-reserialize row.
 *
 * Emits an array of N records (argv[1], default 20000) drawn from
 * the lane's xorshift32 stream (seed 0x12345678):
 *   {"id":I,"name":"S","tags":["T",...],"score":D.DDD,
 *    "active":B,"meta":{"a":I,"b":"C"}}
 * Names/tags come from a fixed syllable set (no characters needing
 * JSON escapes — the subset grammar in ../README.md). Scores are
 * integer thousandths printed at 3 decimals. The generator also
 * prints the aggregates the ports must reproduce: count, id sum,
 * score sum (3 decimals), total name characters, and the FNV-1a/64
 * of the exact bytes emitted (the canonical serialization a
 * correct round trip must reproduce).
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>

static uint32_t s = 0x12345678u;
static uint32_t draw(void) {
    s ^= s << 13; s ^= s >> 17; s ^= s << 5;
    return s;
}

static const char *syllables[] = {
    "ka", "ren", "to", "mi", "sa", "vel", "or", "an", "du", "pe",
    "shi", "cor", "tal", "en", "ru", "bas", "ki", "om", "fer", "al"
};
#define N_SYL 20

static uint64_t fnv = 14695981039346656037ULL;
static void emit(FILE *f, const char *text) {
    fputs(text, f);
    for (const char *p = text; *p; p++) {
        fnv ^= (unsigned char)*p;
        fnv *= 1099511628211ULL;
    }
}

int main(int argc, char **argv) {
    long n = argc > 1 ? atol(argv[1]) : 20000;
    char path[512];
    snprintf(path, sizeof(path), "input-%ld.json", n);
    FILE *f = fopen(path, "wb");
    if (!f) { perror("open"); return 1; }

    long long sum_ids = 0;
    double sum_scores = 0.0;
    long long name_chars = 0;
    char tmp[1024];

    emit(f, "[");
    for (long i = 0; i < n; i++) {
        if (i) emit(f, ",");
        long id = (long)(draw() % 1000000);
        sum_ids += id;

        /* name: 3-6 syllables */
        char name[128] = {0};
        int syl = 3 + (int)(draw() % 4);
        for (int k = 0; k < syl; k++) strcat(name, syllables[draw() % N_SYL]);
        name_chars += (long long)strlen(name);

        /* tags: 0-3 from the same set */
        int ntags = (int)(draw() % 4);
        char tags[256] = {0};
        for (int t = 0; t < ntags; t++) {
            if (t) strcat(tags, ",");
            strcat(tags, "\"");
            strcat(tags, syllables[draw() % N_SYL]);
            strcat(tags, "\"");
        }

        long millis = (long)(draw() % 100000);
        double score = (double)millis / 1000.0;
        sum_scores += score;

        int active = (int)(draw() % 2);
        long meta_a = (long)(draw() % 100);
        char meta_b = (char)('a' + (int)(draw() % 26));

        snprintf(tmp, sizeof(tmp),
                 "{\"id\":%ld,\"name\":\"%s\",\"tags\":[%s],\"score\":%.3f,"
                 "\"active\":%s,\"meta\":{\"a\":%ld,\"b\":\"%c\"}}",
                 id, name, tags, score, active ? "true" : "false",
                 meta_a, meta_b);
        emit(f, tmp);
    }
    emit(f, "]");
    fclose(f);

    printf("file %s\n", path);
    printf("count %ld\n", n);
    printf("sum_ids %lld\n", sum_ids);
    printf("sum_scores %.3f\n", sum_scores);
    printf("name_chars %lld\n", name_chars);
    printf("input_fnv %016llx\n", (unsigned long long)fnv);
    return 0;
}
