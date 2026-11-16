/* vs-mesh — the mesh host in C: a thread-transformed VS program on N OS threads over one shared memory.
 *
 *   vs-mesh <module.threads.wasm> [--workers N] [--no-alloc-id] [-- program args...]
 *
 * The same host as vs/term/hosts/wasmtime/vs-mesh (vs_mesh_host.py: the protocol, the exit codes, the crash lines and
 * every switch are written out there, and this file keeps to them line for line — vs/test-hosts/wasmtime/
 * mesh_host_test.py runs one set of cases over both). That one needs nothing built and stays the default. This one
 * exists for the start it does not pay: an interpreter, `ctypes` and the engine's library loaded at run time are
 * ~17 ms of every run on the Python host after everything else there was cut (MEASURED 2026-11-15, an idle 4-core
 * box; the figures are in vs/specs/fold-fix/hostcost/README.md), and a run of a compiled program is short enough for
 * that to be a third of it.
 *
 * C over the PREBUILT libwasmtime of wasmtime 45.0.1 (the c-api release tarball; no Rust build), built by ./build
 * beside vs-embed. Host glue only: it makes the one shared memory (the sidecar's limits, grown to hold the TCB) and
 * the one compiled module, an instance for main and one for each worker — made and stamped one after another by
 * main's thread, before any wasm of the program runs — then `vs_thread_init(N)`, the workers' threads (each calls
 * `vs_worker_loop(tcb, w)`), `_start`, `vs_mesh_shutdown`, a short grace for the workers, and main's exit code.
 * It decides nothing a program means.
 *
 * The exit code: main's (proc_exit), 134 for a wasm trap (the CLI's), 1 for a host error or a worker failure; a
 * failure's line on stderr starts `vs-mesh: crash:`.
 *
 * The compiled module is mapped from a file this host keeps in the user's cache directory when it has one for the
 * module's stamp (aot_path), else compiled through the engine's compile cache and kept. VS_MESH_NO_AOT=1 compiles
 * every time; VS_MESH_NO_CACHE=1 leaves the engine's cache off. VS_MESH_OPT, VS_MESH_PROFILER, VS_MESH_MMAP (the
 * eve-mmap doorbell's MAP-RANGE), VS_MESH_STATS, VS_MESH_TALLY_STATS, VS_MESH_ALLOC_TRACE and VS_MESH_TIMES are the
 * Python host's, with its lines.
 *
 * This host's own: VS_MESH_PROFILE=<file> samples every thread's wasm stack with the engine's guest profiler and
 * writes main's profile to <file> and worker w's to <file>.w<w> (the Firefox profiler's JSON; vs/specs/fold-fix/
 * hostcost/profile_top.py prints it by function, named through the program's .names). VS_MESH_PROFILE_US is the
 * sampling interval in microseconds (default 100). A profiled run is compiled with the engine's epoch checks, so it
 * keeps its own compiled form and runs a little slower than the run it describes.
 */
#define _GNU_SOURCE
#include <ctype.h>
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <pthread.h>
#include <stdarg.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>
#include <wasi.h>
#include <wasm.h>
#include <wasmtime.h>

#define WASM_STACK ((size_t)64 * 1024 * 1024)     /* the CLI's -W max-wasm-stack */
#define THREAD_STACK ((size_t)128 * 1024 * 1024)  /* native stack per OS thread (wasm runs on it); virtual until touched */
#define GRACE_S 2.0                               /* how long main's exit waits for workers before the process ends them */
#define AOT_ENGINE "wasmtime-45.0.1-c"            /* the engine a kept compiled form was made by: ./build's libwasmtime */
#define AOT_SETTLE_S 2.0                          /* a module younger than this is not kept in compiled form */
#define AOT_OLD_S (30 * 86400.0)                  /* a kept compiled form nobody has read for this long is removed */
#define DOORBELL 0x7FFF0000u

extern char **environ;

typedef struct {
  wasmtime_store_t *store;
  wasmtime_context_t *ctx;
  wasmtime_instance_t inst;
  wasmtime_guestprofiler_t *prof;   /* VS_MESH_PROFILE: this thread's samples */
  double prof_cpu;                  /* its thread's CPU clock at the last sample; < 0 before the first */
} inst_t;

static wasm_engine_t *engine;
static wasmtime_module_t *module;
static wasmtime_sharedmemory_t *shm;
static wasmtime_linker_t *linker;
static uint8_t *base;
static long long tcb_base, tcb_size, mem_initial, mem_maximum;
static char **setters;
static int nsetters, nworkers = 3, no_alloc, nprog, rc;
static char **prog_args;
static inst_t *insts;             /* [0] main's, [w + 1] worker w's */
static double *cpu;               /* each thread's CPU seconds at its end; < 0 while it has none */
static double t_inst, t_run;
static pthread_mutex_t mu = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t cv = PTHREAD_COND_INITIALIZER;
static int ended;                 /* workers that returned from vs_worker_loop cleanly */
static const char *profile;       /* VS_MESH_PROFILE: where the profiles go; NULL when not asked */
static long profile_us = 100;

static double now(void) {
  struct timespec t;
  clock_gettime(CLOCK_REALTIME, &t);
  return (double)t.tv_sec + (double)t.tv_nsec / 1e9;
}
static double thread_cpu(void) {
  struct timespec t;
  clock_gettime(CLOCK_THREAD_CPUTIME_ID, &t);
  return (double)t.tv_sec + (double)t.tv_nsec / 1e9;
}

/* one line on stderr, written whole (threads report at once) */
static void put(const char *lead, const char *fmt, va_list ap) {
  char *body = NULL, *line = NULL;
  if (vasprintf(&body, fmt, ap) < 0 || asprintf(&line, "vs-mesh: %s%s\n", lead, body) < 0) _exit(1);
  fputs(line, stderr);
  fflush(stderr);
  free(body);
  free(line);
}
static void say(const char *fmt, ...) __attribute__((format(printf, 1, 2)));
static void say(const char *fmt, ...) {
  va_list ap;
  va_start(ap, fmt);
  put("", fmt, ap);
  va_end(ap);
}
/* a run that fails for a host-level reason (a trap, a worker that failed, a module that cannot load): the line starts
 * `vs-mesh: crash:` so a harness tells it from the program's own exit (vs/wasm-threads/tests/run.py, C2) */
static void die(int code, const char *fmt, ...) __attribute__((noreturn, format(printf, 2, 3)));
static void die(int code, const char *fmt, ...) {
  va_list ap;
  va_start(ap, fmt);
  put("crash: ", fmt, ap);
  va_end(ap);
  _exit(code);
}
static void usage(void) {
  fputs("usage: vs-mesh <module.threads.wasm> [--workers N] [--no-alloc-id] [-- program args...]\n", stderr);
  exit(2);
}

/* the whole text of an error or a trap (a trap's backtrace rides in the lines after the first), trimmed; owned ones
 * are deleted here */
static char *msg_of(wasmtime_error_t *e, wasm_trap_t *t) {
  wasm_byte_vec_t m = {0};
  size_t n;
  if (e) {
    wasmtime_error_message(e, &m);
    n = m.size;
  } else {
    wasm_trap_message(t, &m);
    n = m.size ? m.size - 1 : 0;   /* a trap's message carries a trailing NUL */
  }
  const char *p = m.data;
  while (n && isspace((unsigned char)p[n - 1])) n--;
  while (n && isspace((unsigned char)*p)) p++, n--;
  char *s;
  if (n) {
    s = malloc(n + 1);
    memcpy(s, p, n);
    s[n] = 0;
  } else {
    s = strdup(e ? "WasmtimeError" : "Trap");
  }
  wasm_byte_vec_delete(&m);
  if (e) wasmtime_error_delete(e);
  else wasm_trap_delete(t);
  return s;
}

static char *slurp(const char *path, size_t *len) {
  FILE *f = fopen(path, "rb");
  if (!f) return NULL;
  size_t cap = 1 << 16, n = 0, got;
  char *b = malloc(cap + 1);
  while ((got = fread(b + n, 1, cap - n, f)) > 0) {
    n += got;
    if (n == cap) b = realloc(b, (cap *= 2) + 1);
  }
  fclose(f);
  b[n] = 0;
  if (len) *len = n;
  return b;
}

/* ── the sidecar: the flat object transform.py writes ───────────────────────────────────────────────── */
static const char *ws(const char *p) {
  while (*p == ' ' || *p == '\t' || *p == '\r' || *p == '\n') p++;
  return p;
}
/* the text after `"key":`, or NULL */
static const char *side_at(const char *js, const char *key) {
  size_t kl = strlen(key);
  for (const char *p = js; (p = strchr(p, '"')); p++) {
    if (strncmp(p + 1, key, kl) || p[1 + kl] != '"') continue;
    const char *q = ws(p + kl + 2);
    if (*q == ':') return ws(q + 1);
  }
  return NULL;
}
static long long side_int(const char *js, const char *side, const char *key) {
  const char *q = side_at(js, key);
  char *end;
  if (!q) die(1, "the TCB sidecar %s has no %s", side, key);
  long long v = strtoll(q, &end, 10);
  if (end == q) die(1, "the TCB sidecar %s: %s is not an integer", side, key);
  return v;
}
static void side_setters(const char *js) {
  const char *q = side_at(js, "setters");
  if (!q || *q != '[') return;
  for (q = ws(q + 1); *q == '"'; q = ws(q)) {
    const char *e = strchr(q + 1, '"');
    if (!e) break;
    setters = realloc(setters, (nsetters + 1) * sizeof *setters);
    setters[nsetters++] = strndup(q + 1, (size_t)(e - q - 1));
    q = ws(e + 1);
    if (*q == ',') q++;
  }
}

/* ── the kept compiled form ─────────────────────────────────────────────────────────────────────────── */
static uint64_t fnv64(uint64_t h, const char *s) {
  for (; *s; s++) h = (h ^ (unsigned char)*s) * 0x100000001B3ull;
  return h;
}
static const char *env_or(const char *name, const char *dflt) {
  const char *v = getenv(name);
  return v ? v : dflt;
}
/* where this module's compiled form is kept, or NULL when it is not to be: `<who>-<stamp>.cwasm` in the user's cache
 * directory. <who> is the module's path with the engine and the settings that change its code; <stamp> is the file's
 * device, inode, size, mtime and ctime in nanoseconds, what git's index trusts for "unchanged" — and, like git, not for
 * a file written a moment ago (two writes inside one timestamp tick carry one stamp): a module younger than
 * AOT_SETTLE_S is compiled through the engine's own cache and not kept. A file this host wrote, never one found
 * beside the module. */
static char *aot_path(const char *path, const struct stat *st) {
  if (getenv("VS_MESH_NO_AOT")) return NULL;
  double m = (double)st->st_mtim.tv_sec + (double)st->st_mtim.tv_nsec / 1e9;
  double c = (double)st->st_ctim.tv_sec + (double)st->st_ctim.tv_nsec / 1e9;
  if (now() - (m > c ? m : c) < AOT_SETTLE_S) return NULL;
  const char *xdg = getenv("XDG_CACHE_HOME"), *home = getenv("HOME");
  if (!(xdg && *xdg) && !(home && *home)) return NULL;
  char cwd[4096] = "";
  if (path[0] != '/' && !getcwd(cwd, sizeof cwd)) return NULL;
  uint64_t who = 0xCBF29CE484222325ull, stamp = 0xCBF29CE484222325ull;
  char buf[256];
  who = fnv64(who, cwd);
  who = fnv64(who, path[0] == '/' ? "" : "/");
  who = fnv64(who, path);
  who = fnv64(who, "|" AOT_ENGINE "|");
  who = fnv64(who, env_or("VS_MESH_OPT", ""));
  who = fnv64(who, "|");
  who = fnv64(who, env_or("VS_MESH_PROFILER", ""));
  who = fnv64(who, profile ? "|epoch" : "");
  snprintf(buf, sizeof buf, "%lld:%lld:%lld:%lld:%lld", (long long)st->st_dev, (long long)st->st_ino,
           (long long)st->st_size, (long long)st->st_mtim.tv_sec * 1000000000LL + st->st_mtim.tv_nsec,
           (long long)st->st_ctim.tv_sec * 1000000000LL + st->st_ctim.tv_nsec);
  stamp = fnv64(stamp, buf);
  char *out = NULL;
  if (xdg && *xdg) {
    if (asprintf(&out, "%s/vs-mesh/%016llx-%016llx.cwasm", xdg, (unsigned long long)who, (unsigned long long)stamp) < 0)
      return NULL;
  } else if (asprintf(&out, "%s/.cache/vs-mesh/%016llx-%016llx.cwasm", home, (unsigned long long)who,
                      (unsigned long long)stamp) < 0) {
    return NULL;
  }
  return out;
}
/* keep the module's compiled form at `aot` (written whole, then renamed in), and tidy the directory: this <who>'s
 * forms of earlier stamps, a killed run's partial file, and any form nobody has read for AOT_OLD_S */
static void aot_keep(const char *aot) {
  char *dir = strdup(aot), *slash = strrchr(dir, '/');
  const char *leaf = strrchr(aot, '/') + 1;
  *slash = 0;
  for (char *p = dir + 1; *p; p++) {
    if (*p != '/') continue;
    *p = 0;
    mkdir(dir, 0777);
    *p = '/';
  }
  mkdir(dir, 0700);
  wasm_byte_vec_t ser;
  wasmtime_error_t *err = wasmtime_module_serialize(module, &ser);
  if (err) {
    wasmtime_error_delete(err);
    free(dir);
    return;
  }
  char *tmp = NULL;
  if (asprintf(&tmp, "%s.%d.tmp", aot, (int)getpid()) < 0) return;
  FILE *f = fopen(tmp, "wb");
  int ok = f && fwrite(ser.data, 1, ser.size, f) == ser.size;
  if (f && fclose(f)) ok = 0;
  if (!ok || rename(tmp, aot)) unlink(tmp);
  wasm_byte_vec_delete(&ser);
  free(tmp);
  DIR *d = ok ? opendir(dir) : NULL;
  double t = now();
  for (struct dirent *e; d && (e = readdir(d));) {
    size_t n = strlen(e->d_name);
    if (!strcmp(e->d_name, leaf) || n < 5) continue;
    char *full = NULL;
    struct stat sb;
    if (asprintf(&full, "%s/%s", dir, e->d_name) < 0) break;
    if (!stat(full, &sb)) {
      double age = t - (double)(sb.st_atim.tv_sec > sb.st_mtim.tv_sec ? sb.st_atim.tv_sec : sb.st_mtim.tv_sec);
      int is_tmp = !strcmp(e->d_name + n - 4, ".tmp"), is_form = n > 6 && !strcmp(e->d_name + n - 6, ".cwasm");
      if ((is_tmp && age > 3600) || (is_form && (!strncmp(e->d_name, leaf, 17) || age > AOT_OLD_S))) unlink(full);
    }
    free(full);
  }
  if (d) closedir(d);
  free(dir);
}

/* ── VS_MESH_PROFILE: the engine's guest profiler, a sample at every tick of the engine's epoch ─────── */
static wasmtime_error_t *on_epoch(wasmtime_context_t *ctx, void *data, uint64_t *delta,
                                  wasmtime_update_deadline_kind_t *kind) {
  (void)ctx;
  inst_t *I = data;
  double c = thread_cpu();
  wasmtime_guestprofiler_sample(I->prof, I->store, I->prof_cpu < 0 ? 0 : (uint64_t)((c - I->prof_cpu) * 1e9));
  I->prof_cpu = c;
  *delta = 1;
  *kind = WASMTIME_UPDATE_DEADLINE_CONTINUE;
  return NULL;
}
static void *ticker(void *arg) {
  (void)arg;
  for (;;) {
    usleep((useconds_t)profile_us);
    wasmtime_engine_increment_epoch(engine);
  }
  return NULL;
}
static void profile_inst(inst_t *I) {
  wasm_name_t name;
  wasm_name_new_from_string(&name, "program");
  wasmtime_guestprofiler_modules_t mods = {.name = &name, .mod = module};
  I->prof = wasmtime_guestprofiler_new(engine, &name, (uint64_t)profile_us * 1000, &mods, 1);
  I->prof_cpu = -1;
  wasm_name_delete(&name);
  wasmtime_context_set_epoch_deadline(I->ctx, 1);
  wasmtime_store_epoch_deadline_callback(I->store, on_epoch, I, NULL);
}
/* a finished thread's profile to its file: main's to `profile`, worker w's to `profile`.w<w> */
static void profile_write(inst_t *I, int wid) {
  wasm_byte_vec_t out;
  wasmtime_error_t *err = wasmtime_guestprofiler_finish(I->prof, &out);
  I->prof = NULL;
  if (err) {
    say("profile: %s", msg_of(err, NULL));
    return;
  }
  char *path = NULL;
  if ((wid ? asprintf(&path, "%s.w%d", profile, wid) : asprintf(&path, "%s", profile)) < 0) return;
  FILE *f = fopen(path, "wb");
  if (!f || fwrite(out.data, 1, out.size, f) != out.size || fclose(f)) say("profile: cannot write %s", path);
  wasm_byte_vec_delete(&out);
  free(path);
}

/* ── instances and calls ────────────────────────────────────────────────────────────────────────────── */
/* one thread's store and instance over the shared memory, its own WASI: stdio and environment inherited, `/`
 * preopened as `/`, `program` and the arguments after `--` as argv. NULL, or why not (malloc'd). */
static char *make_inst(inst_t *I) {
  wasmtime_error_t *err;
  wasm_trap_t *trap = NULL;
  I->store = wasmtime_store_new(engine, NULL, NULL);
  I->ctx = wasmtime_store_context(I->store);
  wasi_config_t *w = wasi_config_new();
  const char **av = malloc((size_t)(nprog + 1) * sizeof *av);
  av[0] = "program";
  for (int i = 0; i < nprog; i++) av[i + 1] = prog_args[i];
  if (!wasi_config_set_argv(w, (size_t)nprog + 1, av)) return strdup("failed to configure argv");
  free(av);
  wasi_config_inherit_env(w);
  wasi_config_inherit_stdin(w);
  wasi_config_inherit_stdout(w);
  wasi_config_inherit_stderr(w);
  if (!wasi_config_preopen_dir(w, "/", "/", WASMTIME_WASI_DIR_PERMS_READ | WASMTIME_WASI_DIR_PERMS_WRITE,
                               WASMTIME_WASI_FILE_PERMS_READ | WASMTIME_WASI_FILE_PERMS_WRITE))
    return strdup("failed to add preopen dir");
  if ((err = wasmtime_context_set_wasi(I->ctx, w))) return msg_of(err, NULL);
  if (profile) profile_inst(I);
  if (!linker) {   /* the one linker every instance is made from: WASI, and the shared memory as env.memory */
    linker = wasmtime_linker_new(engine);
    if ((err = wasmtime_linker_define_wasi(linker))) return msg_of(err, NULL);
    wasmtime_extern_t me = {.kind = WASMTIME_EXTERN_SHAREDMEMORY, .of.sharedmemory = shm};
    if ((err = wasmtime_linker_define(linker, I->ctx, "env", 3, "memory", 6, &me))) return msg_of(err, NULL);
  }
  if ((err = wasmtime_linker_instantiate(linker, I->ctx, module, &I->inst, &trap))) return msg_of(err, NULL);
  if (trap) return msg_of(NULL, trap);
  return NULL;
}

enum { CALLED = 0, ABSENT = 1, ERRED = 2, TRAPPED = 3 };
/* call an export with i32 arguments; its one i32 result, when it has one, in *ret */
static int call(inst_t *I, const char *name, int argc, const int32_t *argv, int32_t *ret, wasmtime_error_t **err,
                wasm_trap_t **trap) {
  wasmtime_extern_t ex;
  wasmtime_val_t a[4], r[4];
  *err = NULL;
  *trap = NULL;
  if (!wasmtime_instance_export_get(I->ctx, &I->inst, name, strlen(name), &ex)) return ABSENT;
  if (ex.kind != WASMTIME_EXTERN_FUNC) return ABSENT;
  wasm_functype_t *ft = wasmtime_func_type(I->ctx, &ex.of.func);
  size_t np = wasm_functype_params(ft)->size, nr = wasm_functype_results(ft)->size;
  wasm_functype_delete(ft);
  if (np != (size_t)argc || argc > 4 || nr > 4) {
    char *m = NULL;
    if (asprintf(&m, "%s parameters provided: given %d, expected %zu", (size_t)argc > np ? "too many" : "too few",
                 argc, np) < 0)
      _exit(1);
    *err = wasmtime_error_new(m);
    free(m);
    return ERRED;
  }
  for (int i = 0; i < argc; i++) {
    a[i].kind = WASMTIME_I32;
    a[i].of.i32 = argv[i];
  }
  *err = wasmtime_func_call(I->ctx, &ex.of.func, a, np, r, nr, trap);
  if (*err) return ERRED;
  if (*trap) return TRAPPED;
  if (ret && nr) *ret = r[0].of.i32;
  return CALLED;
}

/* a worker's thread ids: the transform's own worker id, then the link's real setters. --no-alloc-id skips the
 * allocator's setter ALONE (the unset condition of L03 C3); the other setters are still called. NULL, or why not. */
static char *stamp(inst_t *I, int wid) {
  wasmtime_error_t *err;
  wasm_trap_t *trap;
  int32_t v = wid;
  int r = call(I, "vs_mesh_set_worker_id", 1, &v, NULL, &err, &trap);
  if (r == ABSENT) return strdup("'vs_mesh_set_worker_id'");
  if (r != CALLED) return msg_of(err, trap);
  for (int i = 0; i < nsetters; i++) {
    int alloc = !strcmp(setters[i], "alloc_set_current_thread_id");
    if (alloc && no_alloc) continue;
    v = alloc ? wid + 1 : wid;
    r = call(I, setters[i], 1, &v, NULL, &err, &trap);
    if (r == ERRED || r == TRAPPED) return msg_of(err, trap);
  }
  return NULL;
}

static pthread_t spawn_big(void *(*fn)(void *), void *arg) {
  pthread_attr_t at;
  pthread_t t;
  pthread_attr_init(&at);
  pthread_attr_setstacksize(&at, THREAD_STACK);
  if (pthread_create(&t, &at, fn, arg)) die(1, "cannot start a thread: %s", strerror(errno));
  pthread_attr_destroy(&at);
  return t;
}

static void *worker(void *arg) {
  int w = (int)(intptr_t)arg, wid = w + 1, code = 0;
  int32_t a[2] = {(int32_t)tcb_base, w}, st = 0;
  wasmtime_error_t *err;
  wasm_trap_t *trap;
  int r = call(&insts[wid], "vs_worker_loop", 2, a, &st, &err, &trap);
  if (r == TRAPPED) die(134, "worker %d trapped: %s", wid, msg_of(NULL, trap));
  if (r == ERRED && wasmtime_error_exit_status(err, &code))
    die(code ? code : 1, "worker %d called proc_exit(%d)", wid, code);
  if (r == ERRED) die(1, "worker %d failed: WasmtimeError: %s", wid, msg_of(err, NULL));
  if (r == ABSENT) die(1, "worker %d failed: KeyError: 'vs_worker_loop'", wid);
  if (st)
    die(1, "worker %d: the globals image main published does not match this module (vs_worker_loop status %d); "
           "the module and its sidecar are out of step", wid, st);
  pthread_mutex_lock(&mu);
  cpu[wid] = thread_cpu();
  if (profile) profile_write(&insts[wid], wid);
  ended++;
  pthread_cond_signal(&cv);
  pthread_mutex_unlock(&mu);
  return NULL;
}

static void *run_main(void *arg) {
  (void)arg;
  wasmtime_error_t *err;
  wasm_trap_t *trap;
  char *m;
  int code = 0;
  if ((m = make_inst(&insts[0]))) die(1, "main: cannot start: %s", m);
  for (int w = 0; w < nworkers; w++)
    if ((m = make_inst(&insts[w + 1])) || (m = stamp(&insts[w + 1], w + 1)))
      die(1, "worker %d: cannot start: %s", w + 1, m);
  t_inst = now();
  int32_t n = nworkers;
  int r = call(&insts[0], "vs_thread_init", 1, &n, NULL, &err, &trap);
  if (r == ABSENT) die(1, "main: cannot start the workers: KeyError: 'vs_thread_init'");
  if (r != CALLED) die(1, "main: cannot start the workers: %s: %s", err ? "WasmtimeError" : "Trap", msg_of(err, trap));
  /* perf-1brc-revive (2026-10-24): arm the kernel's alloc-trace ring (alloc.vs W7DBG, host-seeded flag at header cell
   * 53312) so the stats line can report the allocator's event count */
  if (!strcmp(env_or("VS_MESH_ALLOC_TRACE", ""), "1")) *(volatile uint32_t *)(base + 53312) = 1;
  /* 1BRC Unit 1 T1 item 7: arm the tally's observation-only counters (header cell 800) before _start */
  if (!strcmp(env_or("VS_MESH_TALLY_STATS", ""), "1")) *(volatile int32_t *)(base + 800) = 1;
  for (int w = 0; w < nworkers; w++) pthread_detach(spawn_big(worker, (void *)(intptr_t)w));
  r = call(&insts[0], "_start", 0, NULL, NULL, &err, &trap);
  if (r == ERRED && wasmtime_error_exit_status(err, &code)) {
    rc = code;
  } else if (r == TRAPPED) {
    say("crash: main trapped: %s", msg_of(NULL, trap));
    rc = 134;
  } else if (r == ERRED) {
    say("crash: main failed: WasmtimeError: %s", msg_of(err, NULL));
    rc = 1;
  } else if (r == ABSENT) {
    say("crash: main failed: KeyError: '_start'");
    rc = 1;
  }
  t_run = now();
  pthread_mutex_lock(&mu);
  cpu[0] = thread_cpu();
  pthread_mutex_unlock(&mu);
  /* the exit: the flag and the wake-ups, from main's own instance (a trap in _start leaves it callable; the flag
   * alone, written here, is the fallback) */
  if (call(&insts[0], "vs_mesh_shutdown", 0, NULL, NULL, &err, &trap) != CALLED)
    *(volatile uint32_t *)(base + tcb_base + 4) = 1;
  return NULL;
}

/* ── the eve-mmap doorbell's MAP-RANGE (VS_MESH_MMAP=1; vs_mesh_host.py has the protocol's words) ────── */
static int map_populate, copy_noted;
static long host_page;
static struct {
  char *path;
  int fd;
} *fds;
static int nfds;

static int32_t *cell32(unsigned off) { return (int32_t *)(base + DOORBELL + off); }
static int64_t *cell64(unsigned off) { return (int64_t *)(base + DOORBELL + off); }
static void mapfail(const char *where, void *at, long long len, int flags, int fd, long long off, int e) {
  say("MAP-RANGE FAIL %s addr=%#llx len=%lld flags=%#x fd=%d off=%lld errno=%d (%s)", where,
      (unsigned long long)(uintptr_t)at, len, flags, fd, off, e, strerror(e));
}
static int serve(int op, long long *size_out) {
  uint32_t addr = (uint32_t)*cell32(8);
  long long length = *cell64(16);
  *size_out = 0;
  if (!strcmp(env_or("VS_MESH_MMAP_DEBUG", ""), "1"))
    say("doorbell op=%d addr=%#x len=%lld off=%lld pathlen=%d", op, addr, length, (long long)*cell64(24), *cell32(48));
  if (op == 4) {
    int fl = MAP_PRIVATE | MAP_FIXED | MAP_ANONYMOUS;
    if (mmap(base + addr, (size_t)length, PROT_READ | PROT_WRITE, fl, -1, 0) == MAP_FAILED) {
      int e = errno;
      mapfail("unmap-anon", base + addr, length, fl, -1, 0, e);
      return e;
    }
    return 0;
  }
  long long off = *cell64(24);
  int n = *cell32(48), fd = -1;
  char *path = strndup((const char *)(base + DOORBELL + 64), (size_t)n);
  for (int i = 0; i < nfds; i++)
    if (!strcmp(fds[i].path, path)) fd = fds[i].fd;
  if (fd < 0) {
    if ((fd = open(path, O_RDONLY)) < 0) {
      int e = errno;
      say("MAP-RANGE OPEN FAIL path='%s' errno=%d (%s)", path, e, strerror(e));
      free(path);
      return e;
    }
    fds = realloc(fds, (size_t)(nfds + 1) * sizeof *fds);
    fds[nfds].path = path;
    fds[nfds++].fd = fd;
  } else {
    free(path);
  }
  struct stat sb;
  if (fstat(fd, &sb)) return errno;
  long long size = sb.st_size, file_len = 0;
  *size_out = size;
  if (off < size) {
    file_len = (size - off + 4095) & ~4095LL;
    if (file_len > length) file_len = length;
    if (off % host_page) {
      /* the doorbell's contract is 4 KiB alignment for off; a host whose page is larger refuses such an mmap, so
       * the range is served by copying the file's bytes into the window (the bytes are identical) */
      ssize_t got = pread(fd, base + addr, (size_t)file_len, off);
      if (got < 0) got = 0;
      if (got < file_len) memset(base + addr + got, 0, (size_t)(file_len - got));
      if (!copy_noted) {
        copy_noted = 1;
        say("MAP-RANGE via copy (off=%lld not %ld-aligned; pread into the window) — later ones silent", off, host_page);
      }
    } else {
      int fl = MAP_PRIVATE | MAP_FIXED | map_populate;
      if (mmap(base + addr, (size_t)file_len, PROT_READ | PROT_WRITE, fl, fd, off) == MAP_FAILED) {
        int e = errno;
        mapfail("file", base + addr, file_len, fl, fd, off, e);
        return e;
      }
    }
  }
  if (file_len < length) {
    int fl = MAP_PRIVATE | MAP_FIXED | MAP_ANONYMOUS;
    if (mmap(base + addr + file_len, (size_t)(length - file_len), PROT_READ | PROT_WRITE, fl, -1, 0) == MAP_FAILED) {
      int e = errno;
      mapfail("tail-anon", base + addr + file_len, length - file_len, fl, -1, 0, e);
      return e;
    }
  }
  return 0;
}
static void *doorbell(void *arg) {
  (void)arg;
  for (;;) {
    if (__atomic_load_n(cell32(0), __ATOMIC_SEQ_CST) == 1) {
      long long size = 0;
      int e = serve(*cell32(4), &size);
      *cell32(32) = e;
      *cell64(40) = size;
      __atomic_store_n(cell32(0), 2, __ATOMIC_SEQ_CST);
    } else {
      usleep(100);
    }
  }
  return NULL;
}
static void start_doorbell(void) {
  size_t have = wasmtime_sharedmemory_data_size(shm), want = (size_t)mem_maximum * 65536;
  uint64_t prev;
  wasmtime_error_t *err;
  if (have < want && (err = wasmtime_sharedmemory_grow(shm, (want - have) / 65536, &prev)))
    die(1, "cannot grow the memory for the doorbell: %s", msg_of(err, NULL));
  base = wasmtime_sharedmemory_data(shm);
#ifdef MAP_POPULATE
  map_populate = MAP_POPULATE;
#endif
  /* VS_MESH_MMAP_POPULATE=0: the pages fault in on the worker's own thread, in parallel across workers */
  if (!strcmp(env_or("VS_MESH_MMAP_POPULATE", ""), "0")) map_populate = 0;
  host_page = sysconf(_SC_PAGESIZE);
  if (host_page <= 0) host_page = 4096;
  *cell32(52) = 1;
  setenv("VS_EVE_DOORBELL", "2147418112", 1);
  pthread_t t;
  if (pthread_create(&t, NULL, doorbell, NULL)) die(1, "cannot start the doorbell thread: %s", strerror(errno));
  pthread_detach(t);
}

static int by_name(const void *a, const void *b) { return strcmp(*(char *const *)a, *(char *const *)b); }
/* boot.vs enc-policy! reads the environ only when it fits its staging block (<= 508 entries, <= 4080 B of "K=V\0"
 * strings); a larger one makes boot read none of its switches and run every default, silently. Said here, on stderr,
 * when any kernel switch is set. */
static void env_warning(void) {
  size_t sz = 0, n = 0, nsw = 0, len = 0;
  char **sw = NULL;
  for (char **e = environ; *e; e++, n++) {
    sz += strlen(*e) + 1;
    if (!strncmp(*e, "VS_", 3) && strncmp(*e, "VS_MESH_", 8)) {
      const char *eq = strchr(*e, '=');
      sw = realloc(sw, (nsw + 1) * sizeof *sw);
      sw[nsw] = strndup(*e, eq ? (size_t)(eq - *e) : strlen(*e));
      len += strlen(sw[nsw++]) + 2;
    }
  }
  if (!nsw || (sz <= 4080 && n <= 508)) return;
  qsort(sw, nsw, sizeof *sw, by_name);
  char *list = calloc(1, len + 1);
  for (size_t i = 0; i < nsw; i++) {
    if (i) strcat(list, ", ");
    strcat(list, sw[i]);
  }
  say("warning: the guest environment is %zu B in %zu entries, over boot's staging cap (4080 B, 508 entries): the "
      "kernel reads none of %s; run under a smaller environment (env -i, or bench/1brc/matrix.py's minimal one)",
      sz, n, list);
}

static uint32_t u32at(size_t off) { return *(volatile uint32_t *)(base + off); }

/* Python's repr of four bytes, for the tally's unknown-block line */
static void bytes_repr(uint32_t word, char *out) {
  unsigned char b[4] = {word & 255, (word >> 8) & 255, (word >> 16) & 255, word >> 24};
  char q = (memchr(b, '\'', 4) && !memchr(b, '"', 4)) ? '"' : '\'';
  out += sprintf(out, "b%c", q);
  for (int i = 0; i < 4; i++) {
    unsigned char c = b[i];
    if (c == '\\' || c == (unsigned char)q) out += sprintf(out, "\\%c", c);
    else if (c == '\t') out += sprintf(out, "\\t");
    else if (c == '\n') out += sprintf(out, "\\n");
    else if (c == '\r') out += sprintf(out, "\\r");
    else if (c < 0x20 || c > 0x7e) out += sprintf(out, "\\x%02x", c);
    else *out++ = (char)c;
  }
  sprintf(out, "%c", q);
}

static void stats(double t0) {
  /* one line: wall, each thread's CPU, and the write window's clock (slab header 53320, i64, +65536 a store) as a
   * count of bumps; u1off= is header cell 972 */
  char line[8192], *p = line;
  long long clock = *(volatile int64_t *)(base + 53320) >> 16;
  p += sprintf(p, "stats host=wasmtime wall_ms=%d workers=%d clock_bumps=%lld", (int)((now() - t0) * 1000), nworkers,
               clock);
  for (int i = 0; i <= nworkers && p < line + sizeof line - 64; i++)
    if (cpu[i] >= 0) p += sprintf(p, " cpu_ms[%d]=%d", i, (int)(cpu[i] * 1000));
  sprintf(p, " u1off=%u", u32at(972));
  say("%s", line);
  if (!strcmp(env_or("VS_MESH_TALLY_STATS", ""), "1")) {
    static const char *names[] = {"holds", "drops", "zeros", "taken", "freed", "ovf", "unheld", "lostfree", "unknown",
                                  "published", "forgot", "flushes"};
    p = line + sprintf(line, "tally armed=%u", u32at(800));
    for (int i = 0; i < 12; i++) p += sprintf(p, " %s=%u", names[i], u32at(816 + 4 * (size_t)i));
    say("%s", line);
    uint32_t unk = u32at(848);
    for (uint32_t k = 0; k < (unk < 64 ? unk : 64); k++) {
      size_t a = 53328 + 16 * (size_t)k;
      char lo[40];
      bytes_repr(u32at(a + 4), lo);
      say("tally-unknown %u: off=%u word0=0x%08x (%s) word256=0x%08x class=%u", k, u32at(a), u32at(a + 4), lo,
          u32at(a + 8), u32at(a + 12));
    }
  }
  if (!strcmp(env_or("VS_MESH_ALLOC_TRACE", ""), "1")) {
    /* the ring's monotonic event counter, the region counter (header cell 0) and the site mix of the ring's last 760
     * records */
    uint32_t seq = u32at(53316), sites[64] = {0}, other = 0;
    for (uint32_t k = 0; k < (seq < 760 ? seq : 760); k++) {
      uint32_t s = u32at(53328 + 16 * (size_t)k + 8);
      if (s < 64) sites[s]++;
      else other++;
    }
    p = line + sprintf(line, "alloc_trace host=wasmtime alloc_events=%u regions=%u mem_bytes=%zu ring_sites=", seq,
                       u32at(0), wasmtime_sharedmemory_data_size(shm));
    const char *sep = "";
    for (int s = 0; s < 64; s++)
      if (sites[s]) p += sprintf(p, "%s%d:%u", sep, s, sites[s]), sep = ",";
    if (other) sprintf(p, "%sother:%u", sep, other);
    say("%s", line);
  }
}

int main(int argc, char **argv) {
  double t_py = now();
  if (argc < 2 || !strcmp(argv[1], "-h") || !strcmp(argv[1], "--help")) usage();
  const char *path = argv[1];
  for (int i = 2; i < argc; i++) {
    if (!strcmp(argv[i], "--workers")) {
      char *end;
      if (++i >= argc) usage();
      long v = strtol(argv[i], &end, 10);
      if (end == argv[i] || *end) usage();
      nworkers = (int)v;
    } else if (!strcmp(argv[i], "--no-alloc-id")) {
      no_alloc = 1;
    } else if (!strcmp(argv[i], "--")) {
      prog_args = argv + i + 1;
      nprog = argc - i - 1;
      break;
    } else {
      fprintf(stderr, "vs-mesh: unknown argument: %s\n", argv[i]);
      usage();
    }
  }
  if (nworkers < 1) {
    fputs("vs-mesh: --workers must be at least 1\n", stderr);
    usage();
  }

  char *side = NULL;
  if (asprintf(&side, "%s.tcb.json", path) < 0) return 1;
  char *js = slurp(side, NULL);
  if (!js)
    die(1, "missing TCB sidecar %s: run vs/wasm-threads/transform.py first (refusing to guess the TCB address)", side);
  tcb_base = side_int(js, side, "tcb_base");
  tcb_size = side_int(js, side, "tcb_size");
  mem_initial = side_int(js, side, "mem_initial");
  mem_maximum = side_int(js, side, "mem_maximum");
  side_setters(js);
  if (tcb_base % 4) die(1, "the TCB address is not 4-byte aligned");
  struct stat st;
  if (stat(path, &st)) die(1, "cannot read %s: %s", path, strerror(errno));
  double t_bound = now();

  wasmtime_error_t *err;
  wasm_config_t *cfg = wasm_config_new();
  wasmtime_config_wasm_threads_set(cfg, true);
  wasmtime_config_wasm_exceptions_set(cfg, true);
  wasmtime_config_shared_memory_set(cfg, true);
  wasmtime_config_max_wasm_stack_set(cfg, WASM_STACK);
  /* the C API refuses a max_wasm_stack above the async stack size (default 2 MiB) */
  wasmtime_config_async_stack_size_set(cfg, WASM_STACK * 2);
  profile = getenv("VS_MESH_PROFILE");
  if (profile && !*profile) profile = NULL;
  if (profile) {
    long us = strtol(env_or("VS_MESH_PROFILE_US", "100"), NULL, 10);
    profile_us = us > 0 ? us : 100;
    wasmtime_config_epoch_interruption_set(cfg, true);
  }
  /* the engine's compile cache is for the run that compiles: with a kept compiled form on disk the module is mapped
   * from it and the cache is not loaded */
  char *aot = aot_path(path, &st);
  if (!getenv("VS_MESH_NO_CACHE") && !(aot && access(aot, R_OK) == 0) &&
      (err = wasmtime_config_cache_config_load(cfg, NULL)))
    wasmtime_error_delete(err);
  const char *opt = getenv("VS_MESH_OPT"), *prof = getenv("VS_MESH_PROFILER");
  if (opt && *opt) {
    if (!strcmp(opt, "none")) wasmtime_config_cranelift_opt_level_set(cfg, WASMTIME_OPT_LEVEL_NONE);
    else if (!strcmp(opt, "speed")) wasmtime_config_cranelift_opt_level_set(cfg, WASMTIME_OPT_LEVEL_SPEED);
    else if (!strcmp(opt, "speed_and_size"))
      wasmtime_config_cranelift_opt_level_set(cfg, WASMTIME_OPT_LEVEL_SPEED_AND_SIZE);
    else die(1, "unknown opt level: %s", opt);
  }
  if (prof && *prof) {
    if (!strcmp(prof, "none")) wasmtime_config_profiler_set(cfg, WASMTIME_PROFILING_STRATEGY_NONE);
    else if (!strcmp(prof, "jitdump")) wasmtime_config_profiler_set(cfg, WASMTIME_PROFILING_STRATEGY_JITDUMP);
    else if (!strcmp(prof, "vtune")) wasmtime_config_profiler_set(cfg, WASMTIME_PROFILING_STRATEGY_VTUNE);
    else if (!strcmp(prof, "perfmap")) wasmtime_config_profiler_set(cfg, WASMTIME_PROFILING_STRATEGY_PERFMAP);
    else die(1, "unknown profiler: %s", prof);
  }
  engine = wasm_engine_new_with_config(cfg);
  if (!engine) die(1, "the engine refused its configuration");
  double t_engine = now();

  const char *how = "aot";
  if (aot && (err = wasmtime_module_deserialize_file(engine, aot, &module))) {
    wasmtime_error_delete(err);   /* a kept form the engine refuses is compiled over */
    module = NULL;
  }
  if (!module) {
    size_t n;
    char *wasm = slurp(path, &n);
    if (!wasm) die(1, "cannot read %s: %s", path, strerror(errno));
    if ((err = wasmtime_module_new(engine, (const uint8_t *)wasm, n, &module)))
      die(1, "cannot compile %s: %s", path, msg_of(err, NULL));
    free(wasm);
    how = "compiled";
    if (aot) aot_keep(aot);
  }
  double t_module = now();

  wasm_memorytype_t *mt;
  if ((err = wasmtime_memorytype_new((uint64_t)mem_initial, true, (uint64_t)mem_maximum, false, true, 16, &mt)) ||
      (err = wasmtime_sharedmemory_new(engine, mt, &shm)))
    die(1, "cannot make the shared memory: %s", msg_of(err, NULL));
  size_t need = (size_t)(tcb_base + tcb_size), have = wasmtime_sharedmemory_data_size(shm);
  uint64_t prev;
  if (have < need && (err = wasmtime_sharedmemory_grow(shm, (need - have + 65535) / 65536, &prev)))
    die(1, "cannot grow the memory to hold the TCB: %s", msg_of(err, NULL));
  base = wasmtime_sharedmemory_data(shm);
  if (!strcmp(env_or("VS_MESH_MMAP", ""), "1")) start_doorbell();
  env_warning();

  insts = calloc((size_t)nworkers + 1, sizeof *insts);
  cpu = malloc(((size_t)nworkers + 1) * sizeof *cpu);
  for (int i = 0; i <= nworkers; i++) cpu[i] = -1;
  double t0 = now();
  if (profile) {
    pthread_t tk;
    if (pthread_create(&tk, NULL, ticker, NULL)) die(1, "cannot start the profile's ticker: %s", strerror(errno));
    pthread_detach(tk);
  }
  pthread_t mt_thread = spawn_big(run_main, NULL);
  pthread_join(mt_thread, NULL);
  if (profile && insts[0].prof) profile_write(&insts[0], 0);
  struct timespec dl;
  clock_gettime(CLOCK_REALTIME, &dl);
  dl.tv_sec += (time_t)GRACE_S;
  pthread_mutex_lock(&mu);
  while (ended < nworkers && pthread_cond_timedwait(&cv, &mu, &dl) == 0) {}
  if (!strcmp(env_or("VS_MESH_TIMES", ""), "1")) {
    /* one line: each step of the host in milliseconds, in order (vs_mesh_host.py's line; bind= here is the
     * arguments and the sidecar) */
    double end = now(), t00 = 0;
    const char *e0 = getenv("VS_MESH_T0");
    char from[64] = "";
    if (e0 && (t00 = strtod(e0, NULL)) > 0) snprintf(from, sizeof from, "from=%.1f ", (t_py - t00) * 1000);
    if (t_inst == 0) t_inst = end;
    if (t_run == 0) t_run = end;
    say("times native workers=%d %sbind=%.1f engine=%.1f module[%s]=%.1f inst=%.1f run=%.1f end=%.1f", nworkers, from,
        (t_bound - t_py) * 1000, (t_engine - t_bound) * 1000, how, (t_module - t_engine) * 1000,
        (t_inst - t_module) * 1000, (t_run - t_inst) * 1000, (end - t_run) * 1000);
  }
  if (!strcmp(env_or("VS_MESH_STATS", ""), "1")) stats(t0);
  pthread_mutex_unlock(&mu);
  fflush(stdout);
  fflush(stderr);
  _exit(rc);
}
