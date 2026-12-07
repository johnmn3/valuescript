/*
 * vs-boot — C2 of the "VS as a library of itself" plan (docs/chicory-selfhost/BUILD-CUTOVER.md §5): a native session
 * that starts from an image plus a MANIFEST of record modules, each compiled to native code once and cached, loaded
 * through vs-embed-native's machinery (dynamic-link ABI §3 resolution, §4 rows, a form record run once at load) — in
 * place of one relinked 17 MB builder.
 *
 *   vs-boot --write-manifest <records-root> <source>...            the manifest of every record of those sources
 *   vs-boot [--so <image.so>] [--symtab <file>] [--engine <vs-aot>] [--jobs <n>] [--measure] [--exec-load abi]
 *           --manifest <file> --dir <host>::<guest> [--dir …] <image.wasm> <argv…>
 *
 * THE MANIFEST is text, one module a line, in load order: `<module.wasm path> <fn|form> <name> [<arm> [<fname>]]` — `fn`
 * a fn record (its $entry held, ABI §2), `form` a form record (its zero-parameter $entry run once at load). <arm> is the
 * record's arm count as its module line names it (`arity=`: the arity + 64, | 65536 with `rest=1`), written for a fn
 * module that has one (THE SESSION's harvest writes it; a record without it — vs.core's own — is loaded unnamed, as
 * before); <fname> the name the module publishes under when it is not the record's (`fname=`, the records tool's %xx escape, src/vs/toolchain/records.vs).
 * A fn line with an <arm> is NAMED before its load (ABI §4.5: the image's vs.load.rowname and vs.load.rowarity, k =
 * KBASE + line), so its vr-row-record publishes it through the name's Var — a delta's new body answers after a fresh
 * boot (docs/image-runner-REPORT.md §2m). --write-manifest reads the
 * records tree's own `record` files (vs/toolchain/records.py's layout: `source`, `order`, `module <role> <file> sha256:…
 * <bytes> kind=<k> …`) and writes every module of a record whose `source` is one of <source>..., ordered by the
 * position of its source among the arguments, then the record's `order` line (none: after every numbered one), then
 * its name, then the module's line. It moves bytes and decides nothing a program means; NOTE that this is not THE
 * LINK's order (records.py linkstream matches each record's span digest against its source's forms): an order that
 * runs form records before the definitions they call needs that matching, the manifest producer's job (stream 5's
 * `vs build`), not the loader's.
 *
 * A run, in order:
 *   1. the image's native object: --so, else `vs-aot --build <image.wasm>` (vs-embed-native's rule); its sealed or
 *      unsealed symbol table: --symtab, else <image stem>.symtab
 *   2. THE BUILD: every manifest module's native object by vs-aot's cache law (vs-embed-native's rb_begin / rb_end:
 *      the resident emitter, then cc), at most --jobs cc processes at once (default 2); row `M build …`
 *   3. THE DLOPEN: every object opened and described; row `M dlopen …`
 *   4. --measure: every module instantiated against the image's instance, the image never started and no guest code
 *      run (no init, no form): each import resolved by vs-embed-native's §3 binder, its outcome tallied by class
 *      (`M bind …` rows). A global import §3 refuses is tallied REFUSED and given a zero slot so the module's later
 *      imports are tallied too — a timing and census harness only; nothing it instantiates is ever called. Exit 0.
 *   5. otherwise THE BOOT: the image's `_start` on the session thread (vs-embed-native's), and at the image's FIRST READ
 *      POINT (its first fd_read of fd 0, where THE SESSION waits for its first request) every manifest module loaded in
 *      manifest order on the session thread — L and X rows as vs-embed-native writes them, id 0 — then the dev
 *      protocol served as vs-embed-native serves it. If the image ends before its first read point, row
 *      `B <exit> 0 0 0 0 0 before-first-read-point <trap>` and the image's exit code.
 *
 * Built beside vs-aot (it finds vs-aot, modc/ and jar.path there, as vs-embed-native does):
 *   cc -O2 -Wall -Wno-unused-function -Wno-unused-variable -Wno-format-truncation -rdynamic -I<aot> -I<aot>/out
 *      -I<jdk>/include -I<jdk>/include/linux -DVSEN_AOT_DIR=\"<aot>\" -o <aot>/out/vs-boot <aot>/vs-boot.c -ldl -lpthread -lm
 * It includes vs-embed-native.c whole (its main renamed): every rule below that file's is its own, unchanged.
 */
#define main vs_embed_native_main
#include "vs-embed-native.c"
#undef main
#include <ctype.h>
#include <dirent.h>
#include <limits.h>

/* ── the manifest ───────────────────────────────────────────────────────────────────────────────────────────── */
/* the records tool's unesc (src/vs/toolchain/records.vs): every %xx (two hex digits) its byte */
static char *unesc(const char *s) {
  size_t n = strlen(s), o = 0;
  char *r = malloc(n + 1);
  for (size_t i = 0; i < n; i++) {
    unsigned v;
    if (s[i] == '%' && i + 2 < n && isxdigit((unsigned char) s[i + 1]) && isxdigit((unsigned char) s[i + 2]) &&
        sscanf(s + i + 1, "%2x", &v) == 1) { r[o++] = (char) v; i += 2; }
    else r[o++] = s[i];
  }
  r[o] = 0;
  return r;
}
typedef struct { char *path; int form; char *name; int ri; int arm; char *pub; } ment_t;
static ment_t *man;
static int nman;
#define KBASE 1000000                    /* a manifest record's k: KBASE + its line, never a session module's m<k> */

static int read_manifest(const char *file) {
  FILE *f = fopen(file, "r");
  if (!f) return 0;
  char line[8192];
  while (fgets(line, sizeof line, f)) {
    char p[4200], kind[16], nm[3000] = "", fn[3000] = "";
    int arm = 0;
    if (sscanf(line, "%4199s %15s %2999s %d %2999s", p, kind, nm, &arm, fn) < 2) continue;
    man = realloc(man, sizeof *man * (nman + 1));
    man[nman] = (ment_t) {strdup(p), !strcmp(kind, "form"), strdup(nm), -1, arm > 0 ? arm : 0, fn[0] ? unesc(fn) : strdup(nm)};
    nman++;
  }
  fclose(f);
  return 1;
}

/* ── --write-manifest: the records tree's own lines, ordered, nothing decided ──────────────────────────────────── */
typedef struct { int src; long order; char *name; int line; char *path; int form; int arm; char *fname; } wm_t;
static int wm_cmp(const void *a, const void *b) {
  const wm_t *x = a, *y = b;
  if (x->src != y->src) return x->src - y->src;
  if (x->order != y->order) return x->order < y->order ? -1 : 1;
  int c = strcmp(x->name, y->name);
  return c ? c : x->line - y->line;
}
static int write_manifest(const char *root, char **srcs, int nsrc) {
  DIR *rd = opendir(root);
  if (!rd) { perror(root); return 2; }
  wm_t *v = NULL;
  long nv = 0, ndefs = 0;
  struct dirent *ne;
  while ((ne = readdir(rd))) {
    if (ne->d_name[0] == '.') continue;
    char nsd[4200];
    snprintf(nsd, sizeof nsd, "%s/%s", root, ne->d_name);
    DIR *dd = opendir(nsd);
    if (!dd) continue;
    struct dirent *de;
    while ((de = readdir(dd))) {
      if (de->d_name[0] == '.') continue;
      char dir[8400], rec[8500];
      snprintf(dir, sizeof dir, "%s/%s", nsd, de->d_name);
      snprintf(rec, sizeof rec, "%s/record", dir);
      FILE *f = fopen(rec, "r");
      if (!f) continue;
      char line[8192], name[3000] = "", source[4200] = "";
      long order = LONG_MAX;
      int src = -1, ln = 0;
      typedef struct { char file[600]; int form; int arm; char fname[600]; } mod_t;
      mod_t mods[64];
      int nm = 0;
      while (fgets(line, sizeof line, f)) {
        line[strcspn(line, "\n")] = 0;
        if (!strncmp(line, "name ", 5)) snprintf(name, sizeof name, "%s", line + 5);
        else if (!strncmp(line, "source ", 7)) snprintf(source, sizeof source, "%s", line + 7);
        else if (!strncmp(line, "order ", 6)) order = strtol(line + 6, NULL, 10);
        else if (!strncmp(line, "module ", 7) && nm < 64) {
          char role[600], file[600];
          if (sscanf(line + 7, "%599s %599s", role, file) != 2) continue;
          size_t fl = strlen(file);
          if (fl < 5 || strcmp(file + fl - 5, ".wasm")) continue;      /* a kernel body (k1.body) is no module */
          const char *k = strstr(line, " kind="), *ar = strstr(line, " arity="), *fn = strstr(line, " fname=");
          int kind = k ? atoi(k + 6) : 1;
          snprintf(mods[nm].file, sizeof mods[nm].file, "%s", file);
          mods[nm].arm = ar ? (atoi(ar + 7) | (strstr(line, " rest=1") ? 65536 : 0)) : 0;   /* THE ARMS: + 64 already */
          mods[nm].fname[0] = 0;
          if (fn) sscanf(fn + 7, "%599s", mods[nm].fname);
          mods[nm++].form = kind == 0 || kind == 2;                   /* a statement's or a value def's: run at load */
        }
      }
      fclose(f);
      for (int s = 0; s < nsrc; s++) if (!strcmp(source, srcs[s])) src = s;
      if (src < 0) continue;
      ndefs++;
      for (int m = 0; m < nm; m++) {
        v = realloc(v, sizeof *v * (nv + 1));
        char *p = NULL;
        if (asprintf(&p, "%s/%s", dir, mods[m].file) < 0) return 70;
        v[nv++] = (wm_t) {src, order, strdup(name), ln++, p, mods[m].form, mods[m].form ? 0 : mods[m].arm, strdup(mods[m].fname)};
      }
    }
    closedir(dd);
  }
  closedir(rd);
  qsort(v, nv, sizeof *v, wm_cmp);
  for (long i = 0; i < nv; i++) {
    printf("%s %s %s", v[i].path, v[i].form ? "form" : "fn", v[i].name);
    if (v[i].arm) printf(" %d%s%s", v[i].arm, v[i].fname[0] ? " " : "", v[i].fname);
    printf("\n");
  }
  fprintf(stderr, "vs-boot: manifest: %ld definitions, %ld modules from %d sources\n", ndefs, nv, nsrc);
  return 0;
}

/* ── THE BUILD and THE DLOPEN ─────────────────────────────────────────────────────────────────────────────── */
static double ms(long long ns) { return ns / 1e6; }
static int build_all(int jobs) {
  bjob_t *win = calloc(jobs, sizeof *win);
  int nin = 0, head = 0, hits = 0, built = 0, failed = 0;
  long long emit = 0, ccsum = 0, bytes = 0, t0 = now_ns();
  for (int i = 0; i <= nman; i++) {
    /* the window is full (or the manifest done): wait for the oldest cc */
    while (nin == jobs || (i == nman && nin > 0)) {
      bjob_t *j = &win[head];
      char *w = rb_end(j);
      if (w) { failed++; fprintf(stderr, "vs-boot: build: %s\n", w); free(w); }
      else { built++; ccsum += j->bt.cc_ns; }
      head = (head + 1) % jobs;
      nin--;
    }
    if (i == nman) break;
    size_t n = 0;
    uint8_t *b = read_file(man[i].path, &n);
    if (!b) { failed++; fprintf(stderr, "vs-boot: cannot read %s\n", man[i].path); continue; }
    bytes += (long long) n;
    bjob_t j;
    rb_begin(b, n, &j);
    free(b);
    emit += j.bt.emit_ns;
    if (j.bt.hit) { hits++; continue; }
    if (j.why && !j.pid) { failed++; fprintf(stderr, "vs-boot: build %s: %s\n", man[i].path, j.why); free(j.why); continue; }
    win[(head + nin) % jobs] = j;
    nin++;
  }
  long long t1 = now_ns();
  row("M build %d modules %lld B · cached %d · built %d · failed %d · emit %.0f ms · cc %.0f ms (summed) · wall %.0f ms · jobs %d",
      nman, bytes, hits, built, failed, ms(emit), ms(ccsum), ms(t1 - t0), jobs);
  free(win);
  return failed == 0;
}
static int dlopen_all(void) {
  long long t0 = now_ns(), tmax = 0, tkey = 0, tdl = 0;
  int ok = 0, bad = 0;
  for (int i = 0; i < nman; i++) {
    size_t n = 0;
    long long a = now_ns();
    uint8_t *b = read_file(man[i].path, &n);
    if (!b) { bad++; continue; }
    char so[4500];
    build_t bt;
    char *w = rec_build(b, n, so, sizeof so, &bt);      /* a cache hit: the key and the path, nothing built */
    free(b);
    long long c = now_ns();
    tkey += c - a;
    if (w) { bad++; free(w); continue; }
    module *m = module_open(strdup(so));
    long long d = now_ns();
    tdl += d - c;
    if (!m) { bad++; continue; }
    if (d - c > tmax) tmax = d - c;
    pthread_mutex_lock(&rec_mu);
    int ri = nrecs++;
    recs[ri] = (rec_t) {KBASE + i, m, entry_params(m), d - a, bt, d - c, -1, 0, 0, man[i].form ? 0 : 1};
    pthread_mutex_unlock(&rec_mu);
    man[i].ri = ri;
    ok++;
  }
  long long t1 = now_ns();
  row("M dlopen %d modules · opened %d · failed %d · wall %.0f ms · read + key %.0f ms · dlopen + describe %.0f ms · "
      "slowest dlopen %.3f ms", nman, ok, bad, ms(t1 - t0), ms(tkey), ms(tdl), ms(tmax));
  return bad == 0;
}

/* ── --measure: §3 over every module against the image's instance, tallied by class ─────────────────────────── */
enum { C_MEM, C_EXPORT, C_LEGROW, C_STUB_NOROW, C_STUB_ROW_NOEXPORT, C_STUB_OTHER, C_LEAF, C_REFUSED, C_N };
static const char *const CNAME[C_N] = {"memory", "export", "leg-row", "stub:no-leg-row", "stub:leg-row-but-no-f<i>-export",
                                       "stub:other", "leaf-interned", "refused"};
static long tally[C_N];
static long refused_by_mod[256];         /* by import module letter */
static char first_refusal[600];
static uint64_t zero_slot;
static int measure_bind(void *ctx, const module *m, vs_inst *I, const vsmod_import *im, uint32_t kidx, char **why) {
  rbind_ctx *c = ctx;
  char full[600];
  snprintf(full, sizeof full, "%s.%s", im->module, im->name);
  int cls = -1;
  if (im->kind == VSMOD_MEMORY && !strcmp(full, "env.memory")) cls = C_MEM;
  else if (img_find(!strcmp(im->module, "c") ? im->name : full)) cls = C_EXPORT;
  else if (im->kind == VSMOD_FUNC) {
    int fi = leg_index(full);
    char fn[24];
    snprintf(fn, sizeof fn, "f%d", fi);
    cls = fi < 0 ? C_STUB_NOROW : export_find(img_mod, fn) ? C_LEGROW : C_STUB_ROW_NOEXPORT;
  }
  /* a leaf global: the census runs no guest code (the image never started), so it is tallied resolvable when the image
   * carries THE LEAF RELOCATION's two rows and given the zero slot; the boot interns it (load_leaf) */
  if (cls < 0 && im->kind == VSMOD_GLOBAL && !strcmp(im->module, "l") && img_func("ThreadUnsafeLoadScratch") &&
      img_func("vs.load.intern")) {
    tally[C_LEAF]++;
    I->gimp[kidx] = &zero_slot;
    return 1;
  }
  int nstub0 = c->nstub;
  char *w = NULL;
  int ok = rec_bind(ctx, m, I, im, kidx, &w);
  if (ok) {
    if (cls == C_LEGROW && c->nstub > nstub0) cls = C_STUB_OTHER;
    if (cls < 0) cls = im->kind == VSMOD_GLOBAL ? C_LEAF : C_STUB_OTHER;
    tally[cls]++;
    free(w);
    return 1;
  }
  tally[C_REFUSED]++;
  refused_by_mod[(uint8_t) im->module[0]]++;
  if (!first_refusal[0]) snprintf(first_refusal, sizeof first_refusal, "%s", w ? w : full);
  free(w);
  if (im->kind == VSMOD_GLOBAL) { I->gimp[kidx] = &zero_slot; return 1; }   /* the census harness's zero slot (header) */
  *why = strdup("refused");
  return 0;
}
static int measure_all(void) {
  long long t0 = now_ns(), inst = 0;
  int clean = 0, stubbed = 0, refusing = 0, failed = 0;
  for (int i = 0; i < nman; i++) {
    int ri = man[i].ri;
    if (ri < 0) { failed++; continue; }
    long before_ref = tally[C_REFUSED];
    rbind_ctx c = {&session_thr, &recs[ri], 0};
    char *why = NULL;
    long long a = now_ns();
    vs_inst *I = inst_new(recs[ri].mod, &session_thr.vt, measure_bind, &c, &why);
    inst += now_ns() - a;
    free(why);
    if (!I) { failed++; continue; }
    if (tally[C_REFUSED] > before_ref) refusing++;
    else if (c.nstub) stubbed++;
    else clean++;
  }
  long long t1 = now_ns();
  row("M instantiate %d modules · every import bound %d · with stubs only %d · with a refused import %d · failed %d · "
      "instantiate %.0f ms (summed) · wall %.0f ms", nman, clean, stubbed, refusing, failed, ms(inst), ms(t1 - t0));
  for (int k = 0; k < C_N; k++) row("M bind %s %ld", CNAME[k], tally[k]);
  for (int k = 0; k < 256; k++)
    if (refused_by_mod[k]) row("M refused-module %c %ld", k, refused_by_mod[k]);
  if (first_refusal[0]) row("M first-refusal %s", first_refusal);
  return 0;
}

/* ── THE BOOT: the manifest loaded at the image's first read point ───────────────────────────────────────────── */
static int manifest_loaded;
static int32_t boot_fd_read(vs_inst *I, int32_t fd, int32_t iovs_p, int32_t niov, int32_t pn) {
  if (fd == 0 && !manifest_loaded) {
    manifest_loaded = 1;
    int was = session_thr.host.armed;
    session_thr.host.armed = 0;         /* the loader's own code: a fault here is never a guest trap (img_fd_read's rule) */
    long long t0 = now_ns();
    int loaded = 0, named = 0, unnamed = 0;
    for (int i = 0; i < nman; i++) {
      if (man[i].ri < 0) { row("X 0 0 %d 0 0 0 load not-built %s", KBASE + i, man[i].name); continue; }
      if (!man[i].form && man[i].arm) {         /* ABI §4.5: named before its load, as THE SESSION names what it compiles */
        char *w = NULL;
        int got = load_name(&session_thr, KBASE + i, man[i].pub, man[i].arm, &w);
        if (got > 0) named++;
        else { unnamed++; row("X 0 0 %d 0 0 0 name %s %s", KBASE + i, got ? (w ? w : "failed") : "no-image-rows", man[i].name); }
        free(w);
      }
      load_on(&session_thr, 0, man[i].ri);
      loaded += session_thr.have[man[i].ri];
    }
    row("B 0 %d %d %lld 0 0 manifest-loaded", nman, loaded, (now_ns() - t0) / 1000);
    row("M named %d · not named %d", named, unnamed);
    session_thr.host.armed = was;
  }
  return img_fd_read(I, fd, iovs_p, niov, pn);
}
static int boot_bind(void *ctx, const module *m, vs_inst *I, const vsmod_import *im, uint32_t kidx, char **why) {
  if (im->kind == VSMOD_FUNC && !strcmp(im->module, WASI) && !strcmp(im->name, "fd_read") && !strcmp(im->sig, "iiii:i")) {
    I->fimp[kidx] = (vs_ref) {vs_sigcode(im->sig), (void *) boot_fd_read, I};
    return 1;
  }
  return img_bind(ctx, m, I, im, kidx, why);
}

int main(int argc, char **argv) {
  QUIET_TRAPS = 1;
  if (argc == 4 && !strcmp(argv[1], "--emitd")) return emitd_main(argv[2], argv[3]);
  if (argc >= 3 && !strcmp(argv[1], "--write-manifest")) return write_manifest(argv[2], argv + 3, argc - 3);
  const char *so = NULL, *symtab = NULL, *mf = NULL;
  const char *dirs[64];
  int ndirs = 0, i = 1, jobs = 2, measure = 0;
  for (; i < argc; i++) {
    if (!strcmp(argv[i], "--so") && i + 1 < argc) so = argv[++i];
    else if (!strcmp(argv[i], "--symtab") && i + 1 < argc) symtab = argv[++i];
    else if (!strcmp(argv[i], "--engine") && i + 1 < argc) snprintf(engine_path, sizeof engine_path, "%s", argv[++i]);
    else if (!strcmp(argv[i], "--manifest") && i + 1 < argc) mf = argv[++i];
    else if (!strcmp(argv[i], "--jobs") && i + 1 < argc) jobs = atoi(argv[++i]);
    else if (!strcmp(argv[i], "--measure")) measure = 1;
    else if (!strcmp(argv[i], "--exec-load") && i + 1 < argc) exec_load_abi = !strcmp(argv[++i], "abi");
    else if (!strcmp(argv[i], "--dir") && i + 1 < argc) { if (ndirs < 64) dirs[ndirs++] = argv[++i]; else ++i; }
    else if (!strcmp(argv[i], "-W") && i + 1 < argc) ++i;
    else break;
  }
  if (i >= argc || !ndirs || !mf || jobs < 1) {
    fprintf(stderr, "usage: vs-boot --write-manifest <records-root> <source>...\n"
                    "       vs-boot [--so <image.so>] [--symtab <file>] [--engine <vs-aot>] [--jobs <n>] [--measure]"
                    " [--exec-load abi] --manifest <file> --dir <host>::<guest> [--dir …] <image.wasm> <argv…>\n");
    return 2;
  }
  if (!read_manifest(mf)) { fprintf(stderr, "vs-boot: cannot read the manifest %s\n", mf); return 66; }
  if (nman > MAXREC - 4096) { fprintf(stderr, "vs-boot: %d modules: past the loader's %d records\n", nman, MAXREC - 4096); return 64; }
  const char *image = argv[i];
  long long t0 = now_ns();
  toolchain_init(argv[0]);
  char sop[4500];
  if (!so) {
    char *bav[] = {engine_path, "--build", (char *) image, NULL};
    if (run_capture(bav, sop, sizeof sop) != 0 || access(sop, R_OK)) {
      fprintf(stderr, "vs-boot: no native build of %s (vs-aot --build failed; or name one with --so)\n", image);
      return 1;
    }
    so = sop;
  }
  char st[4200];
  if (!symtab) {
    size_t l = strlen(image);
    snprintf(st, sizeof st, "%.*s.symtab", (int) (l > 5 && !strcmp(image + l - 5, ".wasm") ? l - 5 : l), image);
    symtab = st;
  }
  read_symtab(symtab);
  for (int k = 0; k < 3; k++) FD[k] = (wfd) {1, k, 0, 0};
  for (int k = 0; k < ndirs; k++) {
    char *spec = strdup(dirs[k]), *sep = strstr(spec, "::");
    const char *guest = sep ? sep + 2 : spec;
    if (sep) *sep = 0;
    if (k == 0) snprintf(host_dir, sizeof host_dir, "%s", spec);
    int h = open(spec, O_RDONLY | O_DIRECTORY | O_CLOEXEC);
    if (h < 0) { fprintf(stderr, "vs-boot: --dir %s: %s\n", spec, strerror(errno)); return 66; }
    FD[fdnew(h, 1)].pre = guest;
  }
  int iargc = argc - i;
  char **iav = malloc(sizeof(char *) * (iargc + 1));
  iav[0] = "valuescript.wasm";
  for (int k = 1; k < iargc; k++) iav[k] = argv[i + k];
  iav[iargc] = NULL;
  H.argc = iargc;
  H.argv = iav;
  long long t1 = now_ns();
  img_mod = module_open(so);
  if (!img_mod) return 70;
  session_thr.tid = 0;
  session_thr.has_image = 1;
  session_thr.vt.host = &session_thr.host;
  thread_enter(&session_thr);           /* the census's binds run on this thread: its fault frame and stack are the session's */
  char *why = NULL;
  img_I = inst_new(img_mod, &session_thr.vt, boot_bind, NULL, &why);
  if (!img_I) { fprintf(stderr, "vs-boot: instantiate image: %s\n", why); return 71; }
  if (!img_I->memory || !img_I->memory->shared) die("the image defines no shared memory");
  img_mem = img_I->memory;
  long long t2 = now_ns();
  int nexp = (int) img_mod->d->nexports;
  row("M image %s · %u functions · %d exports · %d leg rows · %d function rows · toolchain %.0f ms · dlopen + instantiate "
      "%.1f ms", so, img_mod->d->nfuncs, nexp, nlegs, nfnrows, ms(t1 - t0), ms(t2 - t1));
  row("M manifest %s · %d modules", mf, nman);
  build_all(jobs);
  dlopen_all();
  if (measure) {
    measure_all();
    if (emitd_in) fclose(emitd_in);
    if (emitd_pid > 0) waitpid(emitd_pid, NULL, 0);
    return 0;
  }
  struct sigaction sa;
  memset(&sa, 0, sizeof sa);
  sa.sa_sigaction = on_fault;
  sa.sa_flags = SA_ONSTACK | SA_SIGINFO | SA_NODEFER;
  sigaction(SIGSEGV, &sa, 0);
  sigaction(SIGBUS, &sa, 0);
  jq_init(&sjq);
  long long t3 = now_ns();
  pthread_t sth = spawn_big(session_main, NULL);
  serve();
  feed("", 0, 1);
  pthread_join(sth, NULL);
  if (!manifest_loaded) {
    char *t = session_thr.host.trapped ? trap_text(session_thr.host.trap) : strdup("-");
    row("B %d 0 0 %lld 0 0 before-first-read-point %s", image_exit, (now_ns() - t3) / 1000, t);
    free(t);
  }
  for (int t = 0; t < nworkers; t++) { job_t q = {.op = 3}; run_job(t + 1, &q); pthread_join(workers[t]->pt, NULL); }
  if (emitd_in) fclose(emitd_in);
  if (emitd_pid > 0) waitpid(emitd_pid, NULL, 0);
  return image_exit < 0 ? 0 : image_exit;
}
