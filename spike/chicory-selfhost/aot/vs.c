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
 * THE FRONT KEEPS ITSELF CURRENT, as the builder does: the front is compiled by a front. <cache>/front/<source key>/ (main: front_key) holds the
 * current one (front.wasm, its front.names) and its manifest (front.sources: `<sha256> <path>` for every source its
 * compile composed — `vs compile <entry> --print-sources`, the front's own answer). A launch hashes those files; all
 * equal, the cached front runs. Any differing (or no cached front), the front is rebuilt by the cached front — or, the
 * first time, by the committed seed <tree>/src/vs/main/front.wasm — with `vs compile <entry> -o …`, under a lock
 * (<cache>/front/lock), published by rename, its manifest last. The seed need only be able to compile the entry; it
 * is never run once a cached front exists.
 *
 * The tree: $VSROOT, else the one this executable was built from (-DVS_ROOT, aot/build.c). $VS_FRONT names a front
 * to run as is (no manifest, no rebuild). The cache: vs-aot's ($VS_AOT_CACHE, else $XDG_CACHE_HOME/vs/aot, else
 * $HOME/.cache/vs/aot).
 */
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <signal.h>
#include <spawn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>
#include "sha256.h"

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
static void die(int code, const char *what, const char *detail) {
  fprintf(stderr, "vs: %s%s%s\n", what, detail ? ": " : "", detail ? detail : "");
  exit(code);
}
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
static int manifest_current(const char *manifest) {
  FILE *f = fopen(manifest, "r");
  char line[PATH_MAX + 80], hex[65], path[PATH_MAX * 2];
  int n = 0, ok = 1;
  size_t rl = strlen(ROOT);
  if (!f) return 0;
  while (ok && fgets(line, sizeof line, f)) {
    line[strcspn(line, "\n")] = 0;
    if (strlen(line) < 66 || line[64] != ' ') { ok = 0; break; }
    /* a path under the tree is written relative (manifest_write), so trees with the same sources share one front;
     * an absolute one must still be this tree's */
    if (line[65] != '/') snprintf(path, sizeof path, "%s/%s", ROOT, line + 65);
    else if (strncmp(line + 65, ROOT, rl) || line[65 + rl] != '/') { ok = 0; break; }
    else snprintf(path, sizeof path, "%s", line + 65);
    if (!sha_file(path, hex) || strncmp(hex, line, 64)) ok = 0;
    n++;
  }
  fclose(f);
  return ok && n > 0;
}

/* <cache>/front/<key>: the front's directory for this tree's front sources (see main) */
static void front_key(char *dir, size_t n, const char *cache) {
  char sman[PATH_MAX + 32], line[PATH_MAX + 80], path[PATH_MAX * 2], hex[65];
  sha256 s;
  int k = 0;
  snprintf(sman, sizeof sman, "%s/src/vs/main/front.sources", ROOT);
  FILE *f = fopen(sman, "r");
  sha_init(&s);
  sha_update(&s, "vs-front-key-v1\n", 16);
  while (f && fgets(line, sizeof line, f)) {
    line[strcspn(line, "\n")] = 0;
    if (strlen(line) < 66 || line[64] != ' ' || line[65] == '/') continue;
    snprintf(path, sizeof path, "%s/%s", ROOT, line + 65);
    if (!sha_file(path, hex)) snprintf(hex, sizeof hex, "-");
    sha_update(&s, hex, strlen(hex));
    sha_update(&s, " ", 1);
    sha_update(&s, line + 65, strlen(line + 65));
    sha_update(&s, "\n", 1);
    k++;
  }
  if (f) fclose(f);
  if (k) { sha_hex(&s, hex); snprintf(dir, n, "%s/front/%.16s", cache, hex); return; }
  unsigned long long h = 1469598103934665603ULL;
  for (const char *c = ROOT; *c; c++) { h ^= (unsigned char) *c; h *= 1099511628211ULL; }
  snprintf(dir, n, "%s/front/%016llx", cache, h);
}

/* the manifest of the sources listed one per line in `list` (the front's --print-sources answer) */
static int manifest_write(const char *list, const char *manifest) {
  FILE *in = fopen(list, "r"), *out = fopen(manifest, "w");
  char line[PATH_MAX + 8], hex[65];
  int n = 0, ok = in && out;
  while (ok && fgets(line, sizeof line, in)) {
    line[strcspn(line, "\n")] = 0;
    if (!*line) continue;
    if (line[0] != '/' || !sha_file(line, hex)) { fprintf(stderr, "vs: the front's source %s cannot be read\n", line); ok = 0; break; }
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

/* THE CURRENT SEED IS THE FRONT: a cache with no front adopts the committed seed <tree>/src/vs/main/front.wasm when
 * its committed manifest <tree>/src/vs/main/front.sources (`<sha256> <path under the tree>` a line, the seed's own
 * front.sources with the tree's prefix taken off) still holds for every source — the seed, rebuilt, is itself (a
 * fixed point: the front rebuilt by a current seed is byte-identical to it). MEASURED before (2026-11-25, 4-core box,
 * fresh VS_AOT_CACHE / XDG_CACHE_HOME at c9b96f20b4): `vs --help` on a fresh cache rebuilt the front from the seed
 * every time — 584 s with a stale seed, 532 s with a current one whose rebuild came out byte-identical to it. Any source
 * changed, or no committed manifest: nothing adopted, the rebuild runs as before. 1 when adopted. */
static int seed_adopt(const char *dir, const char *seed) {
  char sman[PATH_MAX + 32], path[PATH_MAX * 2], line[PATH_MAX + 80], hex[65], dst[PATH_MAX + 32], tmp[PATH_MAX + 48],
       snames[PATH_MAX + 32];
  int n = 0, ok = 1;
  snprintf(sman, sizeof sman, "%s/src/vs/main/front.sources", ROOT);
  FILE *f = fopen(sman, "r");
  if (!f) return 0;
  snprintf(tmp, sizeof tmp, "%s/front.sources.%ld", dir, (long) getpid());
  FILE *out = fopen(tmp, "w");
  if (!out) { fclose(f); return 0; }
  while (ok && fgets(line, sizeof line, f)) {
    line[strcspn(line, "\n")] = 0;
    if (!*line) continue;
    if (strlen(line) < 66 || line[64] != ' ' || line[65] == '/') { ok = 0; break; }
    snprintf(path, sizeof path, "%s/%s", ROOT, line + 65);
    if (!sha_file(path, hex) || strncmp(hex, line, 64)) { ok = 0; break; }
    fprintf(out, "%.64s %s\n", line, line + 65);
    n++;
  }
  fclose(f);
  if (fclose(out) != 0) ok = 0;
  ok = ok && n > 0;
  snprintf(snames, sizeof snames, "%s/src/vs/main/front.names", ROOT);
  snprintf(dst, sizeof dst, "%s/front.names", dir);
  if (ok && exists(snames) && !copy_file(snames, dst)) ok = 0;
  snprintf(dst, sizeof dst, "%s/front.wasm", dir);
  if (ok && !copy_file(seed, dst)) ok = 0;
  snprintf(dst, sizeof dst, "%s/front.sources", dir);   /* the manifest last, as rebuild publishes it */
  if (ok && rename(tmp, dst) != 0) ok = 0;
  if (!ok) remove(tmp);
  return ok;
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
  {
    char *a[] = {"compile", (char *) entry, "--print-sources", 0};
    int rc = run_front(builder, a, list, log);
    if (rc != 0) { fprintf(stderr, "vs: the front's sources: exit %d (log %s)\n", rc, log); return 0; }
  }
  {
    /* the compile's scratch in the build directory, beside its output: the builder (the seed, a cached front) may
     * publish its module with one rename, which fails across file systems. MEASURED before (2026-11-30 11:13 AM ET,
     * TMPDIR=/workspace/…, the cache in ~/.cache, two mounts): the seed's `compile … -o <build>/front.wasm` ended
     * `compile: cannot write …/front.wasm` after 4.5 min and the front was not rebuilt (exit 75) */
    const char *t0 = getenv("TMPDIR");
    char *saved = t0 ? strdup(t0) : 0;
    setenv("TMPDIR", tmp, 1);
    char *a[] = {"compile", (char *) entry, "-o", wasm, 0};
    int rc = run_front(builder, a, log, log);
    if (saved) { setenv("TMPDIR", saved, 1); free(saved); } else unsetenv("TMPDIR");
    if (rc != 0 || !exists(wasm)) { fprintf(stderr, "vs: the front's compile: exit %d (log %s)\n", rc, log); return 0; }
  }
  if (!manifest_write(list, man)) { fprintf(stderr, "vs: the front's manifest (log %s)\n", log); return 0; }
  snprintf(dst, sizeof dst, "%s/front.wasm", dir);
  if (rename(wasm, dst) != 0) return 0;
  snprintf(dst, sizeof dst, "%s/front.names", dir);
  if (exists(names)) rename(names, dst);
  else remove(dst);
  snprintf(dst, sizeof dst, "%s/front.sources", dir);
  if (rename(man, dst) != 0) return 0;
  remove(list);
  remove(log);
  rmdir(tmp);
  return 1;
}

int main(int argc, char **argv) {
  const char *root = getenv("VSROOT"), *front = getenv("VS_FRONT"), *aotdir = getenv("VS_AOT_DIR");
  char cache[PATH_MAX], dir[PATH_MAX + 16], cur[PATH_MAX + 32], man[PATH_MAX + 32], lock[PATH_MAX + 32],
       entry[PATH_MAX + 32], seed[PATH_MAX + 32];
  if (!root || !*root) root = VS_ROOT;
  if (!aotdir || !*aotdir) aotdir = VS_AOT_DIR;
  if (!*root) die(64, "no tree (set VSROOT)", 0);
  snprintf(ROOT, sizeof ROOT, "%s", root);
  snprintf(AOT, sizeof AOT, "%s/out/vs-aot", aotdir);
  if (!getcwd(CWD, sizeof CWD)) die(71, "the working directory", strerror(errno));
  snprintf(ENVROOT, sizeof ENVROOT, "VSROOT=%s", ROOT);
  snprintf(ENVPWD, sizeof ENVPWD, "PWD=%s", CWD);
  if (!front || !*front) {
    cache_root(cache, sizeof cache);
    /* one front a source digest: <cache>/front/<the first 16 hex of sha256 over `<sha256> <path>` a line, for each
     * front source the committed manifest (src/vs/main/front.sources) lists, hashed as this tree holds it now>. Trees
     * whose front sources are equal share one front (their manifests are tree-relative); trees whose sources differ
     * never meet, so neither rebuilds the other's front nor runs it. A source the committed list lacks still rebuilds
     * the front in its directory (that directory's own manifest names it). No committed manifest: the tree's path
     * keys it (fnv-1a 64). MEASURED before (2026-11-30 11:31 AM ET, /workspace/perf-native and /workspace/1brc-z/repo
     * on one ~/.cache): perf-native's `vs` ran 1brc-z's front and answered `unknown verb 'dist'` to its own edit */
    front_key(dir, sizeof dir, cache);
    snprintf(cur, sizeof cur, "%s/front.wasm", dir);
    snprintf(man, sizeof man, "%s/front.sources", dir);
    snprintf(lock, sizeof lock, "%s/lock", dir);
    snprintf(entry, sizeof entry, "%s/src/vs/main/front.vs", ROOT);
    snprintf(seed, sizeof seed, "%s/src/vs/main/front.wasm", ROOT);
    mkdirs(dir);
    if (!(exists(cur) && manifest_current(man))) {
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
      if (!exists(cur) && seed_adopt(dir, seed))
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
    front = cur;
  }
  if (!exists(front)) die(74, "no front", front);
  char **av = calloc((size_t) argc + 14, sizeof *av);
  if (!av) return 71;
  int n = front_argv(av, front);
  for (int i = 1; i < argc; i++) av[n++] = argv[i];
  av[n] = 0;
  execv(AOT, av);
  die(74, AOT, strerror(errno));
  return 74;
}
