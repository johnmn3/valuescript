/*
 * cc-wasm — the CC a C build calls (vs-aot, aot/build.c) when its compiler is clang.wasm (R8). No logic here: it
 * execs the native host on the compiled driver — `vs-aot --host --inherit-env --dir /::/ <cc-wasm.wasm> <tool> args…`
 * (the host serves vs.host's proc family, which the driver runs clang/lld through) — with this program's name as the
 * tool (cc-wasm → clang; cc, clang, clang++, ld.lld, … — a link to it under that name).
 *
 *   VS_CC_WASM_HOST       the host vs-aot (default: vs-aot on PATH)
 *   VS_CC_WASM_DRIVER     the driver compiled: `vs compile toolchain/cc-wasm.vs -o cc-wasm.wasm` (default:
 *                         -DCC_WASM_DRIVER)
 *   VS_CC_WASM_HOST_CACHE the host's VS_AOT_CACHE: the driver's own front runs from it, so a build that sets
 *                         VS_AOT_CACHE for what it builds does not also rebuild the host there (unset: unchanged)
 *   VS_CC_WASM_NATIVE_CC  the CC the host vs-aot gets (unset: CC is removed from its environment, so vs-aot uses its
 *                         default, cc). NEVER this launcher: when vs-aot has no native object of the driver it compiles
 *                         one with $CC, and CC = this launcher ran the launcher again, without end (MEASURED
 *                         2026-12-01 00:37 ET: a fork bomb, load average 15,266, the box froze). Warm the driver first
 *                         with a native CC: `CC=cc vs-aot --build cc-wasm.wasm` (cc-wasm-gate does).
 *   VS_CC_WASM_ACTIVE     set by this launcher for everything under it; a launch that finds it set exits 125 at once,
 *                         so a CC that leads back here fails instead of recursing (test/cc-wasm-reentry.c)
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#ifndef CC_WASM_DRIVER
#define CC_WASM_DRIVER "cc-wasm.wasm"
#endif

int main(int argc, char **argv) {
  const char *host = getenv("VS_CC_WASM_HOST"), *drv = getenv("VS_CC_WASM_DRIVER"), *hc = getenv("VS_CC_WASM_HOST_CACHE");
  const char *self = strrchr(argv[0], '/') ? strrchr(argv[0], '/') + 1 : argv[0];
  const char *ncc = getenv("VS_CC_WASM_NATIVE_CC");
  char **a = calloc((size_t) argc + 8, sizeof *a);
  int n = 0;
  if (getenv("VS_CC_WASM_ACTIVE")) {
    fprintf(stderr, "cc-wasm: refused: a nested launch (VS_CC_WASM_ACTIVE is set) — a CC under the host vs-aot led back"
                    " to this launcher; give the host a native compiler (VS_CC_WASM_NATIVE_CC) or warm the driver first\n");
    return 125;
  }
  if (!a) return 70;
  if (setenv("VS_CC_WASM_ACTIVE", "1", 1) != 0) return 70;
  if (ncc && *ncc) {
    if (setenv("CC", ncc, 1) != 0) return 70;
  } else
    unsetenv("CC");
  if (!host || !*host) host = "vs-aot";
  if (!drv || !*drv) drv = CC_WASM_DRIVER;
  if (hc && *hc) setenv("VS_AOT_CACHE", hc, 1);
  a[n++] = (char *) host;
  a[n++] = "--host";
  a[n++] = "--inherit-env";
  a[n++] = "--dir";
  a[n++] = "/::/";
  a[n++] = (char *) drv;
  a[n++] = (char *) (strcmp(self, "cc-wasm") ? self : "clang");
  for (int i = 1; i < argc; i++) a[n++] = argv[i];
  a[n] = 0;
  execvp(host, a);
  perror("cc-wasm: exec the host vs-aot");
  return 127;
}
