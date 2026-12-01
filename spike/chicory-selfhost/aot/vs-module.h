/*
 * vs-module.h — load a new module at run time, instantiate it, link it and call it: the guest's `vs.module` imports,
 * served by the loader (included by vs-load.c after its instances). The API is the import names and their meaning,
 * so any runner may serve it (the runner-neutral contract; this file is VS's own runner's implementation):
 *
 *   (import "vs.module" "load" (func (param i32 i32 i32 i32) (result i32)))
 *       load(bytes, len, name, name_len) -> handle > 0, or < 0: -1 the module could not be built, -2 it would not open
 *       (ABI, object), -3 an import has no binding, -4 the name is taken or the table is full, -5 its init or start
 *       trapped or exited. `bytes` is a Wasm module in the caller's memory 0. It is compiled to native code (the
 *       runtime compile: `vs-aot --build`, which caches by content, so a module loaded twice is built once), opened,
 *       and instantiated; its imports bind by exact (module, name, signature) to WASI and to the instances loaded
 *       before it under their names, as the loader binds any module. A non-empty `name` registers the new instance
 *       as a provider under that name for later loads. Its init and Wasm start function run before load returns.
 *   (import "vs.module" "call" (func (param i32 i32 i32 i32 i32 i32 i32) (result i32)))
 *       call(handle, name, name_len, args, nargs, results, nresults) -> 0 done; 1 no such function export; 2 the
 *       argument or result count is not the export's; 3 a signature this runner does not call (a float parameter or
 *       more than one result; i32 and i64 parameters, at most 8, and zero or one i32/i64/f32/f64 result are called);
 *       4 the callee trapped (its message on stderr); 256 + code: it called proc_exit(code). `args` and `results` are
 *       arrays of 64-bit little-endian cells in the caller's memory (i32 zero-extended, floats as bit patterns).
 *   (import "vs.module" "free" (func (param i32) (result i32)))
 *       free(handle) -> 0, or -1 for a handle that is not live. The handle and its provider name are released; the object
 *       stays open and the instance's memory window stays reserved (address space, no backing beyond its pages) for
 *       the life of the process: another module may hold a ref into it.
 *
 * A trap or proc_exit inside load or call is contained: the loader's per-thread exit frame is saved, replaced for the
 * call, and restored, so the caller goes on and sees the status.
 * The builder: $VS_MODULE_BUILDER (an executable taking `--build <module.wasm>` and printing the object's path), else
 * vs-aot beside this loader (/proc/self/exe's directory on Linux). Built modules' bytes are written to
 * $VS_MODULE_DIR (default $TMPDIR or /tmp) as vs-module-<128-bit FNV of the bytes>.wasm before the build reads them.
 */

#include <limits.h>
#include <spawn.h>
#if defined(__APPLE__)
#include <mach-o/dyld.h>
#endif
#include <sys/wait.h>

extern char **environ;

typedef struct { module *m; vs_inst *I; int live; int prov; } vsm_slot;
static vsm_slot VSM[64];

/* this executable's path, NUL-terminated, its length (<= 0: unknown): /proc/self/exe on Linux (and Windows, whose
 * vs_platform.h maps it to GetModuleFileName); macOS has no /proc, so _NSGetExecutablePath + realpath */
static ssize_t vs_self_exe(char *out, size_t cap) {
#if defined(__APPLE__)
  char q[PATH_MAX], r[PATH_MAX];
  uint32_t sz = sizeof q;
  if (_NSGetExecutablePath(q, &sz) != 0 || !realpath(q, r) || strlen(r) >= cap) return -1;
  snprintf(out, cap, "%s", r);
  return (ssize_t) strlen(out);
#else
  ssize_t n = readlink("/proc/self/exe", out, cap - 1);
  if (n > 0) out[n] = 0;
  return n;
#endif
}

static int vsm_builder(char *out, size_t cap) {
  const char *b = getenv("VS_MODULE_BUILDER");
  if (b && *b) { snprintf(out, cap, "%s", b); return 1; }
#if defined(__linux__) || defined(__APPLE__)
  char self[PATH_MAX];
  ssize_t n = vs_self_exe(self, sizeof self);
  if (n <= 0) return 0;
  char *sl = strrchr(self, '/');
  if (!sl) return 0;
  *sl = 0;
  snprintf(out, cap, "%s/vs-aot", self);
  return 1;
#else
  return 0;
#endif
}

/* runs `<builder> --build <wasm>`; the object's path (its stdout's last line) into so */
static int vsm_build(const char *wasm, char *so, size_t cap) {
  char builder[PATH_MAX];
  if (!vsm_builder(builder, sizeof builder)) { fprintf(stderr, "vs.module: no builder (set VS_MODULE_BUILDER)\n"); return 0; }
  int pfd[2];
  if (pipe(pfd) != 0) return 0;
  posix_spawn_file_actions_t fa;
  posix_spawn_file_actions_init(&fa);
  posix_spawn_file_actions_adddup2(&fa, pfd[1], 1);
  posix_spawn_file_actions_addclose(&fa, pfd[0]);
  char *argv[] = {builder, (char *) "--build", (char *) wasm, 0};
  pid_t pid;
  int rc = posix_spawn(&pid, builder, &fa, 0, argv, environ);
  posix_spawn_file_actions_destroy(&fa);
  close(pfd[1]);
  if (rc != 0) { close(pfd[0]); fprintf(stderr, "vs.module: cannot run %s: %s\n", builder, strerror(rc)); return 0; }
  char buf[8192];
  size_t got = 0;
  for (;;) {
    ssize_t n = read(pfd[0], buf + got, sizeof buf - 1 - got);
    if (n < 0 && errno == EINTR) continue;
    if (n <= 0) break;
    got += (size_t) n;
    if (got == sizeof buf - 1) got = 0;   /* keep the tail: the path is the last line */
  }
  close(pfd[0]);
  buf[got] = 0;
  int st = 0;
  while (waitpid(pid, &st, 0) < 0 && errno == EINTR) {}
  if (!WIFEXITED(st) || WEXITSTATUS(st) != 0) { fprintf(stderr, "vs.module: %s --build %s failed\n", builder, wasm); return 0; }
  while (got && (buf[got - 1] == '\n' || buf[got - 1] == '\r')) buf[--got] = 0;
  char *line = strrchr(buf, '\n');
  snprintf(so, cap, "%s", line ? line + 1 : buf);
  return so[0] != 0;
}

static int vsm_name(vs_inst *I, int32_t p, int32_t n, char *out, size_t cap) {
  if (n < 0 || (size_t) n >= cap || !span(I, (uint32_t) p, (uint64_t) n)) return 0;
  memcpy(out, I->mem + (uint32_t) p, (size_t) n);
  out[n] = 0;
  return 1;
}

/* the contained run: fn(arg) with the thread's exit frame replaced; -> 0 returned, 1 trapped, 2 proc_exit (*code) */
static int vsm_contained(vs_inst *caller, void (*fn)(void *), void *arg, int *code) {
  thost *t = (thost *) caller->thr->host;
  jmp_buf saved;
  memcpy(saved, t->exit_frame, sizeof saved);
  char saved_trap[sizeof t->trap];
  memcpy(saved_trap, t->trap, sizeof saved_trap);
  t->trap[0] = 0;
  int out;
  if (setjmp(t->exit_frame) == 0) {
    fn(arg);
    out = 0;
  } else {
    *code = t->exit_code;
    out = t->trap[0] ? 1 : 2;
  }
  memcpy(t->exit_frame, saved, sizeof saved);
  memcpy(t->trap, saved_trap, sizeof saved_trap);
  return out;
}

typedef struct { module *m; vs_inst *I; } vsm_init_args;
static void vsm_init(void *a) {
  vsm_init_args *x = a;
  if (x->m->d->init) x->m->d->init(x->I);
  if (x->m->d->start >= 0) {
    const vs_ref *r = func_ref(x->m, x->I, (uint32_t) x->m->d->start);
    ((void (*)(vs_inst *)) r->fn)(r->inst);
  }
}

static int32_t vsm_load(vs_inst *I, int32_t bytes, int32_t len, int32_t name, int32_t name_len) {
  char nm[256];
  if (len < 0 || !span(I, (uint32_t) bytes, (uint64_t) len) || !vsm_name(I, name, name_len, nm, sizeof nm)) return -1;
  if (nm[0] && (provider_of(nm) || NPROV >= (int) (sizeof PROV / sizeof *PROV))) return -4;
  int slot = -1;
  for (int k = 0; k < (int) (sizeof VSM / sizeof *VSM); k++) if (!VSM[k].live) { slot = k; break; }
  if (slot < 0) return -4;
  /* the file's name: two FNV-1a 64 hashes of the bytes (a name only: vs-aot keys its cache by the bytes' sha256,
   * and the file is written again on every load, so a name collision cannot run another module's code) */
  uint64_t h1 = 1469598103934665603ull, h2 = 0x84222325cbf29ce4ull;
  for (int32_t k = 0; k < len; k++) {
    uint8_t b = I->mem[(uint32_t) bytes + (uint32_t) k];
    h1 = (h1 ^ b) * 1099511628211ull;
    h2 = (h2 ^ (uint8_t) (b + 0x5a)) * 0x100000001b3ull;
  }
  char hex[33];
  snprintf(hex, sizeof hex, "%016llx%016llx", (unsigned long long) h1, (unsigned long long) h2);
  const char *dir = getenv("VS_MODULE_DIR");
  if (!dir || !*dir) dir = getenv("TMPDIR");
  if (!dir || !*dir) dir = "/tmp";
  char path[PATH_MAX];
  snprintf(path, sizeof path, "%s/vs-module-%s.wasm", dir, hex);

  {
    char part[PATH_MAX];
    snprintf(part, sizeof part, "%s.part-%d", path, (int) getpid());
    int fd = open(part, O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, 0644);
    if (fd < 0) return -1;
    size_t off = 0;
    while (off < (size_t) len) {
      ssize_t w = write(fd, I->mem + (uint32_t) bytes + off, (size_t) len - off);
      if (w <= 0) { close(fd); unlink(part); return -1; }
      off += (size_t) w;
    }
    close(fd);
    if (rename(part, path) != 0) { unlink(part); return -1; }
  }
  char so[PATH_MAX];
  if (!vsm_build(path, so, sizeof so)) return -1;
  module *m = module_open(strdup(so));
  if (!m) return -2;
  vs_inst *J = instantiate(m, I->thr);
  if (!J) return -3;
  vsm_init_args a = {m, J};
  int code = 0;
  if (vsm_contained(I, vsm_init, &a, &code) != 0) return -5;
  VSM[slot] = (vsm_slot) {m, J, 1, -1};
  if (nm[0]) {
    PROV[NPROV] = (provider) {strdup(nm), m, J};
    VSM[slot].prov = NPROV++;
  }
  return slot + 1;
}

typedef struct { const vs_ref *r; int np; int64_t a[8]; int64_t res; } vsm_call_args;
static void vsm_call_fn(void *p) {
  vsm_call_args *c = p;
  void *f = c->r->fn;
  vs_inst *J = c->r->inst;
  int64_t *a = c->a;
  typedef int64_t (*f0)(vs_inst *);
  typedef int64_t (*f8)(vs_inst *, int64_t, int64_t, int64_t, int64_t, int64_t, int64_t, int64_t, int64_t);
  /* i32 and i64 parameters are passed in the general registers on x86_64 and aarch64 (the hosts vsmod.h serves); a
   * callee reads an i32 from the low half, and extra registers are not read */
  c->res = c->np == 0 ? ((f0) f)(J) : ((f8) f)(J, a[0], a[1], a[2], a[3], a[4], a[5], a[6], a[7]);
}
typedef struct { const vs_ref *r; char rl; double d; float f; } vsm_call_d;
static void vsm_call_fd(void *p) {
  vsm_call_d *c = p;
  if (c->rl == 'd') c->d = ((double (*)(vs_inst *)) c->r->fn)(c->r->inst);
  else c->f = ((float (*)(vs_inst *)) c->r->fn)(c->r->inst);
}

static int32_t vsm_call(vs_inst *I, int32_t h, int32_t name, int32_t name_len, int32_t args, int32_t nargs,
                        int32_t results, int32_t nresults) {
  if (h < 1 || h > (int32_t) (sizeof VSM / sizeof *VSM) || !VSM[h - 1].live) return 1;
  char nm[256];
  if (!vsm_name(I, name, name_len, nm, sizeof nm)) return 1;
  const vsm_slot *s = &VSM[h - 1];
  const vsmod_export *ex = export_find(s->m, nm);
  if (!ex || ex->kind != VSMOD_FUNC) return 1;
  const vs_ref *r = func_ref(s->m, s->I, ex->index);
  /* the export's signature letters, from its index's code: rebuild the string by decoding the exact code */
  uint64_t code = s->m->d->fsigs[ex->index];
  if (code >> 63) return 3;
  char sig[24];
  int n = 0;
  for (int sh = 60; sh >= 0; sh -= 3) {
    if (n == 0 && ((code >> sh) & 7) != 1) continue;   /* skip to the leading 1 */
    if (n == 0) { n = 1; continue; }
    sig[n - 1] = "?ilfdr:"[(code >> sh) & 7];
    n++;
  }
  sig[n ? n - 1 : 0] = 0;
  char *colon = strchr(sig, ':');
  if (!colon) return 3;
  int np = (int) (colon - sig), nr = (int) strlen(colon + 1);
  if (np != nargs || nr != nresults) return 2;
  if (nr > 1 || np > 8) return 3;
  for (int k = 0; k < np; k++) if (sig[k] != 'i' && sig[k] != 'l') return 3;
  if (nargs < 0 || !span(I, (uint32_t) args, (uint64_t) nargs * 8) || !span(I, (uint32_t) results, (uint64_t) nresults * 8))
    return 2;
  int ec = 0, how;
  uint64_t out = 0;
  char rl = nr ? colon[1] : 0;
  if (rl == 'f' || rl == 'd') {
    if (np) return 3;
    vsm_call_d c = {r, rl, 0, 0};
    how = vsm_contained(I, vsm_call_fd, &c, &ec);
    if (rl == 'd') memcpy(&out, &c.d, 8);
    else { uint32_t b; memcpy(&b, &c.f, 4); out = b; }
  } else {
    vsm_call_args c = {r, np, {0}, 0};
    for (int k = 0; k < np; k++) {
      uint64_t v;
      memcpy(&v, I->mem + (uint32_t) args + 8 * k, 8);
      c.a[k] = sig[k] == 'i' ? (int64_t) (int32_t) (uint32_t) v : (int64_t) v;
    }
    how = vsm_contained(I, vsm_call_fn, &c, &ec);
    out = rl == 'i' ? (uint64_t) (uint32_t) c.res : (uint64_t) c.res;
  }
  if (how == 1) return 4;
  if (how == 2) return 256 + ec;
  if (nr) memcpy(I->mem + (uint32_t) results, &out, 8);
  return 0;
}

static int32_t vsm_free(vs_inst *I, int32_t h) {
  (void) I;
  if (h < 1 || h > (int32_t) (sizeof VSM / sizeof *VSM) || !VSM[h - 1].live) return -1;
  vsm_slot *s = &VSM[h - 1];
  if (s->prov >= 0) {   /* the provider's name is released; the table keeps its order for the others */
    for (int k = s->prov; k + 1 < NPROV; k++) PROV[k] = PROV[k + 1];
    NPROV--;
    for (int k = 0; k < (int) (sizeof VSM / sizeof *VSM); k++) if (VSM[k].live && VSM[k].prov > s->prov) VSM[k].prov--;
  }
  s->live = 0;
  return 0;
}

static const binding VSMODULE_FNS[] = {
  {"load", "iiii:i", (void *) vsm_load},
  {"call", "iiiiiii:i", (void *) vsm_call},
  {"free", "i:i", (void *) vsm_free},
};
static void *vsmodule_fn(const vsmod_import *im) {
  if (strcmp(im->module, "vs.module") != 0) return 0;
  for (size_t k = 0; k < sizeof VSMODULE_FNS / sizeof *VSMODULE_FNS; k++)
    if (!strcmp(VSMODULE_FNS[k].name, im->name)) return strcmp(VSMODULE_FNS[k].sig, im->sig) ? 0 : VSMODULE_FNS[k].fn;
  return 0;
}
