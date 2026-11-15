/*
 * C counting allocator — LD_PRELOAD interposition.
 *
 * adapter_quality: "exact". Interposes malloc/calloc/realloc/free and the
 * aligned/strdup family, and counts what the program asks for:
 *
 *   requested_bytes  sum of requested sizes (realloc adds only growth)
 *   live_bytes       sum of requested sizes of blocks currently live
 *   alloc_count      number of allocation events (realloc counts as one)
 *
 * The pointer->size table is a fixed open-addressing array in static
 * storage: the hooks themselves never allocate, so there is no recursion.
 * A thread-local guard covers the dlsym bootstrap window, during which
 * calloc is served from a static bootstrap arena and not counted.
 *
 * The measured program reads the counters through mb_reset()/mb_counts()
 * (resolved with dlsym). Counting is process-global and not locked beyond
 * atomic builtins; the conformance pattern is single-threaded, and the
 * runner (Lane A) measures single-threaded regions or accepts the race
 * note in the README.
 */
#define _GNU_SOURCE
#include <stddef.h>
#include <stdint.h>
#include <string.h>
#include <dlfcn.h>

/* ---- counters ------------------------------------------------------- */
static unsigned long long c_requested = 0;
static unsigned long long c_live = 0;
static unsigned long long c_count = 0;

/* ---- pointer -> size table (static, open addressing) ---------------- */
#define TABLE_BITS 20
#define TABLE_SIZE (1u << TABLE_BITS)
static void *table_keys[TABLE_SIZE];
static size_t table_sizes[TABLE_SIZE];

static size_t hash_ptr(void *p) {
    uintptr_t x = (uintptr_t)p;
    x = (x >> 4) * (uintptr_t)0x9E3779B97F4A7C15ULL;
    return (size_t)(x >> (64 - TABLE_BITS));
}

static void table_put(void *p, size_t sz) {
    size_t i = hash_ptr(p);
    while (table_keys[i] != NULL && table_keys[i] != p)
        i = (i + 1) & (TABLE_SIZE - 1);
    if (table_keys[i] == NULL)
        __atomic_add_fetch(&c_live, sz, __ATOMIC_RELAXED);
    else
        __atomic_add_fetch(&c_live, sz - table_sizes[i], __ATOMIC_RELAXED);
    table_keys[i] = p;
    table_sizes[i] = sz;
}

static size_t table_take(void *p) {
    size_t i = hash_ptr(p);
    while (table_keys[i] != NULL) {
        if (table_keys[i] == p) {
            size_t sz = table_sizes[i];
            table_keys[i] = (void *)(uintptr_t)-1; /* tombstone */
            table_sizes[i] = 0;
            __atomic_sub_fetch(&c_live, sz, __ATOMIC_RELAXED);
            return sz;
        }
        i = (i + 1) & (TABLE_SIZE - 1);
    }
    return 0;
}

/* ---- real functions + bootstrap ------------------------------------- */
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

/* ---- interposed functions ------------------------------------------- */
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
        table_put(p, sz);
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
        table_put(p, n * sz);
    }
    return p;
}

void *realloc(void *old, size_t sz) {
    if (bootstrapping) {
        void *p = malloc(sz);
        if (p && old) {
            memcpy(p, old, sz);
        }
        return p;
    }
    size_t oldsz = old ? table_take(old) : 0;
    void *p = real_realloc(old, sz);
    if (p) {
        if (sz > oldsz)
            __atomic_add_fetch(&c_requested, sz - oldsz, __ATOMIC_RELAXED);
        __atomic_add_fetch(&c_count, 1, __ATOMIC_RELAXED);
        table_put(p, sz);
    }
    return p;
}

void free(void *p) {
    if (!p)
        return;
    if ((char *)p >= boot_arena && (char *)p < boot_arena + sizeof(boot_arena))
        return; /* bootstrap block: never really allocated */
    if (bootstrapping) {
        in_hook = 1;
        init_real();
        in_hook = 0;
    }
    table_take(p);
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
        table_put(p, sz);
    }
    return p;
}

int posix_memalign(void **out, size_t align, size_t sz) {
    void *p = memalign(align, sz);
    if (!p)
        return 12; /* ENOMEM */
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

/* ---- snapshot API for the measured program --------------------------- */
void mb_reset(void) {
    c_requested = 0;
    c_live = 0;
    c_count = 0;
    memset(table_keys, 0, sizeof(table_keys));
    memset(table_sizes, 0, sizeof(table_sizes));
}

void mb_counts(unsigned long long *requested, unsigned long long *live,
               unsigned long long *count) {
    if (requested)
        *requested = c_requested;
    if (live)
        *live = c_live;
    if (count)
        *count = c_count;
}
