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
  char **a = calloc((size_t) argc + 8, sizeof *a);
  int n = 0;
  if (!a) return 70;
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
