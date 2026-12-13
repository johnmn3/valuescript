/* vs-caps.h — THE LOADER RULE of release gate G9 (docs/release-model-PLAN.md §11.2 G9, §11.3 "Gates wired in"): a record's
 * leaf global `l.<name>` that names a host-bound name binds only when the instance grant holds every registry capability
 * the name reaches; a name under a host prefix that the table does not map is refused (unknown = refused, never passed).
 * One rule for every record loader: vs-embed-native.c rec_bind (so vs-boot.c, which includes it whole) and the C
 * embedder src/term/hosts/c/vs-embed.c rec_instantiate; src/term/hosts/node/vs-caps.mjs is the same rule for
 * vs-load-node.mjs.
 *
 * THE GRANT is the loader process's VS_GRANT: registry names, comma separated (set and empty: nothing is granted).
 * Unset, the grant is VS_CAP_DEFAULT_GRANT (the VS leg's runtime baseline), so the check runs on every load; a grant only
 * narrows it. The table is DATA rendered by src/vs/toolchain/cap_table.vs (c-table-text), the one table the record cap
 * proof (src/vs/toolchain/release.vs direct-caps) reads too; test/vs/loader_caps_table_test.vs refuses a block here that
 * differs from it. The host moves bytes and decides nothing a program means: this is the grant's decision, not the
 * program's. */
#ifndef VS_CAPS_H
#define VS_CAPS_H
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

/* BEGIN vs.toolchain.cap-table (src/vs/toolchain/cap_table.vs c-table-text; test/vs/loader_caps_table_test.vs) */
static const char *const VS_CAP_HOST[][2] = {
  {"System/currentTimeMillis", "wasi:clocks/wall-clock"},
  {"System/err", "wasi:cli/stderr"},
  {"System/exit", "wasi:cli/exit"},
  {"System/getProperty", "wasi:cli/environment"},
  {"System/getenv", "wasi:cli/environment"},
  {"System/in", "wasi:cli/stdin"},
  {"System/nanoTime", "wasi:clocks/monotonic-clock"},
  {"System/out", "wasi:cli/stdout"},
  {"wasi/close", "wasi:filesystem/preopens"},
  {"wasi/close", "wasi:filesystem/types"},
  {"wasi/ensure-dir", "wasi:filesystem/preopens"},
  {"wasi/ensure-dir", "wasi:filesystem/types"},
  {"wasi/fd-filestat", "wasi:filesystem/preopens"},
  {"wasi/fd-filestat", "wasi:filesystem/types"},
  {"wasi/fd-filetype", "wasi:filesystem/preopens"},
  {"wasi/fd-filetype", "wasi:filesystem/types"},
  {"wasi/fd-read", "wasi:cli/stdin"},
  {"wasi/fd-read", "wasi:filesystem/preopens"},
  {"wasi/fd-read", "wasi:filesystem/types"},
  {"wasi/fd-read", "wasi:io/streams"},
  {"wasi/fd-write", "wasi:cli/stderr"},
  {"wasi/fd-write", "wasi:cli/stdout"},
  {"wasi/fd-write", "wasi:filesystem/preopens"},
  {"wasi/fd-write", "wasi:filesystem/types"},
  {"wasi/fd-write", "wasi:io/streams"},
  {"wasi/file-size", "wasi:filesystem/preopens"},
  {"wasi/file-size", "wasi:filesystem/types"},
  {"wasi/open", "wasi:filesystem/preopens"},
  {"wasi/open", "wasi:filesystem/types"},
  {"wasi/path-create-directory", "wasi:filesystem/preopens"},
  {"wasi/path-create-directory", "wasi:filesystem/types"},
  {"wasi/path-filestat", "wasi:filesystem/preopens"},
  {"wasi/path-filestat", "wasi:filesystem/types"},
  {"wasi/path-read", "wasi:filesystem/preopens"},
  {"wasi/path-read", "wasi:filesystem/types"},
  {"wasi/path-readdir", "wasi:filesystem/preopens"},
  {"wasi/path-readdir", "wasi:filesystem/types"},
  {"wasi/path-remove", "wasi:filesystem/preopens"},
  {"wasi/path-remove", "wasi:filesystem/types"},
  {"wasi/path-remove-directory", "wasi:filesystem/preopens"},
  {"wasi/path-remove-directory", "wasi:filesystem/types"},
  {"wasi/path-rename", "wasi:filesystem/preopens"},
  {"wasi/path-rename", "wasi:filesystem/types"},
  {"wasi/path-unlink-file", "wasi:filesystem/preopens"},
  {"wasi/path-unlink-file", "wasi:filesystem/types"},
  {"wasi/path-write", "wasi:filesystem/preopens"},
  {"wasi/path-write", "wasi:filesystem/types"},
  {"wasi/pread", "wasi:filesystem/preopens"},
  {"wasi/pread", "wasi:filesystem/types"},
  {"wasi/update-tree", "wasi:filesystem/preopens"},
  {"wasi/update-tree", "wasi:filesystem/types"},
  {"wasi/walk-entries", "wasi:filesystem/preopens"},
  {"wasi/walk-entries", "wasi:filesystem/types"},
};
static const char *const VS_CAP_JS[][2] = {
  {"js/Date", "wasi:clocks/wall-clock"},
  {"js/performance", "wasi:clocks/monotonic-clock"},
  {"js/setTimeout", "wasi:clocks/monotonic-clock"},
  {"js/setInterval", "wasi:clocks/monotonic-clock"},
  {"js/clearTimeout", "wasi:clocks/monotonic-clock"},
  {"js/clearInterval", "wasi:clocks/monotonic-clock"},
  {"js/queueMicrotask", "wasi:io/poll"},
  {"js/process.exit", "wasi:cli/exit"},
  {"js/process.env", "wasi:cli/environment"},
  {"js/Math.random", "wasi:random/random"},
  {"js/crypto", "wasi:random/random"},
  {"js/console", "wasi:cli/stderr"},
  {"js/console", "wasi:cli/stdout"},
  {"js/fetch", "wasi:http/outgoing-handler"},
  {"js/fetch", "wasi:http/types"},
};
static const char *const VS_CAP_PREFIXES[] = {
  "System/",
  "wasi/",
};
static const char *const VS_CAP_DEFAULT_GRANT[] = {
  "wasi:cli/environment",
  "wasi:cli/exit",
  "wasi:cli/stderr",
  "wasi:cli/stdin",
  "wasi:cli/stdout",
  "wasi:clocks/monotonic-clock",
  "wasi:clocks/wall-clock",
  "wasi:filesystem/preopens",
  "wasi:filesystem/types",
  "wasi:io/poll",
  "wasi:io/streams",
  "wasi:random/random",
};
/* END vs.toolchain.cap-table */

#define VS_CAP_N(a) (sizeof (a) / sizeof *(a))

/* does grant text g (VS_GRANT's comma-separated names) hold cap? spaces around a name are ignored */
static int vs_caps_list_has(const char *g, const char *cap) {
  size_t n = strlen(cap);
  const char *p = g;
  while (*p) {
    while (*p == ',' || *p == ' ') p++;
    const char *e = p;
    while (*e && *e != ',') e++;
    const char *t = e;
    while (t > p && t[-1] == ' ') t--;
    if ((size_t) (t - p) == n && n && !memcmp(p, cap, n)) return 1;
    p = e;
  }
  return 0;
}
static int vs_caps_granted(const char *cap) {
  const char *g = getenv("VS_GRANT");
  if (g) return vs_caps_list_has(g, cap);
  for (size_t i = 0; i < VS_CAP_N(VS_CAP_DEFAULT_GRANT); i++)
    if (!strcmp(VS_CAP_DEFAULT_GRANT[i], cap)) return 1;
  return 0;
}
static int vs_caps_no(const char *n, const char *cap, char **why) {
  if (asprintf(why, "CAP REFUSED: l.%s reaches %s, which the grant does not hold (VS_GRANT%s)", n, cap,
               getenv("VS_GRANT") ? "" : " unset: the runtime baseline") < 0)
    *why = strdup("CAP REFUSED");
  return 1;
}
/* 1 (and *why, malloc'd) when the leaf name (len bytes, not NUL-terminated) may not bind under the grant; 0 when it may */
static int vs_caps_refuse(const char *name, size_t len, char **why) {
  char n[512];
  if (len >= sizeof n) len = sizeof n - 1;
  memcpy(n, name, len);
  n[len] = 0;
  int hit = 0;
  for (size_t i = 0; i < VS_CAP_N(VS_CAP_HOST); i++)
    if (!strcmp(VS_CAP_HOST[i][0], n)) {
      hit = 1;
      if (!vs_caps_granted(VS_CAP_HOST[i][1])) return vs_caps_no(n, VS_CAP_HOST[i][1], why);
    }
  if (hit) return 0;
  if (!strncmp(n, "js/", 3)) {
    const char *p = NULL;                         /* the FIRST prefix that matches decides (cap-table js-caps) */
    for (size_t i = 0; i < VS_CAP_N(VS_CAP_JS); i++) {
      if (!p && !strncmp(n, VS_CAP_JS[i][0], strlen(VS_CAP_JS[i][0]))) p = VS_CAP_JS[i][0];
      if (p && !strcmp(VS_CAP_JS[i][0], p) && !vs_caps_granted(VS_CAP_JS[i][1])) return vs_caps_no(n, VS_CAP_JS[i][1], why);
    }
    return 0;
  }
  for (size_t i = 0; i < VS_CAP_N(VS_CAP_PREFIXES); i++)
    if (!strncmp(n, VS_CAP_PREFIXES[i], strlen(VS_CAP_PREFIXES[i]))) {
      if (asprintf(why, "CAP REFUSED: l.%s is host-bound and no capability table maps it (unknown = refused)", n) < 0)
        *why = strdup("CAP REFUSED");
      return 1;
    }
  return 0;
}
#endif
