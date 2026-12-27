/*
 * aot/test/records.c: the test of `vs-aot --records <list> <run list>` (vs-aot.c records_main, ModC class Records): a program's
 * stored definitions, a small wasm module each, compiled once and found again by their bytes.
 *
 * MEASURED before (2026-12-26): vs-aot had no such command; `vs run` linked every definition into one module again and
 * compiled that.
 *
 *   cc -Wno-format-truncation -o <aot>/out/records-test <aot>/test/records.c -ldl && <aot>/out/records-test
 *   env: WAT2WASM (default wat2wasm), VS_AOT_CACHE (default: a directory of the test's own)
 *
 * It prints PASS or FAIL for each check and exits 0 only when all pass.
 */
#define _GNU_SOURCE
#include <dlfcn.h>
#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <unistd.h>
#include "../vsmod.h"

static int FAILS;
static char T[PATH_MAX], AOT[PATH_MAX];
static void check(int ok, const char *what) { printf("%s %s\n", ok ? "PASS" : "FAIL", what); if (!ok) FAILS++; }

/* a command's exit status, its stdout in out */
static int run(char *out, size_t cap, const char *fmt, const char *a, const char *b, const char *c) {
  char cmd[PATH_MAX * 4];
  size_t n;
  snprintf(cmd, sizeof cmd, fmt, a, b, c);
  FILE *p = popen(cmd, "r");
  if (!p) return -1;
  n = fread(out, 1, cap - 1, p);
  out[n] = 0;
  while (n && out[n - 1] == '\n') out[--n] = 0;
  int s = pclose(p);
  return WIFEXITED(s) ? WEXITSTATUS(s) : 128 + WTERMSIG(s);
}
static char SHA[8][65];
/* the record: a function of one argument that calls `callee` by name with it and `with`; `leaf` a text it holds */
static void record(int k, const char *callee, int with, const char *leaf) {
  char p[PATH_MAX * 2], out[256];
  snprintf(p, sizeof p, "%s/r%d.wat", T, k);
  FILE *f = fopen(p, "w");
  if (!f) { perror(p); exit(2); }
  fprintf(f,
          "(module (type $1 (func (param i32) (result i32))) (type $3 (func (param i32 i32 i32) (result i32)))\n"
          " (import \"env\" \"memory\" (memory 1 32768 shared))\n"
          " (import \"u\" \"d2\" (func $d2 (type $3)))\n"
          " (import \"l\" \"%s\" (global $f i32)) (import \"l\" \"%s\" (global $t i32))\n"
          " (func $go (type $1) (call $d2 (local.get 0) (i32.const %d) (global.get $f)))\n"
          " (func $text (type $1) (global.get $t))\n"
          " (export \"$entry\" (func $go)) (export \"text\" (func $text)))\n", callee, leaf, with);
  fclose(f);
  if (run(out, sizeof out, "cd '%s' && %s --enable-threads %s.wat -o r.wasm 2>&1", T, getenv("WAT2WASM") ? getenv("WAT2WASM") : "wat2wasm",
          (snprintf(p, sizeof p, "r%d", k), p)) != 0) { printf("wat2wasm: %s\n", out); exit(2); }
  char from[PATH_MAX * 2], to[PATH_MAX * 2];
  snprintf(from, sizeof from, "%s/r.wasm", T);
  snprintf(to, sizeof to, "%s/a b%d.wasm", T, k);   /* a path may hold a space */
  rename(from, to);
  if (run(out, sizeof out, "sha256sum '%s' | cut -c1-64%s%s", to, "", "") != 0 || strlen(out) != 64) exit(2);
  memcpy(SHA[k], out, 65);
}
/* vs-aot --records over the records ks: its exit status, what it printed in out */
static int records(const char *env, const int *ks, int n, char *out, size_t cap) {
  char p[PATH_MAX * 2];
  snprintf(p, sizeof p, "%s/list", T);
  FILE *f = fopen(p, "w");
  if (!f) { perror(p); exit(2); }
  for (int i = 0; i < n; i++) fprintf(f, "%s/a b%d.wasm %s 1 65 0 my.lib/f%d\n", T, ks[i], SHA[ks[i]], ks[i]);
  fclose(f);
  return run(out, cap, "%s '%s' --records \"$T/list\" \"$T/run\" 2> \"$T/err\"%s", env, AOT, "");
}
static void *SO;
static const vsmod_desc *object(int k) {
  char p[PATH_MAX * 2], l[PATH_MAX * 2], sym[64];
  const vsmod_desc *d = 0;
  snprintf(p, sizeof p, "%s/run", T);
  snprintf(sym, sizeof sym, "vsmod_describe_%.16s", SHA[k]);
  FILE *f = fopen(p, "r");
  while (f && !d && fgets(l, sizeof l, f)) {
    l[strcspn(l, "\n")] = 0;
    if (strncmp(l, "objects ", 8) || !(SO = dlopen(l + 8, RTLD_LAZY | RTLD_LOCAL))) continue;
    vsmod_describe_fn g = (vsmod_describe_fn) dlsym(SO, sym);
    if (g) d = g();
  }
  if (f) fclose(f);
  return d;
}
static int32_t answers(vs_inst *I, int32_t a, int32_t b) { (void) I; return a * 100 + b; }
static int32_t by_member(vs_inst *I, int32_t a, int32_t b, int32_t name) { (void) I; return a * 100 + b + name; }
static const vsmod_export *export_of(const vsmod_desc *d, const char *name) {
  for (uint32_t i = 0; i < d->nexports; i++) if (!strcmp(d->exports[i].name, name)) return &d->exports[i];
  return 0;
}

int main(void) {
  char self[PATH_MAX], out[4096];
  ssize_t n = readlink("/proc/self/exe", self, sizeof self - 1);
  if (n < 0) return 2;
  self[n] = 0;
  *strrchr(self, '/') = 0;
  snprintf(AOT, sizeof AOT, "%s/vs-aot", self);
  snprintf(T, sizeof T, "/tmp/vs-records-test.XXXXXX");
  if (!mkdtemp(T)) return 2;
  setenv("T", T, 1);
  if (!getenv("VS_AOT_CACHE")) { char c[PATH_MAX * 2]; snprintf(c, sizeof c, "%s/cache", T); setenv("VS_AOT_CACHE", c, 1); }
  char mark[64];
  snprintf(mark, sizeof mark, "t%ld", (long) getpid());   /* records no earlier run of the test left in a shared cache */
  char leaf[96];
  snprintf(leaf, sizeof leaf, "\\01s%s\\00thing", mark);  /* a symbol with a namespace: its text holds a NUL */
  record(0, "other/f", 7, leaf);
  record(1, "other/f", 8, mark);
  record(2, "other/g", 9, mark);
  record(3, "other/h", 10, mark);

  int two[] = {0, 1, 1}, edited[] = {0, 2}, fresh[] = {0, 3};
  int rc = records("", two, 3, out, sizeof out);
  check(rc == 0 && !strcmp(out, "3 2"), "three lines of two records: two compiled");
  if (rc) { run(out, sizeof out, "head -c 400 \"$T/err\"%s%s%s", "", "", ""); printf("     exit %d: %s\n", rc, out); }
  rc = records("", two, 3, out, sizeof out);
  check(rc == 0 && !strcmp(out, "3 0"), "again: none compiled");
  rc = records("", edited, 2, out, sizeof out);
  check(rc == 0 && !strcmp(out, "2 1"), "one definition edited: that one compiled");
  rc = records("VS_AOT_NO_COMPILE=1", edited, 2, out, sizeof out);
  check(rc == 0 && !strcmp(out, "2 0"), "VS_AOT_NO_COMPILE with every object there");
  rc = records("VS_AOT_NO_COMPILE=1", fresh, 2, out, sizeof out);
  check(rc == 69, "VS_AOT_NO_COMPILE with one missing: refused, exit 69");

  {   /* the same text through the build of one module, the compile session's way */
    char so[PATH_MAX * 2], b[PATH_MAX * 2];
    int whole = 0;
    snprintf(b, sizeof b, "%s/a b0.wasm", T);
    rc = run(so, sizeof so, "'%s' --build '%s' 2> \"$T/err\"%s", AOT, b, "");
    void *h = rc ? 0 : dlopen(so, RTLD_LAZY | RTLD_LOCAL);
    vsmod_describe_fn g = h ? (vsmod_describe_fn) dlsym(h, "vsmod_describe") : 0;
    for (uint32_t i = 0; g && i < g()->nimports; i++)
      if (g()->imports[i].kind == VSMOD_GLOBAL && strstr(g()->imports[i].name, "\xc0\x80thing")) whole = 1;
    check(whole, "vs-aot --build keeps it whole too");
  }
  const vsmod_desc *d = object(0);
  check(d != 0, "a record's object found by its bytes");
  if (d) {
    int by = -1, text = -1, member = -1, g = 0;
    static vs_ref f[16];
    static uint64_t slot[16];
    static uint64_t *gimp[16];
    static vs_inst *I;
    size_t want = strlen("\001s") + strlen(mark) + 2 + strlen("thing");
    int fi = 0;
    for (uint32_t i = 0; i < d->nimports; i++) {
      const vsmod_import *m = &d->imports[i];
      if (m->kind == VSMOD_FUNC) {
        if (!strcmp(m->module, "s") && !strcmp(m->name, "2 other/f")) by = fi;
        if (!strcmp(m->module, "u") && !strcmp(m->name, "d2")) member = fi;
        fi++;
      }
      if (m->kind == VSMOD_GLOBAL) {
        if (m->name[0] == 1 && strlen(m->name) == want && strstr(m->name, "\xc0\x80thing")) text = g;
        g++;
      }
    }
    check(by >= 0, "its call by name is bound once: the import \"s\" \"2 other/f\"");
    check(export_of(d, "by 2 other/f") != 0, "and its own call by name, for a name bound late: the export \"by 2 other/f\"");
    check(text >= 0, "a text with a NUL is whole in the C (the NUL as C0 80)");
    if (by >= 0 && member >= 0 && text >= 0 && export_of(d, "by 2 other/f")) {
      I = calloc(1, 4096);
      for (int i = 0; i < 16; i++) gimp[i] = &slot[i];
      I->fimp = f;
      I->gimp = gimp;
      f[by] = (vs_ref) {vs_sigcode("ii:i"), (void *) answers, I};
      f[member] = (vs_ref) {vs_sigcode("iii:i"), (void *) by_member, I};
      for (int i = 0; i < 16; i++) *(int32_t *) &slot[i] = 1000000;
      int32_t (*go)(vs_inst *, int32_t) = (int32_t (*)(vs_inst *, int32_t)) d->funcs[export_of(d, "$entry")->index - d->nfuncs_imported];
      int32_t (*own)(vs_inst *, int32_t, int32_t) = (int32_t (*)(vs_inst *, int32_t, int32_t)) d->funcs[export_of(d, "by 2 other/f")->index - d->nfuncs_imported];
      check(go(I, 5) == 507, "the call reaches what the import was bound to");
      check(own(I, 5, 7) == 1000507, "the record's own call goes through u.d2, the name last");
    }
  }
  run(out, sizeof out, "rm -rf \"$T\"%s%s%s", "", "", "");
  printf("RESULT: %s (%d failed)\n", FAILS ? "FAIL" : "PASS", FAILS);
  return FAILS != 0;
}
