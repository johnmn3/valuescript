/* eve.region for the wasmtime host. One Route 2 buffer, initialised
 * once (the SharedArrayBuffer starts zero; this calloc is that initial
 * state, not a reuse scrub). Snapshot files are the Route 2 force
 * commit. There is no journal.
 *
 * WASMTIME_REGION_BYTES   buffer size (default 1280 MiB — BASE-18:
 *                         the 64 MiB default gave the same 3-slot wall
 *                         BASE-16 derived on the Node side; 1280 MiB is
 *                         the Node side's BODY_PAGES 20480 geometry,
 *                         79 slots of 16 MiB past the 16 MiB data base)
 * WASMTIME_REGION_SNAP    snapshot directory
 * WASMTIME_REGION_LOAD=1  load that snapshot before the first import
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>
#include <errno.h>
#include <fcntl.h>
#include <unistd.h>
#include <sys/stat.h>
#include <sys/file.h>
#include <pthread.h>
#include <wasmtime.h>

enum {
    HDR = 4096,
    ENTRY = 128,
    MAX_ENTRIES = 120,
    SLOT = 16 * 1024 * 1024,
    SLOT_TABLE = HDR + MAX_ENTRIES * ENTRY,
    MAGIC = 0x32564545
};

static unsigned char *buf;
static size_t buf_len;
static size_t data_base;
static int total_slots;
static _Thread_local unsigned char nameb[64];
static _Thread_local int namelen;
static _Thread_local int64_t last_base, last_len;
static char snap[512];
static int ready;
static int from_wasm_memory;
static wasmtime_sharedmemory_t *region_shared;

void eve_region_use_shared(wasmtime_sharedmemory_t *mem) {
    region_shared = mem;
    from_wasm_memory = 1;
    ready = 0;
}

static void refresh_mem(void) {
    if (!from_wasm_memory || !region_shared) return;
    buf = wasmtime_sharedmemory_data(region_shared);
    buf_len = wasmtime_sharedmemory_data_size(region_shared);
}

static int32_t ld32(size_t off) {
    int32_t v;
    __atomic_load((int32_t *)(buf + off), &v, __ATOMIC_SEQ_CST);
    return v;
}
static void st32(size_t off, int32_t v) {
    __atomic_store((int32_t *)(buf + off), &v, __ATOMIC_SEQ_CST);
}
static int32_t cas32(size_t off, int32_t exp, int32_t repl) {
    __atomic_compare_exchange_n((int32_t *)(buf + off), &exp, repl, 0, __ATOMIC_SEQ_CST, __ATOMIC_SEQ_CST);
    return exp;
}
static int32_t add32(size_t off, int32_t v) {
    return __atomic_fetch_add((int32_t *)(buf + off), v, __ATOMIC_SEQ_CST);
}
static int32_t xchg32(size_t off, int32_t v) {
    return __atomic_exchange_n((int32_t *)(buf + off), v, __ATOMIC_SEQ_CST);
}
static int64_t ld64(size_t off) {
    int64_t v;
    __atomic_load((int64_t *)(buf + off), &v, __ATOMIC_SEQ_CST);
    return v;
}
static void st64(size_t off, int64_t v) {
    __atomic_store((int64_t *)(buf + off), &v, __ATOMIC_SEQ_CST);
}
static int64_t cas64(size_t off, int64_t exp, int64_t repl) {
    __atomic_compare_exchange_n((int64_t *)(buf + off), &exp, repl, 0, __ATOMIC_SEQ_CST, __ATOMIC_SEQ_CST);
    return exp;
}
static int64_t add64(size_t off, int64_t v) {
    return __atomic_fetch_add((int64_t *)(buf + off), v, __ATOMIC_SEQ_CST);
}
static double ld_f64(size_t off) {
    double d;
    memcpy(&d, buf + off, 8);
    return d;
}
static void st_f64(size_t off, double d) { memcpy(buf + off, &d, 8); }

static void lock(size_t off) {
    int32_t zero = 0;
    while (!__atomic_compare_exchange_n((int32_t *)(buf + off), &zero, 1, 0, __ATOMIC_SEQ_CST, __ATOMIC_SEQ_CST))
        zero = 0;
}
static void unlock(size_t off) { st32(off, 0); }

static size_t entry_off(int i) { return HDR + (size_t)i * ENTRY; }
static int count(void) { return ld32(8); }

static void name_at(int i, char *out) {
    size_t e = entry_off(i) + 40;
    int n = 0;
    while (n < 63 && buf[e + n] != 0) { out[n] = (char)buf[e + n]; n++; }
    out[n] = 0;
}
static int find_name(const char *nm) {
    int n = count();
    char cur[64];
    for (int i = 0; i < n; i++) {
        name_at(i, cur);
        if (strcmp(cur, nm) == 0) return i;
    }
    return -1;
}
static void touch(size_t pos) {
    if (pos < data_base) return;
    size_t slot = (pos - data_base) / SLOT;
    int32_t owner = ld32(SLOT_TABLE + slot * 4);
    if (owner > 0) st32(entry_off(owner - 1) + 4, 1);
}

static int64_t do_open(int reserve) {
    char nm[64];
    memcpy(nm, nameb, (size_t)namelen);
    nm[namelen] = 0;
    if (namelen > 63) return -1;
    lock(4);
    int i = find_name(nm);
    if (i < 0) {
        i = count();
        if (i >= MAX_ENTRIES) { unlock(4); return -1; }
        size_t need = (size_t)reserve;
        if (need < SLOT) need = SLOT;
        size_t cap = ((need + SLOT - 1) / SLOT) * SLOT;
        int slot = ld32(20);
        int nslots = (int)(cap / SLOT);
        if (slot + nslots > total_slots) { unlock(4); return -1; }
        for (int k = 0; k < nslots; k++) st32(SLOT_TABLE + (size_t)(slot + k) * 4, i + 1);
        st32(20, slot + nslots);
        size_t e = entry_off(i);
        memcpy(buf + e + 40, nm, (size_t)namelen);
        st_f64(e + 8, (double)reserve);
        st_f64(e + 16, (double)(data_base + (size_t)slot * SLOT));
        st_f64(e + 24, (double)cap);
        st32(e + 4, 1);
        st32(e, 2);
        st32(8, i + 1);
    } else if ((double)reserve > ld_f64(entry_off(i) + 8)) {
        if ((double)reserve > ld_f64(entry_off(i) + 24)) { unlock(4); return -1; }
        st_f64(entry_off(i) + 8, (double)reserve);
        st32(entry_off(i) + 4, 1);
    }
    last_base = (int64_t)ld_f64(entry_off(i) + 16);
    last_len = (int64_t)ld_f64(entry_off(i) + 8);
    unlock(4);
    return last_base;
}

static int ensure(void) {
    if (ready) return 1;
    if (!from_wasm_memory) {
        const char *env = getenv("WASMTIME_REGION_BYTES");
        buf_len = env ? (size_t)strtoull(env, NULL, 10) : (size_t)1280 * 1024 * 1024;
        buf = calloc(1, buf_len);
        if (!buf) return 0;
    }
    if (!buf || buf_len < SLOT * 2) return 0;
    st32(0, MAGIC);
    size_t slots = buf_len / SLOT;
    data_base = SLOT_TABLE + 4 * slots;
    data_base = (data_base + SLOT - 1) / SLOT * SLOT;
    total_slots = (int)((buf_len - data_base) / SLOT);
    const char *s = getenv("WASMTIME_REGION_SNAP");
    if (!s) s = "/tmp/teavm-region-snap";
    snprintf(snap, sizeof snap, "%s", s);
    ready = 1;
    if (getenv("WASMTIME_REGION_LOAD") && getenv("WASMTIME_REGION_LOAD")[0] == '1') {
        /* filled by eve_region_load, called below via a weak path: the
         * import handler calls eve_region_load_if_requested after ensure. */
    }
    return 1;
}

static void write_all(int fd, const void *p, size_t n) {
    const unsigned char *b = p;
    while (n) {
        ssize_t w = write(fd, b, n);
        if (w < 0) { if (errno == EINTR) continue; return; }
        b += w; n -= (size_t)w;
    }
}

static int64_t do_force(void) {
    int n0 = count();
    int any = 0;
    for (int i = 0; i < n0 && !any; i++) any = ld32(entry_off(i) + 4) == 1;
    if (!any) return 0;
    lock(12);
    mkdir(snap, 0777);
    int gen = ld32(16) + 1;
    int n = count();
    int fresh = 0;
    char manifest[65536];
    size_t mp = 0;
    mp += (size_t)snprintf(manifest + mp, sizeof manifest - mp, "{\"gen\":%d,\"windows\":{", gen);
    int first = 1;
    for (int i = 0; i < n; i++) {
        char nm[64];
        name_at(i, nm);
        lock(4);
        int64_t len = (int64_t)ld_f64(entry_off(i) + 8);
        int dirty = xchg32(entry_off(i) + 4, 0) == 1;
        int64_t base = (int64_t)ld_f64(entry_off(i) + 16);
        unlock(4);
        char file[160];
        for (int k = 0; nm[k]; k++) if (nm[k] == '/') nm[k] = '_';
        snprintf(file, sizeof file, "%s.g%d", nm, gen);
        if (dirty) {
            char path[700];
            snprintf(path, sizeof path, "%s/%s", snap, file);
            int fd = open(path, O_CREAT | O_TRUNC | O_WRONLY, 0644);
            if (fd >= 0) {
                write_all(fd, buf + base, (size_t)len);
                fsync(fd);
                close(fd);
            }
            fresh++;
        }
        name_at(i, nm);
        if (!first) mp += (size_t)snprintf(manifest + mp, sizeof manifest - mp, ",");
        first = 0;
        mp += (size_t)snprintf(manifest + mp, sizeof manifest - mp,
                               "\"%s\":{\"file\":\"%s\",\"len\":%lld}", nm, file, (long long)len);
    }
    snprintf(manifest + mp, sizeof manifest - mp, "}}");
    if (fresh > 0) {
        char tmp[700], fin[700];
        snprintf(tmp, sizeof tmp, "%s/manifest.json.tmp", snap);
        snprintf(fin, sizeof fin, "%s/manifest.json", snap);
        int fd = open(tmp, O_CREAT | O_TRUNC | O_WRONLY, 0644);
        if (fd >= 0) {
            size_t L = strlen(manifest);
            write_all(fd, manifest, L);
            fsync(fd);
            close(fd);
            rename(tmp, fin);
        }
        st32(16, gen);
    }
    unlock(12);
    return fresh;
}

/* Very small manifest reader: one window, the shape this probe writes. */
static void do_load(void) {
    char path[700];
    snprintf(path, sizeof path, "%s/manifest.json", snap);
    FILE *f = fopen(path, "rb");
    if (!f) return;
    char text[65536];
    size_t n = fread(text, 1, sizeof text - 1, f);
    text[n] = 0;
    fclose(f);
    char *win = strstr(text, "\"windows\":{");
    if (!win) return;
    win += 11;
    while (*win && *win != '}') {
        if (*win != '"') { win++; continue; }
        win++;
        char nm[64];
        int k = 0;
        while (*win && *win != '"' && k < 63) nm[k++] = *win++;
        nm[k] = 0;
        char *filek = strstr(win, "\"file\":\"");
        char *lenk = strstr(win, "\"len\":");
        if (!filek || !lenk) break;
        filek += 8;
        char file[160];
        k = 0;
        while (*filek && *filek != '"' && k < 159) file[k++] = *filek++;
        file[k] = 0;
        long len = strtol(lenk + 6, NULL, 10);
        namelen = (int)strlen(nm);
        memcpy(nameb, nm, (size_t)namelen);
        int64_t base = do_open((int)len);
        if (base >= 0 && len > 0) {
            char fp[700];
            snprintf(fp, sizeof fp, "%s/%s", snap, file);
            FILE *wf = fopen(fp, "rb");
            if (wf) {
                fread(buf + base, 1, (size_t)len, wf);
                fclose(wf);
            }
        }
        char *next = strchr(lenk, '}');
        if (!next) break;
        win = next + 1;
    }
    int c = count();
    for (int i = 0; i < c; i++) st32(entry_off(i) + 4, 0);
}

static int64_t arg_i64(const wasmtime_val_t *a) {
    if (a->kind == WASMTIME_I64) return a->of.i64;
    if (a->kind == WASMTIME_I32) return a->of.i32;
    return 0;
}
static int32_t arg_i32(const wasmtime_val_t *a) {
    if (a->kind == WASMTIME_I32) return a->of.i32;
    if (a->kind == WASMTIME_I64) return (int32_t)a->of.i64;
    return 0;
}

wasm_trap_t *eve_region_import(const char *name, const wasmtime_val_t *args, size_t nargs,
                               wasmtime_val_t *results, size_t nresults) {
    (void)nargs;
    refresh_mem();
    if (!ensure()) return NULL;
    if (getenv("WASMTIME_REGION_LOAD") && getenv("WASMTIME_REGION_LOAD")[0] == '1' && ld32(8) == 0 && namelen == 0) {
        /* load once, before any open. A second import sees count > 0 or we clear the env. */
        static int loaded;
        if (!loaded) { loaded = 1; do_load(); }
    }
    if (strcmp(name, "name_reset") == 0) { memset(nameb, 0, sizeof nameb); namelen = 0; return NULL; }
    if (strcmp(name, "name_byte") == 0) {
        if (namelen < 63) nameb[namelen++] = (unsigned char)arg_i32(&args[0]);
        return NULL;
    }
    if (strcmp(name, "open") == 0 && nresults) {
        results[0].kind = WASMTIME_I64;
        results[0].of.i64 = do_open(arg_i32(&args[0]));
        return NULL;
    }
    if (strcmp(name, "open_length") == 0 && nresults) {
        results[0].kind = WASMTIME_I64;
        results[0].of.i64 = last_len;
        return NULL;
    }
    if (strcmp(name, "state") == 0 && nresults) {
        char nm[64];
        memcpy(nm, nameb, (size_t)namelen);
        nm[namelen] = 0;
        int i = find_name(nm);
        results[0].kind = WASMTIME_I32;
        results[0].of.i32 = i < 0 ? -1 : ld32(entry_off(i));
        return NULL;
    }
    if (strcmp(name, "force") == 0 && nresults) {
        results[0].kind = WASMTIME_I64;
        results[0].of.i64 = do_force();
        return NULL;
    }
    if (strcmp(name, "i32_load") == 0 && nresults) {
        results[0].kind = WASMTIME_I32;
        results[0].of.i32 = ld32((size_t)arg_i64(&args[0]));
        return NULL;
    }
    if (strcmp(name, "i32_store") == 0) {
        size_t off = (size_t)arg_i64(&args[0]);
        st32(off, arg_i32(&args[1]));
        touch(off);
        return NULL;
    }
    if (strcmp(name, "i32_cas") == 0 && nresults) {
        size_t off = (size_t)arg_i64(&args[0]);
        results[0].kind = WASMTIME_I32;
        results[0].of.i32 = cas32(off, arg_i32(&args[1]), arg_i32(&args[2]));
        touch(off);
        return NULL;
    }
    if (strcmp(name, "i32_add") == 0 && nresults) {
        size_t off = (size_t)arg_i64(&args[0]);
        results[0].kind = WASMTIME_I32;
        results[0].of.i32 = add32(off, arg_i32(&args[1]));
        touch(off);
        return NULL;
    }
    if (strcmp(name, "i32_exchange") == 0 && nresults) {
        size_t off = (size_t)arg_i64(&args[0]);
        results[0].kind = WASMTIME_I32;
        results[0].of.i32 = xchg32(off, arg_i32(&args[1]));
        touch(off);
        return NULL;
    }
    if (strcmp(name, "i64_load") == 0 && nresults) {
        results[0].kind = WASMTIME_I64;
        results[0].of.i64 = ld64((size_t)arg_i64(&args[0]));
        return NULL;
    }
    if (strcmp(name, "i64_store") == 0) {
        size_t off = (size_t)arg_i64(&args[0]);
        st64(off, arg_i64(&args[1]));
        touch(off);
        return NULL;
    }
    if (strcmp(name, "i64_cas") == 0 && nresults) {
        size_t off = (size_t)arg_i64(&args[0]);
        results[0].kind = WASMTIME_I64;
        results[0].of.i64 = cas64(off, arg_i64(&args[1]), arg_i64(&args[2]));
        touch(off);
        return NULL;
    }
    if (strcmp(name, "i64_add") == 0 && nresults) {
        size_t off = (size_t)arg_i64(&args[0]);
        results[0].kind = WASMTIME_I64;
        results[0].of.i64 = add64(off, arg_i64(&args[1]));
        touch(off);
        return NULL;
    }
    if (strcmp(name, "i32_wait") == 0 && nresults) {
        /* One embedder thread. A matching word has no other writer, so
         * the wait is not-equal or timed-out. Node's Atomics.wait is the
         * cross-host path. */
        size_t off = (size_t)arg_i64(&args[0]);
        int exp = arg_i32(&args[1]);
        results[0].kind = WASMTIME_I32;
        results[0].of.i32 = ld32(off) == exp ? 2 : 1;
        return NULL;
    }
    if (strcmp(name, "i32_notify") == 0 && nresults) {
        results[0].kind = WASMTIME_I32;
        results[0].of.i32 = 0;
        return NULL;
    }
    fprintf(stderr, "unhandled import eve.region::%s\n", name);
    return NULL;
}

/* EVJ1 lives in a host file. The bytes are Eve's record format; this
 * is the fd the :teavm adapter writes them through. */
enum { JMAX = 32 };
static int jfd[JMAX];
static _Thread_local unsigned char jname[256];
static _Thread_local int jnamelen;
static pthread_mutex_t jlock = PTHREAD_MUTEX_INITIALIZER;

static void jparent(const char *path) {
    char tmp[256];
    size_t n = strlen(path);
    if (n >= sizeof tmp) return;
    memcpy(tmp, path, n + 1);
    for (size_t i = 1; i < n; i++) {
        if (tmp[i] == '/') {
            tmp[i] = 0;
            mkdir(tmp, 0755);
            tmp[i] = '/';
        }
    }
}

wasm_trap_t *eve_journal_import(const char *name, const wasmtime_val_t *args, size_t nargs,
                                wasmtime_val_t *results, size_t nresults) {
    (void)nargs;
    if (strcmp(name, "name_reset") == 0) { memset(jname, 0, sizeof jname); jnamelen = 0; return NULL; }
    if (strcmp(name, "name_byte") == 0) {
        if (jnamelen < 255) jname[jnamelen++] = (unsigned char)arg_i32(&args[0]);
        return NULL;
    }
    if (strcmp(name, "open") == 0 && nresults) {
        char path[256];
        int n = jnamelen < 255 ? jnamelen : 255;
        memcpy(path, jname, (size_t)n);
        path[n] = 0;
        jparent(path);
        int fd = open(path, O_RDWR | O_CREAT, 0644);
        int id = -1;
        if (fd >= 0) {
            pthread_mutex_lock(&jlock);
            /* Slot 0 is unused so the first guest id is 1, same as the Node
             * host (jnext starts at 1). Ember RESULT #13 printed FD=0 here
             * vs FD=1 on Node even when the journal bytes were correct. */
            for (int i = 1; i < JMAX; i++) if (jfd[i] == 0) { jfd[i] = fd + 1; id = i; break; }
            pthread_mutex_unlock(&jlock);
            if (id < 0) close(fd);
        }
        results[0].kind = WASMTIME_I32;
        results[0].of.i32 = id;
        return NULL;
    }
    if (strcmp(name, "size") == 0 && nresults) {
        int id = arg_i32(&args[0]);
        struct stat st;
        int64_t sz = -1;
        if (id >= 0 && id < JMAX && jfd[id] && fstat(jfd[id] - 1, &st) == 0) sz = (int64_t)st.st_size;
        results[0].kind = WASMTIME_I64;
        results[0].of.i64 = sz;
        return NULL;
    }
    if (strcmp(name, "read_at") == 0 && nresults) {
        int id = arg_i32(&args[0]);
        unsigned char b = 0;
        int r = -1;
        if (id >= 0 && id < JMAX && jfd[id])
            r = (int)pread(jfd[id] - 1, &b, 1, (off_t)arg_i32(&args[1]));
        results[0].kind = WASMTIME_I32;
        results[0].of.i32 = r == 1 ? (int)b : -1;
        return NULL;
    }
    if (strcmp(name, "write_at") == 0) {
        int id = arg_i32(&args[0]);
        unsigned char b = (unsigned char)arg_i32(&args[2]);
        if (id >= 0 && id < JMAX && jfd[id])
            pwrite(jfd[id] - 1, &b, 1, (off_t)arg_i32(&args[1]));
        return NULL;
    }
    if (strcmp(name, "truncate") == 0) {
        int id = arg_i32(&args[0]);
        if (id >= 0 && id < JMAX && jfd[id]) ftruncate(jfd[id] - 1, 0);
        return NULL;
    }
    if (strcmp(name, "force") == 0) {
        int id = arg_i32(&args[0]);
        if (id >= 0 && id < JMAX && jfd[id]) fsync(jfd[id] - 1);
        return NULL;
    }
    if (strcmp(name, "close") == 0) {
        int id = arg_i32(&args[0]);
        if (id >= 0 && id < JMAX && jfd[id]) { close(jfd[id] - 1); jfd[id] = 0; }
        return NULL;
    }
    if (strcmp(name, "lock") == 0) {
        int id = arg_i32(&args[0]);
        if (id >= 0 && id < JMAX && jfd[id]) flock(jfd[id] - 1, LOCK_EX);
        return NULL;
    }
    if (strcmp(name, "unlock") == 0) {
        int id = arg_i32(&args[0]);
        if (id >= 0 && id < JMAX && jfd[id]) flock(jfd[id] - 1, LOCK_UN);
        return NULL;
    }
    fprintf(stderr, "unhandled import eve.journal::%s\n", name);
    return NULL;
}

static _Thread_local unsigned char *body_bytes;
static _Thread_local int body_len;
static _Thread_local const char *body_path_override;

void eve_body_set_path(const char *path) { body_path_override = path; body_bytes = NULL; }

static void load_body(void) {
    if (body_bytes) return;
    const char *path = body_path_override ? body_path_override : getenv("WASMTIME_BODY_FILE");
    if (!path) { body_bytes = (unsigned char *)""; body_len = 0; return; }
    FILE *f = fopen(path, "rb");
    if (!f) { body_bytes = (unsigned char *)""; body_len = 0; return; }
    fseek(f, 0, SEEK_END);
    long n = ftell(f);
    fseek(f, 0, SEEK_SET);
    body_bytes = (unsigned char *)malloc((size_t)n + 1);
    body_len = (int)fread(body_bytes, 1, (size_t)n, f);
    fclose(f);
}

wasm_trap_t *eve_body_import(const char *name, const wasmtime_val_t *args, size_t nargs,
                             wasmtime_val_t *results, size_t nresults) {
    (void)nargs;
    load_body();
    if (strcmp(name, "len") == 0 && nresults) {
        results[0].kind = WASMTIME_I32;
        results[0].of.i32 = body_len;
        return NULL;
    }
    if (strcmp(name, "byte_at") == 0 && nresults) {
        int i = arg_i32(&args[0]);
        results[0].kind = WASMTIME_I32;
        results[0].of.i32 = (i >= 0 && i < body_len) ? body_bytes[i] : 0;
        return NULL;
    }
    fprintf(stderr, "unhandled import eve.body::%s\n", name);
    return NULL;
}
