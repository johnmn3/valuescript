/*
 * aot/test/prepare-lazy.c: the test of THE PREPARE, per command (vs.c prepare_once). A pack unpacked since the last
 * prepare (out/pin.unpacked newer than the stamp) prepares what the launched command runs on: `vs -e` the -e evaluator
 * only (out/prepared), never the REPL; the REPL's own first launch the REPL (out/prepared-repl). It FAILS if `vs -e`
 * prepares the REPL again (MEASURED 2026-12-13 on a fresh clone at 3298335813a: 31.5 s of the first -e's 70.0 s were the
 * REPL's two bake-image runs). Also the fresh-install notice: with release/RELEASE.edn and nothing installed, the hint
 * is `vs hydrate`, not "`vs upgrade` moves up". And A NEW ENGINE IS TRIED BEFORE IT IS USED (vs.c engine_tried): this <aot>'s
 * own engine passes; one whose translator dies, whose answer is wrong or whose compiled program dies ends the launch with 69,
 * names the commit to go back to, prepares nothing, and is tried again by the next launch. Until 2026-12-26 each of them was
 * "done".
 *
 * A scratch tree holds a copy of every ENGINE_SOURCES file, this <aot>'s out/vs and a manifest written for the copy,
 * so the engine is current; its launcher is a stub vs-aot (/bin/true), so nothing runs or compiles.
 *
 *   cc -Wno-format-truncation -o <aot>/out/prepare-lazy-test <aot>/test/prepare-lazy.c && <aot>/out/prepare-lazy-test
 *
 * It needs <aot>/out/vs built from this <aot>'s vs.c (aot/build.c). PREPARE_TEST_AOT / PREPARE_TEST_VS name another
 * <aot> or vs. It prints PASS or FAIL for each check and exits 0 only when all pass.
 */
#define _GNU_SOURCE
#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <sys/wait.h>
#include <unistd.h>
#include "../sha256.h"
#include "../engine-sources.h"

static int FAILS;
static char T[PATH_MAX], AOTT[PATH_MAX + 32], OUTT[PATH_MAX + 64], ERR[16384];

static void put(const char *path, const char *text) {
  FILE *f = fopen(path, "w");
  if (!f || fputs(text, f) < 0 || fclose(f) != 0) { perror(path); exit(2); }
}
static void copy(const char *from, const char *to, mode_t mode) {
  FILE *a = fopen(from, "rb"), *b = a ? fopen(to, "wb") : 0;
  if (!a || !b) { perror(a ? to : from); exit(2); }
  char buf[65536];
  size_t n;
  while ((n = fread(buf, 1, sizeof buf, a)) > 0) if (fwrite(buf, 1, n, b) != n) { perror(to); exit(2); }
  fclose(a);
  if (fclose(b) != 0) { perror(to); exit(2); }
  chmod(to, mode);
}
static void mkdirs(const char *p) {
  char b[PATH_MAX * 2];
  snprintf(b, sizeof b, "%s", p);
  for (char *s = b + 1; *s; s++) if (*s == '/') { *s = 0; mkdir(b, 0755); *s = '/'; }
  mkdir(b, 0755);
}
static int has(const char *p) { struct stat st; return stat(p, &st) == 0; }
static int stamp(const char *name) { char p[PATH_MAX * 2]; snprintf(p, sizeof p, "%s/%s", OUTT, name); return has(p); }
/* `vs <args>` launched as bin/vs launches it, stdin empty; its exit, its stderr in ERR */
static int vs(const char *args) {
  char cmd[PATH_MAX * 8], p[PATH_MAX + 16];
  snprintf(cmd, sizeof cmd,
           "cd %s/cwd && env -u VS_FRONT -u VS_UPGRADE -u VS_E_SNAP -u VS_RUN_CACHE -u VS_COMPILE_CACHE -u VS_REPL_ENTRY "
           "VSROOT=%s/tree VS_LAUNCHER=%s/tree/bin/vs VS_AOT_DIR=%s/stub VS_AOT_CACHE=%s/cache XDG_CACHE_HOME=%s/xdg "
           "TMPDIR=%s/tmp timeout 120 %s/vs %s </dev/null >/dev/null 2>%s/err",
           T, T, T, T, T, T, T, OUTT, args, T);
  int st = system(cmd);
  snprintf(p, sizeof p, "%s/err", T);
  FILE *f = fopen(p, "r");
  size_t k = f ? fread(ERR, 1, sizeof ERR - 1, f) : 0;
  ERR[k] = 0;
  if (f) fclose(f);
  return WIFEXITED(st) ? WEXITSTATUS(st) : 128;
}
static void expect(int ok, const char *what) {
  printf("%s %s\n", ok ? "PASS" : "FAIL", what);
  if (!ok) { FAILS++; printf("     stderr: %s\n", ERR); }
}
static int said(const char *s) { return strstr(ERR, s) != 0; }

/* a pack unpacked `later` seconds from now, its vs-aot and vs-interp these scripts */
static void unpacked(int later, const char *vsaot, const char *interp) {
  char p[PATH_MAX * 2];
  struct timeval tv[2];
  const char *t[2] = {vsaot, interp}, *n[2] = {"vs-aot", "vs-interp"};
  for (int i = 0; i < 2; i++) if (t[i]) {
    snprintf(p, sizeof p, "%s/%s", OUTT, n[i]);
    unlink(p);
    put(p, t[i]);
    chmod(p, 0755);
  }
  gettimeofday(&tv[0], 0);
  tv[0].tv_sec += later;
  tv[1] = tv[0];
  snprintf(p, sizeof p, "%s/pin.unpacked", OUTT);
  utimes(p, tv);
}
/* `prepared` and `worked` as of now + `later`: the pack before was prepared and right */
static void stamps_now(int later) {
  char p[PATH_MAX * 2];
  const char *n[2] = {"prepared", "worked"};
  struct timeval tv[2];
  gettimeofday(&tv[0], 0);
  tv[0].tv_sec += later;
  tv[1] = tv[0];
  for (int i = 0; i < 2; i++) { snprintf(p, sizeof p, "%s/%s", OUTT, n[i]); utimes(p, tv); }
}
/* a pack unpacked ten seconds ago into a clone that has prepared none */
static void fresh(const char *vsaot, const char *interp) {
  char p[PATH_MAX * 2];
  const char *n[2] = {"prepared", "worked"};
  unpacked(-10, vsaot, interp);
  for (int i = 0; i < 2; i++) { snprintf(p, sizeof p, "%s/%s", OUTT, n[i]); unlink(p); }
}

int main(int argc, char **argv) {
  (void) argc;
  char self[PATH_MAX], aot[PATH_MAX], vsbin[PATH_MAX + 16], p[PATH_MAX * 2], q[PATH_MAX * 2];
  ssize_t r = readlink("/proc/self/exe", self, sizeof self - 1);
  if (r <= 0) { perror(argv[0]); return 2; }
  self[r] = 0;
  *strrchr(self, '/') = 0;   /* <aot>/out */
  snprintf(aot, sizeof aot, "%s", self);
  *strrchr(aot, '/') = 0;    /* <aot> */
  if (getenv("PREPARE_TEST_AOT")) snprintf(aot, sizeof aot, "%s", getenv("PREPARE_TEST_AOT"));
  snprintf(vsbin, sizeof vsbin, "%s/vs", self);
  if (getenv("PREPARE_TEST_VS")) snprintf(vsbin, sizeof vsbin, "%s", getenv("PREPARE_TEST_VS"));
  if (access(vsbin, X_OK) != 0) { fprintf(stderr, "prepare-lazy-test: no %s (aot/build.c)\n", vsbin); return 2; }
  const char *tmp = getenv("TMPDIR");
  snprintf(T, sizeof T, "%s/prepare-lazy-test.XXXXXX", tmp && *tmp ? tmp : "/tmp");
  if (!mkdtemp(T)) { perror("mkdtemp"); return 2; }
  /* the scratch tree: <T>/tree/src/engine/aot with every engine source, out/vs and its manifest */
  snprintf(AOTT, sizeof AOTT, "%s/tree/src/engine/aot", T);
  snprintf(OUTT, sizeof OUTT, "%s/out", AOTT);
  mkdirs(OUTT);
  for (int i = 0; ENGINE_SOURCES[i]; i++) {
    snprintf(p, sizeof p, "%s/%s", aot, ENGINE_SOURCES[i]);
    snprintf(q, sizeof q, "%s/%s", AOTT, ENGINE_SOURCES[i]);
    char d[PATH_MAX * 2];
    snprintf(d, sizeof d, "%s", q);
    *strrchr(d, '/') = 0;
    mkdirs(d);
    copy(p, q, 0644);
  }
  snprintf(q, sizeof q, "%s/vs", OUTT);
  copy(vsbin, q, 0755);
  if (!engine_manifest_write(AOTT, OUTT)) { fprintf(stderr, "prepare-lazy-test: the manifest\n"); return 2; }
  snprintf(p, sizeof p, "%s/stub/out", T); mkdirs(p);
  snprintf(p, sizeof p, "%s/stub/out/vs-aot", T);
  if (symlink("/bin/true", p) != 0) { perror(p); return 2; }
  snprintf(p, sizeof p, "%s/cwd", T); mkdirs(p);
  snprintf(p, sizeof p, "%s/tmp", T); mkdirs(p);
  snprintf(p, sizeof p, "%s/tree/bin", T); mkdirs(p);
  snprintf(p, sizeof p, "%s/tree/release", T); mkdirs(p);
  snprintf(p, sizeof p, "%s/tree/release/RELEASE.edn", T);
  put(p, ";; release/RELEASE.edn (the test's)\n{:base {:version \"0.0.1\"}}\n");
  /* a pack just unpacked: fetch.sh's stamp, no prepare yet */
  snprintf(p, sizeof p, "%s/pin.unpacked", OUTT);
  put(p, "0000\n");

  vs("-e '(+ 1 2)'");
  expect(said("preparing this install") && said("`vs -e` evaluator"), "first -e after an unpack: prepares the -e evaluator");
  expect(!said("REPL start") && !stamp("prepared-repl"), "first -e after an unpack: does NOT prepare the REPL");
  expect(stamp("prepared"), "first -e: out/prepared written");
  expect(said("`vs hydrate` installs") && !said("`vs upgrade` moves up"),
         "nothing installed: the notice says vs hydrate, not vs upgrade");
  vs("-e '(+ 1 2)'");
  expect(!said("preparing"), "second -e: prepares nothing");
  vs("");
  expect(said("preparing the REPL") && said("`vs` REPL start") && !said("evaluator"),
         "first REPL launch: prepares the REPL, and only it");
  expect(stamp("prepared-repl"), "first REPL launch: out/prepared-repl written");
  vs("");
  expect(!said("preparing"), "second REPL launch: prepares nothing");
  /* a newer pack unpacked: -e prepares its evaluator again, still not the REPL */
  {
    struct timeval tv[2];
    gettimeofday(&tv[0], 0);
    tv[0].tv_sec += 30;
    tv[1] = tv[0];
    snprintf(p, sizeof p, "%s/pin.unpacked", OUTT);
    utimes(p, tv);
  }
  vs("-e '(+ 1 2)'");
  expect(said("`vs -e` evaluator") && !said("REPL start"), "a newer pack: -e prepares the evaluator again, not the REPL");

  /* a new engine is tried: this <aot>'s own, then three that do not work */
  static const char HEAD[] = "0123456789abcdef0123456789abcdef01234567";
  snprintf(p, sizeof p, "%s/tree/.git", T); mkdirs(p);
  snprintf(p, sizeof p, "%s/tree/.git/HEAD", T); put(p, HEAD);
  const char *own[] = {"vs-aot", "vs-interp", "vs-load"};
  for (int i = 0; i < 3; i++) {
    snprintf(p, sizeof p, "%s/%s", self, own[i]);
    snprintf(q, sizeof q, "%s/%s", OUTT, own[i]);
    copy(p, q, 0755);
  }
  unpacked(60, 0, 0);
  vs("-e '(+ 1 2)'");
  expect(!said("does not work") && said("preparing this install"), "this engine: tried, and prepared");
  char worked[64] = "";
  snprintf(p, sizeof p, "%s/worked", OUTT);
  FILE *f = fopen(p, "r");
  if (f) { size_t k = fread(worked, 1, sizeof worked - 1, f); worked[k] = 0; fclose(f); }
  expect(!strcmp(worked, HEAD), "this engine: out/worked names the commit");
  stamps_now(70);
  int rc;
  static const char *const dead = "#!/bin/sh\nif [ \"$1\" = --ir ]; then cp \"$2\" \"${0%/*}/seen.wasm\"; kill -SEGV $$; fi\nexit 1\n",
                    *const says = "#!/bin/sh\necho 6765020295\n", *const lies = "#!/bin/sh\necho 6765020294\n",
                    *const fine = "#!/bin/sh\ncase $1 in --ir) echo x.vsi ;; --cc-ready) ;; *) echo 6765020295 ;; esac\n",
                    *const half = "#!/bin/sh\ncase $1 in --ir) echo x.vsi ;; --cc-ready) ;; *) kill -SEGV $$ ;; esac\n";
  unpacked(80, dead, says);
  rc = vs("-e '(+ 1 2)'");
  expect(rc == 69 && said("does not work on this machine: its translator died of signal 11"), "a translator that dies: exit 69, said");
  expect(said("`git checkout 0123456789ab`"), "a translator that dies: the version that worked is named");
  expect(!said("preparing"), "a translator that dies: nothing is prepared");
  rc = vs("-e '(+ 1 2)'");
  expect(rc == 69 && said("does not work"), "a translator that dies: the next launch tries again");
  unpacked(80, fine, lies);
  rc = vs("");
  expect(rc == 69 && said("a program it interpreted gave a wrong answer") && !said("preparing"), "a wrong answer, at the REPL: exit 69, said, nothing prepared");
  unpacked(80, half, says);
  rc = vs("--version");
  expect(rc == 69 && said("a program it compiled died of signal 11"), "a compiled program that dies: the install, exit 69, said");
  setenv("VS_ENGINE_CHECK", "0", 1);
  vs("-e '(+ 1 2)'");
  unsetenv("VS_ENGINE_CHECK");
  expect(!said("does not work") && said("preparing this install"), "VS_ENGINE_CHECK=0: goes on without it");
  unpacked(90, fine, says);
  vs("-e '(+ 1 2)'");
  expect(!said("does not work") && said("preparing this install"), "a pack that works after one that did not: tried, and prepared");
  /* the user's own line straight after an unpack: the interpreted half alone, in the launch that prepares; after an install, none */
  static const char *const notes = "#!/bin/sh\necho x >> \"${0%/*}/starts\"\ncase $1 in --ir) echo x.vsi ;; --cc-ready) ;; *) echo 6765020295 ;; esac\n";
  fresh(half, says);
  vs("-e '(+ 1 2)'");
  expect(!said("does not work") && said("preparing this install") && stamp("prepared") && stamp("worked"),
         "the first -e straight after an unpack: the compiled half is not tried, out/worked written");
  fresh(half, says);
  vs("--version");
  rc = vs("--version");
  expect(rc == 69 && said("a program it compiled died of signal 11"), "a compiled program that dies at the install: the next launch tries again");
  fresh(notes, says);
  vs("--version");
  snprintf(q, sizeof q, "%s/starts", OUTT);
  int n = 0, c;
  if ((f = fopen(q, "r"))) { while ((c = getc(f)) != EOF) n += c == '\n'; fclose(f); }
  expect(n >= 3 && said("preparing this install") && stamp("prepared") && stamp("worked"),
         "the install, vs --version: both halves tried, out/prepared and out/worked written");
  snprintf(q, sizeof q, "%s/starts", OUTT); unlink(q);
  vs("-e '(+ 1 2)'");
  expect(!said("preparing") && !stamp("starts"), "the first -e after the install: prepares nothing, starts nothing of the pack");
  vs("upgrade");   /* this tree has no bin/vs: nothing brings an engine */
  expect(stamp("vs"), "an upgrade that brings no engine leaves the one that stands");
  /* the program tried is test/tried.wat's */
  char cmd[PATH_MAX * 4];
  snprintf(cmd, sizeof cmd, "wat2wasm %s/test/tried.wat -o %s/tried.wasm 2>/dev/null", aot, T);
  if (system("command -v wat2wasm >/dev/null") == 0) {
    int same = system(cmd) == 0;
    snprintf(cmd, sizeof cmd, "cmp %s/tried.wasm %s/seen.wasm", T, OUTT);
    expect(same && system(cmd) == 0, "the program tried is test/tried.wat");
  } else printf("SKIP the program tried is test/tried.wat (no wat2wasm)\n");

  snprintf(cmd, sizeof cmd, "rm -rf %s", T);
  if (!FAILS && system(cmd) != 0) fprintf(stderr, "prepare-lazy-test: %s left behind\n", T);
  printf("prepare-lazy-test: %d failed\n", FAILS);
  return FAILS ? 1 : 0;
}
