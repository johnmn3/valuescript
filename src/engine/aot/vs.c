/*
 * vs — the `vs` command, natively (BUILD-CUTOVER §5 C7, §5a). In C, the one compiled piece outside the module
 * compiler: it finds the tree and the front, keeps the front current, and execs the native launcher on it with the
 * vs.host bridge on. Every decision about a command line — the verbs, their options, the composition, the compile,
 * the run — is the front's: vs.main (src/vs/main.vs, its entry src/vs/main/front.vs), a ValueScript program. This
 * file decides nothing a command means; it hashes files and starts processes.
 *
 *   vs [args...]
 *
 * exec: <aot>/out/vs-aot --host --inherit-env --env VSROOT=<tree> --env PWD=<cwd> --env VS_FRONT=<front.wasm>
 *       --dir /::/ <front.wasm> args...
 * so the front runs native (its object built once by vs-aot's cache law and reused), reads its environment, reaches
 * the file system at `/`, runs other programs through the bridge's proc family (aot/vs-bridge.h), and its exit code
 * is this command's.
 *
 * THE FRONT KEEPS ITSELF CURRENT, as the builder does: the front is compiled by a front. <cache>/front/<the tree's realpath,
 * each / as %>/ (main; THE FRONT IS THE TREE'S, sibling_adopt) holds the
 * current one (front.wasm, its front.names) and its manifest (front.sources: `<sha256> <path>` for every source its
 * compile composed — `vs compile <entry> --print-sources`, the front's own answer). A launch hashes those files; all
 * equal, the cached front runs. Any differing (or no cached front), the front is rebuilt by the cached front — or, the
 * first time, by the committed seed <tree>/src/vs/main/front.wasm — with `vs compile <entry> -o …`, under a lock
 * (<cache>/front/lock), published by rename, its manifest last. The seed need only be able to compile the entry; it
 * is never run once a cached front exists. Once per commit (THE TREE'S COMMIT STAMP, <front dir>/commit; John 9:54-9:55
 * PM ET 2026-11-30, freshness is the commit): a launch whose HEAD equals the stamp of a clean tree hashes nothing; a moved
 * HEAD runs the refresh above, once.
 *
 * The tree: $VSROOT, else -DVS_ROOT when compiled in, else the one this executable sits in (<tree>/src/engine/aot/out/vs: self_locate; aot/build.c and //engine compile no path in). $VS_FRONT names a front
 * to run as is (no manifest, no rebuild). The cache: vs-aot's ($VS_AOT_CACHE, else $XDG_CACHE_HOME/vs/aot, else
 * $HOME/.cache/vs/aot).
 */
#define _GNU_SOURCE
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <ftw.h>
#include <limits.h>
#include <signal.h>
#include <spawn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#ifndef _WIN32
#include <sys/select.h>
#endif
#include <sys/wait.h>
#ifndef _WIN32
#include <sys/file.h>
#endif
#include <time.h>
#include <unistd.h>
#include "sha256.h"
#include "engine-sources.h"
#if defined(__APPLE__)   /* R8 darwin: struct stat names its times st_*timespec there */
  #define st_mtim st_mtimespec
  #define st_atim st_atimespec
  #define st_ctim st_ctimespec
#include <mach-o/dyld.h>
#endif

#ifndef VS_ROOT
#define VS_ROOT ""
#endif
#ifndef VS_AOT_DIR
#define VS_AOT_DIR ""
#endif

extern char **environ;
static char ROOT[PATH_MAX], AOT[PATH_MAX], CWD[PATH_MAX], ENVROOT[PATH_MAX + 16], ENVPWD[PATH_MAX + 16],
            ENVFRONT[PATH_MAX + 64];

static int exists(const char *p) { struct stat st; return stat(p, &st) == 0; }
/* <aot> and the tree from this executable's own path (<aot>/out/vs); 0 when it cannot be read */
static int self_locate(char *aot, char *root) {
  char self[PATH_MAX], up[PATH_MAX + 16], *s;
#if defined(__APPLE__)
  char q[PATH_MAX];
  uint32_t sz = sizeof q;
  if (_NSGetExecutablePath(q, &sz) != 0 || !realpath(q, self)) return 0;
#else
  ssize_t r = readlink("/proc/self/exe", self, sizeof self - 1);
  if (r <= 0) return 0;
  self[r] = 0;
#endif
  for (int k = 0; k < 2; k++) { if (!(s = strrchr(self, '/'))) return 0; *s = 0; }   /* <aot>/out/vs -> <aot> */
  snprintf(aot, PATH_MAX, "%s", self);
  snprintf(up, sizeof up, "%s/../../..", self);
  return realpath(up, root) != 0;
}
static void die(int code, const char *what, const char *detail) {
  fprintf(stderr, "vs: %s%s%s\n", what, detail ? ": " : "", detail ? detail : "");
  exit(code);
}
#ifdef _WIN32
/* the guest (WASI: POSIX paths) names a drive path as /C:/… under the "/" preopen (win32/vs_platform_win32.c's wpath
 * maps it back): a guest handed "D:/a/x" took it as relative and joined it to PWD — MEASURED 2026-11-30 9:17 PM ET,
 * windows-latest (Actions run 46558703874): "vs: no such program file: D:/a/valuescript/valuescript/src/vs/main/front.vs" */
static void guest_path(char *out, size_t n, const char *p) {
  int drive = ((p[0] | 32) >= 'a' && (p[0] | 32) <= 'z') && p[1] == ':';
  snprintf(out, n, "%s%s", drive ? "/" : "", p);
  for (char *c = out; *c; c++) if (*c == '\\') *c = '/';
}
/* a path the guest gave back (/C:/…) as the host names it (C:/…) */
static void host_path(char *p) {
  if (p[0] == '/' && ((p[1] | 32) >= 'a' && (p[1] | 32) <= 'z') && p[2] == ':') memmove(p, p + 1, strlen(p));
}
#endif
static void cache_root(char *out, size_t n) {
  const char *v = getenv("VS_AOT_CACHE");
  if (v && *v) { snprintf(out, n, "%s", v); return; }
  v = getenv("XDG_CACHE_HOME");
  if (v && *v) { snprintf(out, n, "%s/vs/aot", v); return; }
  v = getenv("HOME");
  if (v && *v) { snprintf(out, n, "%s/.cache/vs/aot", v); return; }
  die(71, "the cache", "no VS_AOT_CACHE, XDG_CACHE_HOME or HOME");
}
static void mkdirs(const char *path) {
  char p[PATH_MAX];
  snprintf(p, sizeof p, "%s", path);
  for (char *c = p + 1; *c; c++)
    if (*c == '/') { *c = 0; mkdir(p, 0755); *c = '/'; }
  mkdir(p, 0755);
}

/* the front's argv in front of its own arguments: vs-aot, the loader options, the module. VS_FRONT names the module to
 * the front itself: a front that runs a second process of itself (the test runner's bounded compiles, vs.main.test)
 * starts that module, not the seed (2026-11-24: without it `vs test` compiled main_test in the seed — a front older than
 * its --compile-core — and walled, rc 2). VSROOT, PWD and VS_FRONT are also set in this process's own environment,
 * not only given to the loader: the front's children (proc-run, --inherit-env) inherit the process environment, and
 * a child front with no VSROOT built /src/vs/kernel/wasm/valuescript.wasm (exit 66; the test walled, rc 1). */
static int front_argv(char **av, const char *front) {
  int n = 0;
  snprintf(ENVFRONT, sizeof ENVFRONT, "VS_FRONT=%s", front);
  setenv("VSROOT", ROOT, 1);
  setenv("PWD", CWD, 1);
  setenv("VS_FRONT", front, 1);
  av[n++] = AOT;
  av[n++] = "--host";
  av[n++] = "--inherit-env";
  av[n++] = "--env";
  av[n++] = ENVROOT;
  av[n++] = "--env";
  av[n++] = ENVPWD;
  av[n++] = "--env";
  av[n++] = ENVFRONT;
  av[n++] = "--dir";
  av[n++] = "/::/";
  av[n++] = (char *) front;
  return n;
}

/* run the front with `args` (a 0-terminated list), stdout to `out` (0: inherited) and stderr to `err`; its exit code */
static int run_front(const char *front, char *const args[], const char *out, const char *err) {
  char *av[34];
  int n = front_argv(av, front);
  for (int i = 0; args[i] && n < 33; i++) av[n++] = args[i];
  av[n] = 0;
  posix_spawn_file_actions_t fa;
  posix_spawn_file_actions_init(&fa);
  if (out) posix_spawn_file_actions_addopen(&fa, 1, out, O_WRONLY | O_CREAT | O_TRUNC, 0644);
  if (err) posix_spawn_file_actions_addopen(&fa, 2, err, O_WRONLY | O_CREAT | O_APPEND, 0644);
  pid_t pid;
  int r = posix_spawn(&pid, AOT, &fa, 0, av, environ);
  posix_spawn_file_actions_destroy(&fa);
  if (r != 0) die(74, AOT, strerror(r));
  int st;
  while (waitpid(pid, &st, 0) < 0 && errno == EINTR) {}
  return WIFEXITED(st) ? WEXITSTATUS(st) : 128 + WTERMSIG(st);
}

/* is the manifest's every file present with its recorded sha256? (no manifest: no) A manifest naming a source
 * outside THIS tree is not current: it is another tree's front. MEASURED before (2026-11-30 11:07 AM ET, worktree w-r2 and the clone repo on one box, one ~/.cache/vs/aot): the cache's front.sources
 * listed /workspace/1brc-z/repo/src/vs/…, every hash held, and w-r2's `vs` ran repo's front — an edit to w-r2's
 * src/vs/main/fs.vs never rebuilt it, and `vs compile` answered with the other tree's code. */
#ifdef _WIN32
/* THE WARM LAUNCH ON WINDOWS: every launch hashed the front's sources (28 files, 0.86 MB: an open and a SHA-256 each,
 * slow under Windows' file filters); a check that held writes <manifest>.stat — the manifest's and every source's size
 * and mtime (Windows' stat has no inode: size and mtime-ns are the signature) — and a later launch whose signatures all
 * hold skips the hashing. Any difference (a source touched, the manifest rewritten) is the full check again. */
static int stat_sig(const char *p, char *sig, size_t n) {
  struct stat st;
  if (stat(p, &st) != 0) return 0;
  snprintf(sig, n, "%lld %lld", (long long) st.st_size, (long long) st.st_mtim.tv_sec * 1000000000LL + st.st_mtim.tv_nsec);
  return 1;
}
static void manifest_paths(const char *manifest, const char *root, void (*each)(const char *, void *), void *arg) {
  FILE *f = fopen(manifest, "r");
  char line[PATH_MAX + 80], path[PATH_MAX * 2];
  if (!f) return;
  while (fgets(line, sizeof line, f)) {
    line[strcspn(line, "\n")] = 0;
    if (strlen(line) < 66) continue;
    if (line[65] != '/') snprintf(path, sizeof path, "%s/%s", root, line + 65);
    else snprintf(path, sizeof path, "%s", line + 65);
    each(path, arg);
  }
  fclose(f);
}
static void sig_line(const char *p, void *arg) {
  char sig[64], **b = arg;
  if (!stat_sig(p, sig, sizeof sig)) snprintf(sig, sizeof sig, "-");
  size_t have = *b ? strlen(*b) : 0, add = strlen(sig) + 1;
  char *nb = realloc(*b, have + add + 1);
  if (!nb) return;
  snprintf(nb + have, add + 1, "%s\n", sig);
  *b = nb;
}
static char *manifest_sigs(const char *manifest, const char *root) {   /* the manifest's line, then a line a source */
  char *b = 0;
  sig_line(manifest, &b);
  manifest_paths(manifest, root, sig_line, &b);
  return b;
}
static int manifest_stat_holds(const char *manifest, const char *root) {
  char sp[PATH_MAX * 2 + 80];
  snprintf(sp, sizeof sp, "%s.stat", manifest);
  FILE *f = fopen(sp, "rb");
  if (!f) return 0;
  char had[16384];
  size_t k = fread(had, 1, sizeof had - 1, f);
  fclose(f);
  had[k] = 0;
  char *now = manifest_sigs(manifest, root);
  int ok = now && strchr(now, '\n') && strchr(strchr(now, '\n') + 1, '\n') && !strcmp(now, had);
  free(now);
  return ok;
}
static void manifest_stat_write(const char *manifest, const char *root) {
  char sp[PATH_MAX * 2 + 80], tp[PATH_MAX * 2 + 112];
  snprintf(sp, sizeof sp, "%s.stat", manifest);
  snprintf(tp, sizeof tp, "%s.%ld", sp, (long) getpid());
  char *now = manifest_sigs(manifest, root);
  FILE *f = now ? fopen(tp, "wb") : 0;
  if (f) {
    int ok = fputs(now, f) >= 0;
    if (fclose(f) != 0) ok = 0;
    if (!ok || rename(tp, sp) != 0) remove(tp);
  }
  free(now);
}
#endif
static int manifest_current_at(const char *manifest, const char *root) {
#ifdef _WIN32
  if (manifest_stat_holds(manifest, root)) return 1;
#endif
  FILE *f = fopen(manifest, "r");
  char line[PATH_MAX + 80], hex[65], path[PATH_MAX * 2];
  int n = 0, ok = 1;
  size_t rl = strlen(root);
  if (!f) return 0;
  while (ok && fgets(line, sizeof line, f)) {
    line[strcspn(line, "\n")] = 0;
    if (strlen(line) < 66 || line[64] != ' ') { ok = 0; break; }
    /* a path under the tree is written relative (manifest_write), so trees with the same sources share one front;
     * an absolute one must still be this tree's */
    if (line[65] != '/') snprintf(path, sizeof path, "%s/%s", root, line + 65);
    else if (strncmp(line + 65, root, rl) || line[65 + rl] != '/') { ok = 0; break; }
    else snprintf(path, sizeof path, "%s", line + 65);
    if (!sha_file(path, hex) || strncmp(hex, line, 64)) ok = 0;
    n++;
  }
  fclose(f);
#ifdef _WIN32
  if (ok && n > 0) manifest_stat_write(manifest, root);
#endif
  return ok && n > 0;
}
/* the same for THIS tree */
static int manifest_current(const char *manifest) { return manifest_current_at(manifest, ROOT); }
/* UPGRADES ARE EXPLICIT (John, 2026-12-04): a standing front is never replaced because the tree moved — see
 * the front refresh in main. VS_UPGRADE=1 (or `bin/vs upgrade`) asks for the replacement. */
static int upgrade_requested(void) { const char *u = getenv("VS_UPGRADE"); return u && !strcmp(u, "1"); }

/* the manifest of the sources listed one per line in `list` (the front's --print-sources answer) */
static int manifest_write(const char *list, const char *manifest) {
  FILE *in = fopen(list, "r"), *out = fopen(manifest, "w");
  char line[PATH_MAX + 8], hex[65];
  int n = 0, ok = in && out;
  while (ok && fgets(line, sizeof line, in)) {
    line[strcspn(line, "\n")] = 0;
    if (!*line) continue;
#ifdef _WIN32
    if (line[0] == '/') host_path(line);
    if (line[0] != '/' && !(line[0] && line[1] == ':')) line[0] = 0;   /* not absolute: refused below */
    if (!*line || !sha_file(line, hex))
#else
    if (line[0] != '/' || !sha_file(line, hex))
#endif
    { fprintf(stderr, "vs: the front's source %s cannot be read\n", line); ok = 0; break; }
    {
      size_t rl = strlen(ROOT);   /* under the tree: relative, as the committed seed manifest is */
      fprintf(out, "%s %s\n", hex, (!strncmp(line, ROOT, rl) && line[rl] == '/') ? line + rl + 1 : line);
    }
    n++;
  }
  if (in) fclose(in);
  if (out && fclose(out) != 0) ok = 0;
  return ok && n > 0;
}

/* copy file `src` to `dst` through `dst`.<pid> and a rename (a reader never sees half a file); 1 on success */
static int copy_file(const char *src, const char *dst) {
  char tmp[PATH_MAX + 32], buf[65536];
  snprintf(tmp, sizeof tmp, "%s.%ld", dst, (long) getpid());
  FILE *in = fopen(src, "rb"), *out = in ? fopen(tmp, "wb") : 0;
  int ok = in && out;
  size_t k;
  while (ok && (k = fread(buf, 1, sizeof buf, in)) > 0)
    if (fwrite(buf, 1, k, out) != k) ok = 0;
  if (in && ferror(in)) ok = 0;
  if (in) fclose(in);
  if (out && fclose(out) != 0) ok = 0;
  if (ok && rename(tmp, dst) != 0) ok = 0;
  if (!ok) remove(tmp);
  return ok;
}

/* ADOPTION: a front whose manifest still holds for THIS tree's sources is this tree's front, without a rebuild.
 * `man_src` lists `<sha256> <path>`; with `strip` empty each path is relative to the tree it came from (the committed
 * seed's manifest), else each path must start with `strip`/ (another tree's front, THE FRONT IS THE TREE'S below) and
 * the rest is taken under ROOT. Every file is hashed here: the same relative sources with the same bytes, or nothing is
 * adopted. 1 when adopted (front.wasm, front.names and the manifest, rewritten to ROOT's paths, last, into `dir`). */
static int adopt(const char *dir, const char *man_src, const char *strip, const char *wasm_src, const char *names_src) {
  char path[PATH_MAX * 2], line[PATH_MAX + 80], hex[65], dst[PATH_MAX + 32], tmp[PATH_MAX + 48];
  size_t sl = strlen(strip);
  int n = 0, ok = 1;
  FILE *f = fopen(man_src, "r");
  if (!f) return 0;
  snprintf(tmp, sizeof tmp, "%s/front.sources.%ld", dir, (long) getpid());
  FILE *out = fopen(tmp, "w");
  if (!out) { fclose(f); return 0; }
  while (ok && fgets(line, sizeof line, f)) {
    line[strcspn(line, "\n")] = 0;
    if (!*line) continue;
    if (strlen(line) < 66 || line[64] != ' ') { ok = 0; break; }
    const char *p = line + 65;
    /* a sibling's line is absolute under `strip` (an adopted front's) or relative to its tree (a rebuilt one's,
     * manifest_write); the seed's is relative. MEASURED before (2026-11-30 7:40 PM ET, aot/test/front-key.c on
     * 20bed3a361): an adopted front's absolute lines failed the sibling's manifest_current (read against THIS tree) and a
     * rebuilt front's relative ones failed the strip check here, so no sibling front was ever adopted */
    if (*p == '/') { if (!sl || strncmp(p, strip, sl) || p[sl] != '/') { ok = 0; break; } p += sl + 1; }
    snprintf(path, sizeof path, "%s/%s", ROOT, p);
    if (!sha_file(path, hex) || strncmp(hex, line, 64)) { ok = 0; break; }
    fprintf(out, "%.64s %s\n", line, p);   /* relative, as manifest_write writes it */
    n++;
  }
  fclose(f);
  if (fclose(out) != 0) ok = 0;
  ok = ok && n > 0;
  snprintf(dst, sizeof dst, "%s/front.names", dir);
  if (ok && names_src && exists(names_src) && !copy_file(names_src, dst)) ok = 0;
  snprintf(dst, sizeof dst, "%s/front.wasm", dir);
  if (ok && !copy_file(wasm_src, dst)) ok = 0;
  snprintf(dst, sizeof dst, "%s/front.sources", dir);   /* the manifest last, as rebuild publishes it */
  if (ok && rename(tmp, dst) != 0) ok = 0;
  if (!ok) remove(tmp);
  return ok;
}

/* THE CURRENT SEED IS THE FRONT: a cache with no front adopts the committed seed <tree>/src/vs/main/front.wasm when
 * its committed manifest <tree>/src/vs/main/front.sources (`<sha256> <path under the tree>` a line, the seed's own
 * front.sources with the tree's prefix taken off) still holds for every source — the seed, rebuilt, is itself (a
 * fixed point: the front rebuilt by a current seed is byte-identical to it). MEASURED before (2026-11-25, 4-core box,
 * fresh VS_AOT_CACHE / XDG_CACHE_HOME at c9b96f20b4): `vs --help` on a fresh cache rebuilt the front from the seed
 * every time — 584 s with a stale seed, 532 s with a current one whose rebuild came out byte-identical to it. Any source
 * changed, or no committed manifest: nothing adopted, the rebuild runs as before. 1 when adopted. */
static int seed_adopt(const char *dir, const char *seed) {
  char sman[PATH_MAX + 32], snames[PATH_MAX + 32];
  snprintf(sman, sizeof sman, "%s/src/vs/main/front.sources", ROOT);
  snprintf(snames, sizeof snames, "%s/src/vs/main/front.names", ROOT);
  return adopt(dir, sman, "", seed, snames);
}

/* THE FRONT IS THE TREE'S (2026-11-30): <cache>/front/<the tree's realpath, each / as %>/ holds one tree's front and
 * its manifest. MEASURED before (2026-11-30 9:08 AM ET, this box): <cache>/front was ONE front for every tree, its
 * manifest naming the absolute sources of the tree that last built it (/workspace/1brc-z/repo) — those unchanged, it
 * ran for every other tree too, so /workspace/fix-run-cache-key's `vs run` ran 1brc-z's src/vs/main/run.vs (its run
 * cache entry keyed without the builder) and never its own. A tree with no front first adopts another tree's whose
 * sources, taken under this tree, are byte-identical (adopt: every file hashed) — a new worktree of the same commit
 * builds nothing — else the committed seed, else it rebuilds. 1 when a sibling's front was adopted.
 * RECONCILED (2026-11-30, coordinator 7:04 PM ET follow-up): batch C's content-digest front_key() (<cache>/front/<sha256 of the
 * committed front.sources digests>) is removed, not folded in — the merge kept this per-tree layout, which already gives
 * its two properties (equal sources: the sibling's front adopted, no rebuild; differing: never another tree's). */
static int sibling_adopt(const char *fronts, const char *mine, const char *dir) {
  DIR *d = opendir(fronts);
  struct dirent *e;
  int ok = 0;
  if (!d) return 0;
  while (!ok && (e = readdir(d))) {
#ifdef _WIN32
    if (!(e->d_name[0] && e->d_name[1] == '!') || !strcmp(e->d_name, mine)) continue;   /* <drive>!%… (main: C:/x is C!%x) */
#else
    if (e->d_name[0] != '%' || !strcmp(e->d_name, mine)) continue;
#endif
    char strip[PATH_MAX], man[PATH_MAX * 2], wasm[PATH_MAX * 2], names[PATH_MAX * 2];
    snprintf(strip, sizeof strip, "%s", e->d_name);
    for (char *c = strip; *c; c++) if (*c == '%') *c = '/';
#ifdef _WIN32
    for (char *c = strip; *c; c++) if (*c == '!') *c = ':';
#endif
    snprintf(man, sizeof man, "%s/%s/front.sources", fronts, e->d_name);
    snprintf(wasm, sizeof wasm, "%s/%s/front.wasm", fronts, e->d_name);
    snprintf(names, sizeof names, "%s/%s/front.names", fronts, e->d_name);
    if (exists(wasm) && manifest_current_at(man, strip) && adopt(dir, man, strip, wasm, names)) {
      fprintf(stderr, "vs: the front is %s's (its sources and this tree's are byte-identical)\n", strip);
      ok = 1;
    }
  }
  closedir(d);
  return ok;
}

static int rm_one(const char *p, const struct stat *st, int flag, struct FTW *ftw) {
  (void) st; (void) flag; (void) ftw;
  remove(p);
  return 0;
}
/* `rm -rf dir`, symlinks not followed */
static void rm_tree(const char *dir) { nftw(dir, rm_one, 16, FTW_DEPTH | FTW_PHYS); }

/* the front's two compiles (its sources, then the module) by `builder`, into <tmp>; 1 on success */
static int rebuild_in(const char *tmp, const char *builder, const char *entry, const char *list, const char *log,
                      const char *wasm) {
  (void) tmp;
  {
    char *a[] = {"compile", (char *) entry, "--print-sources", 0};
    int rc = run_front(builder, a, list, log);
    if (rc != 0) { fprintf(stderr, "vs: the front's sources: exit %d (log %s)\n", rc, log); return 0; }
  }
  {
#ifdef _WIN32
    char gw[PATH_MAX + 40];   /* the guest writes it: /C:/… */
    guest_path(gw, sizeof gw, wasm);
    char *a[] = {"compile", (char *) entry, "-o", gw, 0};
#else
    char *a[] = {"compile", (char *) entry, "-o", (char *) wasm, 0};
#endif
    int rc = run_front(builder, a, log, log);
    if (rc != 0 || !exists(wasm)) { fprintf(stderr, "vs: the front's compile: exit %d (log %s)\n", rc, log); return 0; }
  }
  return 1;
}

/* rebuild the front in <dir> with `builder`; 1 on success */
static int rebuild(const char *dir, const char *builder, const char *entry) {
  char tmp[PATH_MAX], list[PATH_MAX + 32], log[PATH_MAX + 32], wasm[PATH_MAX + 32], names[PATH_MAX + 32],
       man[PATH_MAX + 32], dst[PATH_MAX + 32];
  snprintf(tmp, sizeof tmp, "%s/build.%ld", dir, (long) getpid());
  mkdirs(tmp);
  snprintf(list, sizeof list, "%s/sources.txt", tmp);
  snprintf(log, sizeof log, "%s/build.log", tmp);
  snprintf(wasm, sizeof wasm, "%s/front.wasm", tmp);
  snprintf(names, sizeof names, "%s/front.names", tmp);
  snprintf(man, sizeof man, "%s/front.sources", tmp);
  /* the compile's scratch beside its output (TMPDIR = the build directory): a builder whose compile renames its output
   * out of TMPDIR — the committed seed's does — cannot cross file systems. MEASURED before (2026-11-30 9:44–9:47 AM ET,
   * this box: /tmp on /dev/vdc, the cache on /dev/vdb): the seed's rebuild of this tree's front died "compile: cannot
   * write …/front.wasm" after 2m15s; src/vs/main/fs.vs move-file fixes the fronts built after it, this the seed's. */
  const char *otmp = getenv("TMPDIR");
  char saved[PATH_MAX];
  snprintf(saved, sizeof saved, "%s", otmp ? otmp : "");
  /* …but not <dir> itself: <dir> is the tree's path %-escaped, and LLVM's temporary-file model replaces each '%' of
   * TMPDIR with a random character, so a clang under it cannot make a temporary (MEASURED 2026-11-30 8:05 PM ET, R8:
   * CC=clang, the front's 1319-object link died "clang: error: unable to make temporary file"; gcc does not care).
   * The scratch is <dir>'s parent (the same file system, no '%' added) /tmp.<pid>. */
  char ttmp[PATH_MAX + 32];
  {
    snprintf(ttmp, sizeof ttmp, "%s", dir);
    char *sl = strrchr(ttmp, '/');
    if (sl && sl != ttmp) *sl = 0;
    size_t l = strlen(ttmp);
    snprintf(ttmp + l, sizeof ttmp - l, "/tmp.%ld", (long) getpid());
    mkdirs(ttmp);
  }
  setenv("TMPDIR", ttmp, 1);   /* Windows: the host's C:/…; vs-load hands the guest /C:/… (vs_guest_env) */
  int built = rebuild_in(tmp, builder, entry, list, log, wasm);
  if (otmp) setenv("TMPDIR", saved, 1); else unsetenv("TMPDIR");
  rm_tree(ttmp);
  if (!built) return 0;
  if (!manifest_write(list, man)) { fprintf(stderr, "vs: the front's manifest (log %s)\n", log); return 0; }
  snprintf(dst, sizeof dst, "%s/front.wasm", dir);
  if (rename(wasm, dst) != 0) return 0;
  snprintf(dst, sizeof dst, "%s/front.names", dir);
  if (exists(names)) rename(names, dst);
  else remove(dst);
  snprintf(dst, sizeof dst, "%s/front.sources", dir);
  if (rename(man, dst) != 0) return 0;
  rm_tree(tmp);   /* the compile's scratch too (TMPDIR was here): MEASURED 9.5 MB left per rebuild before */
  return 1;
}

/* FRESHNESS IS THE COMMIT (John 9:54 PM ET 2026-11-30: "a build level feature, that exists at build time, that notices
 * when the commit has changed, and then triggers the rebuild from outside"; 9:55 PM ET: "the old build would build the
 * new build"; 11:00 PM ET: P1, on eve-release's claude/vs-first-run-native). The tree's commit is read from .git as git
 * wrote it — HEAD, its ref loose or packed, a worktree's gitdir and commondir — with no process started. 1 and the 40
 * hex digits in `out` when read; 0 for anything else (no .git, a detached HEAD that is not a sha, an unborn branch). */
static int read_line(const char *p, char *out, size_t n) {
  FILE *f = fopen(p, "r");
  if (!f) return 0;
  int ok = fgets(out, (int) n, f) != 0;
  fclose(f);
  if (ok) out[strcspn(out, "\r\n")] = 0;
  return ok;
}
static int is_sha(const char *h) {
  if (strlen(h) != 40) return 0;
  for (int i = 0; i < 40; i++) if (!((h[i] >= '0' && h[i] <= '9') || (h[i] >= 'a' && h[i] <= 'f'))) return 0;
  return 1;
}
static int git_head(const char *root, char out[41]) {
  char gd[PATH_MAX], cd[PATH_MAX * 2], p[PATH_MAX * 3], line[PATH_MAX + 16];
  struct stat st;
  snprintf(gd, sizeof gd, "%s/.git", root);
  if (stat(gd, &st) != 0) return 0;
  if (!S_ISDIR(st.st_mode)) {   /* a worktree: `gitdir: <dir>` */
    if (!read_line(gd, line, sizeof line) || strncmp(line, "gitdir: ", 8)) return 0;
    if (line[8] == '/') snprintf(gd, sizeof gd, "%s", line + 8);
    else snprintf(gd, sizeof gd, "%s/%s", root, line + 8);
  }
  snprintf(p, sizeof p, "%s/commondir", gd);
  if (read_line(p, line, sizeof line)) {
    if (line[0] == '/') snprintf(cd, sizeof cd, "%s", line);
    else snprintf(cd, sizeof cd, "%s/%s", gd, line);
  } else snprintf(cd, sizeof cd, "%s", gd);
  snprintf(p, sizeof p, "%s/HEAD", gd);
  if (!read_line(p, line, sizeof line)) return 0;
  if (is_sha(line)) { memcpy(out, line, 41); return 1; }
  if (strncmp(line, "ref: ", 5)) return 0;
  char ref[PATH_MAX];
  snprintf(ref, sizeof ref, "%s", line + 5);
  snprintf(p, sizeof p, "%s/%s", gd, ref);
  if (read_line(p, line, sizeof line) && is_sha(line)) { memcpy(out, line, 41); return 1; }
  snprintf(p, sizeof p, "%s/%s", cd, ref);
  if (read_line(p, line, sizeof line) && is_sha(line)) { memcpy(out, line, 41); return 1; }
  snprintf(p, sizeof p, "%s/packed-refs", cd);   /* `<sha> <ref>` a line (`#` and `^` lines skipped) */
  FILE *f = fopen(p, "r");
  if (!f) return 0;
  int found = 0;
  size_t rl = strlen(ref);
  while (!found && fgets(line, sizeof line, f)) {
    line[strcspn(line, "\r\n")] = 0;
    if (strlen(line) == 41 + rl && line[40] == ' ' && !strcmp(line + 41, ref)) {
      line[40] = 0;
      if (is_sha(line)) { memcpy(out, line, 41); found = 1; }
    }
  }
  fclose(f);
  return found;
}
/* ONLY A CLEAN TREE CACHES (the rule bin/vs's fallback keeps): no tracked file differs from HEAD. A process (git), so it
 * runs once per commit — when the stamp below is written — and on a miss or an adoption (tree_clean_now), never on a hit. MEASURED (2026-11-30 10:00 PM ET, a depth-1
 * clone, 119,118 files, load ~25): `git status` 126-170 ms a call, so no launch pays it. */
static int tree_clean(void) {
  char *av[] = {"git", "-C", ROOT, "diff", "--quiet", "HEAD", "--", 0};
  posix_spawn_file_actions_t fa;
  posix_spawn_file_actions_init(&fa);
  posix_spawn_file_actions_addopen(&fa, 1, "/dev/null", O_WRONLY, 0);
  posix_spawn_file_actions_addopen(&fa, 2, "/dev/null", O_WRONLY, 0);
  pid_t pid;
  int r = posix_spawnp(&pid, "git", &fa, 0, av, environ);
  posix_spawn_file_actions_destroy(&fa);
  if (r != 0) return 0;
  int st;
  while (waitpid(pid, &st, 0) < 0 && errno == EINTR) {}
  return WIFEXITED(st) && WEXITSTATUS(st) == 0;
}
/* the tree clean NOW, asked at most once a launch and only where an entry would be certified or adopted (a miss, an
 * adoption: never a hit). The stamp's clean is the tree when the stamp was written; an edit since does not show in it
 * (MEASURED 2026-12-01 2:50 AM ET, real front: answer.vs edited after a clean stamp, the front's rebuilt entry was
 * certified for HEAD). */
static int CLEAN_NOW = -1;
static int tree_clean_now(void) { if (CLEAN_NOW < 0) CLEAN_NOW = tree_clean(); return CLEAN_NOW; }
/* write `text` to `path` through `path`.<pid> and a rename; 1 on success */
static int put_file(const char *path, const char *text) {
  char tmp[PATH_MAX + 32];
  snprintf(tmp, sizeof tmp, "%s.%ld", path, (long) getpid());
#ifdef _WIN32   /* binary: a text-mode "\n" is written "\r\n", and the REPL entry's `stats` is compared byte for byte */
  FILE *f = fopen(tmp, "wb");
#else
  FILE *f = fopen(tmp, "w");
#endif
  if (!f) return 0;
  int ok = fputs(text, f) >= 0;
  if (fclose(f) != 0) ok = 0;
  if (ok && rename(tmp, path) != 0) ok = 0;
  if (!ok) remove(tmp);
  return ok;
}

/* a file read whole (NUL-terminated); its length in *len */
static char *slurp(const char *p, size_t *len) {
  FILE *f = fopen(p, "rb");
  if (!f) return 0;
  size_t cap = 4096, n = 0, k;
  char *b = malloc(cap + 1);
  while (b && (k = fread(b + n, 1, cap - n, f)) > 0) {
    n += k;
    if (n == cap) { char *nb = realloc(b, cap * 2 + 1); if (!nb) { free(b); b = 0; break; } b = nb; cap *= 2; }
  }
  fclose(f);
  if (b) { b[n] = 0; if (len) *len = n; }
  return b;
}
static int env_holds(const char *text) {   /* every NAME=VALUE line is this process's (unset: empty) */
  for (const char *l = text; *l;) {
    const char *e = strchr(l, '\n'), *eq = memchr(l, '=', e ? (size_t) (e - l) : strlen(l));
    if (!e || !eq) return 0;
    char name[256];
    size_t nl = (size_t) (eq - l), vl = (size_t) (e - eq - 1);
    if (nl == 0 || nl >= sizeof name) return 0;
    memcpy(name, l, nl);
    name[nl] = 0;
    const char *v = getenv(name);
    if (!v) v = "";
#ifdef _WIN32   /* the guest saw a drive path as /C:/… (vs-load: vs_guest_env) */
    char kv[PATH_MAX + 260];
    snprintf(kv, sizeof kv, "%s=%s", name, v);
    const char *g = vs_guest_env(kv);
    if (g != kv) v = strchr(g, '=') + 1;
#endif
    if (strlen(v) != vl || memcmp(v, eq + 1, vl)) return 0;
    l = e + 1;
  }
  return 1;
}
/* a file's stat signature, dev:ino:size:mtime-ns (vs.main.fs stat-sig), or "-" (run_: main's Windows stat_sig is the front manifest's) */
static void run_stat_sig(const char *path, char *sig, size_t n) {
  struct stat st;
  if (stat(path, &st) != 0) snprintf(sig, n, "-");
  else snprintf(sig, n, "%llu:%llu:%lld:%lld", (unsigned long long) st.st_dev, (unsigned long long) st.st_ino,
                (long long) st.st_size, (long long) st.st_mtime * 1000000000LL + ENGINE_MTIME_NSEC(st));
}
static int stats_hold(const char *paths, const char *stats) {   /* the run cache's rule (vs.main.run run-stats-hit?) */
  const char *p = paths, *s = stats;
  int n = 0;
  while (*p && *s) {
    const char *pe = strchr(p, '\n'), *se = strchr(s, '\n');
    if (!pe || !se) return 0;
    char path[PATH_MAX], sig[128];
    struct stat st;
    if ((size_t) (pe - p) >= sizeof path) return 0;
    memcpy(path, p, (size_t) (pe - p));
    path[pe - p] = 0;
    (void) st;
    run_stat_sig(path, sig, sizeof sig);
    if (strlen(sig) != (size_t) (se - s) || memcmp(sig, s, (size_t) (se - s))) return 0;
    p = pe + 1;
    s = se + 1;
    n++;
  }
  return n > 0 && !*p && !*s;
}
#ifdef _WIN32
#include <ctype.h>
#include <io.h>
#endif

/* `vs -e '<form>' [-q] [-- args…]` as the evaluators take it (snap_run, eval_any_run): the `--` position in *dd and the
 * run's thread count in *workers; -1 when the line is not one they run. There is no per-expression entry: THE -e ENTRY
 * (<cache home>/vs/run-e/<sha256 of the form>, a compiled module kept per exact expression) and its tier-up were
 * deleted 2026-12-08 (John: no caching by the hash of a whole program or an exact expression). */
static int eval_line(int argc, char **argv, int *dd, long *workers) {
  const char *x;
  if (argc < 3 || (strcmp(argv[1], "-e") && strcmp(argv[1], "--eval"))) return -1;
  if (((x = getenv("VS_RUN_CACHE")) && !strcmp(x, "0")) || ((x = getenv("VS_COMPILE_CACHE")) && !strcmp(x, "0")))
    return -1;
  *dd = argc;
  for (int i = 3; i < argc; i++) {
    if (!strcmp(argv[i], "--")) { *dd = i; break; }
    if (strcmp(argv[i], "-q") && strcmp(argv[i], "--quiet")) return -1;
  }
  /* the run's thread count as vs.main.run run-workers gives it: a thread a core, capped by VS_MAX_THREADS; VS_WORKERS
   * (refused there, naming the cap) and a malformed cap are the front's to report */
  if (getenv("VS_WORKERS")) return -1;
  *workers = sysconf(_SC_NPROCESSORS_ONLN);
  const char *m = getenv("VS_MAX_THREADS");
  if (m) {
    char *end;
    long cap = strtol(m, &end, 10);
    if (!*m || *end || cap < 1) return -1;
    if (cap < *workers) *workers = cap;
  }
  if (*workers <= 1) return -1;
  return 0;
}
/* the entry's files as last certified: a stat each, no hash (MEASURED 2026-12-01 2:41 AM ET, vsc-commit-r3 N->N+1:
 * without it an edit not yet committed was not seen — answer.vs 42 -> 43 uncommitted still printed 42 — and only clean
 * trees cache, John 11:00 PM ET P1). The forms measured name 6-7 files. */
static int entry_stats_hold(const char *dir) {
  char f[PATH_MAX + 160], *paths, *stats;
  snprintf(f, sizeof f, "%s/paths", dir);
  paths = slurp(f, 0);
  snprintf(f, sizeof f, "%s/stats", dir);
  stats = slurp(f, 0);
  int held = paths && stats && stats_hold(paths, stats);
  free(paths);
  free(stats);
  return held;
}
#ifndef _WIN32
/* THE REPL ENTRY (John 2026-12-01 11:21 PM ET: "Starting the repl is still super slow"): `vs` with no arguments whose
 * entry stands execs the REPL's host here, before the front boots. The front (vs.main.run, repl-run) keeps the entry
 * after a start, in <cache home>/vs/repl-entry/<sha256 of `vs-repl-v1\n<tree>\n<cwd>`>: `argv` (the host's command
 * line, an argument a line), `env` (NAME=VALUE a line: every variable the front reads), `paths` and `stats` (every
 * file the choice read — the REPL's two programs and their library sources, the builder, the core, the engine, the
 * front, the two compiled modules — each with its stat signature). It stands while its env is this process's and
 * every file stats as kept: a stat each, no hash, so an edit to any of them, committed or not, is
 * the front's again, and the front keeps the new entry. The host is exec'd with the environment the front gave it
 * (VSROOT, PWD and VS_FRONT set as front_argv sets them; the front's children inherit this process's).
 * MEASURED before (2026-12-02 12:38 AM ET, 0e7d1e1c37, linux-x86_64, 4 cores, load 0.2, nothing to compile):
 * `printf ':exit\n' | vs` 2.50-2.69 s — the front's boot 0.29 s, its two compile keys for the REPL's programs ~1.9 s
 * (lib_chain over 22 sources, every start), the REPL's own host and engine 0.27-0.31 s.
 * Not taken: any argument, the caches off (VS_RUN_CACHE=0, VS_COMPILE_CACHE=0), VS_REPL_ENTRY=0. Returns when the
 * REPL is not started here (the front's, unchanged). */
static int repl_snap_run(char **av, int n, const char *head, const char *self_aot);
static void repl_snap_kick(char **av, int n, const char *head, const char *self_aot);
static void repl_fast(const char *front, int argc, const char *head, const char *self_aot) {
  const char *x, *xdg = getenv("XDG_CACHE_HOME"), *h = getenv("HOME");
  if (argc != 1) return;
  if (((x = getenv("VS_RUN_CACHE")) && !strcmp(x, "0")) || ((x = getenv("VS_COMPILE_CACHE")) && !strcmp(x, "0")) ||
      ((x = getenv("VS_REPL_ENTRY")) && !strcmp(x, "0")))
    return;
  char home[PATH_MAX], hex[65], dir[PATH_MAX + 128], f[PATH_MAX + 160];
  if (xdg && *xdg) snprintf(home, sizeof home, "%s", xdg);
  else snprintf(home, sizeof home, "%s/.cache", h ? h : "");
  sha256 s;
  sha_init(&s);
  sha_update(&s, "vs-repl-v1\n", 11);
  sha_update(&s, ROOT, strlen(ROOT));
  sha_update(&s, "\n", 1);
  sha_update(&s, CWD, strlen(CWD));
  sha_hex(&s, hex);
  snprintf(dir, sizeof dir, "%s/vs/repl-entry/%s", home, hex);
  snprintf(f, sizeof f, "%s/argv", dir);
  char *text = slurp(f, 0);
  if (!text) return;
  setenv("VSROOT", ROOT, 1);
  setenv("PWD", CWD, 1);
  setenv("VS_FRONT", front, 1);
  snprintf(f, sizeof f, "%s/env", dir);
  char *envt = slurp(f, 0);
  int ok = envt && *envt && env_holds(envt) && entry_stats_hold(dir);
  free(envt);
  size_t n = 0, cap = 1;
  for (char *c = text; *c; c++) if (*c == '\n') cap++;
  char **av = ok ? calloc(cap + 1, sizeof *av) : 0;
  for (char *p = text, *e; av && *p; p = e + 1) {   /* an argument a line; a text not ended by a newline is no entry */
    if (!(e = strchr(p, '\n'))) { n = 0; break; }
    *e = 0;
    av[n++] = p;
  }
  if (av && n > 0 && av[0][0] == '/' && access(av[0], X_OK) == 0) {
    av[n] = 0;
    repl_snap_run(av, (int) n, head, self_aot);    /* THE REPL SNAPSHOT, when this commit has one: never returns */
    repl_snap_kick(av, (int) n, head, self_aot);   /* else built in the background for the next start */
    execv(av[0], av);
  }
  free(av);
  free(text);
}
#endif

#ifndef _WIN32
/* THE -e SNAPSHOT (John 3:20 AM ET 2026-12-01: "save a pre-initialised evaluator per commit, so an unseen `vs -e`
 * expression skips the ~180 ms load/init"). The entry above is a form's own compiled program, so every NEW form paid a
 * compile (MEASURED 3:07 AM ET: 3.5 s on John's Mac; 0.9-2.0 s on the native front here). The snapshot is one module for
 * every form: toolchain/eval-any.vs (the REPL's evaluator, vs.repl.session, with scripts/eval-render.vs defined once)
 * run up to its snap point, its memory and globals dumped and baked back in as data by toolchain/eval-snap.vs (a .vs
 * wizer), then compiled by wasmtime. A run restores the image and evaluates VS_E_FORM: 25-31 ms at load ~10.
 *   <cache home>/vs/run-e-snap/<sha256 of vs-e-snap-v1\n<tree>\n<cwd>\n<env>>/  snap.cwasm, env, commit (written last)
 * FRESHNESS IS THE COMMIT: `commit` names the commit it was built at, on a clean tree, and it runs only when that is HEAD
 * under a clean stamp; a new commit is built in the background by THIS build (the old build builds the new) on the first
 * -e miss there, and the form is the compiled route's meanwhile. Any exit but 0 (75: the form raised, or the image
 * cannot read it) is the compiled route's too: nothing the snapshot printed is shown, so a throw prints as it always did.
 * POSIX runs vs-load --image on a CoW mapping of the dump (r8-native-snap; this supersedes the wasmtime
 * dense-image path). Windows, or a kick that only built snap.cwasm, keeps wasmtime. A packed snap.img may bake
 * CI ROOT — snap_dir keys on tree/env (v2: not the working directory), so the kick is local: bin/vs runs it in the
 * foreground when it installs an engine pack (VS_E_SNAP_SYNC), and the pack's snap.wasm and objects make it compile nothing.
 * Not taken: -- args, -q, VS_REPL / :vs/repl, a form naming `exit` (the evaluator's exit would drop the buffered output),
 * the caches turned off (eval_line), VS_E_SNAP=0, and (if no vs-load --image artifacts) no wasmtime (WASMTIME_BIN or PATH). */
/* THE LOADER IN THIS PROCESS (John 2026-12-02 1:2x AM ET: sub-1 ms -e and REPL start "using the raw c launcher", and
 * "A drip server that is always running? That's cheating"). The snapshot ran as a second process — posix_spawn of
 * out/vs-load, its output piped back — so every -e paid two process starts and the pipe copy. MEASURED before
 * (2026-12-02, linux-x86_64 box, bec3ed349a + host-cc engine, `vs -e '(+ 1 2 7)'`): 9.8-14.2 ms whole, vs-load alone
 * 6.4-6.9 ms, /bin/true 1.7 ms. vs-load.c's runtime is compiled into this executable (VSRT_INPROC: its main as
 * vsload_main) and the snapshot runs here, its stdout and stderr captured in memory files exactly as the pipes captured
 * the child's (snap_finish_out's rule unchanged: nothing of a failed run shown). */
#define VSRT_NO_MAIN
#define VSRT_INPROC
#include "vs-load.c"
/* a capture file: an anonymous memory file (Linux), else an unlinked temporary */
static int snap_capfd(void) {
#ifdef __linux__
  int fd = memfd_create("vs-e", MFD_CLOEXEC);
  if (fd >= 0) return fd;
#endif
  FILE *t = tmpfile();
  if (!t) return -1;
  int fd2 = dup(fileno(t));
  fclose(t);
  return fd2;
}
static char *snap_readback(int fd, size_t *n) {
  off_t end = lseek(fd, 0, SEEK_END);
  char *b = malloc(end > 0 ? (size_t) end + 1 : 1);
  size_t got = 0;
  if (!b) die(71, "the run's output", "out of memory");
  while (end > 0 && got < (size_t) end) {
    ssize_t k = pread(fd, b + got, (size_t) end - got, (off_t) got);
    if (k < 0 && errno == EINTR) continue;
    if (k <= 0) break;
    got += (size_t) k;
  }
  *n = got;
  return b;
}
/* av (a vs-load command line) run in this process: its exit code, its stdout and stderr captured; -1 when the
 * capture could not be set up (the caller's compiled route then) */
static int snap_inproc(char **av, char **out, size_t *olen, char **err, size_t *elen) {
  int argc = 0, rc;
  while (av[argc]) argc++;
  int sv1 = dup(1), sv2 = dup(2), f1 = snap_capfd(), f2 = snap_capfd();
  if (sv1 < 0 || sv2 < 0 || f1 < 0 || f2 < 0) {
    if (sv1 >= 0) close(sv1);
    if (sv2 >= 0) close(sv2);
    if (f1 >= 0) close(f1);
    if (f2 >= 0) close(f2);
    return -1;
  }
  fflush(stdout);
  fflush(stderr);
  dup2(f1, 1);
  dup2(f2, 2);
  rc = vsload_main(argc, av);
  fflush(stdout);
  fflush(stderr);
  dup2(sv1, 1);
  dup2(sv2, 2);
  close(sv1);
  close(sv2);
  *out = snap_readback(f1, olen);
  *err = snap_readback(f2, elen);
  close(f1);
  close(f2);
  return rc;
}

static const char *SNAP_W[] = {"-W", "threads=y", "-W", "shared-memory=y", "-W", "exceptions=y", "-W",
                               "max-wasm-stack=67108864", 0};
static int snap_wasmtime(char *out, size_t n) {
  const char *w = getenv("WASMTIME_BIN"), *p = getenv("PATH");
  if (w && *w) { snprintf(out, n, "%s", w); return access(out, X_OK) == 0; }
  for (const char *s = p ? p : ""; *s;) {
    const char *e = strchr(s, ':');
    size_t l = e ? (size_t) (e - s) : strlen(s);
    if (l) { snprintf(out, n, "%.*s/wasmtime", (int) l, s); if (access(out, X_OK) == 0) return 1; }
    s += l + (e ? 1 : 0);
  }
  return 0;
}
static int snap_cmp(const void *a, const void *b) { return strcmp(*(char *const *) a, *(char *const *) b); }
/* what the image's initialisation may read: every VS_* / VALUESCRIPT_* / XDG_* variable, HOME, TMPDIR and
 * LIB_CHAIN_SKIP (bin/vs's -e key), sorted; vs.c's own (VS_FRONT, VS_MESH_PREOPEN, VS_E_FORM, VS_REPL_SNAP_SYNC,
 * VS_E_SNAP_SYNC, VS_E_TIER) left out: how a build or a run goes, not what the image reads */
static char *snap_env(void) {
  size_t n = 0, len = 1;
  for (char **e = environ; *e; e++) n++;
  char **v = calloc(n + 1, sizeof *v);
  size_t k = 0;
  for (char **e = environ; v && *e; e++) {
    const char *s = *e;
    if (!strncmp(s, "VS_FRONT=", 9) || !strncmp(s, "VS_MESH_PREOPEN=", 16) || !strncmp(s, "VS_E_FORM=", 10) ||
        !strncmp(s, "VS_REPL_SNAP_SYNC=", 18) || !strncmp(s, "VS_E_SNAP_SYNC=", 15) || !strncmp(s, "VS_E_TIER=", 10))
      continue;   /* how a build runs, not what it reads */
    if (!strncmp(s, "VS_", 3) || !strncmp(s, "VALUESCRIPT_", 12) || !strncmp(s, "XDG_", 4) || !strncmp(s, "HOME=", 5) ||
        !strncmp(s, "TMPDIR=", 7) || !strncmp(s, "LIB_CHAIN_SKIP=", 15)) { v[k++] = *e; len += strlen(s) + 1; }
  }
  char *t = v ? malloc(len) : 0;
  if (t) {
    qsort(v, k, sizeof *v, snap_cmp);
    size_t o = 0;
    t[0] = 0;
    for (size_t i = 0; i < k; i++) o += (size_t) sprintf(t + o, "%s\n", v[i]);
  }
  free(v);
  return t;
}
/* the snapshot's directory for this tree, working directory and environment; 0 when this line is not one it takes */
static int snap_dir(int argc, char **argv, char *dir, size_t dn) {
  char home[PATH_MAX], hex[65];
  int dd;
  long workers;
  const char *x = getenv("VS_E_SNAP"), *xdg = getenv("XDG_CACHE_HOME"), *h = getenv("HOME");
  /* `-q` / `--quiet` after the form changes nothing (vs.main: "accepted; changes nothing") and eval_line admits
   * nothing else before a `--`; program arguments (a `--`) are the compiled route's. MEASURED before (2026-12-01, the
   * macos-15 gate, Actions run 46799489589): `vs -e '(+ 1 2)' -q` was refused here for its fourth word and went to
   * the front's per-form compile — exit 66 on a machine with no C compiler. */
  if ((x && !strcmp(x, "0")) || eval_line(argc, argv, &dd, &workers) < 0 || dd != argc) return 0;
  if (((x = getenv("VS_REPL")) && !strcmp(x, "1")) || strstr(argv[2], ":vs/repl") || strstr(argv[2], "exit")) return 0;
  char *env = snap_env();
  if (!env) return 0;
  if (xdg && *xdg) snprintf(home, sizeof home, "%s", xdg);
  else snprintf(home, sizeof home, "%s/.cache", h ? h : "");
  sha256 s;
  sha_init(&s);
  /* v2: NO WORKING DIRECTORY (John 2026-12-07: the evaluator a fresh install prepares serves every directory).
   * toolchain/eval-any.vs reads the working directory's project after its snap point, at the run, so the image holds
   * none of it; the run sets PWD (snap_run). v1 keyed the image by tree, cwd and environment: an install's evaluator
   * served only the directory it was built in, and every other directory's first -e built its own. */
  sha_update(&s, "vs-e-snap-v2\n", 13);
  sha_update(&s, ROOT, strlen(ROOT));
  sha_update(&s, "\n", 1);
  sha_update(&s, env, strlen(env));
  sha_hex(&s, hex);
  free(env);
  snprintf(dir, dn, "%s/vs/run-e-snap/%s", home, hex);
  return 1;
}
/* av run: stdin /dev/null when logging (logfd), else ours; stdout captured (out, olen), else to the file `outp`, else
 * to logfd; stderr captured (err, elen), else to logfd. The exit code, or -1 when it could not start */
static int snap_spawn(char **av, const char *outp, int logfd, char **out, size_t *olen, char **err, size_t *elen) {
  int po[2] = {-1, -1}, pe[2] = {-1, -1};
  if ((out && pipe(po)) || (err && pipe(pe))) return -1;
  posix_spawn_file_actions_t fa;
  posix_spawn_file_actions_init(&fa);
  if (logfd >= 0) posix_spawn_file_actions_addopen(&fa, 0, "/dev/null", O_RDONLY, 0);
  if (out) { posix_spawn_file_actions_adddup2(&fa, po[1], 1); posix_spawn_file_actions_addclose(&fa, po[0]); posix_spawn_file_actions_addclose(&fa, po[1]); }
  else if (outp) posix_spawn_file_actions_addopen(&fa, 1, outp, O_WRONLY | O_CREAT | O_TRUNC, 0644);
  else if (logfd >= 0) posix_spawn_file_actions_adddup2(&fa, logfd, 1);
  if (err) { posix_spawn_file_actions_adddup2(&fa, pe[1], 2); posix_spawn_file_actions_addclose(&fa, pe[0]); posix_spawn_file_actions_addclose(&fa, pe[1]); }
  else if (logfd >= 0) posix_spawn_file_actions_adddup2(&fa, logfd, 2);
  pid_t pid;
  int r = posix_spawn(&pid, av[0], &fa, 0, av, environ);
  posix_spawn_file_actions_destroy(&fa);
  if (out) close(po[1]);
  if (err) close(pe[1]);
  if (r != 0) { if (out) close(po[0]); if (err) close(pe[0]); return -1; }
  size_t cap[2] = {65536, 4096}, len[2] = {0, 0};
  char *b[2] = {out ? malloc(cap[0]) : 0, err ? malloc(cap[1]) : 0};
  int fd[2] = {out ? po[0] : -1, err ? pe[0] : -1};
  while (fd[0] >= 0 || fd[1] >= 0) {   /* both pipes drained together: neither child write blocks */
    fd_set rs;
    FD_ZERO(&rs);
    int mx = -1;
    for (int i = 0; i < 2; i++) if (fd[i] >= 0) { FD_SET(fd[i], &rs); if (fd[i] > mx) mx = fd[i]; }
    if (select(mx + 1, &rs, 0, 0, 0) < 0) { if (errno == EINTR) continue; break; }
    for (int i = 0; i < 2; i++) {
      if (fd[i] < 0 || !FD_ISSET(fd[i], &rs)) continue;
      if (len[i] == cap[i]) { char *nb = realloc(b[i], cap[i] * 2); if (!nb) die(71, "the run's output", "out of memory"); b[i] = nb; cap[i] *= 2; }
      ssize_t k = read(fd[i], b[i] + len[i], cap[i] - len[i]);
      if (k < 0 && errno == EINTR) continue;
      if (k <= 0) { close(fd[i]); fd[i] = -1; } else len[i] += (size_t) k;
    }
  }
  for (int i = 0; i < 2; i++) if (fd[i] >= 0) close(fd[i]);
  int st;
  while (waitpid(pid, &st, 0) < 0 && errno == EINTR) {}
  if (out) { *out = b[0]; *olen = len[0]; }
  if (err) { *err = b[1]; *elen = len[1]; }
  return WIFEXITED(st) ? WEXITSTATUS(st) : 128 + WTERMSIG(st);
}
static int snap_write_image(const char *src, const char *dst) {
  /* THE NATIVE SNAP IMAGE: the dump as a sparse file. vs-load --image maps it MAP_PRIVATE; a hole is a zero page. */
  int in = open(src, O_RDONLY | O_CLOEXEC), out = open(dst, O_WRONLY | O_CREAT | O_TRUNC, 0644);
  struct stat st;
  long pg;
  unsigned char *buf;
  off_t off = 0;
  ssize_t n;
  if (in < 0 || out < 0 || fstat(in, &st) != 0) {
    if (in >= 0) close(in);
    if (out >= 0) close(out);
    return 0;
  }
  pg = sysconf(_SC_PAGESIZE);
  if (pg <= 0) pg = 4096;
  if (ftruncate(out, st.st_size) != 0) { close(in); close(out); return 0; }
  buf = malloc((size_t) pg);
  if (!buf) { close(in); close(out); return 0; }
  while ((n = read(in, buf, (size_t) pg)) > 0) {
    int z = 1;
    ssize_t i;
    for (i = 0; i < n; i++) if (buf[i]) { z = 0; break; }
    if (!z) {
      if (lseek(out, off, SEEK_SET) != off || write(out, buf, (size_t) n) != n) { free(buf); close(in); close(out); return 0; }
    }
    off += n;
  }
  free(buf);
  close(in);
  close(out);
  return n >= 0;
}

/* the snapshot run for this command line, printed as run_eval_file_bb prints; -1 when not taken or
 * when its exit is not 0 (the compiled route's then, nothing of this run shown). POSIX prefers vs-load --image. */
static int snap_finish_out(int rc, char *out, size_t len, char *err, size_t elen) {
  unsetenv("VS_E_FORM");
  if (rc != 0) { free(out); free(err); return -1; }
  if (elen) fwrite(err, 1, elen, stderr);
  while (len && out[len - 1] == '\n') len--;
  if (!(len == 0 || (len == 3 && !memcmp(out, "nil", 3)))) {
    if (len >= 4 && !memcmp(out + len - 4, "\nnil", 4)) len -= 4;
    fwrite(out, 1, len, stdout);
    fputc('\n', stdout);
  }
  fflush(stdout);
  fflush(stderr);
  free(out);
  free(err);
  return 0;
}

static int snap_run(int argc, char **argv, const char *head, const char *self_aot) {
  char dir[PATH_MAX + 160], f[PATH_MAX + 192], c[96], w[PATH_MAX + 16], *envt, *mine;
  char img[PATH_MAX + 192], so[PATH_MAX + 192], hot[PATH_MAX + 192], load[PATH_MAX + 32];
  if (!*head || !snap_dir(argc, argv, dir, sizeof dir)) return -1;
  snprintf(f, sizeof f, "%s/commit", dir);
  if (!read_line(f, c, sizeof c) || strcmp(c, head)) return -1;
  snprintf(f, sizeof f, "%s/env", dir);
  envt = slurp(f, 0);
  mine = snap_env();
  int same = envt && mine && !strcmp(envt, mine);
  free(envt);
  free(mine);
  if (!same) return -1;
  setenv("VSROOT", ROOT, 1);
  setenv("PWD", CWD, 1);
  setenv("VS_E_FORM", argv[2], 1);
  snprintf(img, sizeof img, "%s/snap.img", dir);
  snprintf(so, sizeof so, "%s/snap.so", dir);
  snprintf(hot, sizeof hot, "%s/snap.hot", dir);
  if (self_aot && *self_aot) snprintf(load, sizeof load, "%s/out/vs-load", self_aot);
  else load[0] = 0;
  if (exists(img) && exists(so) && load[0] && exists(load)) {
    char *av[16];
    int n = 0;
    char *out = 0, *err = 0;
    size_t len = 0, elen = 0;
    int rc;
    char root_dir[] = "/::/";   /* writable: vsload_main's --dir parse splits it in place, as a child's argv */
    av[n++] = load;
    av[n++] = "--inherit-env";
    av[n++] = "--dir";
    av[n++] = root_dir;
    av[n++] = "--image";
    av[n++] = img;
    if (exists(hot)) { av[n++] = "--image-hot"; av[n++] = hot; }
    av[n++] = so;
    av[n++] = "snap";
    av[n] = 0;
    rc = snap_inproc(av, &out, &len, &err, &elen);
    if (rc < 0) { unsetenv("VS_E_FORM"); return -1; }
    return snap_finish_out(rc, out, len, err, elen);
  }
  snprintf(f, sizeof f, "%s/snap.cwasm", dir);
  if (!snap_wasmtime(w, sizeof w) || !exists(f)) { unsetenv("VS_E_FORM"); return -1; }
  {
    char *av[24];
    int n = 0;
    char *out = 0, *err = 0;
    size_t len = 0, elen = 0;
    int rc;
    av[n++] = w;
    av[n++] = "run";
    for (int i = 0; SNAP_W[i]; i++) av[n++] = (char *) SNAP_W[i];
    av[n++] = "-S";
    av[n++] = "inherit-env=y";
    av[n++] = "--dir";
    av[n++] = "/::/";
    av[n++] = "--allow-precompiled";
    av[n++] = f;
    av[n] = 0;
    rc = snap_spawn(av, 0, -1, &out, &len, &err, &elen);
    return snap_finish_out(rc, out, len, err, elen);
  }
}
/* A PREBUILT EVALUATOR for a first -e (John 2026-12-01: first -e in seconds, no clang.wasm).
 * toolchain/eval-any.vs packed at <aot>/prebuilt/eval-any/eval-any.wasm, with its names and its native object
 * under prebuilt/<key>/<HOST>/. Same module snap_kick compiles; run with VS_E_FORM, no per-form e.vs / e.threads
 * compile and no attach-sourcemap. ~180 ms load/init, then the form. Exit 75 (a raise, no form) falls through to
 * the compiled route, as snap_run does. A finished snap still wins (called first). */
static int eval_any_run(int argc, char **argv, const char *self_aot) {
  char wasm[PATH_MAX + 200], aotbin[PATH_MAX + 16];
  int dd;
  long workers;
  const char *x;
  if (!self_aot || !*self_aot || eval_line(argc, argv, &dd, &workers) < 0 || dd != argc) return -1;
  if ((x = getenv("VS_E_ANY")) && !strcmp(x, "0")) return -1;
  if (((x = getenv("VS_REPL")) && !strcmp(x, "1")) || strstr(argv[2], ":vs/repl") || strstr(argv[2], "exit")) return -1;
  snprintf(wasm, sizeof wasm, "%s/prebuilt/eval-any/eval-any.wasm", self_aot);
  if (!exists(wasm)) return -1;
  snprintf(aotbin, sizeof aotbin, "%s/out/vs-aot", self_aot);
  if (!exists(aotbin)) return -1;
  setenv("VSROOT", ROOT, 1);
  setenv("PWD", CWD, 1);
  setenv("VS_E_FORM", argv[2], 1);
  char *av[16];
  int n = 0;
  av[n++] = aotbin;
  av[n++] = "--host";
  av[n++] = "--inherit-env";
  av[n++] = "--env";
  av[n++] = ENVROOT;
  av[n++] = "--env";
  av[n++] = ENVPWD;
  av[n++] = "--dir";
  av[n++] = "/::/";
  av[n++] = wasm;
  av[n] = 0;
  char *out = 0, *err = 0;
  size_t len = 0, elen = 0;
  int rc = snap_spawn(av, 0, -1, &out, &len, &err, &elen);
  unsetenv("VS_E_FORM");
  if (rc != 0) { free(out); free(err); return -1; }
  if (elen) fwrite(err, 1, elen, stderr);
  while (len && out[len - 1] == '\n') len--;
  if (!(len == 0 || (len == 3 && !memcmp(out, "nil", 3)))) {
    if (len >= 4 && !memcmp(out + len - 4, "\nnil", 4)) len -= 4;
    fwrite(out, 1, len, stdout);
    fputc('\n', stdout);
  }
  fflush(stdout);
  fflush(stderr);
  free(out);
  free(err);
  return 0;
}

/* a step of the build, logged; 1 when it exited 0 */
static int snap_step(int log, const char *outp, char **av) {
  dprintf(log, "+");
  for (char **a = av; *a; a++) dprintf(log, " %s", *a);
  dprintf(log, "\n");
  return snap_spawn(av, outp, log, 0, 0, 0, 0) == 0;
}
/* THE BUILD, in the background (a child of its own session, its output in <dir>/log), when this commit has no
 * snapshot and none is being built (<dir>/building, its holder's pid; a holder that is gone is taken over). Nothing
 * waits for it; a failure is recorded (`commit` is `<sha> failed`) and not retried at that commit. */
static void snap_kick(int argc, char **argv, const char *head, const char *self_aot) {
  char dir[PATH_MAX + 160], f[PATH_MAX + 192], c[96], w[PATH_MAX + 16], lock[PATH_MAX + 192], lp[PATH_MAX + 200];
  if (!*head || !snap_dir(argc, argv, dir, sizeof dir)) return;
  snprintf(f, sizeof f, "%s/commit", dir);
  if (read_line(f, c, sizeof c) && !strncmp(c, head, 40)) return;   /* built, or failed, at this commit */
  if (!snap_wasmtime(w, sizeof w)) w[0] = 0;
  {
    char aotbin[PATH_MAX + 16], loadbin[PATH_MAX + 16];
    snprintf(aotbin, sizeof aotbin, "%s/out/vs-aot", self_aot);
    snprintf(loadbin, sizeof loadbin, "%s/out/vs-load", self_aot);
    if (!(exists(aotbin) && exists(loadbin)) && !w[0]) return;
  }
  mkdirs(dir);
  snprintf(lock, sizeof lock, "%s/building", dir);
  snprintf(lp, sizeof lp, "%s/pid", lock);
  if (mkdir(lock, 0755) != 0) {
    long holder = 0;
    FILE *pf = fopen(lp, "r");
    if (pf) { if (fscanf(pf, "%ld", &holder) != 1) holder = 0; fclose(pf); }
    struct stat lst;
    int gone = holder > 0 ? (kill((pid_t) holder, 0) != 0 && errno == ESRCH) : (stat(lock, &lst) == 0 && time(0) - lst.st_mtime > 30);
    if (!gone) return;
    unlink(lp);
    rmdir(lock);
    if (mkdir(lock, 0755) != 0) return;
  }
  fflush(stdout);
  fflush(stderr);
  /* VS_E_SNAP_SYNC=1 (THE PREPARE below, when an engine pack is installed: John 2026-12-07, "stop forcing users to compile what
   * can already be pre-compiled, other than the expression or file itself, before they try on the first time"): this
   * -e waits for the build, so the install leaves this commit's evaluator ready and the first -e runs it. The build
   * compiles nothing on an install with the pack's evaluator (VS_AOT_NO_COMPILE below). */
  const char *sy = getenv("VS_E_SNAP_SYNC");
  int sync = sy && !strcmp(sy, "1");
  pid_t pid = fork();
  if (pid < 0) { rmdir(lock); return; }
  if (pid > 0) {   /* the -e answered; the build goes on detached (John 9:02 AM ET: said once, on stderr), or is waited for */
    if (sync) { int st; while (waitpid(pid, &st, 0) < 0 && errno == EINTR) {} }
    else fprintf(stderr, "vs: -e: building this commit's fast evaluator in the background (log: %s/log); new expressions get "
                         "fast once it finishes\n", dir);
    return;
  }
  if (!sync) {
    setsid();
    if (fork() != 0) _exit(0);   /* the builder is nobody's child: the -e that started it returns at once */
  }
  { FILE *pf = fopen(lp, "w"); if (pf) { fprintf(pf, "%ld\n", (long) getpid()); fclose(pf); } }
  if (!sync && nice(10) < 0) {}   /* the install's own step, waited for, runs at the install's priority */
  char lg[PATH_MAX + 200], vs[PATH_MAX + 16], src[PATH_MAX + 64], tool[PATH_MAX + 64], ea[PATH_MAX + 200],
       eaw[PATH_MAX + 200], ean[PATH_MAX + 200], ins[PATH_MAX + 200], dump[PATH_MAX + 200], bak[PATH_MAX + 200],
       cw[PATH_MAX + 200], cwt[PATH_MAX + 200], ew[PATH_MAX + 200], fail[64],
       aotbin[PATH_MAX + 16], loadbin[PATH_MAX + 16], img[PATH_MAX + 200], so[PATH_MAX + 200], sop[PATH_MAX + 200];
  snprintf(lg, sizeof lg, "%s/log", dir);
  int log = open(lg, O_WRONLY | O_CREAT | O_TRUNC, 0644);
  int nul = open("/dev/null", O_RDWR);
  if (log < 0 || nul < 0) _exit(1);
  dup2(nul, 0);
  dup2(log, 1);
  dup2(log, 2);
  /* and nothing else of the caller's: an inherited pipe (a `$(bin/vs -e …)` capture's) held open here kept the caller
   * waiting the whole build (MEASURED 2026-12-01, box: the builder started at 588 s; the capture returned only when it finished, at 945 s) */
  for (int k = 3; k < 1024; k++) if (k != log && k != nul) close(k);
  dprintf(log, "vs -e snapshot for %s, tree %s, cwd %s\n", head, ROOT, CWD);
  snprintf(vs, sizeof vs, "%s/out/vs", self_aot);
  snprintf(src, sizeof src, "%s/toolchain/eval-any.vs", ROOT);
  snprintf(tool, sizeof tool, "%s/toolchain/eval-snap.vs", ROOT);
  snprintf(eaw, sizeof eaw, "%s/eval-any.wasm", dir);
  snprintf(ean, sizeof ean, "%s/eval-any.names", dir);
  snprintf(ew, sizeof ew, "%s/eval-snap.wasm", dir);
  snprintf(ins, sizeof ins, "%s/instr.wasm", dir);
  snprintf(dump, sizeof dump, "%s/dump.bin", dir);
  snprintf(bak, sizeof bak, "%s/snap.wasm", dir);
  snprintf(cwt, sizeof cwt, "%s/snap.cwasm.new", dir);
  snprintf(cw, sizeof cw, "%s/snap.cwasm", dir);
  snprintf(img, sizeof img, "%s/snap.img", dir);
  snprintf(so, sizeof so, "%s/snap.so", dir);
  snprintf(sop, sizeof sop, "%s/snap.so.path", dir);
  snprintf(aotbin, sizeof aotbin, "%s/out/vs-aot", self_aot);
  snprintf(loadbin, sizeof loadbin, "%s/out/vs-load", self_aot);
  snprintf(ea, sizeof ea, "%s", src);
  char *env = snap_env();
  setenv("VSROOT", ROOT, 1);
  setenv("PWD", CWD, 1);
  unsetenv("VS_E_FORM");
  unsetenv("VS_FRONT");
  unsetenv("VS_MESH_PREOPEN");
  /* an install with the pack's evaluator compiles nothing here (John 2026-12-07 7:53 AM ET: no system compiles on a
   * user's machine): every module this build runs or builds is the pack's, and one that is not fails the build (recorded,
   * not retried at this commit) rather than compiling the evaluator's whole image */
  { char pre[PATH_MAX + 220];
    snprintf(pre, sizeof pre, "%s/prebuilt/eval-any/eval-any.wasm", self_aot);
    if (exists(pre) && !getenv("VS_AOT_NO_COMPILE")) setenv("VS_AOT_NO_COMPILE", "1", 1); }
  int ok = env != 0;
  /* 1. the evaluator and the wizer: the packed copies when present (no compile), else this tree's front */
  { char pre[PATH_MAX + 220], pren[PATH_MAX + 220];
    snprintf(pre, sizeof pre, "%s/prebuilt/eval-any/eval-any.wasm", self_aot);
    snprintf(pren, sizeof pren, "%s/prebuilt/eval-any/eval-any.names", self_aot);
    if (exists(pre) && exists(pren) && copy_file(pre, eaw) && copy_file(pren, ean))
      dprintf(log, "eval-any: prebuilt %s\n", pre);
    else {
      char *av[] = {vs, "compile", ea, "-o", eaw, 0};
      ok = ok && snap_step(log, 0, av);
    }
  }
  { char pre[PATH_MAX + 220], pren[PATH_MAX + 220], destn[PATH_MAX + 220];
    snprintf(pre, sizeof pre, "%s/prebuilt/eval-any/eval-snap.wasm", self_aot);
    snprintf(pren, sizeof pren, "%s/prebuilt/eval-any/eval-snap.names", self_aot);
    snprintf(destn, sizeof destn, "%s/eval-snap.names", dir);
    if (exists(pre) && copy_file(pre, ew)) {
      if (exists(pren)) copy_file(pren, destn);
      dprintf(log, "eval-snap: prebuilt %s\n", pre);
    } else {
      char *av[] = {vs, "compile", tool, "-o", ew, 0};
      ok = ok && snap_step(log, 0, av);
    }
  }
  ok = ok && exists(ean) && exists(eaw) && exists(ew);
  /* 2. instrumented at the snap point, run to it (the image's own fd_write dumps memory and globals), then either
   * bake-image + vs-aot --build (POSIX, r8-native-snap: a named build is an object-cache hit against eval-any except
   * _start) or the wasmtime bake + dense-image compile (fallback, Windows, or if the native path failed). */
  int native_ok = 0, wasmtime_ok = 0, packed_miss = 0;
  if (ok && exists(aotbin) && exists(loadbin)) {
    char sopath[PATH_MAX + 16];
    /* THE SNAPSHOT NEVER COMPILES C. Its modules (eval-any, the instrumented one, the baked one) are functions of
     * eval-any and eval-snap alone, and the engine pack carries their objects (engine-prebuilt/build-and-pack.sh
     * snap_objects). A miss means the pack is older than this tree: vs-aot then refuses (exit 69) and the snapshot
     * is not built, rather than two whole modules going through clang.wasm in the background for an hour of a
     * user's CPU for an optimisation (MEASURED 2026-12-01: instr.wasm alone, 117 s of gcc -O0 on 4 cores).
     * VS_E_SNAP_COMPILE=1 lets it compile (a developer's own evaluator). */
    const char *sc = getenv("VS_E_SNAP_COMPILE"), *noc0 = getenv("VS_AOT_NO_COMPILE");
    char *noc_was = noc0 ? strdup(noc0) : 0;
    if (!(sc && !strcmp(sc, "1"))) setenv("VS_AOT_NO_COMPILE", "1", 1);
    { char *av[] = {aotbin, "--build", eaw, 0}; ok = ok && snap_step(log, 0, av); }
    /* THE TWO SLOW STEPS ARE PACKED TOO. instrument (4.2 s) and bake-image (11.0 s) were 15.2 s of this build's
     * 15.9 s (MEASURED 2026-12-01, linux-x86_64, packed -O2 objects; the build took 26 s on the macos-15 runner; on
     * John's Mac, after every commit, "took a while to settle"), and what they write does not depend on the machine:
     * instr.wasm is a function of eval-any and eval-snap, and snap.wasm depends on the dump only through its length
     * (the memory's pages; baked from two dumps of different trees, cwds and environments it is the same bytes). The
     * engine pack carries both (<aot>/prebuilt/eval-any/instr.wasm and snap.wasm, with snap.dumplen: the dump length
     * that snap.wasm was baked for). A dump of another length is baked here as before, and the check below — (+ 1 2)
     * through the image — is the proof either way. */
    { char pins[PATH_MAX + 220];
      snprintf(pins, sizeof pins, "%s/prebuilt/eval-any/instr.wasm", self_aot);
      if (ok && exists(pins) && copy_file(pins, ins)) dprintf(log, "instr.wasm: prebuilt %s\n", pins);
      else { char *av[] = {aotbin, "--dir", "/::/", ew, "instrument", eaw, ean, ins, 0}; ok = ok && snap_step(log, 0, av); }
    }
    { char *av[] = {aotbin, "--inherit-env", "--dir", "/::/", ins, 0}; ok = ok && snap_step(log, dump, av); }
    { char psnap[PATH_MAX + 220], plen[PATH_MAX + 220], want[32] = "", got[32] = "";
      struct stat ds;
      snprintf(psnap, sizeof psnap, "%s/prebuilt/eval-any/snap.wasm", self_aot);
      snprintf(plen, sizeof plen, "%s/prebuilt/eval-any/snap.dumplen", self_aot);
      if (ok && stat(dump, &ds) == 0) snprintf(got, sizeof got, "%lld", (long long) ds.st_size);
      if (ok && *got && exists(psnap) && read_line(plen, want, sizeof want) && !strcmp(want, got) && copy_file(psnap, bak))
        dprintf(log, "snap.wasm: prebuilt %s (the dump is %s B, as it was baked for)\n", psnap, got);
      else if (ok && exists(psnap) && !(sc && !strcmp(sc, "1"))) {
        /* the pack's evaluator, another dump length: no object for a snap.wasm baked here can be in the pack, so the
         * bake (55 s, MEASURED 2026-12-07 on an old pack) would end in vs-aot's refusal — stop before it */
        dprintf(log, "snap.wasm: the dump is %s B, the pack's snap.wasm was baked for %s B\n", got, want);
        ok = 0;
      } else { char *av[] = {aotbin, "--dir", "/::/", ew, "bake-image", eaw, ean, dump, bak, 0}; ok = ok && snap_step(log, 0, av); }
    }
    { char *av[] = {aotbin, "--build", bak, 0}; ok = ok && snap_step(log, sop, av); }
    if (ok && read_line(sop, sopath, sizeof sopath) && exists(sopath) && copy_file(sopath, so) && snap_write_image(dump, img))
      dprintf(log, "native image: %s + %s\n", so, img);
    else ok = 0;
    if (ok) {
      char *av[] = {loadbin, "--inherit-env", "--dir", "/::/", "--image", img, so, "snap", 0};
      char *out = 0;
      size_t len = 0;
      setenv("VS_E_FORM", "(+ 1 2)", 1);
      ok = snap_spawn(av, 0, log, &out, &len, 0, 0) == 0 && len == 2 && !memcmp(out, "3\n", 2);
      unsetenv("VS_E_FORM");
      dprintf(log, "native check (+ 1 2): %s\n", ok ? "3" : "FAILED");
      free(out);
    }
    native_ok = ok;
    /* A NATIVE MISS UNDER THE PACK IS NOT COMPILED AROUND (John 2026-12-07: "stop forcing users to compile what can
     * already be pre-compiled, other than the expression or file itself"). The wasmtime fallback below compiles the
     * whole snapshot (106 s, MEASURED 2026-12-07 on this box when the pack's snap.wasm missed by its dump length); with
     * the pack's evaluator installed, a miss is the pack's defect, said in the log, and -e stays on the packed
     * evaluator. VS_E_SNAP_COMPILE=1 still allows it (a developer's own evaluator). */
    { char pe[PATH_MAX + 220];
      snprintf(pe, sizeof pe, "%s/prebuilt/eval-any/eval-any.wasm", self_aot);
      packed_miss = !native_ok && !(sc && !strcmp(sc, "1")) && exists(pe); }
    if (noc_was) setenv("VS_AOT_NO_COMPILE", noc_was, 1); else unsetenv("VS_AOT_NO_COMPILE");
    free(noc_was);
    if (!native_ok)
      dprintf(log, "native snap failed; %s\n",
              packed_miss ? "the engine pack's evaluator does not fit this machine (a pack defect: report it); not compiling "
                            "around it"
              : w[0] ? "trying wasmtime" : "no wasmtime fallback");
  }
#define WRUN(...) {w, "run", "-W", "threads=y", "-W", "shared-memory=y", "-W", "exceptions=y", "-W", \
                   "max-wasm-stack=67108864", __VA_ARGS__, 0}
  if (!native_ok && w[0] && !packed_miss) {
    ok = 1;
    { char *av[] = WRUN("--dir", "/::/", ew, "instrument", eaw, ean, ins); ok = ok && snap_step(log, 0, av); }
    { char *av[] = WRUN("-S", "inherit-env=y", "--dir", "/::/", ins); ok = ok && snap_step(log, dump, av); }
    { char *av[] = WRUN("--dir", "/::/", ew, "bake", eaw, ean, dump, bak); ok = ok && snap_step(log, 0, av); }
    /* wasmtime fallback: -O memory-guaranteed-dense-image-size maps the ACTIVE-segment image copy-on-write */
    { char *av[] = {w, "compile", "-W", "threads=y", "-W", "shared-memory=y", "-W", "exceptions=y", "-W",
                    "max-wasm-stack=67108864", "-O", "memory-guaranteed-dense-image-size=268435456", bak, "-o", cwt, 0};
      ok = ok && snap_step(log, 0, av); }
    if (ok) {
      char *av[] = WRUN("-S", "inherit-env=y", "--dir", "/::/", "--allow-precompiled", cwt);
      char *out = 0;
      size_t len = 0;
      setenv("VS_E_FORM", "(+ 1 2)", 1);
      ok = snap_spawn(av, 0, log, &out, &len, 0, 0) == 0 && len == 2 && !memcmp(out, "3\n", 2);
      unsetenv("VS_E_FORM");
      dprintf(log, "wasmtime check (+ 1 2): %s\n", ok ? "3" : "FAILED");
      free(out);
    }
    wasmtime_ok = ok;
  }
#undef WRUN
  ok = native_ok || wasmtime_ok;
  /* 4. published only for the commit it began at, on a tree still clean */
  char now[41] = "";
  ok = ok && git_head(ROOT, now) && !strcmp(now, head) && tree_clean();
  unlink(eaw); unlink(ean); unlink(ew); unlink(ins); unlink(dump); unlink(bak); unlink(sop);
  { char m[PATH_MAX + 220]; snprintf(m, sizeof m, "%s/eval-snap.names", dir); unlink(m); }
  if (ok) {
    snprintf(f, sizeof f, "%s/env", dir);
    ok = put_file(f, env);
    if (ok && native_ok) ok = exists(so) && exists(img);
    if (ok && wasmtime_ok && !native_ok) ok = rename(cwt, cw) == 0;
  }
  if (!ok) { unlink(so); unlink(img); }
  unlink(cwt);
  snprintf(f, sizeof f, "%s/commit", dir);
  snprintf(fail, sizeof fail, "%s%s\n", head, ok ? "" : " failed");
  put_file(f, fail);
  dprintf(log, "%s\n", ok ? "published" : "FAILED (not retried at this commit)");
  free(env);
  unlink(lp);
  rmdir(lock);
  _exit(ok ? 0 : 1);
}

/* THE REPL SNAPSHOT (John 2026-12-02: "Starting the repl is still super slow"; sub-1 ms start from the raw C launcher,
 * no resident server). The REPL is its host (src/repl/host.vs) and its engine (src/repl/repl.vs), two programs whose load —
 * every namespace's init, the engine's classpath install — was the start: MEASURED before (2026-12-02, linux-x86_64
 * box, ea73d7d943, warm entry, `printf '(+ 1 2)\n:exit\n' | vs` 263-279 ms) the host ran ~150 ms of its own load
 * before it spawned the engine and the engine ~90 ms of its own. Each is snapshotted at its point (vs-repl-host/
 * host-snap-point, vs-repl/repl-snap-point) as the -e evaluator is (toolchain/eval-snap.vs, its point named), its
 * memory a CoW image: the host runs IN THIS PROCESS on its image (vsload_main), and spawns the engine on its image
 * (host.vs --engine-image). Freshness is the -e snapshot's: <cache home>/vs/repl-snap/<sha256 of vs-repl-snap-v1\n
 * <tree>\n<cwd>\n<env>>/ holds `commit` (written last, this commit on a clean tree) and `from` (the entry's two
 * modules, so a rebuilt entry is never run on another's image). A miss builds it in the background for the next start;
 * this start is the entry's, unchanged. */
static int repl_snap_dir(char *dir, size_t dn) {
  char home[PATH_MAX], hex[65];
  const char *xdg = getenv("XDG_CACHE_HOME"), *h = getenv("HOME");
  char *env = snap_env();
  if (!env) return 0;
  if (xdg && *xdg) snprintf(home, sizeof home, "%s", xdg);
  else snprintf(home, sizeof home, "%s/.cache", h ? h : "");
  sha256 s;
  sha_init(&s);
  /* v2: NO WORKING DIRECTORY (John 2026-12-08: "When the upgrade is shown to be complete, _all_ fucking `vs ...` calls
   * should be going at full speed"). src/repl/repl.vs installs the working directory's project after its snap point, at
   * the start, so the engine's image holds none of it and one fast start serves every directory; the host reads no
   * directory before its point. v1 keyed it by tree, cwd and environment: the upgrade's REPL served only the directory
   * it was built in. */
  sha_update(&s, "vs-repl-snap-v2\n", 16);
  sha_update(&s, ROOT, strlen(ROOT));
  sha_update(&s, "\n", 1);
  sha_update(&s, env, strlen(env));
  sha_hex(&s, hex);
  free(env);
  snprintf(dir, dn, "%s/vs/repl-snap/%s", home, hex);
  return 1;
}
/* the entry's argv: <vs-aot> --host --term --inherit-env --dir /::/ <host.wasm> <vs-aot> <src> --engine <engine.wasm> */
static int repl_entry_shape(char **av, int n) {
  return n == 11 && !strcmp(av[1], "--host") && !strcmp(av[2], "--term") && !strcmp(av[9], "--engine");
}
/* VS_REPL_SNAP_SYNC=1 is THE PACK'S HARVEST (build-and-pack.sh): it asks for the build itself — the four intermediate
 * modules kept for the pack — so a snapshot already published at this commit is neither run nor taken as built. MEASURED
 * (Agent C, 2026-12-08, the builder's out/ of pack 2dd3967929c): the pack run writes out/pin.unpacked at its end, so the
 * next run's first launch ran THE PREPARE (out/prepared 08:15 UTC, 5 min in), which published this commit's snapshot
 * under VS_REPL_SNAP_SYNC=2 (nothing kept); the harvest's start then ran that snapshot, built nothing, exit 0 — "GAP:
 * REPL snapshot modules not built" on every pack since bin/vs became the stub, and no host.instr.wasm in the pack. */
static int repl_harvest(void) {
  const char *sy = getenv("VS_REPL_SNAP_SYNC");
  return sy && !strcmp(sy, "1");
}
static int repl_snap_run(char **av, int n, const char *head, const char *self_aot) {
  char dir[PATH_MAX + 160], f[PATH_MAX + 192], c[96], from[2 * PATH_MAX + 8], want[2 * PATH_MAX + 8];
  char himg[PATH_MAX + 192], hso[PATH_MAX + 192], eimg[PATH_MAX + 192], eso[PATH_MAX + 192], load[PATH_MAX + 32];
  const char *x = getenv("VS_REPL_SNAP");
  if ((x && !strcmp(x, "0")) || !*head || repl_harvest() || !repl_entry_shape(av, n) || !repl_snap_dir(dir, sizeof dir))
    return -1;
  snprintf(f, sizeof f, "%s/commit", dir);
  if (!read_line(f, c, sizeof c) || strcmp(c, head)) return -1;
  snprintf(f, sizeof f, "%s/from", dir);
  char *t = slurp(f, 0);
  snprintf(want, sizeof want, "%s\n%s\n", av[6], av[10]);
  int same = t && !strcmp(t, want);
  free(t);
  (void) from;
  snprintf(himg, sizeof himg, "%s/host.img", dir);
  snprintf(hso, sizeof hso, "%s/host.so", dir);
  snprintf(eimg, sizeof eimg, "%s/engine.img", dir);
  snprintf(eso, sizeof eso, "%s/engine.so", dir);
  snprintf(load, sizeof load, "%s/out/vs-load", self_aot);
  if (!same || !exists(himg) || !exists(hso) || !exists(eimg) || !exists(eso) || !exists(load)) return -1;
  char root_dir[] = "/::/";   /* writable: vsload_main splits it in place */
  char *lv[] = {load, "--host", "--term", "--inherit-env", "--dir", root_dir, "--image", himg, hso, "host",
                av[7], av[8], "--engine", av[10], "--engine-image", load, eimg, eso, 0};
  int rc = vsload_main((int) (sizeof lv / sizeof lv[0]) - 1, lv);
  fflush(stdout);
  fflush(stderr);
  exit(rc);
}
static void repl_snap_kick(char **av, int n, const char *head, const char *self_aot) {
  char dir[PATH_MAX + 160], f[PATH_MAX + 192], c[96], lock[PATH_MAX + 192], lp[PATH_MAX + 200];
  const char *x = getenv("VS_REPL_SNAP");
  if ((x && !strcmp(x, "0")) || !*head || !repl_entry_shape(av, n) || !repl_snap_dir(dir, sizeof dir)) return;
  snprintf(f, sizeof f, "%s/commit", dir);
  if (!repl_harvest() && read_line(f, c, sizeof c) && !strncmp(c, head, 40)) {   /* built or failed at this commit: rebuilt only for new modules */
    char want[2 * PATH_MAX + 8], fr[PATH_MAX + 192];
    snprintf(fr, sizeof fr, "%s/from", dir);
    char *t = slurp(fr, 0);
    snprintf(want, sizeof want, "%s\n%s\n", av[6], av[10]);
    int same = t && !strcmp(t, want);
    free(t);
    if (same) {   /* run did not take it, so the build failed at this commit for these modules: said, not retried */
      if (strstr(c, "failed"))
        fprintf(stderr, "vs: REPL: the fast start failed to build at this commit (log: %s/log); starting the slower way\n", dir);
      return;
    }
  }
  mkdirs(dir);
  snprintf(lock, sizeof lock, "%s/building", dir);
  snprintf(lp, sizeof lp, "%s/pid", lock);
  if (mkdir(lock, 0755) != 0) {
    long holder = 0;
    FILE *pf = fopen(lp, "r");
    if (pf) { if (fscanf(pf, "%ld", &holder) != 1) holder = 0; fclose(pf); }
    if (holder > 0 && !(kill((pid_t) holder, 0) != 0 && errno == ESRCH)) {
      /* a start while the build runs says so (John 2026-12-02: "I just had to keep trying, not knowing if or when the
       * new thing would kick in") */
      struct stat ls;
      if (stat(lock, &ls) == 0)
        fprintf(stderr, "vs: REPL: this commit's fast start is still building (started %ld s ago; log: %s/log); this start "
                        "takes the slower path\n", (long) (time(0) - ls.st_mtime), dir);
      return;
    }
    unlink(lp);
    rmdir(lock);
    if (mkdir(lock, 0755) != 0) return;
  }
  fflush(stdout);
  fflush(stderr);
  /* VS_REPL_SNAP_SYNC=1 (the engine pack, toolchain/engine-prebuilt/build-and-pack.sh): this start waits for the build
   * and its four intermediate modules are kept, so the pack harvests their native objects and a user's first REPL start
   * builds its images with no compile (John 2026-12-02: the REPL snapshot's objects belong in the pack).
   * VS_REPL_SNAP_SYNC=2 (THE PREPARE below, installing or upgrading an engine pack: John 2026-12-08, "When the upgrade is shown to be
   * complete, _all_ fucking `vs ...` calls should be going at full speed"): waits, keeps nothing, at normal priority */
  const char *sy = getenv("VS_REPL_SNAP_SYNC");
  int sync = sy && (!strcmp(sy, "1") || !strcmp(sy, "2"));
  int keep = sy && !strcmp(sy, "1");
  pid_t pid = fork();
  if (pid < 0) { rmdir(lock); return; }
  if (pid > 0) {   /* this start goes on to the entry's host; the build is detached, or waited for when sync */
    if (sync) { int st; while (waitpid(pid, &st, 0) < 0 && errno == EINTR) {} }
    else fprintf(stderr, "vs: REPL: building this commit's fast start in the background (log: %s/log); starts take the "
                         "slower path until it finishes\n", dir);
    return;
  }
  if (!sync) {
    setsid();
    if (fork() != 0) _exit(0);
  }
  { FILE *pf = fopen(lp, "w"); if (pf) { fprintf(pf, "%ld\n", (long) getpid()); fclose(pf); } }
  if (!(sync && !keep) && nice(10) < 0) {}   /* the install's own step, waited for, runs at the install's priority */
  char lg[PATH_MAX + 200], aot[PATH_MAX + 16], ew[PATH_MAX + 220], tool[PATH_MAX + 64], vsb[PATH_MAX + 16];
  snprintf(lg, sizeof lg, "%s/log", dir);
  int log = open(lg, O_WRONLY | O_CREAT | O_TRUNC, 0644), nul = open("/dev/null", O_RDWR);
  if (log < 0 || nul < 0) _exit(1);
  dup2(nul, 0);
  dup2(log, 1);
  dup2(log, 2);
  for (int k = 3; k < 1024; k++) if (k != log && k != nul) close(k);
  dprintf(log, "vs REPL snapshot for %s, tree %s, cwd %s\n", head, ROOT, CWD);
  snprintf(aot, sizeof aot, "%s/out/vs-aot", self_aot);
  snprintf(vsb, sizeof vsb, "%s/out/vs", self_aot);
  snprintf(tool, sizeof tool, "%s/toolchain/eval-snap.vs", ROOT);
  snprintf(ew, sizeof ew, "%s/eval-snap.wasm", dir);
  /* A USER'S MACHINE COMPILES NOTHING HERE (John 2026-12-07 7:53 AM ET: no system compiles on a user's machine; 2026-12-07:
   * "stop forcing users to compile what can already be pre-compiled"). With the pack's evaluator installed, every module
   * this build runs or builds is the pack's — the dumps are SNAP-PAGES long on every machine (toolchain/eval-snap.vs), so
   * the baked modules are the pack builder's — and a miss is the pack's defect, logged, the REPL starting the slower way.
   * The pack's own build (VS_REPL_SNAP_SYNC=1, harvesting these objects) and a developer's tree without a pack compile. */
  { char pre[PATH_MAX + 220];
    snprintf(pre, sizeof pre, "%s/prebuilt/eval-any/eval-snap.wasm", self_aot);
    if (!keep && exists(pre)) setenv("VS_AOT_NO_COMPILE", "1", 1); else unsetenv("VS_AOT_NO_COMPILE"); }
  int ok = 1;
  /* the pack's eval-snap WITH its names file, as the -e build copies it (snap_build above): vs-aot keys an object by the
   * module and the names beside it, so a copy without them missed the pack's object and compiled eval-snap from scratch
   * — clang.wasm on a fresh machine, minutes, while every REPL start took the slower path (MEASURED 2026-12-02, a fresh
   * checkout of main 9418a7e33ec on the box: "eval-snap.wasm: 9 C files for linux-x86_64: 0 from the object cache, 9 to
   * compile", key 120aa82afce8, absent from the pack's 40 prebuilt keys; John's Mac waited on the same compile) */
  char ewn[PATH_MAX + 220];
  snprintf(ewn, sizeof ewn, "%s/eval-snap.names", dir);
  { char pre[PATH_MAX + 220], pren[PATH_MAX + 220];
    snprintf(pre, sizeof pre, "%s/prebuilt/eval-any/eval-snap.wasm", self_aot);
    snprintf(pren, sizeof pren, "%s/prebuilt/eval-any/eval-snap.names", self_aot);
    if (exists(pre) && copy_file(pre, ew)) { if (exists(pren)) copy_file(pren, ewn); dprintf(log, "eval-snap: prebuilt %s\n", pre); }
    else { char *cv[] = {vsb, "compile", tool, "-o", ew, 0}; ok = snap_step(log, 0, cv); } }
  /* the engine's environment as the host gives it (src/repl/host.vs guest-env, the journal's two left out): what its load
   * reads is this, and the directory's key holds every VS_* / HOME of this one */
  char epwd[PATH_MAX + 8], epath[2 * PATH_MAX + 16], eroot[PATH_MAX + 16], ehist[PATH_MAX + 24], ehome[PATH_MAX + 8];
  const char *rp = getenv("VS_REPL_PATH"), *rr = getenv("VS_REPL_ROOT"), *rh = getenv("VS_REPL_HISTORY"), *hm = getenv("HOME");
  snprintf(epwd, sizeof epwd, "PWD=%s", CWD);
  if (rp && *rp) snprintf(epath, sizeof epath, "VS_REPL_PATH=%s:%s", rp, av[8]);
  else snprintf(epath, sizeof epath, "VS_REPL_PATH=%s", av[8]);
  snprintf(eroot, sizeof eroot, "VS_REPL_ROOT=%s", rr ? rr : "");
  snprintf(ehist, sizeof ehist, "VS_REPL_HISTORY=%s", rh ? rh : "");
  snprintf(ehome, sizeof ehome, "HOME=%s", hm ? hm : "");
  static const char *NAMES[2] = {"host", "engine"}, *POINTS[2] = {"vs-repl-host/host-snap-point", "vs-repl/repl-snap-point"};
  for (int k = 0; k < 2 && ok; k++) {
    char w[PATH_MAX + 8], nm[PATH_MAX + 16], ins[PATH_MAX + 220], dump[PATH_MAX + 220], bak[PATH_MAX + 220], sop[PATH_MAX + 220],
         so[PATH_MAX + 220], img[PATH_MAX + 220], sopath[PATH_MAX + 16];
    snprintf(w, sizeof w, "%s", k == 0 ? av[6] : av[10]);
    snprintf(nm, sizeof nm, "%.*s.names", (int) (strlen(w) - 5), w);
    snprintf(ins, sizeof ins, "%s/%s.instr.wasm", dir, NAMES[k]);
    snprintf(dump, sizeof dump, "%s/%s.dump", dir, NAMES[k]);
    snprintf(bak, sizeof bak, "%s/%s.bak.wasm", dir, NAMES[k]);
    snprintf(sop, sizeof sop, "%s/%s.sop", dir, NAMES[k]);
    snprintf(so, sizeof so, "%s/%s.so", dir, NAMES[k]);
    snprintf(img, sizeof img, "%s/%s.img", dir, NAMES[k]);
    { char *iv[] = {aot, "--dir", "/::/", ew, "instrument", w, nm, ins, (char *) POINTS[k], 0}; ok = ok && snap_step(log, 0, iv); }
    if (k == 0) {   /* no --host: the bridge reads the guest's stdout as frames, and the dump is that stdout; the point is before main,
                      * before any bridge call, under the environment --host announces */
      char *rv[] = {aot, "--inherit-env", "--env", "VS_HOST=native", "--env", "VS_HOST_OPS=proc,net,fetch,timer,sql", "--dir",
                    "/::/", ins, 0};
      ok = ok && snap_step(log, dump, rv);
    }
    else {
      char *rv[] = {aot, "--dir", "/::/", "--env", epwd, "--env", epath, "--env", eroot, "--env", ehist, "--env", ehome, ins, 0};
      ok = ok && snap_step(log, dump, rv);
    }
    { char *bv[] = {aot, "--dir", "/::/", ew, "bake-image", w, nm, dump, bak, (char *) POINTS[k], 0}; ok = ok && snap_step(log, 0, bv); }
    { char *dv[] = {aot, "--build", bak, 0}; ok = ok && snap_step(log, sop, dv); }
    ok = ok && read_line(sop, sopath, sizeof sopath) && exists(sopath) && copy_file(sopath, so) && snap_write_image(dump, img);
    if (!keep) { unlink(ins); unlink(bak); }   /* VS_REPL_SNAP_SYNC=1: kept for the pack's harvest */
    unlink(dump); unlink(sop);
    dprintf(log, "%s: %s\n", NAMES[k], ok ? "imaged" : "FAILED");
  }
  unlink(ew);
  unlink(ewn);
  char now[41] = "";
  ok = ok && git_head(ROOT, now) && !strcmp(now, head) && tree_clean();
  /* `from` is written for a failure too: the kick above skips (commit, from) already tried, and without it a failed build
   * started again at every REPL start, a clang compile beside each one (read from this code 2026-12-02 after John's Mac
   * REPL start went 160 -> 330 ms) */
  { char want[2 * PATH_MAX + 8], fr[PATH_MAX + 192];
    snprintf(fr, sizeof fr, "%s/from", dir);
    snprintf(want, sizeof want, "%s\n%s\n", av[6], av[10]);
    if (!put_file(fr, want)) ok = 0; }
  { char fail[64];
    snprintf(f, sizeof f, "%s/commit", dir);
    snprintf(fail, sizeof fail, "%s%s\n", head, ok ? "" : " failed");
    put_file(f, fail); }
  dprintf(log, "%s\n", ok ? "published" : "FAILED (not retried for these modules at this commit)");
  unlink(lp);
  rmdir(lock);
  _exit(ok ? 0 : 1);
}
#endif

/* ── THE DUTIES THAT LEFT bin/vs (John 2026-12-08: the launcher takes less responsibility, the records more) ─────────
 * bin/vs is a stub again: it runs this launcher, or on a clone that has none fetches the pinned pack once and runs it.
 * Of the bash that grew back into it between 2026-12-01 and 12-07, what was not deleted outright (the clang.wasm
 * self-build, the leg's -e cache) lives here — `vs upgrade`, a stale engine's replacement,
 * the pin and release notices — or in the front (`vs release`, `vs hydrate`: src/vs/main/run.vs). Each applies only
 * to a launch through bin/vs ($VS_LAUNCHER, the stub's own path, unset here so no child inherits it); a direct run of
 * out/vs keeps its old answers (78 on a stale engine). */
static char LAUNCHER[PATH_MAX];

/* the stub again, with these words: it fetches the pinned pack when this engine is gone. Run as `sh <bin/vs> …` (its
 * shebang is no help on Windows), waited for, its exit code this process's. */
static int relaunch(int argc, char **argv) {
  char **av = calloc((size_t) argc + 2, sizeof *av);
  if (!av) die(71, "relaunch", strerror(errno));
  av[0] = "sh";
  av[1] = LAUNCHER;
  for (int i = 1; i < argc; i++) av[i + 1] = argv[i];
  av[argc + 1] = 0;
  pid_t pid;
  int r = posix_spawnp(&pid, "sh", 0, 0, av, environ);
  free(av);
  if (r != 0) die(71, LAUNCHER, strerror(r));
  int st;
  while (waitpid(pid, &st, 0) < 0 && errno == EINTR) {}
  return WIFEXITED(st) ? WEXITSTATUS(st) : 128 + WTERMSIG(st);
}

/* this engine out of the stub's way (renamed: a running executable can be renamed on every host, not always removed) */
static void retire_engine(const char *outd) {
  char from[PATH_MAX + 16], to[PATH_MAX + 32];
#ifdef _WIN32
  snprintf(from, sizeof from, "%s/vs.exe", outd);
  snprintf(to, sizeof to, "%s/vs.retired.exe", outd);
#else
  snprintf(from, sizeof from, "%s/vs", outd);
  snprintf(to, sizeof to, "%s/vs.retired", outd);
#endif
  unlink(to);
  if (rename(from, to) != 0 && errno != ENOENT) die(73, from, strerror(errno));
}

static int newer(const char *a, const char *b) {   /* a exists and is newer than b (b absent: newer) */
  struct stat sa, sb;
  if (stat(a, &sa) != 0) return 0;
  if (stat(b, &sb) != 0) return 1;
#ifdef __APPLE__
  return sa.st_mtimespec.tv_sec > sb.st_mtimespec.tv_sec ||
         (sa.st_mtimespec.tv_sec == sb.st_mtimespec.tv_sec && sa.st_mtimespec.tv_nsec > sb.st_mtimespec.tv_nsec);
#elif defined(_WIN32)
  return sa.st_mtime > sb.st_mtime;
#else
  return sa.st_mtim.tv_sec > sb.st_mtim.tv_sec ||
         (sa.st_mtim.tv_sec == sb.st_mtim.tv_sec && sa.st_mtim.tv_nsec > sb.st_mtim.tv_nsec);
#endif
}

/* THE NOTICES — said, never acted on (UPGRADES ARE EXPLICIT, John 2026-12-04; a newer release is noticed, never
 * installed, John 2026-12-06 2:11 PM ET, D1): a pin.h newer than the pack this engine was unpacked from
 * (out/pin.unpacked, fetch.sh's stamp; an engine with none is a developer's own build and is never told), and a
 * release/RELEASE.edn newer than the installed one, said once per manifest (the `noticed` stamp). */
static void launch_notices(const char *root, const char *outd) {
  char pin[PATH_MAX + 64], stamp[PATH_MAX + 32], rel[PATH_MAX + 32], vc[PATH_MAX], inst[PATH_MAX + 32], noticed[PATH_MAX + 32];
  snprintf(pin, sizeof pin, "%s/toolchain/engine-prebuilt/pin.h", root);
  snprintf(stamp, sizeof stamp, "%s/pin.unpacked", outd);
  if (exists(stamp) && newer(pin, stamp))
    fprintf(stderr, "vs: a new engine pack is pinned for this tree; running the installed engine. `vs upgrade` installs "
                    "the new pack (a fetch, no compile).\n");
  const char *x = getenv("XDG_CACHE_HOME"), *h = getenv("HOME");
  if (x && *x) snprintf(vc, sizeof vc, "%s/vs/release", x);
  else snprintf(vc, sizeof vc, "%s/.cache/vs/release", h ? h : "");
  snprintf(rel, sizeof rel, "%s/release/RELEASE.edn", root);
  snprintf(inst, sizeof inst, "%s/installed.edn", vc);
  snprintf(noticed, sizeof noticed, "%s/noticed", vc);
  if (exists(rel) && newer(rel, inst) && newer(rel, noticed)) {
    /* a newer FILE is not a newer release: a fresh checkout or a new worktree writes RELEASE.edn after the install
     * (MEASURED 2026-12-08, the cloud box: 0.9.5.5 installed, a worktree made after it, the notice said "newer" on every
     * first launch). installed.edn is the manifest's data as release.vs renders it — RELEASE.edn without its leading
     * `;;` lines, byte for byte (measured the same day) — so the same data is the same release, and nothing is said. */
    size_t rn = 0, in = 0;
    char *r = slurp(rel, &rn), *i = slurp(inst, &in);
    const char *d = r;
    while (d && d[0] == ';' && d[1] == ';') { const char *e = strchr(d, '\n'); d = e ? e + 1 : d + strlen(d); }
    int same = r && i && rn - (size_t) (d - r) == in && !memcmp(d, i, in);
    free(r);
    free(i);
    if (!same)
      fprintf(stderr, "vs: this tree pins a newer records release than the installed one; `vs upgrade` moves up (fetch + "
                      "verify, no compile)\n");
    mkdirs(vc);
    put_file(noticed, "");
  }
}

/* one step of THE PREPARE: this engine run with `av`, `in` on its stdin, its output dropped, the environment this
 * process's without VS_UPGRADE and with `set` (NAME=VALUE strings) added. Waited for; its result is not the install's. */
static void prepare_step(const char *self, char *const av[], const char *in, const char *const set[]) {
  size_t ne = 0, ns = 0;
  while (environ[ne]) ne++;
  while (set[ns]) ns++;
  char **env = calloc(ne + ns + 1, sizeof *env);
  if (!env) return;
  size_t k = 0;
  for (size_t i = 0; i < ne; i++) {
    int drop = !strncmp(environ[i], "VS_UPGRADE=", 11);
    for (size_t j = 0; j < ns && !drop; j++) {
      const char *eq = strchr(set[j], '=');
      size_t l = eq ? (size_t) (eq - set[j]) + 1 : 0;
      drop = l && !strncmp(environ[i], set[j], l);
    }
    if (!drop) env[k++] = environ[i];
  }
  for (size_t j = 0; j < ns; j++) env[k++] = (char *) set[j];
  env[k] = 0;
  int p[2] = {-1, -1};
  posix_spawn_file_actions_t fa;
  posix_spawn_file_actions_init(&fa);
  if (in && pipe(p) == 0) { posix_spawn_file_actions_adddup2(&fa, p[0], 0); posix_spawn_file_actions_addclose(&fa, p[1]); }
  else posix_spawn_file_actions_addopen(&fa, 0, "/dev/null", O_RDONLY, 0);
  posix_spawn_file_actions_addopen(&fa, 1, "/dev/null", O_WRONLY, 0);
  posix_spawn_file_actions_addopen(&fa, 2, "/dev/null", O_WRONLY, 0);
  pid_t pid;
  int r = posix_spawn(&pid, self, &fa, 0, av, env);
  posix_spawn_file_actions_destroy(&fa);
  if (p[0] >= 0) {
    close(p[0]);
    if (r == 0) { ssize_t w = write(p[1], in, strlen(in)); (void) w; }
    close(p[1]);
  }
  free(env);
  if (r == 0) { int st; while (waitpid(pid, &st, 0) < 0 && errno == EINTR) {} }
}

/* THE INSTALL LEAVES EVERY COMMAND HOT (John 2026-12-07, said four times: "stop forcing users to compile what can already
 * be pre-compiled, other than the expression or file itself, before they try on the first time"; 2026-12-08: "The
 * upgrade should show the progress of the upgrade. When the upgrade is shown to be complete, _all_ fucking `vs ...` calls
 * should be going at full speed."). Once per unpacked pack (out/prepared older than out/pin.unpacked, fetch.sh's
 * stamp) and at the end of `vs upgrade`, in the foreground with a line per step, everything a later launch would
 * otherwise build behind the user's back: the -e evaluator (snap_kick under VS_E_SNAP_SYNC=1) and the REPL's entry and
 * start image (repl_snap_kick under VS_REPL_SNAP_SYNC=2, twice: the first writes them, the second starts from both, as a
 * user's first start will). Made from the pack's own modules and objects; nothing compiled. bin/vs's vs_prepare (Agent
 * C, disp-1207/c-first-run) until it moved here with the rest of the launcher's work. */
static void prepare(const char *outd) {
  char self[PATH_MAX + 16], stamp[PATH_MAX + 32];
  snprintf(self, sizeof self, "%s/vs", outd);
  snprintf(stamp, sizeof stamp, "%s/prepared", outd);
  fprintf(stderr, "vs: preparing this install (once per install or upgrade; nothing is compiled)\n");
  const char *es = getenv("VS_E_SNAP");
  if (!es || strcmp(es, "0") != 0) {
    time_t t0 = time(0);
    fprintf(stderr, "vs:   1/2 `vs -e` evaluator ... ");
    char *av[] = {self, "-e", "(+ 1 2)", 0};
    const char *set[] = {"VS_E_SNAP_SYNC=1", "VS_E_TIER=0", 0};
    prepare_step(self, av, 0, set);
    fprintf(stderr, "done (%ld s)\n", (long) (time(0) - t0));
  }
  time_t t1 = time(0);
  fprintf(stderr, "vs:   2/2 `vs` REPL start ... ");
  char *av[] = {self, 0};
  const char *set[] = {"VS_REPL_SNAP_SYNC=2", 0};
  prepare_step(self, av, ":exit\n", set);
  prepare_step(self, av, ":exit\n", set);
  fprintf(stderr, "done (%ld s)\n", (long) (time(0) - t1));
  put_file(stamp, "");
}

static void prepare_once(const char *outd) {   /* a pack unpacked since the last prepare (a fresh clone's first launch) */
  char unp[PATH_MAX + 32], stamp[PATH_MAX + 32];
  snprintf(unp, sizeof unp, "%s/pin.unpacked", outd);
  snprintf(stamp, sizeof stamp, "%s/prepared", outd);
  if (exists(unp) && newer(unp, stamp)) prepare(outd);
}

/* `vs upgrade [<command…>]` (John, 2026-12-04: the one explicit upgrade): this engine is retired and the stub fetches
 * the pinned pack in its place (no compile), then — on the new engine, VS_UPGRADE_FETCHED marking the second pass — the
 * records release moves up when the tree pins one (`vs hydrate`, the front's), and the command runs under VS_UPGRADE=1
 * (the front rebuilt from this tree's sources); with no command, --version proves the upgrade. The argv to go on with,
 * or no return. */
static char **upgrade(const char *root, const char *outd, int *argc, char **argv) {
  if (!getenv("VS_UPGRADE_FETCHED")) {
    setenv("VS_UPGRADE_FETCHED", "1", 1);
    retire_engine(outd);
    exit(relaunch(*argc, argv));
  }
  unsetenv("VS_UPGRADE_FETCHED");
  setenv("VS_UPGRADE", "1", 1);
  char rel[PATH_MAX + 32];
  snprintf(rel, sizeof rel, "%s/release/RELEASE.edn", root);
  if (exists(rel)) {
    char self[PATH_MAX + 16];
    snprintf(self, sizeof self, "%s/vs", outd);
    char *av[] = {self, "hydrate", 0};
    pid_t pid;
    int r = posix_spawn(&pid, self, 0, 0, av, environ), st = 1;
    if (r == 0) while (waitpid(pid, &st, 0) < 0 && errno == EINTR) {}
    if (r != 0 || !WIFEXITED(st) || WEXITSTATUS(st) != 0) {
      fprintf(stderr, "vs: the release was NOT upgraded (refused or not fetched; the installed release stays)\n");
      exit(1);
    }
  }
  /* the front rebuilt (VS_UPGRADE=1) before anything is prepared from it; then every command prepared; only then is the
   * upgrade complete (John 2026-12-08) */
  {
    char self[PATH_MAX + 16];
    snprintf(self, sizeof self, "%s/vs", outd);
    char *av[] = {self, "--version", 0};
    pid_t pid;
    int r = posix_spawn(&pid, self, 0, 0, av, environ), st = 1;
    if (r == 0) while (waitpid(pid, &st, 0) < 0 && errno == EINTR) {}
    if (r != 0 || !WIFEXITED(st) || WEXITSTATUS(st) != 0) exit(r != 0 ? 71 : WIFEXITED(st) ? WEXITSTATUS(st) : 1);
  }
  prepare(outd);
  fprintf(stderr, "vs: upgrade complete: every `vs` command is ready\n");
  if (*argc <= 2) exit(0);
  argv[1] = argv[0];
  *argc -= 1;
  return argv + 1;
}

int main(int argc, char **argv) {
#ifdef _WIN32
  vs_default_tmpdir();   /* TMPDIR set for this process, its children and its guests (win32/vs_platform.h) */
#endif
  const char *root = getenv("VSROOT"), *front = getenv("VS_FRONT"), *aotdir = getenv("VS_AOT_DIR");
  char cache[PATH_MAX], dir[PATH_MAX * 2 + 32], cur[PATH_MAX * 2 + 64], man[PATH_MAX * 2 + 64], lock[PATH_MAX * 2 + 64],
       entry[PATH_MAX + 32], seed[PATH_MAX + 32];
  if (!root || !*root) root = VS_ROOT;
  if (!aotdir || !*aotdir) aotdir = VS_AOT_DIR;
  /* none compiled in (a Bazel-built engine, bazel/rules_vs/engine: its outputs carry no checkout path, so they are
   * cached by content): this executable is <aot>/out/vs, the sources are <aot> and the tree <aot>/../../.. */
  static char self_aot[PATH_MAX], self_root[PATH_MAX];
  int located = self_locate(self_aot, self_root);
  if ((!*root || !*aotdir) && located) {
    if (!*aotdir) aotdir = self_aot;
    if (!*root) root = self_root;
  }
  if (!*root) die(64, "no tree (set VSROOT)", 0);
  {
    const char *l = getenv("VS_LAUNCHER");   /* a launch through bin/vs: the duties that left it apply (above) */
    if (l && *l) { snprintf(LAUNCHER, sizeof LAUNCHER, "%s", l); unsetenv("VS_LAUNCHER"); }
  }
  /* THE ENGINE IS CURRENT, or this says so loudly and stops (coordinator 2026-11-30 7:07 / 7:21 PM ET: never a silent
   * fallback). The engine in <aot>/out records what it was built from (<aot>/out/engine.sources, aot/build.c's last step,
   * engine-sources.h); a pull that changed one of those sources leaves an engine they no longer describe. A stat per
   * source while nothing moved. Through bin/vs, a stale engine is replaced by this tree's pinned pack (the stub fetches
   * it; no compile) and the command runs on that; a pinned engine itself stale for this tree stops here. */
  {
    char outd[PATH_MAX + 8], why[PATH_MAX + 256];
    /* THIS executable's engine (<its aot>/out, from its own path), not $VS_AOT_DIR's: that names another launcher to
     * exec (test/front-key.c points it at a stub), not the engine running here */
    if (!located) die(71, "this executable's own path (to check its engine's sources)", strerror(errno));
    snprintf(outd, sizeof outd, "%s/out", self_aot);
    if (*LAUNCHER && argc > 1 && strcmp(argv[1], "upgrade") == 0) argv = upgrade(root, outd, &argc, argv);
    if (engine_stale(self_aot, outd, why, sizeof why)) {
      fprintf(stderr, "vs: the native engine in %s is STALE: %s.\n", outd, why);
      if (!*LAUNCHER) {
        fprintf(stderr, "vs: %s/bin/vs replaces it with this tree's pinned prebuilt engine (no compile)\n", root);
        return 78;
      }
      if (getenv("VS_REFETCHED")) {
        fprintf(stderr, "vs: the pinned engine is also stale for this tree (the pin is older than these engine sources); "
                        "VS_ENGINE=wasmtime runs the interpreter\n");
        return 69;
      }
      fprintf(stderr, "vs: fetching this tree's pinned prebuilt engine (no compile)\n");
      setenv("VS_REFETCHED", "1", 1);
      retire_engine(outd);
      return relaunch(argc, argv);
    }
    unsetenv("VS_REFETCHED");
    if (*LAUNCHER) {
      launch_notices(root, outd);
      if (!getenv("VS_UPGRADE")) prepare_once(outd);
    }
  }
  snprintf(ROOT, sizeof ROOT, "%s", root);
  snprintf(AOT, sizeof AOT, "%s/out/vs-aot", aotdir);
  if (!getcwd(CWD, sizeof CWD)) die(71, "the working directory", strerror(errno));
#ifdef _WIN32
  { char g[PATH_MAX + 2];   /* the guest's VSROOT and PWD: /C:/… */
    guest_path(g, sizeof g, ROOT); snprintf(ENVROOT, sizeof ENVROOT, "VSROOT=%s", g);
    guest_path(g, sizeof g, CWD); snprintf(ENVPWD, sizeof ENVPWD, "PWD=%s", g); }
#else
  snprintf(ENVROOT, sizeof ENVROOT, "VSROOT=%s", ROOT);
  snprintf(ENVPWD, sizeof ENVPWD, "PWD=%s", CWD);
#endif
  /* THE COMMIT (FRESHNESS IS THE COMMIT, above): read once, no process; "" when the tree has none git wrote */
  char head[41] = "", stamp[PATH_MAX * 2 + 64], sv[96] = "";
  int clean = 0;
  if (!git_head(ROOT, head)) head[0] = 0;
  char real[PATH_MAX], mine[PATH_MAX], fronts[PATH_MAX + 16];
#ifndef _WIN32
  /* this commit's snap or the packed eval-any: both before any front work, so a fresh clone's first -e compiles
   * nothing (MEASURED 114 s before). A form neither answers (-- args, a raise, the caches off) is the front's. */
  {
    int erc;
    if ((erc = snap_run(argc, argv, head, self_aot)) >= 0) return erc;
    if ((erc = eval_any_run(argc, argv, self_aot)) >= 0) {
      if (*head) snap_kick(argc, argv, head, self_aot);
      return erc;
    }
  }
#endif
  if (!front || !*front) {
    cache_root(cache, sizeof cache);
    if (!realpath(ROOT, real)) die(64, "the tree", strerror(errno));
    snprintf(mine, sizeof mine, "%s", real);
    for (char *c = mine; *c; c++) if (*c == '/') *c = '%';
#ifdef _WIN32
    for (char *c = mine; *c; c++) if (*c == ':') *c = '!';   /* a drive's colon names an NTFS stream: C:/x is C!%x */
#endif
    snprintf(fronts, sizeof fronts, "%s/front", cache);
    snprintf(dir, sizeof dir, "%s/%s", fronts, mine);   /* THE FRONT IS THE TREE'S */
    snprintf(cur, sizeof cur, "%s/front.wasm", dir);
    snprintf(man, sizeof man, "%s/front.sources", dir);
    snprintf(lock, sizeof lock, "%s/lock", dir);
#ifdef _WIN32
    { char g[PATH_MAX + 2]; guest_path(g, sizeof g, ROOT); snprintf(entry, sizeof entry, "%s/src/vs/main/front.vs", g); }
#else
    snprintf(entry, sizeof entry, "%s/src/vs/main/front.vs", ROOT);
#endif
    snprintf(seed, sizeof seed, "%s/src/vs/main/front.wasm", ROOT);
    /* THE TREE'S COMMIT STAMP: <front dir>/commit is `<sha>` when the front was current at that commit on a clean tree,
     * `<sha> dirty` when the tree had an uncommitted change then. HEAD equal to a clean stamp: the front is current by
     * construction and its sources are not hashed (the 28-file hash every launch paid); nothing is
     * hashed before the front runs. HEAD moved (or a dirty stamp): the front's own refresh below —
     * the cached, old front builds the new one — then the stamp is written for this commit. */
    snprintf(stamp, sizeof stamp, "%s/commit", dir);
    int stamped = *head && read_line(stamp, sv, sizeof sv) && !strncmp(sv, head, 40);   /* this commit's, clean or not */
    if (stamped && !strcmp(sv, head) && exists(cur)) clean = 1;
    mkdirs(dir);
    /* UPGRADES ARE EXPLICIT (John, 2026-12-04: "It should not go into full compile mode unless I ask for a
     * full compile… make upgrades explicit"): a cached front whose sources no longer match a CLEAN tree is
     * the installed front — a pull never rebuilds it, and the committed seed is not adopted over it. The
     * launch runs the standing front and says an upgrade is available; VS_UPGRADE=1 (bin/vs upgrade) takes
     * the rebuild path below. A dirty tree keeps the old behavior: the edit is the developer's own, and the
     * front rebuilds for it. No commit stamp is written on a fallback launch, so the state stays honest. */
    int front_fallback = 0;
    if (!clean && exists(cur) && !manifest_current(man) && !upgrade_requested() && tree_clean_now()) {
      fprintf(stderr, "vs: this tree's front sources are newer than the installed front; running the installed front (no compile). `bin/vs upgrade` rebuilds it.\n");
      front_fallback = 1;
    }
    if (!clean && !front_fallback && !(exists(cur) && manifest_current(man))) {
      /* one rebuild at a time: a launch that finds the lock waits for it, then reads the manifest again. The lock names
       * its holder (<lock>/pid); a lock whose holder is gone — a rebuild killed, a box restarted — is taken over, not
       * waited on. MEASURED before (2026-11-26 8:25 AM ET): a rebuild killed at 6:28 AM left <cache>/front/lock, and
       * a later `vs -e` waited on it silently for its whole 1,200 s bound, the rebuild never started */
      char lpid[4200];
      snprintf(lpid, sizeof lpid, "%s/pid", lock);
      int said = 0;
      for (;;) {
        if (mkdir(lock, 0755) == 0) {
          FILE *pf = fopen(lpid, "w");
          if (pf) { fprintf(pf, "%ld\n", (long) getpid()); fclose(pf); }
          break;
        }
        if (errno != EEXIST) die(71, lock, strerror(errno));
        long holder = 0;
        FILE *pf = fopen(lpid, "r");
        if (pf) { if (fscanf(pf, "%ld", &holder) != 1) holder = 0; fclose(pf); }
        struct stat lst;
        int gone = holder > 0 ? (kill((pid_t) holder, 0) != 0 && errno == ESRCH)
                              : (stat(lock, &lst) == 0 && time(0) - lst.st_mtime > 30);   /* no holder named for 30 s */
        if (gone) {
          fprintf(stderr, "vs: a front rebuild's lock was left by a process that is gone (%ld): taking it over\n", holder);
          unlink(lpid);
          rmdir(lock);
          continue;
        }
        if (!said) { fprintf(stderr, "vs: waiting for the front rebuild in process %ld\n", holder); said = 1; }
        struct timespec ts = {0, 100 * 1000 * 1000};
        nanosleep(&ts, 0);
      }
      /* A STALE CACHED FRONT IS REPLACED BY A CURRENT SEED, as an absent one is. A `git pull` that changes a front
       * source and brings the seed minted for it (its manifest holds for every source, hashed in adopt) must not
       * have the cached old front rebuild the new one: that is minutes of compile (MEASURED 2026-12-01: 4.5 min on
       * 4 cores, 5.9 min on the macos-15 runner), and its bytes are that machine's own (a sourceMappingURL section;
       * object keys 08f5dca9, d9788d8e, 1854c671 on three machines), so no pinned pack holds its object and the
       * front's 1,336 C files go through clang.wasm (John's Mac, 2026-12-01: 2359 s). Before, the seed was tried
       * only when the cache had no front, so a fresh clone was fast and a pulled checkout was not. The cached front
       * still builds the new one when the seed is not current (a developer's own edit). */
      int stale = !(exists(cur) && manifest_current(man));
      if (!exists(cur) && sibling_adopt(fronts, mine, dir)) {}
      else if (stale && seed_adopt(dir, seed))
        fprintf(stderr, "vs: the front is the committed seed %s (its sources unchanged)\n", seed);
      if (!(exists(cur) && manifest_current(man))) {
        const char *builder = exists(cur) ? cur : seed;
        if (!exists(builder)) { unlink(lpid); rmdir(lock); die(74, "no front to build the front with (the seed)", seed); }
        fprintf(stderr, "vs: the front's sources changed; rebuilding it with %s\n", builder);
        int ok = rebuild(dir, builder, entry);
        if (!ok && builder == cur && exists(seed)) {
          fprintf(stderr, "vs: rebuilding the front with the seed %s\n", seed);
          ok = rebuild(dir, seed, entry);
        }
        if (!ok) { unlink(lpid); rmdir(lock); die(75, "the front was not rebuilt", 0); }
      }
      unlink(lpid);
      rmdir(lock);
    }
    if (stamped) clean = !strcmp(sv, head);   /* this commit's stamp stands (a front rebuilt under it is current again) */
    else if (*head && !front_fallback) {   /* the stamp for this commit, once: the front is current now */
      clean = tree_clean();
      char t[96];
      snprintf(t, sizeof t, "%s%s\n", head, clean ? "" : " dirty");
      put_file(stamp, t);
    }
    front = cur;
  }
  if (!exists(front)) die(74, "no front", front);
#ifndef _WIN32
  repl_fast(front, argc, head, self_aot);   /* THE REPL ENTRY: `vs` alone, its entry standing, is the REPL's host from here */
#endif
  char **av = calloc((size_t) argc + 14, sizeof *av);
  if (!av) return 71;
  int n = front_argv(av, front);
#ifdef _WIN32
  /* THE WASI PATH BOUNDARY (win32/vs_platform.h) for the command line: an argument that is one drive path (C:/x,
   * C:\x) is handed to the front as the guest names it (/C:/x), as an environment value is (vs_guest_env). MEASURED
   * before (Actions run 46807758993, windows-latest): `vs compile D:/a/…/hello.vs` answered "no such program file:
   * D:/a/…/hello.vs" and `vs src` read /D:/a/valuescript/valuescript/D:/a/…/hello.vs — the front took the drive path
   * as relative. The form after -e is never a path. */
  for (int i = 1; i < argc; i++) {
    char *a = argv[i];
    int form = i >= 2 && (!strcmp(argv[i - 1], "-e") || !strcmp(argv[i - 1], "--eval"));
    if (!form && ((a[0] | 32) >= 'a' && (a[0] | 32) <= 'z') && a[1] == ':' && (a[2] == '/' || a[2] == '\\')) {
      size_t gl = strlen(a) + 2;
      char *g = malloc(gl);
      if (g) { guest_path(g, gl, a); a = g; }
    }
    av[n++] = a;
  }
#else
  for (int i = 1; i < argc; i++) av[n++] = argv[i];
#endif
  av[n] = 0;
#ifndef _WIN32
  {
    /* the front's own -e on a clean tree: run as a child, then this commit's snapshot built in the background for the
     * next form (after the front's own work: a first launch builds the front's object first) */
    int edd;
    long ew;
    if (*head && clean && eval_line(argc, argv, &edd, &ew) == 0) {
      pid_t pid;
      int r = posix_spawn(&pid, AOT, 0, 0, av, environ);
      if (r != 0) die(74, AOT, strerror(r));
      int st;
      while (waitpid(pid, &st, 0) < 0 && errno == EINTR) {}
      int rc = WIFEXITED(st) ? WEXITSTATUS(st) : 128 + WTERMSIG(st);
      snap_kick(argc, argv, head, self_aot);
      return rc;
    }
  }
#endif
  execv(AOT, av);
  die(74, AOT, strerror(errno));
  return 74;
}
