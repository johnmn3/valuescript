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
 * PM ET 2026-11-30, freshness is the commit): a launch whose HEAD equals the stamp of a clean tree hashes nothing, and
 * runs THE -e ENTRY certified for that commit before any front work; a moved HEAD runs the refresh above, once.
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
#include <stdarg.h>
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
#include <sys/statvfs.h>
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

/* THE PACK'S OWN FRONT (2026-12-09, John: "The whole point of this was to stop these \"whole repack\"s."): a front
 * change ships in a release delta — the new seed in git, its native object in the delta's :native jar, which hydrate
 * lays into <aot>/prebuilt where vs-aot finds it by the module's bytes — so the front that runs `vs hydrate` must be
 * one whose object is already here: the installed front, never the new seed. A fresh clone has none, so the engine
 * pack carries its own (<aot>/prebuilt/front/: the seed, names and relative manifest of the commit it was packed from;
 * build-and-pack.sh) and a clean tree with no front installs it as the front. Its manifest holds when the tree's front
 * sources are the pack's (the seed's case, as before); after a front delta it does not, and the launch runs it as the
 * installed front (UPGRADES ARE EXPLICIT below) until `vs upgrade` hydrates and then adopts the seed. 1 when installed. */
static int pack_front_install(const char *dir, const char *aot) {
  static const char *f[] = {"front.wasm", "front.names", "front.sources"};   /* the manifest last */
  char src[PATH_MAX + 64], dst[PATH_MAX + 64];
  snprintf(src, sizeof src, "%s/prebuilt/front/front.sources", aot);
  if (!exists(src)) return 0;
  snprintf(src, sizeof src, "%s/prebuilt/front/front.wasm", aot);
  if (!exists(src)) return 0;
  mkdirs(dir);
  for (int i = 0; i < 3; i++) {
    snprintf(src, sizeof src, "%s/prebuilt/front/%s", aot, f[i]);
    snprintf(dst, sizeof dst, "%s/%s", dir, f[i]);
    if (exists(src) && !copy_file(src, dst)) return 0;
  }
  return 1;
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
 * its two properties (equal sources: the sibling's front adopted, no rebuild; differing: never another tree's), and a
 * warm `vs -e` (THE -e ENTRY, keyed by tree, cwd and form) never reads the front, so a shared directory buys it no hit. */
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
/* WHAT COMPILED CODE READS, as paths of the tree: the library sources, the vendored libraries, the closure's list, the
 * -e wrapper and the tree's own deps.edn (the project file, when the line runs in the tree). The clean check below asks about these and nothing else (John 2026-12-23: "ignore unrelated edits").
 * MEASURED before: with docs/build.md edited, a line with a new definition was never compiled and ran interpreted at
 * every run, and nothing said why. The list is from a trace, not a guess: `strace -f -e openat` of a definitions
 * compile (2026-12-23) opened 50 of the tree's files outside the engine's out/ and prebuilt/, all under these five but
 * the C emitter's (vsmod.h, and then the translator's sources), which the object's key holds. The front's own sources (src/vs/main/front.sources) are under src/vs too.
 * SNAP_READS adds what the two start images are built from. test/vs/interpreted_reason_test.vs holds the lists. */
static const char *const COMPILE_READS[] = {"src/vs", "vendor", "toolchain/eve-closure.txt", "scripts/eval-render.vs",
                                            "deps.edn", 0};
static const char *const SNAP_READS[] = {"src/vs", "vendor", "toolchain/eve-closure.txt", "scripts/eval-render.vs",
                                         "deps.edn", "src/repl", "toolchain/eval-any.vs", "toolchain/eval-snap.vs", 0};
/* ONLY A CLEAN TREE CACHES (the rule bin/vs's fallback keeps): no file of `reads` differs from HEAD. A process (git), so it
 * runs once per commit — when the stamp below is written — and on a miss or an adoption (tree_clean_now), never on a hit. MEASURED (2026-11-30 10:00 PM ET, a depth-1
 * clone, 119,118 files, load ~25): `git status` 126-170 ms a call, so no launch pays it. */
static int tree_clean(const char *const *reads) {
  char *av[20] = {"git", "-C", ROOT, "diff", "--quiet", "HEAD", "--"};
  for (int i = 0; reads[i] && i < 12; i++) av[7 + i] = (char *) reads[i];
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
static int tree_clean_now(void) { if (CLEAN_NOW < 0) CLEAN_NOW = tree_clean(COMPILE_READS); return CLEAN_NOW; }
/* an entry kept on a dirty tree, marked `<sha> dirty` for this commit: served while its files stat as kept, never
 * certified, never adopted, and the tree not asked again */
static int put_file(const char *path, const char *text);
static void entry_mark_dirty(const char *dir, const char *head) {
  char f[PATH_MAX + 160], t[64];
  snprintf(f, sizeof f, "%s/commit", dir);
  snprintf(t, sizeof t, "%s dirty\n", head);
  put_file(f, t);
  snprintf(f, sizeof f, "%s/sources", dir);
  unlink(f);   /* an earlier certificate's sources name other bytes than this entry's: never adopted from */
}
/* write `text` to `path` through `path`.<pid> and a rename; 1 on success */
static int put_file(const char *path, const char *text) {
  char tmp[PATH_MAX + 32];
  snprintf(tmp, sizeof tmp, "%s.%ld", path, (long) getpid());
#ifdef _WIN32   /* binary: a text-mode "\n" is written "\r\n", and `stats` is compared byte for byte (stats_hold, and
                 * the front's run-e-hit) — run 46605406111: every warm -e failed its stats, re-certified (git diff,
                 * ~1.1 s) and wrote "\r\n" again: 1157-1718 ms a launch */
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


/* THE -e ENTRY (John 1:58 PM ET, 2026-11-30: "We're doing something wrong there. That should be ms. We're not caching our
 * compilation correctly"): `vs -e '<form>' [-q] [-- args…]` whose entry stands is run here, before the front boots —
 * the front (vs.main.run, eval-form-run) keeps the entry after a compile, in <cache home>/vs/run-e/<key>, the key the
 * SHA-256 of `vs-e-v1\n<tree>\n<cwd>\n<form>`; it stands while its `env` (NAME=VALUE a line: every switch the compile
 * reads) is this process's, every file of its `paths` has the stat signature (dev:ino:size:mtime-ns) of its `stats`,
 * and its threads module is there. A hit runs the module on its `embedder` (`mesh <module> --workers N [-- args…]`, the
 * working directory preopened, VS_MESH_PREOPEN) with stdout read and printed as the front's run_eval_file_bb prints it
 * (trailing newlines dropped, a final `nil` line dropped); anything else — a miss, a one-core run (VS_MAX_THREADS=1), VS_WORKERS (refused by the front), a cache turned off, an
 * option this does not know — is the front's, unchanged. Returns the run's exit code, or -1 (not run here).
 * MEASURED before (2026-11-30 2:08 PM ET, 6aff6fd6b5, load 50-61 on 8 cores): a warm `vs -e '(+ 1 2 3)'` took 615-743 ms —
 * the front's boot (~150 ms), its compose and compile key, the compile cache's copy and a run-mesh entry no run read. */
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
/* THE WARM -e IN-PROCESS (win32/vs_inproc_mesh.c): the mesh's stdout (fd 1) read through a pipe by a thread while it
 * runs; its every exit is vs_inproc_exit, which prints that output as the spawned path below prints it */
#include <ctype.h>
#include <io.h>
#include <pthread.h>
int vs_inproc_mesh(int argc, char **argv);
static int ip_rfd = -1, ip_out = -1;
/* VS_MESH_TIME=1 (a VS_MESH_ name: VS_* others key the mesh snapshot): the warm launch's phases on stderr, from the process's creation (GetProcessTimes), so the loader's share
 * shows: "vs: time created→main a, engine b, front c, entry d ms" (Actions run 46599323690: warm 93-186 ms, the
 * mesh's own phases 49.5 ms of it, the empty spawn 12) */
static double win_ms_since_created(void) {
  FILETIME c, e, k, u, now;
  if (!GetProcessTimes(GetCurrentProcess(), &c, &e, &k, &u)) return -1;
  GetSystemTimePreciseAsFileTime(&now);
  ULARGE_INTEGER a = {.LowPart = c.dwLowDateTime, .HighPart = c.dwHighDateTime}, b = {.LowPart = now.dwLowDateTime, .HighPart = now.dwHighDateTime};
  return (double) (b.QuadPart - a.QuadPart) / 1e4;
}
static double win_t[4];
static void win_mark(int i) { if (getenv("VS_MESH_TIME")) win_t[i] = win_ms_since_created(); }
static void win_report(void) {
  if (getenv("VS_MESH_TIME"))
    fprintf(stderr, "vs: time created->main %.1f, engine checked %.1f, front checked %.1f, entry held %.1f ms\n", win_t[0], win_t[1], win_t[2], win_t[3]);
}
static char *ip_buf;
static size_t ip_len, ip_cap;
static pthread_t ip_reader;
static void *ip_read(void *arg) {
  (void) arg;
  for (;;) {
    if (ip_len == ip_cap) {
      size_t nc = ip_cap ? ip_cap * 2 : 65536;
      char *nb = realloc(ip_buf, nc);
      if (!nb) break;
      ip_buf = nb;
      ip_cap = nc;
    }
    int k = _read(ip_rfd, ip_buf + ip_len, (unsigned) (ip_cap - ip_len));
    if (k <= 0) break;
    ip_len += (size_t) k;
  }
  return 0;
}
__attribute__((noreturn)) void vs_inproc_exit(int rc) {
  static volatile long once;
  if (__atomic_exchange_n(&once, 1, __ATOMIC_SEQ_CST)) for (;;) Sleep(1000);   /* the first exit prints; others wait */
  fflush(stdout);
  _dup2(ip_out, 1);   /* the pipe's last write end closed: the reader sees its end */
  pthread_join(ip_reader, 0);
  size_t len = ip_len;
  char *out = ip_buf ? ip_buf : "";
  while (len && out[len - 1] == '\n') len--;
  if (rc == 0) {
    if (!(len == 0 || (len == 3 && !memcmp(out, "nil", 3)))) {
      if (len >= 4 && !memcmp(out + len - 4, "\nnil", 4)) len -= 4;
      fwrite(out, 1, len, stdout);
      fputc('\n', stdout);
    }
  } else if (len) {
    fwrite(out, 1, len, stdout);
    fputc('\n', stdout);
  }
  fflush(stdout);
  if (getenv("VS_MESH_TIME")) fprintf(stderr, "vs: time output printed %.1f ms (then ExitProcess)\n", win_ms_since_created());
  fflush(stderr);
  ExitProcess((UINT) rc);
}
static int inproc_ok(const char *emb) {   /* the entry's embedder is this engine's own (AOT is <aot>/out/vs-aot) */
  char mine[PATH_MAX + 32];
  size_t l = strlen(AOT);
  if (l < 6 || l + 20 >= sizeof mine) return 0;
  snprintf(mine, sizeof mine, "%.*svs-embed-native.exe", (int) (l - 6), AOT);
  /* the entry names the embedder with or without ".exe" (the front writes it without: Actions run 46622188866's
   * <entry>/prime, ".../out/vs-embed-native"); either is this engine's own — the run was spawned when it had none */
  for (const char *a = emb, *b = mine;; a++, b++) {
    char x = *a == '\\' ? '/' : (char) tolower((unsigned char) *a), y = *b == '\\' ? '/' : (char) tolower((unsigned char) *b);
    if (!x && !strcmp(b, ".exe")) return 1;
    if (x != y) return 0;
    if (!x) return 1;
  }
}
static int inproc_run(int n, char **av) {
  int pfd[2];
  fflush(stdout);
  if (_pipe(pfd, 65536, _O_BINARY | _O_NOINHERIT)) return -1;
  ip_rfd = pfd[0];
  if ((ip_out = _dup(1)) < 0) { _close(pfd[0]); _close(pfd[1]); return -1; }
  if (pthread_create(&ip_reader, 0, ip_read, 0)) { _close(pfd[0]); _close(pfd[1]); _close(ip_out); return -1; }
  if (_dup2(pfd[1], 1)) { _close(pfd[1]); _close(pfd[0]); pthread_join(ip_reader, 0); _close(ip_out); return -1; }
  _close(pfd[1]);
  vs_inproc_exit(vs_inproc_mesh(n - 1, av + 1));   /* av[0] the embedder, av[1] "mesh" */
}
#endif

/* THE -e ENTRY's slot for this command line: <cache home>/vs/run-e/<sha256 of vs-e-v1\n<tree>\n<cwd>\n<form>> in `dir`,
 * the `--` position in *dd and the run's thread count in *workers; -1 when the line is not one this runs */
static int eval_slot(int argc, char **argv, char *dir, size_t dn, int *dd, long *workers) {
  const char *x;
  if (argc < 3 || (strcmp(argv[1], "-e") && strcmp(argv[1], "--eval"))) return -1;
  if (((x = getenv("VS_RUN_CACHE")) && !strcmp(x, "0")) || ((x = getenv("VS_COMPILE_CACHE")) && !strcmp(x, "0")) ||
      ((x = getenv("VS_MESH_RUN_CACHE")) && !strcmp(x, "0")))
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
  char home[PATH_MAX], hex[65];
  const char *xdg = getenv("XDG_CACHE_HOME"), *h = getenv("HOME");
  if (xdg && *xdg) snprintf(home, sizeof home, "%s", xdg);
  else snprintf(home, sizeof home, "%s/.cache", h ? h : "");
  sha256 s;
  sha_init(&s);
  sha_update(&s, "vs-e-v1\n", 8);
#ifdef _WIN32   /* keyed as the front keys it: by the guest's VSROOT and PWD (/C:/…) */
  { char g[PATH_MAX + 2];
    guest_path(g, sizeof g, ROOT); sha_update(&s, g, strlen(g)); sha_update(&s, "\n", 1);
    guest_path(g, sizeof g, CWD); sha_update(&s, g, strlen(g)); }
#else
  sha_update(&s, ROOT, strlen(ROOT));
  sha_update(&s, "\n", 1);
  sha_update(&s, CWD, strlen(CWD));
#endif
  sha_update(&s, "\n", 1);
  sha_update(&s, argv[2], strlen(argv[2]));
  sha_hex(&s, hex);
  snprintf(dir, dn, "%s/vs/run-e/%s", home, hex);
  return 0;
}
/* COMPILED CODE IS KEYED BY DEFINITION, NEVER BY EXPRESSION (John 2026-12-01: serving a repeat by its text is cheating,
 * docs/release/vs-e-cache/fast-e/RECEIPT.md; 2026-12-08: "Creating two fns of the same name, since they're stable,
 * shouldn't that hit the cache, by fn name/hash?" — "Stop compiling by expression"; CLAUDE.md). MEASURED before
 * (John's Mac, main 79d285b4195): `(do (defn- fib …) (println (fib 25)))` tiered up, then `… (fib 26)` compiled fib
 * again (3.4-3.6 s first run, 1 C file), because THE -e ENTRY was keyed by the whole form's text. Now `-e` splits its
 * text as Clojure reads it: the leading definitions (def, defn, defn-) and the rest. The program that is compiled and
 * kept is the definitions alone, with THE REPL's evaluator installed and the rest read at run time
 * (`(load-string <VS_E_REST>)`, vs.repl.session's runtime compiler: a name resolves to the program's own compiled var),
 * so its key is the definitions' text: any rest runs on the compiled definitions, compiling nothing. A form with no
 * definition is never compiled here: the evaluator answers it (the core it calls is compiled in the pack). */
static size_t e_form_end(const char *s, size_t i, size_t n) {   /* one form from s[i]: the index after it */
  int depth = 0;
  if (s[i] != '(' && s[i] != '[' && s[i] != '{' && !(s[i] == '#' && i + 1 < n && (s[i + 1] == '(' || s[i + 1] == '{'))) {
    if (s[i] == '"') goto str;
    if (s[i] == '#' && i + 1 < n && s[i + 1] == '"') { i++; goto str; }   /* a pattern: `#"re"` is one form, not `#` and a string */
    while (i < n && !strchr(" \t\r\n,()[]{}\";", s[i])) { if (s[i] == '\\') i++; i++; }
    return i;
  }
  while (i < n) {
    char c = s[i];
    if (c == ';') { while (i < n && s[i] != '\n') i++; continue; }
    if (c == '\\') { i += 2; continue; }   /* a character literal: \( \" \; never open, close or start anything */
    if (c == '"') {
    str:
      for (i++; i < n && s[i] != '"'; i++) if (s[i] == '\\') i++;
      if (i >= n) return 0;
      i++;
      if (depth == 0) return i;
      continue;
    }
    if (c == '(' || c == '[' || c == '{') depth++;
    else if (c == ')' || c == ']' || c == '}') { if (--depth == 0) return i + 1; if (depth < 0) return 0; }
    i++;
  }
  return 0;   /* unbalanced */
}
static int e_forms(const char *s, size_t n, size_t *st, size_t *en, int max) {   /* top-level forms of s[0,n): count, -1 if unreadable */
  int k = 0;
  size_t i = 0;
  for (;;) {
    while (i < n && (strchr(" \t\r\n,", s[i]) || s[i] == ';')) {
      if (s[i] == ';') { while (i < n && s[i] != '\n') i++; } else i++;
    }
    if (i >= n) return k;
    if (k == max) return -1;
    size_t e = e_form_end(s, i, n);
    if (!e) return -1;
    st[k] = i; en[k] = e; k++;
    i = e;
  }
}
static int e_head_is(const char *f, size_t len, const char *word) {   /* `(word …` */
  size_t i = 1, w = strlen(word);
  if (len < 2 || f[0] != '(') return 0;
  while (i < len && strchr(" \t\r\n,", f[i])) i++;
  return i + w < len && !strncmp(f + i, word, w) && strchr(" \t\r\n,)", f[i + w]);
}
/* does the form f[0,n) hold code of its own: a function, or a body that is run again or later */
static int e_code(const char *f, size_t n) {
  static const char *const w[] = {"fn", "fn*", "letfn", "loop", "for", "doseq", "dotimes", "while", "reify", "proxy", "delay", "lazy-seq", "lazy-cat", "future", 0};
  for (size_t i = 0; i < n; i++) {
    if (f[i] == ';') { while (i < n && f[i] != '\n') i++; }
    else if (f[i] == '\\') i++;
    else if (f[i] == '"') { for (i++; i < n && f[i] != '"'; i++) if (f[i] == '\\') i++; }
    else if (f[i] == '(') {
      if (i && f[i - 1] == '#') return 1;
      for (int k = 0; w[k]; k++) if (e_head_is(f + i, n - i, w[k])) return 1;
    }
  }
  return 0;
}
/* the line's definitions program in *prog and its rest in *rest (the caller frees both), and each definition's own text in
 * defs[0..*nd), as many as `max`: 1 when the text is leading definitions then at least one other form; 0 otherwise (nothing
 * here is keyed by it) */
static int e_split(const char *text, char **prog, char **rest, char **defs, int max, int *nd) {
  enum { MAXF = 256 };
  size_t st[MAXF], en[MAXF], n = strlen(text), base = 0;
  int k = e_forms(text, n, st, en, MAXF);
  if (k == 1 && e_head_is(text + st[0], en[0] - st[0], "do")) {   /* (do …): its children are the top level */
    size_t i = st[0] + 1;
    while (i < en[0] && strchr(" \t\r\n,", text[i])) i++;
    base = i + 2;
    k = e_forms(text + base, en[0] - 1 - base, st, en, MAXF);
  }
  if (k < 2) return 0;
  const char *t = text + base;
  int d = 0;
  while (d < k && (e_head_is(t + st[d], en[d] - st[d], "defn") || e_head_is(t + st[d], en[d] - st[d], "defn-") ||
                   e_head_is(t + st[d], en[d] - st[d], "def")))
    d++;
  if (d == 0 || d == k) return 0;
  /* values alone, `(def y 1) (inc y)`: nothing of them would run faster compiled, so the line is the ready evaluator's, as one
   * without a definition is. MEASURED before (2026-12-26): 0.8 s for the compile of a constant */
  int code = 0;
  for (int j = 0; j < d; j++) code |= !e_head_is(t + st[j], en[j] - st[j], "def") || e_code(t + st[j], en[j] - st[j]);
  if (!code) return 0;
  for (int j = d; j < k; j++)   /* a definition after the rest: its order with the rest's effects is the line's own */
    if (e_head_is(t + st[j], en[j] - st[j], "defn") || e_head_is(t + st[j], en[j] - st[j], "defn-") ||
        e_head_is(t + st[j], en[j] - st[j], "def") || e_head_is(t + st[j], en[j] - st[j], "ns"))
      return 0;
  static const char head[] = "(ns user (:require [vs.repl.session]))\n";
  static const char tail[] = "(vs.repl.session/install! [])\n(load-string (or (System/getenv \"VS_E_REST\") \"nil\"))\n";
  size_t pl = sizeof head + sizeof tail, rl = 1;
  for (int j = 0; j < d; j++) pl += en[j] - st[j] + 1;
  for (int j = d; j < k; j++) rl += en[j] - st[j] + 1;
  char *p = malloc(pl), *r = malloc(rl);
  if (!p || !r) { free(p); free(r); return 0; }
  size_t o = 0;
  memcpy(p, head, sizeof head - 1); o = sizeof head - 1;
  for (int j = 0; j < d; j++) { memcpy(p + o, t + st[j], en[j] - st[j]); o += en[j] - st[j]; p[o++] = '\n'; }
  memcpy(p + o, tail, sizeof tail);
  o = 0;
  for (int j = d; j < k; j++) { memcpy(r + o, t + st[j], en[j] - st[j]); o += en[j] - st[j]; r[o++] = '\n'; }
  r[o] = 0;
  *prog = p;
  *rest = r;
  for (*nd = 0; *nd < d && *nd < max; ++*nd) defs[*nd] = strndup(t + st[*nd], en[*nd] - st[*nd]);
  if (d > max) *nd = 0;
  return 1;
}

/* the entry in `dir` is whole: its env is this process's, its threads module and map are there, its embedder runs;
 * the embedder's path in *emb (the caller frees it) */
static int entry_whole(const char *dir, const char *front, char **emb) {
  char f[PATH_MAX + 224], *envt;
  /* the front's environment, as front_argv gives it, before the entry's switches are read */
  setenv("VSROOT", ROOT, 1);
  setenv("PWD", CWD, 1);
  setenv("VS_FRONT", front, 1);
  snprintf(f, sizeof f, "%s/env", dir);
  if (!(envt = slurp(f, 0))) return 0;
  int ok = env_holds(envt);
  free(envt);
  snprintf(f, sizeof f, "%s/embedder", dir);
  *emb = ok ? slurp(f, 0) : 0;
#ifdef _WIN32   /* the release's rule (R4 windows): the front wrote the guest's /C:/…; the host runs C:/… */
  if (*emb) host_path(*emb);
  ok = ok && *emb && **emb && (*emb)[1] == ':' && access(*emb, X_OK) == 0;
#else
  ok = ok && *emb && **emb == '/' && access(*emb, X_OK) == 0;
#endif
  snprintf(f, sizeof f, "%s/prog.threads.wasm", dir);
  ok = ok && exists(f);
  snprintf(f, sizeof f, "%s/prog.threads.wasm.tcb.json", dir);
  ok = ok && exists(f);
  if (!ok) { free(*emb); *emb = 0; }
  return ok;
}
/* the entry's sources by content: `sources` (`<sha256> <absolute path>` a line, every file of its `paths`) holds when
 * each file's bytes are the ones recorded — vs.c's front.sources law (manifest_current), for the -e entry */
static int entry_sources_hold(const char *dir) {
  char f[PATH_MAX + 32], line[PATH_MAX + 80], hex[65];
  snprintf(f, sizeof f, "%s/sources", dir);
  FILE *in = fopen(f, "r");
  if (!in) return 0;
  int n = 0, ok = 1;
  while (ok && fgets(line, sizeof line, in)) {
    line[strcspn(line, "\n")] = 0;
    if (strlen(line) < 67 || line[64] != ' ' || line[65] != '/') { ok = 0; break; }
#ifdef _WIN32   /* recorded as the front's paths name them, the guest's /C:/…; read as the host's C:/… */
    host_path(line + 65);
#endif
    if (!sha_file(line + 65, hex) || strncmp(hex, line, 64)) ok = 0;
    n++;
  }
  fclose(in);
  return ok && n > 0;
}
/* THE ENTRY CERTIFIED FOR A COMMIT: `sources` (every file of `paths`, hashed), `stats` rewritten to the files' signatures
 * now (so the front's own run-e-hit agrees), and `commit` last. Only for a clean tree. 1 on success. */
static int entry_certify(const char *dir, const char *head) {
  char f[PATH_MAX + 32], sig[128], hex[65], *paths;
  snprintf(f, sizeof f, "%s/paths", dir);
  if (!(paths = slurp(f, 0))) return 0;
  size_t cap = strlen(paths) * 2 + 4096, sl = 0, tl = 0;
  char *src = malloc(cap + 64 * 1024), *sts = malloc(cap);
  int ok = src && sts, n = 0;
  for (char *p = paths, *e; ok && *p; p = e + 1) {
    if (!(e = strchr(p, '\n'))) { ok = 0; break; }
    *e = 0;
#ifdef _WIN32   /* `paths` names the guest's /C:/…: hashed and signed as the host's C:/…, recorded as written */
    char hp[PATH_MAX + 2];
    snprintf(hp, sizeof hp, "%s", p);
    host_path(hp);
    if (*p != '/' || !sha_file(hp, hex)) { if (getenv("VS_MESH_TIME")) fprintf(stderr, "vs: -e: certify: cannot hash %s\n", hp); ok = 0; break; }
    run_stat_sig(hp, sig, sizeof sig);
#else
    if (*p != '/' || !sha_file(p, hex)) { ok = 0; break; }
    run_stat_sig(p, sig, sizeof sig);
#endif
    sl += (size_t) snprintf(src + sl, cap + 64 * 1024 - sl, "%s %s\n", hex, p);
    tl += (size_t) snprintf(sts + tl, cap - tl, "%s\n", sig);
    n++;
  }
  if (ok && n > 0) {
    snprintf(f, sizeof f, "%s/sources", dir);
    ok = put_file(f, src);
    snprintf(f, sizeof f, "%s/stats", dir);
    ok = ok && put_file(f, sts);
    char c[48];
    snprintf(c, sizeof c, "%s\n", head);
    snprintf(f, sizeof f, "%s/commit", dir);
    ok = ok && put_file(f, c);
  } else ok = 0;
  free(paths);
  free(src);
  free(sts);
  return ok;
}
/* the entry's threads module run on its embedder, its stdout printed as run_eval_file_bb prints it; the exit code */
static int eval_exec(const char *dir, char *emb, long workers, int dd, int argc, char **argv) {
  char tw[PATH_MAX + 192], wn[32];
  snprintf(tw, sizeof tw, "%s/prog.threads.wasm", dir);
  snprintf(wn, sizeof wn, "%ld", workers);
  char **av = calloc((size_t) argc + 8, sizeof *av);
  int n = 0, i;
  av[n++] = emb;
  av[n++] = "mesh";
  av[n++] = tw;
  av[n++] = "--workers";
  av[n++] = wn;
  if (dd < argc && dd + 1 < argc) { av[n++] = "--"; for (i = dd + 1; i < argc; i++) av[n++] = argv[i]; }
  av[n] = 0;
  setenv("VS_MESH_PREOPEN", CWD, 1);
#ifdef _WIN32
  win_mark(3);
  win_report();
  if (getenv("VS_MESH_TIME")) fprintf(stderr, "vs: -e: the mesh %s (%s)\n", inproc_ok(emb) && !getenv("VS_INPROC_MESH_OFF") ? "in this process" : "spawned", emb);
  if (inproc_ok(emb) && !getenv("VS_INPROC_MESH_OFF")) inproc_run(n, av);   /* runs and exits; -1: spawn below */
#endif
  int pfd[2];
  if (pipe(pfd)) return -1;
  posix_spawn_file_actions_t fa;
  posix_spawn_file_actions_init(&fa);
  posix_spawn_file_actions_adddup2(&fa, pfd[1], 1);
  posix_spawn_file_actions_addclose(&fa, pfd[0]);
  posix_spawn_file_actions_addclose(&fa, pfd[1]);
  pid_t pid;
  int r = posix_spawn(&pid, emb, &fa, 0, av, environ);
  posix_spawn_file_actions_destroy(&fa);
  close(pfd[1]);
  if (r != 0) die(74, emb, strerror(r));
  size_t cap = 65536, len = 0;
  char *out = malloc(cap);
  ssize_t k;
  for (;;) {
    if (len == cap) { char *nb = realloc(out, cap * 2); if (!nb) die(71, "the run's output", "out of memory"); out = nb; cap *= 2; }
    k = read(pfd[0], out + len, cap - len);
    if (k < 0 && errno == EINTR) continue;
    if (k <= 0) break;
    len += (size_t) k;
  }
  close(pfd[0]);
  int st;
  while (waitpid(pid, &st, 0) < 0 && errno == EINTR) {}
  int rc = WIFEXITED(st) ? WEXITSTATUS(st) : 128 + WTERMSIG(st);
  while (len && out[len - 1] == '\n') len--;
  if (rc == 0) {
    if (!(len == 0 || (len == 3 && !memcmp(out, "nil", 3)))) {
      if (len >= 4 && !memcmp(out + len - 4, "\nnil", 4)) len -= 4;
      fwrite(out, 1, len, stdout);
      fputc('\n', stdout);
    }
  } else if (len) {
    fwrite(out, 1, len, stdout);
    fputc('\n', stdout);
  }
  fflush(stdout);
  return rc;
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
/* THE COMMIT HIT, before any front work: the entry stands for this commit (its `commit` is HEAD), is whole, and its
 * files are as certified (entry_stats_hold: a stat each; no file is hashed). A file touched since: its certificate is
 * dropped (the front's -e decides; an entry rebuilt from a dirty tree is never certified). -1 when not run here. */
static int eval_commit(const char *front, int argc, char **argv, const char *head) {
  char dir[PATH_MAX + 128], f[PATH_MAX + 160], c[64], *emb = 0;
  int dd;
  long workers;
  if (!*head || eval_slot(argc, argv, dir, sizeof dir, &dd, &workers) < 0) return -1;
  snprintf(f, sizeof f, "%s/commit", dir);
  if (!read_line(f, c, sizeof c) || strcmp(c, head)) return -1;
  if (!entry_whole(dir, front, &emb)) return -1;
#ifdef _WIN32
  if (getenv("VS_MESH_TIME") && !entry_stats_hold(dir)) fprintf(stderr, "vs: -e: commit hit's stats do not hold (%s)\n", dir);
#endif
  if (!entry_stats_hold(dir)) { free(emb); unlink(f); return -1; }   /* f is <dir>/commit */
  return eval_exec(dir, emb, workers, dd, argc, argv);
}
/* after the front is current: an entry certified for an EARLIER commit whose sources are byte-identical now is this
 * commit's (adopted: nothing compiles); an uncertified one whose stats hold (the front's own rule: it was just kept)
 * is certified for this commit — both only when the tree is clean (`clean`). Then it runs. -1 when not run here. */
static int eval_fast(const char *front, int argc, char **argv, const char *head, int clean) {
  char dir[PATH_MAX + 128], f[PATH_MAX + 160], c[64], dm[64], *emb = 0;
  int dd;
  long workers;
  if (eval_slot(argc, argv, dir, sizeof dir, &dd, &workers) < 0) return -1;
  if (!entry_whole(dir, front, &emb)) return -1;
  snprintf(f, sizeof f, "%s/commit", dir);
  int had = read_line(f, c, sizeof c);
  int held = entry_stats_hold(dir);
  snprintf(dm, sizeof dm, "%s dirty", head);
#ifdef _WIN32
  if (getenv("VS_MESH_TIME")) fprintf(stderr, "vs: -e: entry commit [%s] had %d held %d head [%s] clean %d\n", had ? c : "", had, held, head, clean);
#endif
  if (had && *head && !strcmp(c, head)) {   /* the commit hit: this commit's entry, its files untouched since */
    if (held) return eval_exec(dir, emb, workers, dd, argc, argv);
    free(emb);
    unlink(f);   /* <dir>/commit: a file of it touched since; the front's -e decides, certified only on a clean tree */
    return -1;
  }
  if (had && *head && !strcmp(c, dm)) {   /* kept on this commit's dirty tree: served while its files stat as kept */
    if (held) return eval_exec(dir, emb, workers, dd, argc, argv);
    free(emb);
    unlink(f);
    return -1;
  }
  if (had && *head && clean && is_sha(c) && entry_sources_hold(dir) && tree_clean_now()) {   /* certified, not dirty */
    if (entry_certify(dir, head))
      fprintf(stderr, "vs: -e: the entry of commit %.12s adopted for %.12s (its sources unchanged)\n", c, head);
    return eval_exec(dir, emb, workers, dd, argc, argv);
  }
  if (!held) { free(emb); return -1; }
  if (*head && clean) { if (tree_clean_now()) entry_certify(dir, head); else entry_mark_dirty(dir, head); }
  return eval_exec(dir, emb, workers, dd, argc, argv);
}
/* after the front's own -e (a miss): the entry it kept, certified for this commit when the tree is clean */
static void eval_certify_after(const char *front, int argc, char **argv, const char *head) {
  char dir[PATH_MAX + 128], f[PATH_MAX + 160], *emb = 0, *paths, *stats;
  int dd;
  long workers;
  if (eval_slot(argc, argv, dir, sizeof dir, &dd, &workers) < 0 || !entry_whole(dir, front, &emb)) return;
#ifndef _WIN32
  free(emb);
#endif
  snprintf(f, sizeof f, "%s/paths", dir);
  paths = slurp(f, 0);
  snprintf(f, sizeof f, "%s/stats", dir);
  stats = slurp(f, 0);
  if (paths && stats && stats_hold(paths, stats)) { if (tree_clean_now()) entry_certify(dir, head); else entry_mark_dirty(dir, head); }
#ifdef _WIN32
  /* THE OBJECT'S MEMO, primed (Windows): the front's own run reached the module's object by another road, so the
   * next launch's in-process mesh asked vs-aot --build itself (Actions run 46613474974: "module 31.7 ms ... memo 0",
   * the gate's second run 67 ms; memo 1 after it). The embedder is asked here, once, with VS_MESH_PRECOMPILE_ONLY
   * (it answers the object and writes its memo; no program runs), so the next launch finds the memo. */
  {   /* reached (the gate prints <entry>/prime; run 46617730772 found none) */
    char pf[PATH_MAX + 160], pl[PATH_MAX + 200];
    snprintf(pf, sizeof pf, "%s/prime", dir);
    snprintf(pl, sizeof pl, "reached: paths %d stats %d inproc %d emb %s\n", paths != 0, stats != 0, emb && inproc_ok(emb), emb ? emb : "-");
    put_file(pf, pl);
  }
  if (paths && stats && emb) {
    char tw[PATH_MAX + 192];
    snprintf(tw, sizeof tw, "%s/prog.threads.wasm", dir);
    char *pav[] = {emb, "mesh", tw, 0};
    pid_t pid;
    int sr, st = -1;
    setenv("VS_MESH_PRECOMPILE_ONLY", "1", 1);
    if ((sr = posix_spawn(&pid, emb, 0, 0, pav, environ)) == 0) { while (waitpid(pid, &st, 0) < 0 && errno == EINTR) {} }
    unsetenv("VS_MESH_PRECOMPILE_ONLY");
    char pf[PATH_MAX + 160], pl[PATH_MAX + 400];
    snprintf(pf, sizeof pf, "%s/prime", dir);   /* what the priming did (the gate prints it) */
    snprintf(pl, sizeof pl, "%s mesh %s: spawn %d, status %d\n", emb, tw, sr, st);
    put_file(pf, pl);
  }
  free(emb);
#endif
  free(paths);
  free(stats);
}

#ifndef _WIN32
/* THE REPL ENTRY (John 2026-12-01 11:21 PM ET: "Starting the repl is still super slow"): `vs` with no arguments whose
 * entry stands execs the REPL's host here, before the front boots. The front (vs.main.run, repl-run) keeps the entry
 * after a start, in <cache home>/vs/repl-entry/<sha256 of `vs-repl-v1\n<tree>\n<cwd>`>: `argv` (the host's command
 * line, an argument a line), `env` (NAME=VALUE a line: every variable the front reads), `paths` and `stats` (every
 * file the choice read — the REPL's two programs and their library sources, the builder, the core, the engine, the
 * front, the two compiled modules — each with its stat signature). It stands while its env is this process's and
 * every file stats as kept: the run cache's rule (THE -e ENTRY's), so an edit to any of them, committed or not, is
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
 * Not taken: -- args, -q, VS_REPL / :vs/repl, the caches turned off (eval_slot), VS_E_SNAP=0, and (if no vs-load --image
 * artifacts) no wasmtime (WASMTIME_BIN or PATH). A form naming `exit` is taken since 2026-12-26: the evaluator writes out what it
 * holds before it leaves (src/vs/repl/session.vs leaving, line.vs leave!). MEASURED before: the word anywhere in the line, in a
 * string too, sent it to the compiled route, minutes for its first run. */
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
/* what the image's initialisation reads: every VS_* / VALUESCRIPT_* variable (the kernel's switches, the evaluator's
 * own), LIB_CHAIN_SKIP, and the cache home a hydrated release is under (session.vs release-dir: XDG_CACHE_HOME, else
 * HOME), sorted; vs.c's own (VS_FRONT, VS_MESH_PREOPEN, VS_E_FORM, VS_E_REST, VS_REPL_SNAP_SYNC, VS_E_SNAP_SYNC,
 * VS_E_TIER) left out: how a build or a run goes, not what the image reads.
 * NOTHING ELSE OF THE ENVIRONMENT: a variable the initialisation does not read is no reason for another image, and a
 * run reads its own (System/getenv asks the host at each call, after the restore), so none of it can answer for
 * another's. VS_E_REST is such a one: a line's own text after its definitions, set by main for the program the line runs
 * as. It was here until 2026-12-25, so each different line with a definition built and left an image of its own (3 of the
 * box's 15 images were such lines', 55 MB each). TMPDIR and every XDG_* were here until the same day: a prepared
 * install's first -e from a shell with another XDG_DATA_DIRS or TMPDIR, or a new login (XDG_SESSION_ID), found no image,
 * answered in 238-340 ms instead of 20-30, built the same image again behind the user and left 55 MB for each (MEASURED
 * 2026-12-25, box, load 14). */
static char *snap_env(void) {
  size_t n = 0, len = 1;
  for (char **e = environ; *e; e++) n++;
  char **v = calloc(n + 1, sizeof *v);
  size_t k = 0;
  for (char **e = environ; v && *e; e++) {
    const char *s = *e;
    if (!strncmp(s, "VS_FRONT=", 9) || !strncmp(s, "VS_MESH_PREOPEN=", 16) || !strncmp(s, "VS_E_FORM=", 10) ||
        !strncmp(s, "VS_REPL_SNAP_SYNC=", 18) || !strncmp(s, "VS_E_SNAP_SYNC=", 15) || !strncmp(s, "VS_E_TIER=", 10) ||
        !strncmp(s, "VS_E_REST=", 10))
      continue;   /* how a build runs, not what it reads */
    if (!strncmp(s, "VS_", 3) || !strncmp(s, "VALUESCRIPT_", 12) || !strncmp(s, "XDG_CACHE_HOME=", 15) ||
        !strncmp(s, "HOME=", 5) || !strncmp(s, "LIB_CHAIN_SKIP=", 15)) { v[k++] = *e; len += strlen(s) + 1; }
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
/* THE RELEASE'S DELTAS (John 2026-12-09, "Finish that"): the -e and REPL evaluators take the records release's deltas
 * after the pair as source (<cache home>/vs/release/delta.forms, `vs hydrate`'s; src/vs/repl/session.vs
 * install-deltas!, before each snap point), so a snapshot is of one delta.forms: its size and mtime join the key, and a
 * hydrate that rewrites it makes the next prepare (`vs upgrade`) build a new snapshot. One stat a launch. */
static void snap_key_deltas(sha256 *s, const char *home) {
  char p[PATH_MAX + 64], b[96];
  struct stat st;
  long long sec;
  long nsec;
  snprintf(p, sizeof p, "%s/vs/release/delta.forms", home);
  if (stat(p, &st) != 0) return;
#ifdef __APPLE__
  sec = (long long) st.st_mtimespec.tv_sec;
  nsec = (long) st.st_mtimespec.tv_nsec;
#elif defined(_WIN32)
  sec = (long long) st.st_mtime;
  nsec = 0;
#else
  sec = (long long) st.st_mtim.tv_sec;
  nsec = (long) st.st_mtim.tv_nsec;
#endif
  int n = snprintf(b, sizeof b, "deltas:%lld:%lld.%09ld\n", (long long) st.st_size, sec, nsec);
  sha_update(s, b, (size_t) n);
}
/* the snapshot's directory for this tree, working directory and environment; 0 when this line is not one it takes */
static int snap_dir(int argc, char **argv, char *dir, size_t dn) {
  char slot[PATH_MAX + 128], home[PATH_MAX], hex[65];
  int dd;
  long workers;
  const char *x = getenv("VS_E_SNAP"), *xdg = getenv("XDG_CACHE_HOME"), *h = getenv("HOME");
  /* `-q` / `--quiet` after the form changes nothing (vs.main: "accepted; changes nothing") and eval_slot admits
   * nothing else before a `--`; program arguments (a `--`) are the compiled route's. MEASURED before (2026-12-01, the
   * macos-15 gate, Actions run 46799489589): `vs -e '(+ 1 2)' -q` was refused here for its fourth word and went to
   * the front's per-form compile — exit 66 on a machine with no C compiler. */
  if ((x && !strcmp(x, "0")) || eval_slot(argc, argv, slot, sizeof slot, &dd, &workers) < 0 || dd != argc) return 0;
  if (((x = getenv("VS_REPL")) && !strcmp(x, "1")) || strstr(argv[2], ":vs/repl")) return 0;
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
  snap_key_deltas(&s, home);
  sha_hex(&s, hex);
  free(env);
  snprintf(dir, dn, "%s/vs/run-e-snap/%s", home, hex);
  return 1;
}
/* WHICH EVALUATOR A SNAPSHOT IS OF (2026-12-26). The directory's `commit` says the tree it was built at, and an engine pack is
 * not the tree: a pull, a `vs -e` on the engine still installed, then `vs upgrade` put a new evaluator beside a snapshot of
 * the old one, made at that very commit, and the launcher went on answering from the old one until the next commit. So the
 * directory holds `from`, the packed evaluator it was made of (size and mtime: one stat a launch), and a snapshot of
 * another one is not run: the evaluator answers itself, one line says so, and nothing is built at a launch; the install's
 * own step (THE PREPARE) makes it again. "" is a tree with no pack: the evaluator is the commit's own. */
static void snap_from(const char *self_aot, char *out, size_t n) {
  char p[PATH_MAX + 220];
  struct stat st;
  out[0] = 0;
  snprintf(p, sizeof p, "%s/prebuilt/eval-any/eval-any.wasm", self_aot);
  if (stat(p, &st) != 0) return;
#ifdef __APPLE__
  snprintf(out, n, "%lld %lld.%09ld", (long long) st.st_size, (long long) st.st_mtimespec.tv_sec, (long) st.st_mtimespec.tv_nsec);
#elif defined(_WIN32)
  snprintf(out, n, "%lld %lld", (long long) st.st_size, (long long) st.st_mtime);
#else
  snprintf(out, n, "%lld %lld.%09ld", (long long) st.st_size, (long long) st.st_mtim.tv_sec, (long) st.st_mtim.tv_nsec);
#endif
}
static int snap_is_of(const char *dir, const char *self_aot) {
  char f[PATH_MAX + 192], was[96], now[96];
  snprintf(f, sizeof f, "%s/from", dir);
  if (!read_line(f, was, sizeof was)) was[0] = 0;   /* none, or an empty one: built before this check, or with no pack */
  snap_from(self_aot, now, sizeof now);
  return !strcmp(was, now);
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
  int r = posix_spawnp(&pid, av[0], &fa, 0, av, environ);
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

/* THE LINE'S ANSWER, OR ANOTHER ROUTE (2026-12-25). A ready evaluator ran the line, its output captured: 0 or an exit code when
 * that is the line's answer, printed as run_eval_file_bb prints (eval_exec's rule); -1 when the line is another route's, nothing
 * of this run shown. It is another route's only when the evaluator says it lacks something the line needs, or fell itself, AND
 * the run had no effect outside it: with one, a second run would do it twice, so the line ends here with the fault named.
 * What the evaluator says is a line of stderr behind the byte 1 (src/vs/repl/line.vs mark!, vs-load.c line_says):
 *   vs-wants <what>   handed on · vs-ended <code>   the line's own end: an uncaught throw, an exit · vs-refused <code>   the
 *   compiler's refusal, its program never run: nothing printed is shown · vs-effect
 * MEASURED before: every exit but 0 was "another route's": `vs -e '(/ 1 0)'` compiled for minutes to say so, and
 * `(do (spit "f" "x" :append true) (throw (ex-info "x" {})))` wrote its line in the evaluator and tried it again after. */
static char LINE_WHY[320];   /* why the line is not a ready evaluator's: line_says_wait */
static int line_mark(char *err, size_t *elen, const char *what, char *rest, size_t rn) {
  char key[32];
  int n = snprintf(key, sizeof key, "\001vs-%s", what), seen = 0;
  for (size_t i = 0; i + (size_t) n <= *elen;) {
    if (memcmp(err + i, key, (size_t) n)) { i++; continue; }
    char *z = memchr(err + i, '\n', *elen - i);
    size_t e = z ? (size_t) (z - err) + 1 : *elen;
    if (rest && !seen) snprintf(rest, rn, "%.*s", (int) (e - i - (size_t) n - (z ? 1 : 0)), err + i + n);
    memmove(err + i, err + e, *elen - e);
    *elen -= e - i;
    seen = 1;
  }
  return seen;
}
static void line_print(char *out, size_t len, char *err, size_t elen) {
  while (len && out[len - 1] == '\n') len--;
  if (!(len == 0 || (len == 3 && !memcmp(out, "nil", 3)))) {
    if (len >= 4 && !memcmp(out + len - 4, "\nnil", 4)) len -= 4;
    fwrite(out, 1, len, stdout);
    fputc('\n', stdout);
  }
  fflush(stdout);
  if (elen) fwrite(err, 1, elen, stderr);
  fflush(stderr);
}
static int line_verdict(int rc, char *out, size_t len, char *err, size_t elen) {
  char wants[256] = "";
  int effect = line_mark(err, &elen, "effect", 0, 0), ended = line_mark(err, &elen, "ended", 0, 0);
  if (line_mark(err, &elen, "refused", 0, 0)) ended = 1, len = 0;
  int lacks = line_mark(err, &elen, "wants ", wants, sizeof wants);
  if (rc != 0 && !ended && !lacks) {
    /* the evaluator fell, or did not start: the loader's own words, no word of the evaluator's */
    err = realloc(err, elen + 1);
    if (!err) die(71, "the run's output", "out of memory");
    err[elen] = 0;
    char *t = strstr(err, "vs-load: trap: ");
    if (t) snprintf(wants, sizeof wants, "a run that does not end in \"%.*s\"", (int) strcspn(t + 15, "\n"), t + 15);
    else if (strstr(err, "vs-load: ") || strstr(err, "vs-aot: ") || rc == 75) snprintf(wants, sizeof wants, "a usable copy of itself (exit %d)", rc);
    lacks = wants[0] != 0;
  }
  if (lacks && !effect) {
    snprintf(LINE_WHY, sizeof LINE_WHY, "the ready evaluator has not got %s", wants);
    rc = -1;
  } else {
    line_print(out, len, err, elen);
    if (lacks) {
      fprintf(stderr, "vs: this is a fault in vs: its ready evaluator has not got %s, which this line needs, and the line had already "
                      "changed something outside itself, so it was not run a second time. To run it whole, put it in a file and "
                      "`vs run` that file.\n", wants);
      rc = 70;
    }
  }
  free(out);
  free(err);
  return rc;
}
/* the wait, said once, when a line goes to the compiler after all */
static void line_says_wait(void) {
  if (LINE_WHY[0]) fprintf(stderr, "vs: compiling this line, which can take minutes: %s.\n", LINE_WHY);
  LINE_WHY[0] = 0;
}

#define SNAP_PACK_MIXED " failed: the pack's"
static int snap_run(int argc, char **argv, const char *head, const char *self_aot) {
  char dir[PATH_MAX + 160], f[PATH_MAX + 192], c[96], w[PATH_MAX + 16], *envt, *mine;
  char img[PATH_MAX + 192], so[PATH_MAX + 192], hot[PATH_MAX + 192], load[PATH_MAX + 32];
  if (!*head || !snap_dir(argc, argv, dir, sizeof dir)) return -1;
  snprintf(f, sizeof f, "%s/commit", dir);
  if (!read_line(f, c, sizeof c) || strncmp(c, head, 40)) return -1;
  if (c[40]) {   /* not built at this commit: said when the pack is why (snap_kick), else it goes on as with none */
    if (!strcmp(c + 40, SNAP_PACK_MIXED) && snap_is_of(dir, self_aot))
      fprintf(stderr, "vs: -e: this engine pack's fast start is of another evaluator than the pack's own (a fault of the pack: report "
                      "it); answering from the evaluator itself. Log: %s/log\n", dir);
    return -1;
  }
  if (!snap_is_of(dir, self_aot)) {
    fprintf(stderr, "vs: -e: this commit's fast start is of another evaluator than the installed one; answering from the evaluator "
                    "itself. `vs upgrade` makes the fast start again\n");
    return -1;
  }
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
    av[n++] = "--line";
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
    return (unsetenv("VS_E_FORM"), line_verdict(rc, out, len, err, elen));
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
    return (unsetenv("VS_E_FORM"), line_verdict(rc, out, len, err, elen));
  }
}
/* A PREBUILT EVALUATOR for a first -e (John 2026-12-01: first -e in seconds, no clang.wasm).
 * toolchain/eval-any.vs packed at <aot>/prebuilt/eval-any/eval-any.wasm, with its names and its native object
 * under prebuilt/<key>/<HOST>/. Same module snap_kick compiles; run with VS_E_FORM, no per-form e.vs / e.threads
 * compile and no attach-sourcemap. ~180 ms load/init, then the form. Exit 75 (a raise, no form) falls through to
 * the compiled route, as snap_run does. Standing run-e entries and a finished snap still win (called first). */
static int eval_any_run(int argc, char **argv, const char *self_aot) {
  char wasm[PATH_MAX + 200], slot[PATH_MAX + 128], aotbin[PATH_MAX + 16];
  int dd;
  long workers;
  const char *x;
  if (!self_aot || !*self_aot || eval_slot(argc, argv, slot, sizeof slot, &dd, &workers) < 0 || dd != argc) return -1;
  if ((x = getenv("VS_E_ANY")) && !strcmp(x, "0")) return -1;   /* THE -e TIER-UP's compile (tier_build) */
  if (((x = getenv("VS_REPL")) && !strcmp(x, "1")) || strstr(argv[2], ":vs/repl")) return -1;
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
  av[n++] = "--line";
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
  if (rc < 0) return -1;
  return line_verdict(rc, out, len, err, elen);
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
  /* VS_E_SNAP_SYNC=1 is the install's own step (THE PREPARE below, when an engine pack is installed: John 2026-12-07, "stop forcing
   * users to compile what can already be pre-compiled, other than the expression or file itself, before they try on the first
   * time"): this -e waits for the build, so the install leaves this commit's evaluator ready and the first -e runs it. The build
   * compiles nothing on an install with the pack's evaluator (VS_AOT_NO_COMPILE below). */
  const char *sy = getenv("VS_E_SNAP_SYNC");
  int sync = sy && !strcmp(sy, "1");
  /* built, or failed, at this commit: done, and a launch builds no other. The install does when it is of another evaluator */
  if (read_line(f, c, sizeof c) && !strncmp(c, head, 40) && (!sync || snap_is_of(dir, self_aot))) return;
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
    /* a build begun before this install may be of the evaluator the install replaced: waited for, then judged like any other */
    for (int k = 0; sync && !gone && k < 1200; k++) {
      usleep(100000);
      gone = stat(lock, &lst) != 0 || (holder > 0 && kill((pid_t) holder, 0) != 0 && errno == ESRCH);
    }
    if (!gone) return;
    if (sync && read_line(f, c, sizeof c) && !strncmp(c, head, 40) && snap_is_of(dir, self_aot)) return;
    unlink(lp);
    rmdir(lock);
    if (mkdir(lock, 0755) != 0) return;
  }
  fflush(stdout);
  fflush(stderr);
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
  char from[96];   /* read before the evaluator is copied: a pack that lands while this runs makes it another's, and it is not run */
  snap_from(self_aot, from, sizeof from);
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
  int native_ok = 0, wasmtime_ok = 0, packed_miss = 0, mixed = 0;
  /* the pack's two made modules are of the pack's evaluator, or they are not used: snap.of is the sha256 of the eval-any.wasm
   * they were made from (build-and-pack.sh snap_objects). Beside another one they would answer with the old evaluator's words
   * (MEASURED 2026-12-26, a tree with a new eval-any.wasm beside a snap.wasm of the day before: 35 of 382 lines wrong, silently) */
  { char pins[PATH_MAX + 220], psnap[PATH_MAX + 220], pof[PATH_MAX + 220], of[80] = "", is[65] = "";
    snprintf(pins, sizeof pins, "%s/prebuilt/eval-any/instr.wasm", self_aot);
    snprintf(psnap, sizeof psnap, "%s/prebuilt/eval-any/snap.wasm", self_aot);
    snprintf(pof, sizeof pof, "%s/prebuilt/eval-any/snap.of", self_aot);
    if (ok && (exists(pins) || exists(psnap)) && (!read_line(pof, of, sizeof of) || !sha_file(eaw, is) || strcmp(of, is))) {
      dprintf(log, "the pack's instr.wasm and snap.wasm are of the evaluator %s, the pack's eval-any.wasm is %s: not used\n",
              of[0] ? of : "(no snap.of)", is);
      ok = 0;
      mixed = 1;
    } }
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
  if (!native_ok && w[0] && !packed_miss && !mixed) {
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
  ok = ok && git_head(ROOT, now) && !strcmp(now, head) && tree_clean(SNAP_READS);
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
  snprintf(f, sizeof f, "%s/from", dir);
  if (!put_file(f, from)) ok = 0;
  snprintf(f, sizeof f, "%s/commit", dir);
  snprintf(fail, sizeof fail, "%s%s\n", head, ok ? "" : mixed ? SNAP_PACK_MIXED : " failed");
  put_file(f, fail);
  dprintf(log, "%s\n", ok ? "published" : "FAILED (not retried at this commit)");
  free(env);
  unlink(lp);
  rmdir(lock);
  _exit(ok ? 0 : 1);
}

/* A NEW FUNCTION'S FIRST RUN (B-25; vs-unit.c has the design). A line of definitions and a rest is answered by vs-unit: each
 * definition compiled alone against the pack's own builder, kept by its text and what it names, and the rest read by the
 * pack's evaluator. MEASURED before (2026-12-25, linux-x86_64, 4 cores, a fresh cache): `(defn fib …) (fib 25)` 296 s, in
 * tier_build below, which links the definitions with the core and the evaluator into one program of 1,090 C files. That
 * route stays for the lines vs-unit does not take, and says why (`vs-another <why>`, before anything of the line ran); what it
 * ran is judged as the ready evaluator's runs are (line_verdict), since the evaluator is the same.
 * Not asked: VS_E_UNIT=0, a caller's own route (VS_E_TIER=0, VS_E_ANY=0), the caches off, `--` arguments, and any VS_ variable
 * that names a source, a switch of the compile or a program's own setting (the image is of none).
 *   <cache home>/vs/unit/<sha256 of the tree, 16 digits>/   eval.img, stamp (`vs-unit image`: made by THE PREPARE, or here when
 *                                                    the pack or the evaluator's sources moved), d/ the definitions */
typedef struct { char exe[PATH_MAX + 32], aot[PATH_MAX + 32], pack[PATH_MAX + 32], state[PATH_MAX + 64]; } unit_at;
/* where vs-unit, the pack's evaluator and this tree's own state are; 0 when the engine has no such evaluator */
static int unit_where(unit_at *u, const char *self_aot) {
  char home[PATH_MAX], hex[65], p[PATH_MAX + 64];
  const char *xdg = getenv("XDG_CACHE_HOME"), *h = getenv("HOME");
  snprintf(u->exe, sizeof u->exe, "%s/out/vs-unit", self_aot);
  snprintf(u->aot, sizeof u->aot, "%s/out/vs-aot", self_aot);
  snprintf(u->pack, sizeof u->pack, "%s/prebuilt/eval-unit", self_aot);
  snprintf(p, sizeof p, "%s/of", u->pack);
  if (access(u->exe, X_OK) != 0 || !exists(p)) return 0;
  if (xdg && *xdg) snprintf(home, sizeof home, "%s", xdg);
  else snprintf(home, sizeof home, "%s/.cache", h ? h : "");
  sha_str(ROOT, hex);
  snprintf(u->state, sizeof u->state, "%s/vs/unit/%.16s", home, hex);
  return 1;
}
/* the standing image made (no compile, half a second), or found as it should be: 1 when it is there after */
static int unit_image(const unit_at *u) {
  char *av[] = {(char *) u->exe, "image", ROOT, (char *) u->pack, (char *) u->state, (char *) u->aot, 0};
  setenv("VSROOT", ROOT, 1);
  setenv("PWD", CWD, 1);
  return snap_spawn(av, "/dev/null", -1, 0, 0, 0, 0) == 0;
}
/* THE PREPARE's own -e (VS_E_SNAP_SYNC=1): the image is made while the install says what it is doing, not at a user's line */
static void unit_prepare(const char *self_aot) {
  const char *sy = getenv("VS_E_SNAP_SYNC");
  unit_at u;
  if (sy && !strcmp(sy, "1") && unit_where(&u, self_aot)) unit_image(&u);
}
static int unit_answer(int argc, char **argv, char *const *defs, int nd, const char *self_aot) {
  static const char *const known[] = {"VS_FRONT=", "VS_E_REST=", "VS_E_FORM=", "VS_E_SNAP_SYNC=", "VS_REPL_SNAP_SYNC=", "VS_MESH_PREOPEN=", "VS_MAX_THREADS=",
                                      "VS_AOT_", "VS_CC_WASM", "VS_HOST_CC=", "VS_ENGINE_CC=", "VS_UNIT_", "VS_LAUNCHER=", "VS_ENGINE_PREBUILT_", 0};
  char slot[PATH_MAX + 128];
  const char *x;
  unit_at u;
  int dd;
  long workers;
  if (nd < 1 || ((x = getenv("VS_E_UNIT")) && !strcmp(x, "0")) || ((x = getenv("VS_E_TIER")) && !strcmp(x, "0")) ||
      ((x = getenv("VS_E_ANY")) && !strcmp(x, "0")) || ((x = getenv("VS_REPL")) && !strcmp(x, "1")))
    return -1;
  if (eval_slot(argc, argv, slot, sizeof slot, &dd, &workers) < 0 || dd != argc) return -1;
  for (char **e = environ; *e; e++) {
    int ok = strncmp(*e, "VS_", 3) != 0 && strncmp(*e, "VALUESCRIPT_", 12) != 0;
    for (int k = 0; known[k] && !ok; k++) ok = !strncmp(*e, known[k], strlen(known[k]));
    if (!ok && strncmp(*e, "VS_E_TIER", 9) != 0) {
      snprintf(LINE_WHY, sizeof LINE_WHY, "%.*s is set, and the ready program is made without it", (int) strcspn(*e, "="), *e);
      return -1;
    }
  }
  if (!unit_where(&u, self_aot)) return -1;
  setenv("VSROOT", ROOT, 1);
  setenv("PWD", CWD, 1);
  char **av = calloc((size_t) nd + 8, sizeof *av);
  if (!av) return -1;
  int n = 0, rc = -1;
  av[n++] = u.exe; av[n++] = "line"; av[n++] = ROOT; av[n++] = u.state; av[n++] = u.aot;
  for (int k = 0; k < nd; k++) av[n++] = defs[k];
  /* its stderr is kept as its stdout is, so the one thing the user should read while waiting goes past it */
  char say[16];
  int tell = dup(2);
  snprintf(say, sizeof say, "%d", tell);
  if (tell >= 0) setenv("VS_UNIT_FD", say, 1);
  for (int pass = 0; pass < 2; pass++) {
    char *out = 0, *err = 0;
    size_t len = 0, elen = 0;
    int r = snap_spawn(av, 0, -1, &out, &len, &err, &elen);
    int another = r >= 0 && line_mark(err, &elen, "another ", LINE_WHY, sizeof LINE_WHY);
    int none = r >= 0 && line_mark(err, &elen, "no-image", 0, 0);
    if (r >= 0 && !another && !none) { rc = line_verdict(r, out, len, err, elen); break; }
    free(out);
    free(err);
    /* the standing image is not there or not of this pack: made now (no compile), and the line asked again */
    if (!none || pass || !unit_image(&u)) break;
  }
  if (tell >= 0) close(tell);
  unsetenv("VS_UNIT_FD");
  free(av);
  return rc;
}

/* THE -e TIER-UP (John 7:40 PM ET 2026-12-06, his M5: a `defn-` fib over `bin/vs -e`, 2.05 s at fib 25 and 5.30 s at
 * fib 27 every run, 8.3 us a call, against bb's 38 ns; 7:51 PM ET: "probably interpreted, erroneously"). The snapshot
 * (snap_run, 6843e7dea4) and the packed eval-any (eval_any_run, e4876adf22) are the REPL's closure interpreter
 * (vs.repl.eval): they answer an unseen form in milliseconds, and once either stands the compiled route — the front's
 * per-form compile that keeps THE -e ENTRY (prog.threads.wasm, native) — is never reached for a form they answer, so
 * no entry is ever kept and a heavy form stays interpreted on every run. MEASURED (box, linux-x86_64, 9ccf823ab5,
 * load ~10): the interpreter 0.38 / 0.94 / 2.37 s at fib 20 / 22 / 24, ~15 us a call; the compiled entry 0.04-0.11 s
 * at fib 25 and 27, ~45 ns a call. A form the interpreter answered (exit 0) in VS_E_TIER_MS or more (default 200;
 * VS_E_TIER=0 off) has its entry built here in the background, once per commit: this launcher again, with the
 * interpreters off (VS_E_SNAP=0, VS_E_ANY=0), takes the compiled route, and the embedder's VS_MESH_PRECOMPILE_ONLY
 * builds the module's native object and exits without running the form (its effects happen once, in the answer
 * already given). The next run of the form is the entry's (eval_fast / eval_commit, before any interpreter).
 *   <cache home>/vs/run-e-tier/<the -e slot's key>/  log, commit (`<sha>` written when the build ends; not retried) */
static double tier_now_ms(void) {
  struct timespec t;
  clock_gettime(CLOCK_MONOTONIC, &t);
  return (double) t.tv_sec * 1e3 + (double) t.tv_nsec / 1e6;
}
/* NO SYSTEM COMPILE ON A USER'S MACHINE, ONE BUILD AT A TIME, A KILLED BUILD RETRIED (John 2026-12-07 7:53 AM ET: "It
 * needs to stop putting entire system compiles on to end users like that. That's a regression"; 7:59 AM ET: after he
 * killed two of these builds, fib stayed interpreted for good). MEASURED before (his M5, main 4c3a4ad633): fib 25 and
 * fib 27 each started a tier-up; the two ran at once (a lock per form only), each compiling the whole linked image —
 * the validation build of out.wasm (528 C files) and the mesh's e.threads.wasm (1012), shared 527/528 and 1011/1012
 * between the two forms, ~10 clang.wasm each — 8 min and on; killed (exit 143) each wrote `<sha> failed`, never
 * retried. Now:
 *   - the build runs only when this install's pack carries the system's objects (prebuilt/objects/<host>, vs-aot's pack
 *     lookup) and with VS_AOT_MAX_COMPILE (default 64): the form's own files compile, a system compile is refused
 *     before any compiler starts (VS_E_TIER=1 lifts the pack condition, not the cap; VS_AOT_MAX_COMPILE=0 lifts the cap);
 *   - one tier-up build on the machine at a time: <home>/vs/run-e-tier/.lock, flock'd by the builder for its whole
 *     run (released by the kernel when it dies, so a killed builder leaves no lock); a kick that finds it held starts
 *     nothing and writes nothing, so a later run kicks again;
 *   - at most VS_AOT_JOBS compiles at once (default a quarter of the CPUs, 1 to 4), nice 10;
 *   - `commit`: `<sha>` built; `<sha> refused <sig>` (the cap); `<sha> failed <n> <sig>`, retried until n is 3 (1 when
 *     nothing here can translate the module) — a build stopped by a signal (exit 128+, 143 SIGTERM, 137 SIGKILL) is not
 *     counted at all. <sig> names what the build depended on besides the commit (tier_sig: the translator this machine
 *     has, the cap, a disk with room): when it is another one now, the cause may be gone, so the count starts over and
 *     the line is compiled again (John 2026-12-23: "retry once the cause is fixed"). VS_AOT_RETRY=1 asks for it. */
#define TIER_TRIES 3
/* WHY THIS LINE IS NOT COMPILED, said on stderr before it runs interpreted (John 2026-12-23: "say why a line runs
 * interpreted"): tier_build sets it at every return of 0 but the user's own VS_E_TIER=0, main prints it. */
static char TIER_WHY[1400];
static void tier_why(const char *fmt, ...) {
  va_list ap;
  va_start(ap, fmt);
  vsnprintf(TIER_WHY, sizeof TIER_WHY, fmt, ap);
  va_end(ap);
}
static int tier_host_dir(const char *self_aot, char *out, size_t n) {
#if defined(__APPLE__)
  const char *os = "darwin";
#elif defined(__linux__)
  const char *os = "linux";
#else
  const char *os = "unix";
#endif
#if defined(__x86_64__)
  const char *ar = "x86_64";
#elif defined(__aarch64__)
  const char *ar = "aarch64";
#else
  const char *ar = "unknown";
#endif
  snprintf(out, n, "%s/prebuilt/objects/%s-%s", self_aot, os, ar);
  struct stat st;
  return stat(out, &st) == 0 && S_ISDIR(st.st_mode);
}
static int snap_spawn(char **av, const char *outp, int logfd, char **out, size_t *olen, char **err, size_t *elen);
/* what translates a new module to C, in vs-aot's words (`vs-aot --emitter`: `native <the translator's id>`), and in `sig` the
 * state a failed build is remembered under */
#define TIER_DISK_MB 512
static unsigned long long TIER_FREE_MB = ~0ULL;   /* free where the caches are (tier_sig): a failed compile says it when short */
static void tier_sig(const char *self_aot, char *emitter, size_t en, char sig[17]) {
  char bin[PATH_MAX + 16], text[1200], hex[65], *out = 0, *err = 0;
  size_t len = 0, elen = 0;
  const char *cap = getenv("VS_AOT_MAX_COMPILE"), *xdg = getenv("XDG_CACHE_HOME"), *h = getenv("HOME");
  snprintf(bin, sizeof bin, "%s/out/vs-aot", self_aot);
  char *av[] = {bin, "--emitter", 0};
  emitter[0] = 0;
  snap_spawn(av, 0, -1, &out, &len, &err, &elen);
  if (out && len) { snprintf(emitter, en, "%.*s", (int) (len < 900 ? len : 900), out); emitter[strcspn(emitter, "\n")] = 0; }
  free(out);
  free(err);
  struct statvfs v;
  if (statvfs(xdg && *xdg ? xdg : h && *h ? h : "/", &v) == 0)
    TIER_FREE_MB = (unsigned long long) v.f_bavail * v.f_frsize / 1048576;
  int full = TIER_FREE_MB < TIER_DISK_MB;
  snprintf(text, sizeof text, "%s\n%s\n%d\n", emitter, cap ? cap : "", full);
  sha256 s;
  sha_init(&s);
  sha_update(&s, text, strlen(text));
  sha_hex(&s, hex);
  snprintf(sig, 17, "%.16s", hex);
}
/* the build's state at this commit and `sig`: 0 none or retry, 1 built / refused / out of tries (nothing to do); why, in
 * TIER_WHY, when it stands failed or refused (dir: the build's, for its log) */
static int tier_done(const char *f, const char *head, const char *sig, const char *emitter, const char *dir) {
  char c[160], was[24] = "";
  int k = 0;
  if (!read_line(f, c, sizeof c) || strncmp(c, head, 40)) return 0;
  const char *r = c + 40;
  if (!*r) return 1;
  int refused = sscanf(r, " refused %20s", was) == 1;
  if (!refused && sscanf(r, " failed %d %20s", &k, was) != 2) return 0;   /* an older engine's record: no cause in it */
  if (strcmp(was, sig)) return 0;   /* another translator, cap or disk than the one it failed with */
  if (refused) {
    const char *cap = getenv("VS_AOT_MAX_COMPILE");
    tier_why("compiling them takes more than %s C files, the most a line may cost (VS_AOT_MAX_COMPILE); log: %s/log",
             cap ? cap : "64", dir);
    return 1;
  }
  if (TIER_FREE_MB < TIER_DISK_MB)
    tier_why("compiling them failed, and the disk the caches are on has %llu MB free, too little for a compile. They are "
             "compiled at the first run after it has %d MB; log: %s/log", TIER_FREE_MB, TIER_DISK_MB, dir);
  else if (k >= TIER_TRIES) tier_why("compiling them failed %d times; log: %s/log. VS_AOT_RETRY=1 tries again", k, dir);
  else tier_why("compiling them failed (try %d of %d; the next run tries again); log: %s/log", k, TIER_TRIES, dir);
  return k >= TIER_TRIES;
}
/* the first file of COMPILE_READS that differs from HEAD, for the message */
static void tier_dirty_file(char *out, size_t n) {
  char *av[20] = {"git", "-C", ROOT, "diff", "--name-only", "HEAD", "--"}, *o = 0, *e = 0;
  size_t ol = 0, el = 0;
  for (int i = 0; COMPILE_READS[i]; i++) av[7 + i] = (char *) COMPILE_READS[i];
  int rc = snap_spawn(av, 0, -1, &o, &ol, &e, &el);
  if (rc == 0 && o && ol) { snprintf(out, n, "%.*s", (int) (ol < 400 ? ol : 400), o); out[strcspn(out, "\n")] = 0; }
  else out[0] = 0;
  free(o);
  free(e);
}
static int tier_lock(const char *path, int wait) {
  int fd = open(path, O_RDWR | O_CREAT | O_CLOEXEC, 0644);
  if (fd < 0) return -1;
  if (flock(fd, LOCK_EX | (wait ? 0 : LOCK_NB)) != 0) { close(fd); return -1; }
  return fd;
}
/* THE -e ENTRY WRITTEN BY THE TIER-UP (2026-12-10). The entry's writer was the front's run-e-put!, deleted with the
 * whole-program run caches (96f13b93259, 2026-12-08: it keyed the entry by the form's text, ruled illegal); this
 * launcher's reader (eval_fast) stayed, keyed by the definitions program since 0e8c3a4346b, so the tier-up compiled
 * each form and nothing kept it. MEASURED before (2026-12-10, a fresh clone of the pack of 691cabd1dce): the tier-up
 * "compiled route exit 0 in 109538 ms", then fib 26 ran interpreted at 5.6, 5.4 s and fib 32 at 98.8, 93.6 s; John's
 * M5 on main 8ace7a8b292, 3.0 s and 52.6 s every run. Now the tier-up's compile keeps its threads module (VS_RUN_KEEP,
 * run.vs mesh-exec) and this writes it into the slot eval_slot names for the definitions program: the module, its
 * .tcb.json and names, `embedder`, `env` (the compile's switches this process has), `paths` (the builder, the core,
 * the loader, the embedder, the front's eval wrapper and the hydrated release's delta.manifest: what the compile read),
 * then entry_certify writes `sources`, `stats` and `commit`. 1 when the entry stands. */
static int tier_entry_put(const char *keep, const char *slot, const char *self_aot, const char *head) {
  char k[PATH_MAX + 512], tw[PATH_MAX + 640], tmp[PATH_MAX + 160], f[PATH_MAX + 224];
  DIR *d = opendir(keep);
  if (!d) return 0;
  struct dirent *e;
  tw[0] = 0;
  while ((e = readdir(d)) != 0 && !tw[0]) {
    if (e->d_name[0] == '.') continue;
    snprintf(k, sizeof k, "%s/%s", keep, e->d_name);
    DIR *s = opendir(k);
    struct dirent *g;
    while (s && (g = readdir(s)) != 0) {
      size_t L = strlen(g->d_name);
      if (L > 13 && !strcmp(g->d_name + L - 13, ".threads.wasm")) { snprintf(tw, sizeof tw, "%s/%s", k, g->d_name); break; }
    }
    if (s) closedir(s);
  }
  closedir(d);
  if (!tw[0]) return 0;
  snprintf(tmp, sizeof tmp, "%s.tmp.%ld", slot, (long) getpid());
  mkdirs(tmp);
  int ok = 1;
  snprintf(f, sizeof f, "%s/prog.threads.wasm", tmp);
  ok = ok && copy_file(tw, f);
  { char a[PATH_MAX + 700]; snprintf(a, sizeof a, "%s.tcb.json", tw);
    snprintf(f, sizeof f, "%s/prog.threads.wasm.tcb.json", tmp); ok = ok && copy_file(a, f);
    snprintf(a, sizeof a, "%.*s.threads.names", (int) (strlen(tw) - 13), tw);
    snprintf(f, sizeof f, "%s/prog.threads.names", tmp); if (exists(a)) copy_file(a, f); }
  char emb[PATH_MAX + 64];
  snprintf(emb, sizeof emb, "%s/out/vs-embed-native", self_aot);
  snprintf(f, sizeof f, "%s/embedder", tmp);
  ok = ok && access(emb, X_OK) == 0 && put_file(f, emb);
  /* the switches the compile reads, as this process has them (unset: empty) */
  static const char *keys[] = {"VS_CLJ_ROOTS", "VS_CLJS_ROOTS", "VS_LIB_ROOTS", "VS_GIT_ROOTS", "VS_HOST_ROOTS",
                               "VS_EVE_ROOT", "VS_AOT", "VS_LINK_CORE", "VS_UNRESOLVED", "VS_RELEASE_DELTAS",
                               "VALUESCRIPT_PATH", "VALUESCRIPT_CORE_PATH", 0};
  char envt[8192];
  size_t el = 0;
  for (int i = 0; keys[i] && ok; i++) {
    const char *v = getenv(keys[i]);
    if (v && strchr(v, '\n')) ok = 0;
    else el += (size_t) snprintf(envt + el, sizeof envt - el, "%s=%s\n", keys[i], v ? v : "");
    if (el >= sizeof envt) ok = 0;
  }
  snprintf(f, sizeof f, "%s/env", tmp);
  ok = ok && put_file(f, envt);
  /* what the compile read; a file absent here is not named (entry_certify hashes every one) */
  char cand[8][PATH_MAX + 96], paths[8 * (PATH_MAX + 98)], stats[8 * 4];
  const char *home = getenv("XDG_CACHE_HOME"), *h = getenv("HOME");
  snprintf(cand[0], sizeof cand[0], "%s/src/vs/kernel/wasm/valuescript.wasm", ROOT);
  snprintf(cand[1], sizeof cand[1], "%s/src/vs/kernel/wasm/valuescript-core.wasm", ROOT);
  snprintf(cand[2], sizeof cand[2], "%s/out/vs-load", self_aot);
  snprintf(cand[3], sizeof cand[3], "%s", emb);
  snprintf(cand[4], sizeof cand[4], "%s/scripts/eval-render.vs", ROOT);
  if (home && *home) snprintf(cand[5], sizeof cand[5], "%s/vs/release/delta.manifest", home);
  else snprintf(cand[5], sizeof cand[5], "%s/.cache/vs/release/delta.manifest", h ? h : "");
  size_t pl = 0, sl = 0;
  for (int i = 0; i < 6; i++) {
    if (!exists(cand[i])) continue;
    pl += (size_t) snprintf(paths + pl, sizeof paths - pl, "%s\n", cand[i]);
    sl += (size_t) snprintf(stats + sl, sizeof stats - sl, "-\n");
  }
  snprintf(f, sizeof f, "%s/paths", tmp);
  ok = ok && pl > 0 && put_file(f, paths);
  snprintf(f, sizeof f, "%s/stats", tmp);
  ok = ok && put_file(f, stats);
  { char *rav[] = {"rm", "-rf", (char *) slot, 0}; pid_t r; int rs;
    if (ok && posix_spawnp(&r, "rm", 0, 0, rav, environ) == 0) { while (waitpid(r, &rs, 0) < 0 && errno == EINTR) {} } }
  ok = ok && rename(tmp, slot) == 0;
  ok = ok && entry_certify(slot, head);   /* sources, stats (the files' signatures now) and commit, last */
  if (!ok) { char *rav[] = {"rm", "-rf", tmp, 0}; pid_t r; int rs;
    if (posix_spawnp(&r, "rm", 0, 0, rav, environ) == 0) { while (waitpid(r, &rs, 0) < 0 && errno == EINTR) {} } }
  return ok;
}
/* `commit` names this commit's build: built (`<sha>` alone) */
static int tier_built(const char *f, const char *head) {
  char c[160];
  return read_line(f, c, sizeof c) && !strncmp(c, head, 40) && !c[40];
}
/* THE -e COMPILE BEFORE THE ANSWER (John 2026-12-10, after his M5 ran fib 26 interpreted at 3.2 s while the tier-up
 * compiled it in the background, then 45 ms a run: "I no longer want to see a temporary period where things are
 * interpreted and slow like this … Instead, it just just make the user wait for the compile to finish, and then it goes
 * fast. Because it's only a few seconds."). A line with definitions and no standing entry has its definitions program
 * compiled here, in the foreground, before anything of it runs: this launcher again with the interpreters off and
 * VS_MESH_PRECOMPILE_ONLY (the module's native object built, the form not run), its threads module kept as THE -e
 * ENTRY (tier_entry_put); the caller then runs the entry, so the line's effects happen once, natively. The tier-up's
 * conditions hold (above): the pack's objects, the cap, one build on the machine at a time — a second launch waits on
 * the first's lock and then finds its entry — and no edit to a file the compile reads (COMPILE_READS). Where no entry
 * can be built (no objects, such an edit, the cap refused, three failures) the line runs interpreted and TIER_WHY says
 * why. 1 when this commit's entry was built. */
static int no_compiler(const char *outd);
#define NO_COMPILER "no wasmtime on this machine's PATH, and the C compiler runs on it. Install wasmtime 45.0.1 (https://wasmtime.dev)"
static int tier_build(int argc, char **argv, const char *head, const char *self_aot) {
  char slot[PATH_MAX + 128], dir[PATH_MAX + 192], f[PATH_MAX + 224], c[160], glock[PATH_MAX + 224], self[PATH_MAX + 32],
       objs[PATH_MAX + 64];
  int dd;
  long workers;
  const char *x = getenv("VS_E_TIER"), *re = getenv("VS_AOT_RETRY");
  int retry = re && !strcmp(re, "1");
  char emitter[1000], sig[17];
  if ((x && !strcmp(x, "0")) || !self_aot || !*self_aot) return 0;   /* the caller's own switch: nothing to say */
  char outd[PATH_MAX + 8];
  snprintf(outd, sizeof outd, "%s/out", self_aot);
  if (no_compiler(outd)) { LINE_WHY[0] = 0; tier_why(NO_COMPILER ", and they are compiled at the next run"); return 0; }
  if (!*head) { tier_why("%s is not a git checkout with a commit, and compiled code is kept by commit", ROOT); return 0; }
  if (!tier_host_dir(self_aot, objs, sizeof objs) && !(x && !strcmp(x, "1"))) {   /* no pack objects: no system compile */
    tier_why("this engine has no pack objects (%s), so compiling them would compile the whole core. `vs upgrade` installs the pack", objs);
    return 0;
  }
  if (eval_slot(argc, argv, slot, sizeof slot, &dd, &workers) < 0 || dd != argc) {
    tier_why("a line is compiled only without `--` arguments, on more than one thread and with the caches on "
             "(VS_WORKERS, VS_MAX_THREADS, VS_RUN_CACHE, VS_COMPILE_CACHE, VS_MESH_RUN_CACHE)");
    return 0;
  }
  const char *k = strrchr(slot, '/');
  if (!k) return 0;
  snprintf(dir, sizeof dir, "%.*s/run-e-tier%s", (int) (k - slot - 6), slot, k);   /* <home>/vs/run-e/<k> -> <home>/vs/run-e-tier/<k> */
  snprintf(glock, sizeof glock, "%.*s/run-e-tier/.lock", (int) (k - slot - 6), slot);
  snprintf(f, sizeof f, "%s/commit", dir);
  int was = tier_built(f, head);   /* built, yet the caller found no entry: built again */
  if (!tree_clean_now()) {   /* the compiled route keeps a certified entry only when what it read is HEAD's */
    char df[512];
    tier_dirty_file(df, sizeof df);
    tier_why("%s is edited, and compiled code is built from it. Commit the edit or undo it, and they are compiled at the next run",
             df[0] ? df : "a file of this tree");
    return 0;
  }
  tier_sig(self_aot, emitter, sizeof emitter, sig);
  if (!was && !retry && tier_done(f, head, sig, emitter, dir)) return 0;   /* refused, or out of tries, with what it still has */
  snprintf(self, sizeof self, "%s/out/vs", self_aot);
  if (!exists(self)) { tier_why("the engine's launcher is not at %s", self); return 0; }
  mkdirs(dir);
  int tty = isatty(2);
  double t0 = tier_now_ms();
  if (LINE_WHY[0]) { line_says_wait(); tty = 0; }
  if (tty) fprintf(stderr, "vs: compiling this line's definitions (once: a later line that uses them runs native) ...");
  fflush(stdout);
  fflush(stderr);
  pid_t pid = fork();
  if (pid < 0) { if (tty) fprintf(stderr, "\n"); tier_why("the compile did not start (%s)", strerror(errno)); return 0; }
  if (pid > 0) {
    int st = -1;
    while (waitpid(pid, &st, 0) < 0 && errno == EINTR) {}
    int ok = st >= 0 && WIFEXITED(st) && WEXITSTATUS(st) == 0;
    if (tty) {
      if (ok) fprintf(stderr, " done (%.1f s)\n", (tier_now_ms() - t0) / 1e3);
      else fprintf(stderr, " not built (%.1f s)\n", (tier_now_ms() - t0) / 1e3);
    }
    if (!ok) {   /* the reason is what the build recorded; a build stopped by a signal records nothing */
      tier_why("compiling them was stopped before it finished; the next run tries again; log: %s/log", dir);
      tier_done(f, head, sig, emitter, dir);
    }
    return ok;
  }
  int lk = tier_lock(glock, 1);   /* a build running on this machine: wait for it */
  if (lk < 0) _exit(1);
  fcntl(lk, F_SETFD, 0);   /* held across the build's children too: a builder killed alone leaves them holding it until they end */
  if (!was && tier_built(f, head)) _exit(0);   /* the build waited on was this one */
  if (!was && !retry && tier_done(f, head, sig, emitter, dir)) _exit(1);
  snprintf(f, sizeof f, "%s/log", dir);
  int log = open(f, O_WRONLY | O_CREAT | O_TRUNC, 0644), nul = open("/dev/null", O_RDWR);
  if (log < 0 || nul < 0) _exit(1);
  dup2(nul, 0);
  dup2(log, 1);
  dup2(log, 2);
  for (int i = 3; i < 1024; i++) if (i != log && i != lk) close(i);
  dprintf(log, "vs -e compile for %s, tree %s, cwd %s, pid %ld\n", head, ROOT, CWD, (long) getpid());
  dprintf(log, "translator: %s\n", emitter);
  setenv("VS_E_SNAP", "0", 1);
  setenv("VS_E_ANY", "0", 1);
  setenv("VS_E_TIER", "0", 1);
  setenv("VS_MESH_PRECOMPILE_ONLY", "1", 1);
  if (!getenv("VS_AOT_MAX_COMPILE")) setenv("VS_AOT_MAX_COMPILE", "64", 1);
  if (!getenv("VS_AOT_JOBS")) {   /* the user waits on it: half the CPUs, 1 to 6 (each clang.wasm holds its own memory) */
    long n = sysconf(_SC_NPROCESSORS_ONLN) / 2;
    char j[16];
    snprintf(j, sizeof j, "%ld", n < 1 ? 1 : n > 6 ? 6 : n);
    setenv("VS_AOT_JOBS", j, 1);
  }
  dprintf(log, "VS_AOT_MAX_COMPILE=%s VS_AOT_JOBS=%s pack objects %s\n", getenv("VS_AOT_MAX_COMPILE"), getenv("VS_AOT_JOBS"),
          objs);
  unsetenv("VS_E_FORM");
  unsetenv("VS_FRONT");
  char keep[PATH_MAX + 224];
  snprintf(keep, sizeof keep, "%s/keep", dir);
  { char *rav[] = {"rm", "-rf", keep, 0}; pid_t r; int rs;
    if (posix_spawnp(&r, "rm", 0, 0, rav, environ) == 0) { while (waitpid(r, &rs, 0) < 0 && errno == EINTR) {} } }
  setenv("VS_RUN_KEEP", keep, 1);   /* the front's mesh-exec copies the threads module it built here (run.vs) */
  pid_t b;
  int st = -1;
  double tb = tier_now_ms();
  if (posix_spawn(&b, self, 0, 0, argv, environ) == 0) { while (waitpid(b, &st, 0) < 0 && errno == EINTR) {} }
  int rc = st >= 0 && WIFEXITED(st) ? WEXITSTATUS(st) : st >= 0 && WIFSIGNALED(st) ? 128 + WTERMSIG(st) : -1;
  dprintf(log, "compiled route exit %d in %.0f ms\n", rc, tier_now_ms() - tb);
  /* how it ended: the log says whether vs-aot refused the cap, or a step was stopped by a signal */
  int refused = 0, killed = rc >= 128;
  { char *txt = slurp(f, 0);
    if (txt) {
      refused = strstr(txt, "VS_AOT_MAX_COMPILE:") != 0 || strstr(txt, "build exited 69") != 0;   /* the front reports the cap as its exit only */
      if (strstr(txt, "build exited 143") || strstr(txt, "build exited 137") || strstr(txt, "stopped by signal")) killed = 1;
      free(txt);
    } }
  if (rc == 0 && !tier_entry_put(keep, slot, self_aot, head)) {
    dprintf(log, "the compiled program was not kept as the -e entry (%s): counted as a failure\n", keep);
    rc = 1;
  }
  snprintf(f, sizeof f, "%s/commit", dir);
  if (rc == 0) snprintf(c, sizeof c, "%s\n", head);
  else if (refused) snprintf(c, sizeof c, "%s refused %s\n", head, sig);
  else if (killed) { dprintf(log, "stopped by a signal: not counted; the next run builds it again\n"); c[0] = 0; }
  else {
    char old[160], os[24] = "";
    int n = 0;
    if (!read_line(f, old, sizeof old) || strncmp(old, head, 40) || sscanf(old + 40, " failed %d %20s", &n, os) != 2 ||
        strcmp(os, sig) || n < 0)
      n = 0;   /* a failure with another translator, cap or disk is not this one's count */
    snprintf(c, sizeof c, "%s failed %d %s\n", head, n + 1, sig);
  }
  if (c[0]) put_file(f, c);
  else unlink(f);
  close(lk);
  _exit(rc == 0 ? 0 : 1);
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
  snap_key_deltas(&s, home);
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
  ok = ok && git_head(ROOT, now) && !strcmp(now, head) && tree_clean(SNAP_READS);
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

/* this engine out of the stub's way (renamed: a running executable can be renamed on every host, not always removed); `back`:
 * in its place again when the stub brought no other (a failed download left a clone with no engine until 2026-12-26) */
static void retire_engine(const char *outd, int back) {
  char from[PATH_MAX + 16], to[PATH_MAX + 32];
#ifdef _WIN32
  snprintf(from, sizeof from, "%s/vs.exe", outd);
  snprintf(to, sizeof to, "%s/vs.retired.exe", outd);
#else
  snprintf(from, sizeof from, "%s/vs", outd);
  snprintf(to, sizeof to, "%s/vs.retired", outd);
#endif
  if (back) { if (!exists(from)) rename(to, from); return; }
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
    /* no installed.edn: nothing was ever hydrated here (a fresh clone or a fresh cache), and `vs hydrate` is the step
     * that installs the pinned release (fetch + verify, no compile; docs/release/RELEASE-MODEL.md). `vs upgrade` also
     * replaces the engine pack, which a fresh clone has just fetched (MEASURED 2026-12-13, a fresh clone's first
     * launch told the user "newer … `vs upgrade` moves up" with nothing installed). */
    if (!same && !exists(inst))
      fprintf(stderr, "vs: no records release is installed yet; `vs hydrate` installs the one this tree pins (fetch + "
                      "verify, no compile)\n");
    else if (!same)
      fprintf(stderr, "vs: this tree pins a newer records release than the installed one; `vs upgrade` moves up (fetch + "
                      "verify, no compile)\n");
    mkdirs(vc);
    put_file(noticed, "");
  }
}

/* one step of THE PREPARE: this engine run with `av`, `in` on its stdin, its output dropped, the environment this
 * process's without VS_UPGRADE and with `set` (NAME=VALUE strings) added. Waited for: its exit, which is not the install's. */
static int prepare_step(const char *self, char *const av[], const char *in, const char *const set[]) {
  size_t ne = 0, ns = 0;
  while (environ[ne]) ne++;
  while (set[ns]) ns++;
  char **env = calloc(ne + ns + 1, sizeof *env);
  if (!env) return -1;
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
  int st = -1;
  if (r == 0) while (waitpid(pid, &st, 0) < 0 && errno == EINTR) {}
  return r == 0 && WIFEXITED(st) ? WEXITSTATUS(st) : -1;
}

/* A NEW ENGINE IS TRIED BEFORE IT IS USED. Nothing looked at what the steps of THE PREPARE below answered, so a pack whose
 * translator crashed was "done" (MEASURED 2026-12-26, a pack broken on purpose), and the first new function was where a
 * person found out: on a Mac above all, whose pack is made on Linux and tried by nobody. The first launch after an unpack
 * translates and runs one small program, test/tried.wat: by the interpreter before anything else, and as native code once the
 * C compiler of the prepare stands ready (none is fetched or waited for here). It is a part of THE PREPARE and never of a
 * launch after it: the compiled half of an install's (`vs --version`, `vs hydrate`) or an upgrade's only, so that a line run
 * straight after an unpack waits for the interpreted half alone (prepare_once). MEASURED 2026-12-26 on a loaded Linux box,
 * a whole first launch that finds its evaluator made: 43 and 76 ms, 125 and 159 ms with the compiled half. The right
 * answer leaves out/worked, the commit it was right at. A wrong one, or a program that dies, ends the launch before anything
 * is prepared or moved up; the next launch tries again. The way back is the version before, whose pack is still in the
 * download cache: its engine cannot serve this tree's sources (engine_stale), so none is put back here. It is no answer on
 * the engine when the program could not be written, or the compile itself failed (a machine without a linker): that is said
 * where it happens. VS_ENGINE_CHECK=0 goes on without it. */
static const char TRIED[] =
    "\x00\x61\x73\x6d\x01\x00\x00\x00\x01\x11\x03\x60\x01\x7f\x01\x7f\x60\x04\x7f\x7f\x7f\x7f\x01\x7f\x60\x00\x00\x02"
    "\x23\x01\x16\x77\x61\x73\x69\x5f\x73\x6e\x61\x70\x73\x68\x6f\x74\x5f\x70\x72\x65\x76\x69\x65\x77\x31\x08\x66\x64"
    "\x5f\x77\x72\x69\x74\x65\x00\x01\x03\x03\x02\x00\x02\x04\x04\x01\x70\x00\x01\x05\x03\x01\x00\x01\x07\x13\x02\x06"
    "\x6d\x65\x6d\x6f\x72\x79\x02\x00\x06\x5f\x73\x74\x61\x72\x74\x00\x02\x09\x07\x01\x00\x41\x00\x0b\x01\x01\x0a\x80"
    "\x01\x02\x1f\x00\x20\x00\x41\x02\x49\x04\x7f\x20\x00\x05\x20\x00\x41\x01\x6b\x41\x00\x11\x00\x00\x20\x00\x41\x02"
    "\x6b\x10\x01\x6a\x0b\x0b\x5e\x02\x01\x7e\x01\x7f\x41\x14\x10\x01\xad\x42\xc3\x84\x3d\x7e\x21\x00\x41\x3f\x21\x01"
    "\x20\x01\x41\x0a\x3a\x00\x00\x03\x40\x20\x01\x41\x01\x6b\x21\x01\x20\x01\x41\x30\x20\x00\x42\x0a\x82\xa7\x6a\x3a"
    "\x00\x00\x20\x00\x42\x0a\x80\x22\x00\x42\x00\x52\x0d\x00\x0b\x41\x00\x20\x01\x36\x02\x00\x41\x04\x41\xc0\x00\x20"
    "\x01\x6b\x36\x02\x00\x41\x01\x41\x00\x41\x01\x41\x08\x10\x00\x1a\x0b";
#define TRIED_ANSWER "6765020295\n"
/* the commit the last pull, merge or checkout moved HEAD from: the version before, where no engine left its out/worked */
static int head_before(const char *root, char out[41]) {
  char p[PATH_MAX * 2], line[1024], last[1024] = "", now[41], *m;
  snprintf(p, sizeof p, "%s/.git/logs/HEAD", root);
  FILE *f = fopen(p, "r");
  while (f && fgets(line, sizeof line, f)) if (strchr(line, '\n')) memcpy(last, line, sizeof last);
  if (f) fclose(f);
  if (!(m = strchr(last, '\t')) || (strncmp(m + 1, "pull", 4) && strncmp(m + 1, "merge ", 6) && strncmp(m + 1, "checkout: ", 10))) return 0;
  last[40] = 0;
  if (!is_sha(last) || !git_head(root, now) || !strcmp(now, last)) return 0;
  memcpy(out, last, 41);
  return 1;
}
/* what one step answered, against the right one: 1 right, 0 wrong and why */
static int tried_right(const char *what, int rc, const char *o, size_t on, const char *err, size_t en, char *why, size_t n) {
  const char *nl = err && en ? memchr(err, '\n', en) : 0;
  if (rc == 0 && on == strlen(TRIED_ANSWER) && !memcmp(o, TRIED_ANSWER, on)) return 1;
  if (rc < 0) snprintf(why, n, "%s could not be started", what);
  else if (rc >= 128) snprintf(why, n, "%s died of signal %d", what, rc - 128);
  else if (rc == 0) snprintf(why, n, "%s gave a wrong answer", what);
  else snprintf(why, n, "%s failed (exit %d): %.*s", what, rc, (int) (nl ? nl - err : (long) en), en ? err : "");
  return 0;
}
/* TRY_IR: translated and interpreted, before anything is prepared; TRY_CC: compiled, once THE PREPARE has got the compiler;
 * TRY_DONE: that half left out. The last two write out/worked. */
enum { TRY_IR, TRY_CC, TRY_DONE };
static void engine_tried(const char *outd, int half) {
  char dir[PATH_MAX + 32], m[PATH_MAX + 64], aot[PATH_MAX + 32], interp[PATH_MAX + 32], p[PATH_MAX * 2], worked[PATH_MAX + 32],
       why[512], head[41] = "", *keep, *o = 0, *e = 0;
  const char *off = getenv("VS_ENGINE_CHECK"), *was = getenv("VS_AOT_CACHE"), *nc = getenv("VS_AOT_NO_COMPILE");
  size_t on = 0, en = 0;
  snprintf(p, sizeof p, "%s/pin.unpacked", outd);
  snprintf(worked, sizeof worked, "%s/worked", outd);
  if ((off && !strcmp(off, "0")) || !newer(p, worked)) return;   /* once per unpacked pack */
  snprintf(aot, sizeof aot, "%s/vs-aot", outd);
  snprintf(interp, sizeof interp, "%s/vs-interp", outd);
  snprintf(dir, sizeof dir, "%s/tried.%ld", outd, (long) getpid());
  snprintf(m, sizeof m, "%s/tried.wasm", dir);
  if (access(aot, X_OK) != 0 || access(interp, X_OK) != 0 || mkdir(dir, 0755) != 0) return;
  FILE *f = fopen(m, "wb");
  int ok = f && fwrite(TRIED, 1, sizeof TRIED - 1, f) == sizeof TRIED - 1, rc;
  if (f && fclose(f) != 0) ok = 0;
  if (!ok) { rm_tree(dir); return; }
  keep = was ? strdup(was) : 0;
  setenv("VS_AOT_CACHE", dir, 1);   /* nothing kept from before answers for this engine, and nothing of this is kept */
  if (half != TRY_IR) {
    char *cv[] = {aot, "--cc-ready", 0}, *nv[] = {aot, m, 0};
    if (half == TRY_CC && !(nc && *nc && strcmp(nc, "0")) && snap_spawn(cv, 0, -1, &o, &on, &e, &en) == 0) {
      free(o); free(e); o = e = 0; on = en = 0;
      rc = snap_spawn(nv, 0, -1, &o, &on, &e, &en);
      if (rc == 0 || rc >= 128) ok = tried_right("a program it compiled", rc, o, on, e, en, why, sizeof why);
    }
  } else {
    char *iv[] = {aot, "--ir", m, 0}, *rv[] = {interp, p, "tried", 0};
    rc = snap_spawn(iv, 0, -1, &o, &on, &e, &en);
    const char *nl = rc == 0 ? memchr(o, '\n', on) : 0;
    if (nl && (size_t) (nl - o) < sizeof p) {
      snprintf(p, sizeof p, "%.*s", (int) (nl - o), o);
      free(o); free(e); o = e = 0; on = en = 0;
      rc = snap_spawn(rv, 0, -1, &o, &on, &e, &en);
      ok = tried_right("a program it interpreted", rc, o, on, e, en, why, sizeof why);
    } else ok = tried_right("its translator", rc, o, on, e, en, why, sizeof why);
  }
  free(o); free(e);
  if (keep) setenv("VS_AOT_CACHE", keep, 1); else unsetenv("VS_AOT_CACHE");
  free(keep);
  rm_tree(dir);
  snprintf(m, sizeof m, "%s/../../../..", outd);
  if (ok) {
    if (!git_head(m, head)) head[0] = 0;   /* an install that is no git checkout: the stamp alone */
    if (half != TRY_IR) put_file(worked, head);
    return;
  }
  if (half == TRY_CC) {   /* that step comes after out/prepared (prepare): without this the next launch would try nothing */
    snprintf(p, sizeof p, "%s/prepared", outd);
    unlink(p);
  }
  f = fopen(worked, "r");
  if ((!f || fscanf(f, "%40s", head) != 1) && !head_before(m, head)) head[0] = 0;
  if (f) fclose(f);
  fprintf(stderr, "vs: this version's engine does not work on this machine: %s. No code of yours was run with it.\n", why);
  if (head[0]) fprintf(stderr, "vs: `git checkout %.12s` goes back to the version before, its engine from the download cache; "
                               "VS_ENGINE_CHECK=0 goes on without this check\n", head);
  else fprintf(stderr, "vs: `git checkout` of the version you had before (`git reflog` names it) goes back to its engine; "
                       "VS_ENGINE=wasmtime runs the interpreter; VS_ENGINE_CHECK=0 goes on without this check\n");
  exit(69);
}

/* THE INSTALL LEAVES EVERY COMMAND HOT (John 2026-12-07, said four times: "stop forcing users to compile what can already
 * be pre-compiled, other than the expression or file itself, before they try on the first time"; 2026-12-08: "The
 * upgrade should show the progress of the upgrade. When the upgrade is shown to be complete, _all_ fucking `vs ...` calls
 * should be going at full speed."). Once per unpacked pack (out/prepared older than out/pin.unpacked, fetch.sh's
 * stamp; per command since 2026-12-13, prepare_once below) and at the end of `vs upgrade`, in the foreground with a line per step, everything a later launch would
 * otherwise build behind the user's back: the -e evaluator (snap_kick under VS_E_SNAP_SYNC=1; and unit_image, the one a line's
 * definitions are compiled against), the C compiler, and the REPL's entry and
 * start image (repl_snap_kick under VS_REPL_SNAP_SYNC=2, twice: the first writes them, the second starts from both, as a
 * user's first start will). Made from the pack's own modules and objects; nothing compiled. bin/vs's vs_prepare (Agent
 * C, disp-1207/c-first-run) until it moved here with the rest of the launcher's work. */
#define PREP_E 1      /* the -e evaluator: stamp out/prepared */
#define PREP_REPL 2   /* the REPL's entry and start image: stamp out/prepared-repl */
#define PREP_CC 4     /* with PREP_E: the new engine's compiled half tried too (engine_tried) */
static void step_broken(int sig) { (void) sig; }
/* no C compiler can run here: none is precompiled for this install, and clang's module needs wasmtime (cc-wasm-boot --ready 4) */
static int no_compiler(const char *outd) {
  char aot[PATH_MAX + 32], boot[PATH_MAX + 32];
  snprintf(aot, sizeof aot, "%s/vs-aot", outd);
  snprintf(boot, sizeof boot, "%s/cc-wasm-boot", outd);
  char *av[] = {aot, "--cc-ready", 0}, *bv[] = {boot, "--ready", 0};
  const char *set[] = {0};
  return access(boot, X_OK) == 0 && prepare_step(aot, av, 0, set) != 0 && prepare_step(boot, bv, 0, set) == 4;
}
static void prepare(const char *outd, int what) {
  char self[PATH_MAX + 16], stamp[PATH_MAX + 32], rstamp[PATH_MAX + 32];
  snprintf(self, sizeof self, "%s/vs", outd);
  snprintf(stamp, sizeof stamp, "%s/prepared", outd);
  snprintf(rstamp, sizeof rstamp, "%s/prepared-repl", outd);
  int n = ((what & PREP_E) != 0) + ((what & PREP_REPL) != 0), k = 0, cc = 0;   /* cc: 0 nothing to do, 1 fetched, 3 compiled here */
  char boot[PATH_MAX + 32], aot[PATH_MAX + 32];
  snprintf(boot, sizeof boot, "%s/cc-wasm-boot", outd);
  snprintf(aot, sizeof aot, "%s/vs-aot", outd);
  if ((what & PREP_E) && access(boot, X_OK) == 0) {
    char *av[] = {aot, "--cc-ready", 0}, *bv[] = {boot, "--ready", 0};
    const char *set[] = {0};
    if (prepare_step(aot, av, 0, set) != 0) cc = prepare_step(boot, bv, 0, set);
    /* 3: there is no precompiled one (pin.h CC_WASM_KIT_COMMIT "none"), so clang is compiled on this machine, about a minute.
     * `vs upgrade` does it: the one command that is waited for, and whose end leaves every other at full speed. A first
     * launch does not: its line may define nothing, and a line that does says that it waits (vs-unit.c). */
    if (cc != 1 && !(cc == 3 && (what & PREP_CC) && (what & PREP_REPL))) cc = 0;
    n += cc != 0;
  }
  if (what == PREP_REPL) fprintf(stderr, "vs: preparing the REPL (once per install or upgrade; nothing is compiled)\n");
  else fprintf(stderr, "vs: preparing this install (once per install or upgrade%s)\n", cc == 3 ? "" : "; nothing is compiled");
  const char *es = getenv("VS_E_SNAP");
  if ((what & PREP_E) && (!es || strcmp(es, "0") != 0)) {
    time_t t0 = time(0);
    fprintf(stderr, "vs:   %d/%d `vs -e` evaluator ... ", ++k, n);
    char *av[] = {self, "-e", "(+ 1 2)", 0};
    const char *set[] = {"VS_E_SNAP_SYNC=1", "VS_E_TIER=0", 0};
    prepare_step(self, av, 0, set);
    fprintf(stderr, "done (%ld s)\n", (long) (time(0) - t0));
  }
  if (what & PREP_E) {
    if (!(what & PREP_CC)) engine_tried(outd, TRY_DONE);
    put_file(stamp, "");
  }
  if (what & PREP_REPL) {
    time_t t1 = time(0);
    fprintf(stderr, "vs:   %d/%d `vs` REPL start ... ", ++k, n);
    char *av[] = {self, 0};
    const char *set[] = {"VS_REPL_SNAP_SYNC=2", 0};
    prepare_step(self, av, ":exit\n", set);
    prepare_step(self, av, ":exit\n", set);
    fprintf(stderr, "done (%ld s)\n", (long) (time(0) - t1));
    put_file(rstamp, "");
  }
  if (cc) {
    /* THE C COMPILER (cc-wasm-boot.c THE KIT; without one, clang's module compiled here): left to the first new function, that
     * function waited for it (MEASURED 2026-12-25: 78 s, clang fetched and compiled twice). It is the last step, with every
     * stamp written: broken off (^C ends the step, not the upgrade) or failed, the install is whole, and the first new function
     * does it and says so. */
    time_t t0 = time(0);
    fprintf(stderr, "vs:   %d/%d the C compiler a new function is compiled with (%s) ... ", ++k, n,
            cc == 3 ? "compiled here, once on this machine: a minute or more" : "one download");
    char *av[] = {boot, cc == 3 ? "--version" : "--prepare", 0};   /* a run of it fetches it and compiles it */
    const char *set[] = {0};
    void (*was)(int) = signal(SIGINT, step_broken);   /* a handler, not SIG_IGN: the step's own program starts with the default */
    int ok = prepare_step(boot, av, 0, set) == 0;
    signal(SIGINT, was);
    fprintf(stderr, "%s (%ld s)\n", ok ? "done" : "NOT done: the first new function does it, and waits for it", (long) (time(0) - t0));
  }
  if ((what & PREP_E) && (what & PREP_CC)) engine_tried(outd, TRY_CC);   /* after the compiler, which it compiles with */
}

/* is this launch the REPL: `vs` alone, or `vs repl` / -r / --repl (vs.main's spellings) */
static int repl_launch(int argc, char **argv) {
  if (argc <= 1) return 1;
  const char *a = argv[1];
  return !strcmp(a, "repl") || !strcmp(a, "-r") || !strcmp(a, "--repl");
}

/* is this launch an install's own, with no line of the user's waiting: `vs --version` (docs/release/mac-seat.sh), `vs hydrate` (README) */
static int install_launch(int argc, char **argv) {
  const char *a = argc > 1 ? argv[1] : "";
  return !strcmp(a, "--version") || !strcmp(a, "-V") || !strcmp(a, "hydrate");
}

/* A PACK UNPACKED SINCE THE LAST PREPARE (a fresh clone's first launch) prepares what THIS command runs on, and nothing
 * else (John via the coordinator, 2026-12-13: the first `vs -e` spent 31.5 s of its 70.0 s baking the REPL's two images,
 * MEASURED on a fresh clone at 3298335813a): the REPL on the REPL's first launch, the -e evaluator on any other.
 * `vs upgrade` still prepares both (the upgrade leaves every command hot, John 2026-12-08). The guard is
 * aot/test/prepare-lazy.c. */
static void prepare_once(const char *outd, int argc, char **argv) {
  char unp[PATH_MAX + 32], stamp[PATH_MAX + 32];
  int repl = repl_launch(argc, argv);
  snprintf(unp, sizeof unp, "%s/pin.unpacked", outd);
  snprintf(stamp, sizeof stamp, "%s/%s", outd, repl ? "prepared-repl" : "prepared");
  if (exists(unp) && newer(unp, stamp)) {
    engine_tried(outd, TRY_IR);
    prepare(outd, repl ? PREP_REPL : PREP_E | (install_launch(argc, argv) ? PREP_CC : 0));
  }
}

/* `vs upgrade [<command…>]` (John, 2026-12-04: the one explicit upgrade): this engine is retired and the stub fetches
 * the pinned pack in its place (no compile), then — on the new engine, VS_UPGRADE_FETCHED marking the second pass — the
 * records release moves up when the tree pins one (`vs hydrate`, the front's), and the command runs under VS_UPGRADE=1
 * (the front rebuilt from this tree's sources); with no command, --version proves the upgrade. The argv to go on with,
 * or no return. */
static char **upgrade(const char *root, const char *outd, int *argc, char **argv) {
  if (!getenv("VS_UPGRADE_FETCHED")) {
    setenv("VS_UPGRADE_FETCHED", "1", 1);
    retire_engine(outd, 0);
    int rc = relaunch(*argc, argv);
    retire_engine(outd, 1);
    exit(rc);
  }
  unsetenv("VS_UPGRADE_FETCHED");
  engine_tried(outd, TRY_IR);   /* before the records release moves up and the front is rebuilt */
  setenv("VS_UPGRADE", "1", 1);
  char rel[PATH_MAX + 32];
  snprintf(rel, sizeof rel, "%s/release/RELEASE.edn", root);
  if (exists(rel)) {
    char self[PATH_MAX + 16];
    snprintf(self, sizeof self, "%s/vs", outd);
    char *av[] = {self, "hydrate", 0};
    pid_t pid;
    /* the release moves up on the INSTALLED front (THE PACK'S OWN FRONT above): a front delta's native object is in
     * the release this hydrate lays, so the new seed is adopted only after it, by --version under VS_UPGRADE below */
    unsetenv("VS_UPGRADE");
    setenv("VS_UPGRADE_HYDRATE", "1", 1);
    int r = posix_spawn(&pid, self, 0, 0, av, environ), st = 1;
    if (r == 0) while (waitpid(pid, &st, 0) < 0 && errno == EINTR) {}
    unsetenv("VS_UPGRADE_HYDRATE");
    setenv("VS_UPGRADE", "1", 1);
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
  prepare(outd, PREP_E | PREP_CC | PREP_REPL);
  if (no_compiler(outd)) fprintf(stderr, "vs: upgrade complete, but a function you define in `vs -e` runs interpreted, which is slow: " NO_COMPILER ", and it is compiled\n");
  else fprintf(stderr, "vs: upgrade complete: every `vs` command is ready\n");
  if (*argc <= 2) exit(0);
  argv[1] = argv[0];
  *argc -= 1;
  return argv + 1;
}

int main(int argc, char **argv) {
#ifdef _WIN32
  win_mark(0);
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
                        "cut a new pack with toolchain/engine-prebuilt/build-and-pack.sh and pin it (toolchain/engine-prebuilt/PIN.md); "
                        "VS_ENGINE=wasmtime runs the interpreter\n");
        return 69;
      }
      fprintf(stderr, "vs: fetching this tree's pinned prebuilt engine (no compile)\n");
      setenv("VS_REFETCHED", "1", 1);
      retire_engine(outd, 0);
      return relaunch(argc, argv);
    }
    unsetenv("VS_REFETCHED");
    if (*LAUNCHER) {
      launch_notices(root, outd);
      if (!getenv("VS_UPGRADE")) prepare_once(outd, argc, argv);
    }
  }
#ifdef _WIN32
  win_mark(1);
#endif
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
  /* THE -e LINE BY DEFINITION (e_split): the interpreters take the line as typed (iav); the entry, the tier-up and the
   * front's compiled route take the definitions program, its rest in VS_E_REST. A line with no definition is never
   * tiered up. */
  char **iav = argv;
#ifndef _WIN32
  enum { UNIT_DEFS = 64 };
  char *eprog = 0, *erest = 0, *edef[UNIT_DEFS];
  int nedef = 0;
  if (argc >= 3 && (!strcmp(argv[1], "-e") || !strcmp(argv[1], "--eval")) && !getenv("VS_E_REST") &&
      e_split(argv[2], &eprog, &erest, edef, UNIT_DEFS, &nedef)) {
    char **eav = malloc(sizeof(char *) * (size_t) (argc + 1));
    if (eav) {
      memcpy(eav, argv, sizeof(char *) * (size_t) (argc + 1));
      eav[2] = eprog;
      setenv("VS_E_REST", erest, 1);
      argv = eav;
    }
  }
#endif
  int edefs = argv != iav;
#ifndef _WIN32
  /* a standing -e entry, this commit's snap, or the packed eval-any: all before any front work, so a fresh
   * clone's first -e does not compile attach-sourcemap or the form's e / e.threads (MEASURED 114 s before) */
  unit_prepare(self_aot);
  for (int pass = 0; pass < 2; pass++) {   /* pass 1: after tier_build wrote this line's entry */
    int erc;
    char seed0[PATH_MAX + 32];
    snprintf(seed0, sizeof seed0, "%s/src/vs/main/front.wasm", ROOT);
    if (exists(seed0) && (erc = eval_fast(seed0, argc, argv, head, 0)) >= 0) {
      if (*head) snap_kick(argc, iav, head, self_aot);
      return erc;
    }
    /* THE -e TIER-UP's entry (and any entry the cached front kept): its env names the tree's cached front
     * (<cache>/front/<tree>/front.wasm), not the seed, so the seed's test above misses it — and the interpreters below
     * answered first, so a form compiled for this commit still ran interpreted (MEASURED 2026-12-06, the box: the
     * tier-up's certified entry stood and fib 24 ran 2.4 s interpreted, every run). This commit's entry, certified,
     * is run here, before any interpreter — eval_fast's law: this commit's entry by a stat a file; an earlier commit's
     * adopted only when its sources hash the same and the tree is clean (so a pull keeps a compiled form compiled). */
    if (!front || !*front) {
      char cf[PATH_MAX * 2 + 64], rr[PATH_MAX];
      cache_root(cache, sizeof cache);
      if (*head && realpath(ROOT, rr)) {
        for (char *c = rr; *c; c++) if (*c == '/') *c = '%';
        snprintf(cf, sizeof cf, "%s/front/%s/front.wasm", cache, rr);
        if (exists(cf) && (erc = eval_fast(cf, argc, argv, head, 1)) >= 0) {
          snap_kick(argc, iav, head, self_aot);
          return erc;
        }
      }
    }
    /* no entry for a line with definitions: each compiled alone and the line answered (unit_answer) … */
    if (pass == 0 && edefs && (erc = unit_answer(argc, argv, edef, nedef, self_aot)) >= 0) {
      if (*head) snap_kick(argc, iav, head, self_aot);
      return erc;
    }
    /* … or, for a line it does not take, compiled as a program while the user waits, then run native (tier_build) */
    if (pass == 0 && edefs && tier_build(argc, argv, head, self_aot)) continue;
    if (pass == 1) tier_why("they were compiled, and the compiled code did not run here");
    if (edefs && TIER_WHY[0]) fprintf(stderr, "vs: this line's definitions run interpreted, which is slow: %s.\n", TIER_WHY);
    if ((erc = snap_run(argc, iav, head, self_aot)) >= 0) return erc;
    if ((erc = eval_any_run(argc, iav, self_aot)) >= 0) {
      if (*head) snap_kick(argc, iav, head, self_aot);
      return erc;
    }
    if (argc >= 3) line_says_wait();
    break;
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
     * construction and its sources are not hashed (the 28-file hash every launch paid); THE -e ENTRY certified for
     * this commit runs here, before any front work. HEAD moved (or a dirty stamp): the front's own refresh below —
     * the cached, old front builds the new one — then the stamp is written for this commit. */
    snprintf(stamp, sizeof stamp, "%s/commit", dir);
    int stamped = *head && read_line(stamp, sv, sizeof sv) && !strncmp(sv, head, 40);   /* this commit's, clean or not */
    if (stamped && !strcmp(sv, head) && exists(cur)) {
      int rc = eval_commit(cur, argc, argv, head);
#ifndef _WIN32
      if (rc >= 0) { snap_kick(argc, iav, head, self_aot); return rc; }   /* a kept form: the snapshot still built for the next */
#else
      if (rc >= 0) return rc;
#endif
#ifndef _WIN32
      /* THE -e SNAPSHOT: an unseen form, this commit's image (a line with definitions was compiled above, tier_build) */
      if ((rc = snap_run(argc, iav, head, self_aot)) >= 0) return rc;
#endif
      clean = 1;
    }
    mkdirs(dir);
    if (!exists(cur) && tree_clean_now() && pack_front_install(dir, self_aot))
      fprintf(stderr, "vs: the front is this engine pack's own (%s/prebuilt/front)\n", self_aot);
    /* UPGRADES ARE EXPLICIT (John, 2026-12-04: "It should not go into full compile mode unless I ask for a
     * full compile… make upgrades explicit"): a cached front whose sources no longer match a CLEAN tree is
     * the installed front — a pull never rebuilds it, and the committed seed is not adopted over it. The
     * launch runs the standing front and says an upgrade is available; VS_UPGRADE=1 (bin/vs upgrade) takes
     * the rebuild path below. A dirty tree keeps the old behavior: the edit is the developer's own, and the
     * front rebuilds for it. No commit stamp is written on a fallback launch, so the state stays honest. */
    int front_fallback = 0;
    if (!clean && exists(cur) && !manifest_current(man) && !upgrade_requested() && tree_clean_now()) {
      if (!getenv("VS_UPGRADE_HYDRATE"))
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
      clean = tree_clean(COMPILE_READS);
      char t[96];
      snprintf(t, sizeof t, "%s%s\n", head, clean ? "" : " dirty");
      put_file(stamp, t);
    }
    front = cur;
  }
  if (!exists(front)) die(74, "no front", front);
#ifdef _WIN32
  win_mark(2);
#else
  repl_fast(front, argc, head, self_aot);   /* THE REPL ENTRY: `vs` alone, its entry standing, is the REPL's host from here */
#endif
  { int rc = eval_fast(front, argc, argv, head, clean);   /* THE -e ENTRY: a standing one runs here */
#ifndef _WIN32
    if (rc >= 0 && clean) snap_kick(argc, iav, head, self_aot);
#endif
    if (rc >= 0) return rc; }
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
  {
    /* a miss of THE -e ENTRY on a clean tree: the front runs as a child, and the entry it kept is certified for this
     * commit after it (exec would leave nobody to do it, and the next launch would pay the stats) */
    char ed[PATH_MAX + 128];
    int edd;
    long ew;
#ifdef _WIN32
    if (getenv("VS_MESH_TIME")) fprintf(stderr, "vs: -e: the front's own -e (head %d clean %d): %s\n", *head != 0, clean, *head && clean ? "a child, certified after" : "exec");
#endif
    if (*head && clean && eval_slot(argc, argv, ed, sizeof ed, &edd, &ew) == 0) {
      pid_t pid;
      int r = posix_spawn(&pid, AOT, 0, 0, av, environ);
      if (r != 0) die(74, AOT, strerror(r));
      int st;
      while (waitpid(pid, &st, 0) < 0 && errno == EINTR) {}
      int rc = WIFEXITED(st) ? WEXITSTATUS(st) : 128 + WTERMSIG(st);
      eval_certify_after(front, argc, argv, head);
#ifndef _WIN32
      snap_kick(argc, iav, head, self_aot);   /* this commit's snapshot, built in the background for the next form (after
                                                 * the front's own work: a first launch builds the front's object first) */
#endif
      return rc;
    }
  }
  execv(AOT, av);
  die(74, AOT, strerror(errno));
  return 74;
}
