/*
 * Table-free counting interposer — pilot instrumentation for C cells.
 *
 * Why this exists (measured, membench-pilot STATUS): Lane B's
 * count_alloc.c keeps a fixed 2^20-entry pointer->size table. At
 * binary-trees scale the workload holds ~10^6-10^7 nodes live at
 * once (stretch tree alone: 2^(N+2) nodes), the table saturates, and
 * insertion/free probing collapses — runs that take 12 s unloaded
 * effectively hang. The table version stays the conformance tool in
 * its validated small-pattern domain; this variant counts the same
 * requested-bytes semantics with NO per-pointer state:
 *
 *   requested_bytes  sum of requested sizes (realloc adds growth only)
 *   alloc_count      number of allocation events (realloc counts once)
 *
 * Live bytes are NOT tracked here; the measured program reads its
 * allocator's own in-use figure (glibc mallinfo2 uordblks) at settle
 * points. That keeps this interposer's footprint at three counters —
 * it cannot distort the cell it instruments.
 *
 * The measured program reads counters through mb_reset()/mb_counts()
 * (dlsym), as with Lane B's adapter; mb_counts reports live = 0,
 * meaning "not this interposer's number" — callers use mallinfo2.
 *
 * PRINT VARIANT (count_alloc_print.c): for plain programs that
 * never call mb_counts (e.g. the sawtooth-churn C port), a
 * destructor prints one MBLB line at process exit: cumulative
 * requested bytes + allocation count from the same counters,
 * plus live-at-exit from mallinfo2 uordblks. Same counting
 * semantics, byte-identical totals (the pilot's binary-trees
 * cross-check of the table interposer applies unchanged).
 */
#define _GNU_SOURCE
#include <stddef.h>
#include <stdint.h>
#include <string.h>
#include <dlfcn.h>

static unsigned long long c_requested = 0;
static unsigned long long c_count = 0;

static void *(*real_malloc)(size_t);
static void *(*real_calloc)(size_t, size_t);
static void *(*real_realloc)(void *, size_t);
static void (*real_free)(void *);
static int bootstrapping = 1;
static __thread int in_hook = 0;

static char boot_arena[65536];
static size_t boot_used = 0;

static void init_real(void) {
    real_malloc = dlsym(RTLD_NEXT, "malloc");
    real_calloc = dlsym(RTLD_NEXT, "calloc");
    real_realloc = dlsym(RTLD_NEXT, "realloc");
    real_free = dlsym(RTLD_NEXT, "free");
    bootstrapping = 0;
}

static void *boot_alloc(size_t sz) {
    size_t aligned = (sz + 15) & ~(size_t)15;
    if (boot_used + aligned > sizeof(boot_arena))
        return NULL;
    void *p = boot_arena + boot_used;
    boot_used += aligned;
    return p;
}

/* Without a pointer table, realloc growth needs the old block's size;
 * read it from glibc's chunk header (the word before the user
 * pointer holds chunk size on glibc, low bits are flags). */
static size_t chunk_size_of(void *p) {
    size_t raw = ((size_t *)p)[-1] & ~(size_t)7;
    return raw - sizeof(size_t); /* usable size approx: chunk - header */
}

void *malloc(size_t sz) {
    if (bootstrapping) {
        if (in_hook)
            return boot_alloc(sz);
        in_hook = 1;
        init_real();
        in_hook = 0;
    }
    void *p = real_malloc(sz);
    if (p) {
        __atomic_add_fetch(&c_requested, sz, __ATOMIC_RELAXED);
        __atomic_add_fetch(&c_count, 1, __ATOMIC_RELAXED);
    }
    return p;
}

void *calloc(size_t n, size_t sz) {
    if (bootstrapping) {
        void *p = boot_alloc(n * sz);
        if (p)
            memset(p, 0, n * sz);
        return p;
    }
    void *p = real_calloc(n, sz);
    if (p) {
        __atomic_add_fetch(&c_requested, n * sz, __ATOMIC_RELAXED);
        __atomic_add_fetch(&c_count, 1, __ATOMIC_RELAXED);
    }
    return p;
}

void *realloc(void *old, size_t sz) {
    if (bootstrapping) {
        void *p = malloc(sz);
        if (p && old)
            memcpy(p, old, sz);
        return p;
    }
    size_t oldsz = old ? chunk_size_of(old) : 0;
    void *p = real_realloc(old, sz);
    if (p) {
        if (sz > oldsz)
            __atomic_add_fetch(&c_requested, sz - oldsz, __ATOMIC_RELAXED);
        __atomic_add_fetch(&c_count, 1, __ATOMIC_RELAXED);
    }
    return p;
}

void free(void *p) {
    if (!p)
        return;
    if ((char *)p >= boot_arena && (char *)p < boot_arena + sizeof(boot_arena))
        return;
    if (bootstrapping) {
        in_hook = 1;
        init_real();
        in_hook = 0;
    }
    real_free(p);
}

void *aligned_alloc(size_t align, size_t sz) {
    void *p;
    extern void *memalign(size_t, size_t);
    p = memalign(align, sz);
    return p;
}

void *memalign(size_t align, size_t sz) {
    static void *(*real_memalign)(size_t, size_t);
    if (!real_memalign)
        real_memalign = dlsym(RTLD_NEXT, "memalign");
    void *p = real_memalign(align, sz);
    if (p) {
        __atomic_add_fetch(&c_requested, sz, __ATOMIC_RELAXED);
        __atomic_add_fetch(&c_count, 1, __ATOMIC_RELAXED);
    }
    return p;
}

int posix_memalign(void **out, size_t align, size_t sz) {
    void *p = memalign(align, sz);
    if (!p)
        return 12;
    *out = p;
    return 0;
}

char *strdup(const char *s) {
    size_t n = strlen(s) + 1;
    char *p = malloc(n);
    if (p)
        memcpy(p, s, n);
    return p;
}

char *strndup(const char *s, size_t n) {
    size_t len = strlen(s);
    if (len > n)
        len = n;
    char *p = malloc(len + 1);
    if (p) {
        memcpy(p, s, len);
        p[len] = '\0';
    }
    return p;
}

void mb_reset(void) {
    c_requested = 0;
    c_count = 0;
}

void mb_counts(unsigned long long *requested, unsigned long long *live,
               unsigned long long *count) {
    if (requested)
        *requested = c_requested;
    if (live)
        *live = 0; /* not tracked here; caller uses mallinfo2 */
    if (count)
        *count = c_count;
}

#include <stdio.h>
#include <malloc.h>

__attribute__((destructor))
static void mb_print_at_exit(void) {
    struct mallinfo2 mi = mallinfo2();
    fprintf(stderr,
            "MBLB bytes_allocated=%llu allocations=%llu "
            "live_after_settle_bytes=%llu\n",
            c_requested, c_count,
            (unsigned long long)mi.uordblks);
}
