/*
 * C adapter conformance pattern.
 *
 * After a warm-up printf (so libc's one-time allocations land before the
 * reset) and mb_reset(), the pattern performs exactly:
 *   1,000 x malloc(4096)  -> requested 4,096,000 B, live 4,096,000 B,
 *                            alloc_count 1,000
 *   free 250 of them      -> live 3,072,000 B
 * Nothing in the measured window allocates through libc (memset and loops
 * only), so the interposer's numbers must match exactly; the stated
 * tolerance is +/-0.1% on bytes and +/-2 on count to absorb a possible
 * one-off lazy libc allocation inside the window on other libc builds.
 */
#define _GNU_SOURCE
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <dlfcn.h>

typedef void (*reset_fn)(void);
typedef void (*counts_fn)(unsigned long long *, unsigned long long *,
                          unsigned long long *);

static double pct_err(unsigned long long got, unsigned long long want) {
    double d = (double)got - (double)want;
    if (d < 0)
        d = -d;
    return d / (double)want * 100.0;
}

int main(void) {
    printf("warmup: stdio initialized before reset\n");
    fflush(stdout);

    reset_fn mb_reset = (reset_fn)dlsym(RTLD_DEFAULT, "mb_reset");
    counts_fn mb_counts = (counts_fn)dlsym(RTLD_DEFAULT, "mb_counts");
    if (!mb_reset || !mb_counts) {
        fprintf(stderr, "mb_* symbols missing — count_alloc.so not preloaded\n");
        return 2;
    }

    enum { N = 1000, SZ = 4096, FREED = 250 };
    static void *blocks[N];

    mb_reset();
    for (int i = 0; i < N; i++) {
        blocks[i] = malloc(SZ);
        if (!blocks[i]) {
            fprintf(stderr, "malloc failed at %d\n", i);
            return 2;
        }
        memset(blocks[i], i & 0xFF, SZ);
    }
    unsigned long long req1, live1, cnt1;
    mb_counts(&req1, &live1, &cnt1);

    for (int i = 0; i < FREED; i++) {
        free(blocks[i]);
        blocks[i] = NULL;
    }
    unsigned long long req2, live2, cnt2;
    mb_counts(&req2, &live2, &cnt2);

    const unsigned long long want_req = (unsigned long long)N * SZ;
    const unsigned long long want_live1 = want_req;
    const unsigned long long want_live2 = (unsigned long long)(N - FREED) * SZ;

    double e_req = pct_err(req1, want_req);
    double e_live1 = pct_err(live1, want_live1);
    double e_live2 = pct_err(live2, want_live2);
    long cnt_err = (long)cnt1 - (long)N;
    if (cnt_err < 0)
        cnt_err = -cnt_err;

    int pass = e_req <= 0.1 && e_live1 <= 0.1 && e_live2 <= 0.1 && cnt_err <= 2;

    printf("{\"adapter\":\"c-counting-allocator\",\"language\":\"c\","
           "\"adapter_quality\":\"exact\","
           "\"alloc_bytes\":%llu,\"alloc_count\":%llu,\"live_bytes\":%llu,"
           "\"conformance\":{\"pattern\":\"1000 x malloc(4096), then free 250\","
           "\"predicted_bytes\":%llu,\"reported_bytes\":%llu,"
           "\"error_pct\":%.4f,\"tolerance_pct\":0.1,"
           "\"live1\":%llu,\"live1_error_pct\":%.4f,"
           "\"live2_after_free250\":%llu,\"live2_predicted\":%llu,\"live2_error_pct\":%.4f,"
           "\"count_error\":%ld,\"count_tolerance\":2,"
           "\"verdict\":\"%s\"},"
           "\"notes\":[\"LD_PRELOAD interposition counts requested sizes, not rounded block sizes\","
           "\"realloc counts growth only; the pattern avoids realloc\"]}\n",
           req1, cnt1, live1, want_req, req1, e_req, live1, e_live1, live2,
           want_live2, e_live2, cnt_err, pass ? "pass" : "fail");
    return pass ? 0 : 1;
}
