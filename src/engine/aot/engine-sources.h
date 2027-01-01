/* engine-sources.h — THE ENGINE'S SOURCE MANIFEST: what the native engine in <aot>/out was built from, so a `vs` after a
 * pull that changes one of them says so, loudly, instead of running an engine its sources no longer describe (coordinator,
 * 2026-11-30 7:07 / 7:21 PM ET: "It never silently falls back"). Shared by aot/build.c, which writes <out>/engine.sources
 * as its last step, and aot/vs.c, which checks it on every launch before it runs anything. Static functions, included
 * once per program, after sha256.h.
 *
 * <out>/engine.sources: one line per source, `<sha256> <size> <mtime-sec>.<mtime-nsec> <name>` (name relative to <aot>).
 * The check costs a stat per source while the stat signature is the recorded one; a source whose stat moved is hashed,
 * and only a different digest makes the engine stale (a checkout that touched a file without changing it is current).
 */
#ifndef VS_ENGINE_SOURCES_H
#define VS_ENGINE_SOURCES_H
#include <limits.h>
#include <stdio.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

/* every source an output of aot/build.c is compiled from (its .c files, the .c files they #include whole, the headers,
 * the interpreter's signature list) and build.c itself. The module translator is here as its C, vs-modc-seed.c: its
 * ValueScript (../emit-c/modc-vs) is that file's source, and toolchain/modc-seed.vs holds the two together */
static const char *const ENGINE_SOURCES[] = {
  "build.c", "vs.c", "vs-aot.c", "vs-load.c", "vs-term.c", "vs-interp.c", "vs-interp.sigs", "vs-embed-native.c",
  "vs-embed-native-mesh.c", "vs-boot.c", "vs-unit.c", "vs-modc.c", "vs-modc.h", "vs-modc-seed.c", "sha256.h", "engine-sources.h", "vsmod.h", "vs-bridge.h", "vs-bridge-net.h",
  "vs-bridge-sql.h", "vs-term.h", "vs-module.h", "vs-caps.h",
#ifdef _WIN32   /* the platform layer the Windows engine is also compiled from (win32/; WINDOWS-GATE.md) */
  "win32/vs_platform.h", "win32/vs_platform_win32.c", "win32/vsmod_win32_shim.c", "win32/vsmod.def",
  "win32/engine-manifest.c", "win32/vs_inproc_mesh.c",
#endif
  0};
#define ENGINE_MANIFEST "engine.sources"

#if defined(__APPLE__)
  #define ENGINE_MTIME_NSEC(st) ((long) (st).st_mtimespec.tv_nsec)
#else
  #define ENGINE_MTIME_NSEC(st) ((long) (st).st_mtim.tv_nsec)
#endif

/* write <out>/engine.sources for the sources in <aot>, through a temporary file and a rename; 1, or 0 on failure */
__attribute__((unused)) static int engine_manifest_write(const char *aot, const char *out) {
  char p[PATH_MAX + 64], tmp[PATH_MAX + 64], fin[PATH_MAX + 64], hex[65];
  struct stat st;
  FILE *f;
  snprintf(tmp, sizeof tmp, "%s/%s.tmp", out, ENGINE_MANIFEST);
  snprintf(fin, sizeof fin, "%s/%s", out, ENGINE_MANIFEST);
  if (!(f = fopen(tmp, "w"))) return 0;
  for (int i = 0; ENGINE_SOURCES[i]; i++) {
    snprintf(p, sizeof p, "%s/%s", aot, ENGINE_SOURCES[i]);
    if (stat(p, &st) != 0 || !sha_file(p, hex)) { fclose(f); unlink(tmp); return 0; }
    fprintf(f, "%s %lld %lld.%09ld %s\n", hex, (long long) st.st_size, (long long) st.st_mtime, ENGINE_MTIME_NSEC(st),
            ENGINE_SOURCES[i]);
  }
  if (fclose(f) != 0) { unlink(tmp); return 0; }
  return rename(tmp, fin) == 0;
}

/* 0: the engine in <out> was built from the sources in <aot> as they are now. 1: it was not; `why` names the first
 * source that changed, one the manifest does not list, or the manifest's absence */
__attribute__((unused)) static int engine_stale(const char *aot, const char *out, char *why, size_t n) {
  char p[PATH_MAX + 64], line[PATH_MAX + 160], hex[65], rec[65], name[256];
  long long size, sec;
  long nsec;
  int seen = 0, total = 0;
  struct stat st;
  FILE *f;
  for (; ENGINE_SOURCES[total]; total++) ;
  snprintf(p, sizeof p, "%s/%s", out, ENGINE_MANIFEST);
  if (!(f = fopen(p, "r"))) { snprintf(why, n, "%s is missing (this engine was not built by aot/build.c)", p); return 1; }
  while (fgets(line, sizeof line, f)) {
    int known = 0;
    if (sscanf(line, "%64s %lld %lld.%ld %255s", rec, &size, &sec, &nsec, name) != 5) {
      fclose(f);
      snprintf(why, n, "%s is unreadable", p);
      return 1;
    }
    for (int i = 0; ENGINE_SOURCES[i]; i++) if (!strcmp(name, ENGINE_SOURCES[i])) known = 1;
    if (!known) continue;   /* a source an older build.c listed and this one does not: the count below decides */
    seen++;
    snprintf(p, sizeof p, "%s/%s", aot, name);
    if (stat(p, &st) != 0) { fclose(f); snprintf(why, n, "%s is gone", p); return 1; }
    if ((long long) st.st_size == size && (long long) st.st_mtime == sec && ENGINE_MTIME_NSEC(st) == nsec) continue;
    if (!sha_file(p, hex) || strcmp(hex, rec)) { fclose(f); snprintf(why, n, "%s changed since the engine was built", p); return 1; }
  }
  fclose(f);
  if (seen != total) { snprintf(why, n, "its source list changed (%d of %d sources recorded)", seen, total); return 1; }
  return 0;
}
#endif
