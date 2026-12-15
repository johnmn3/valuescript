/*
 * aot/test/loader-caps.c: the test of THE LOADER RULE (release gate G9, docs/release-model-PLAN.md §11.2 G9 / §11.3 "Gates
 * wired in"; vs-caps.h). The record binder vs-embed-native.c rec_bind — the one vs-boot.c loads every manifest module
 * through — refuses a leaf global `l.<name>` naming a host-bound name whose capabilities the grant (VS_GRANT; unset: the
 * runtime baseline) does not hold, and an unmapped host-bound name always, before any binding:
 *   1. default grant (VS_GRANT unset): l.System/getenv is not CAP-refused (the baseline holds wasi:cli/environment)
 *   2. VS_GRANT=wasi:cli/stdout: l.System/getenv is refused, naming wasi:cli/environment
 *   3. VS_GRANT set and empty: l.wasi/path-read is refused (nothing granted)
 *   4. default grant: l.System/identityHashCode (no table row) is refused as unknown; so are l.System/in, out and err
 *      and l.wasi/fd-write (4b, 10), which the kernel does not export (vs.toolchain.caps, the one table since unit 4)
 *   5. default grant: l.js/fetch is refused (wasi:http/* is not in the baseline); l.js/Array.isArray is not
 *   6. any grant: a plain leaf (l.vs.core/conj, l.VS_F6) is not CAP-refused
 *   7. VS_GRANT naming exactly the caps of wasi/path-write: it is not CAP-refused; l.wasi/fd-read is, naming stdin
 *   8. l.Thread/sleep binds under the default grant and is refused under one without wasi:clocks/monotonic-clock
 *   9. any grant: l.mmap/i32 and l.wasi/close bind (known, no registry cap); an mmap/ or Thread/ name no table holds is
 *      refused as unknown
 * Each check binds on a worker thread (no image instance), where a leaf the rule passes ends at the binder's ordinary
 * "UNRESOLVED!" — so a check tells the rule's refusal ("CAP REFUSED: …") from the binder's own.
 * Before (main 3298335813): rec_bind had no rule; checks 2, 3, 4 and 5 FAIL (UNRESOLVED!, not CAP REFUSED).
 *
 *   cc -Wno-format-truncation -I<aot> -I<aot>/out -I<jdk>/include -I<jdk>/include/linux -o <aot>/out/loader-caps-test \
 *      <aot>/test/loader-caps.c -ldl -lpthread -lm -lsqlite3 && <aot>/out/loader-caps-test
 * It prints PASS or FAIL for each check and exits 0 only when all pass.
 */
#define main vs_embed_native_main
#include "../vs-embed-native.c"
#undef main

static int FAILS;
static char *LAST;                        /* the last bind's why (cap_refused), printed by the check that made it */
static void check(int ok, const char *what) {
  printf("%s %s — %s\n", ok ? "PASS" : "FAIL", what, LAST ? LAST : "");
  if (!ok) FAILS++;
}
/* bind leaf l.<name> on a worker thread: 1 when the rule refused it (why starts CAP REFUSED); *out the why */
static int cap_refused(const char *name, char **out) {
  static thr_t th;
  static rec_t rc;
  static vs_inst I;
  rbind_ctx c = {&th, &rc, 0};
  vsmod_import im = {"l", name, VSMOD_GLOBAL, "i32"};
  char *why = NULL;
  int ok = rec_bind(&c, NULL, &I, &im, 0, &why);
  *out = LAST = why ? why : strdup("(bound)");
  return !ok && why && !strncmp(why, "CAP REFUSED", 11);
}

int main(void) {
  char *w;
  unsetenv("VS_GRANT");
  check(!cap_refused("System/getenv", &w), "1 default grant: l.System/getenv not CAP-refused");
  setenv("VS_GRANT", "wasi:cli/stdout", 1);
  int r2 = cap_refused("System/getenv", &w);
  check(r2 && strstr(w, "wasi:cli/environment"), "2 VS_GRANT=wasi:cli/stdout: l.System/getenv refused naming wasi:cli/environment");
  setenv("VS_GRANT", "", 1);
  check(cap_refused("wasi/path-read", &w), "3 VS_GRANT empty: l.wasi/path-read refused");
  unsetenv("VS_GRANT");
  check(cap_refused("System/identityHashCode", &w) && strstr(w, "unknown"), "4 default grant: l.System/identityHashCode refused as unknown");
  check(cap_refused("System/in", &w) && strstr(w, "unknown") && cap_refused("System/out", &w) && cap_refused("System/err", &w),
        "4b default grant: l.System/in, out, err refused as unknown (the kernel exports none; vs.toolchain.caps)");
  check(cap_refused("js/fetch", &w), "5a default grant: l.js/fetch refused");
  check(!cap_refused("js/Array.isArray", &w), "5b default grant: l.js/Array.isArray not CAP-refused");
  setenv("VS_GRANT", "", 1);
  check(!cap_refused("vs.core/conj", &w) && !cap_refused("VS_F6", &w), "6 empty grant: plain leaves not CAP-refused");
  setenv("VS_GRANT", "wasi:filesystem/types, wasi:filesystem/preopens", 1);
  check(!cap_refused("wasi/path-write", &w), "7 grant of exactly path-write's caps (spaces ignored): l.wasi/path-write not CAP-refused");
  check(cap_refused("wasi/fd-read", &w) && strstr(w, "wasi:cli/stdin"), "7b same grant: l.wasi/fd-read refused naming wasi:cli/stdin");
  unsetenv("VS_GRANT");
  check(!cap_refused("Thread/sleep", &w), "8 default grant: l.Thread/sleep not CAP-refused");
  setenv("VS_GRANT", "wasi:cli/stdout", 1);
  check(cap_refused("Thread/sleep", &w) && strstr(w, "wasi:clocks/monotonic-clock"),
        "8b VS_GRANT=wasi:cli/stdout: l.Thread/sleep refused naming wasi:clocks/monotonic-clock");
  setenv("VS_GRANT", "", 1);
  check(!cap_refused("mmap/i32", &w) && !cap_refused("wasi/close", &w), "9 empty grant: l.mmap/i32 and l.wasi/close bind (known, no registry cap)");
  unsetenv("VS_GRANT");
  check(cap_refused("mmap/nope", &w) && strstr(w, "unknown") && cap_refused("Thread/nope", &w) && strstr(w, "unknown"),
        "9b default grant: an mmap/ or Thread/ name no table holds is refused as unknown");
  check(cap_refused("wasi/fd-write", &w) && strstr(w, "unknown"), "10 default grant: l.wasi/fd-write (no kernel export) refused as unknown");
  printf("%s loader-caps: %d failed\n", FAILS ? "FAIL" : "PASS", FAILS);
  return FAILS ? 1 : 0;
}
