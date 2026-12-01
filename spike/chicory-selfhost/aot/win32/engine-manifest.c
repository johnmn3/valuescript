/* win32/engine-manifest.c — aot/build.c's last step for an engine built by the commands of WINDOWS-GATE.md (the Windows
 * gate builds vs.exe, vs-aot.exe, vs-load.exe and vs-embed-native.exe with mingw-w64 gcc, not through build.c): writes
 * <out>/engine.sources (engine-sources.h), which vs.c checks on every launch. Without it a Windows `vs` refused, rightly:
 * MEASURED 2026-11-30 11:54 PM ET, Actions run 46578899660: "the native engine in …/aot/out is STALE: …/out/engine.sources
 * is missing (this engine was not built by aot/build.c)", exit 78.
 *
 *   gcc -O2 -I<aot> -I<aot>/win32 -include vs_platform.h -o <out>/engine-manifest.exe <aot>/win32/engine-manifest.c \
 *       <aot>/win32/vs_platform_win32.c -static -lws2_32 -lbcrypt && <out>/engine-manifest.exe <aot> <out>
 */
#include "sha256.h"
#include "engine-sources.h"

int main(int argc, char **argv) {
  if (argc != 3) { fprintf(stderr, "usage: engine-manifest <aot> <out>\n"); return 64; }
  if (!engine_manifest_write(argv[1], argv[2])) { fprintf(stderr, "engine-manifest: writing %s/" ENGINE_MANIFEST " failed\n", argv[2]); return 1; }
  return 0;
}
