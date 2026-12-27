/* vs-caps.h — THE LOADER RULE of release gate G9 (docs/release-model-PLAN.md §11.2 G9, §11.3 "Gates wired in"): a record's
 * leaf global `l.<name>` that names a host-bound name binds only when the instance grant holds every registry capability
 * the name reaches (VS_CAP_HOST); a name the table knows that reaches none binds under any grant (VS_CAP_KNOWN: the
 * mmap/ names, whose one label is the constraint :vs/raw-memory, and the pure exports); a name under a strict host prefix
 * (VS_CAP_PREFIXES) that the table does not hold is refused (unknown = refused, never passed).
 * One rule for every record loader: vs-embed-native.c rec_bind (so vs-boot.c, which includes it whole) and the C
 * embedder src/term/hosts/c/vs-embed.c rec_instantiate; src/term/hosts/node/vs-caps.mjs is the same rule for
 * vs-load-node.mjs.
 *
 * THE GRANT is the loader process's VS_GRANT: registry names, comma separated (set and empty: nothing is granted).
 * Unset, the grant is VS_CAP_DEFAULT_GRANT (the VS leg's runtime baseline), so the check runs on every load; a grant only
 * narrows it. The table is DATA rendered by src/vs/toolchain/cap_table.vs (c-table-text) from vs.toolchain.caps, the one
 * table the record cap proof (src/vs/toolchain/release.vs direct-caps) and the compile (analyzer.vs CAPS-LABELS) read
 * too; test/vs/loader_caps_table_test.vs refuses a block here that differs from it. The host moves bytes and decides
 * nothing a program means: this is the grant's decision, not the program's. */
#ifndef VS_CAPS_H
#define VS_CAPS_H
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

/* BEGIN vs.toolchain.cap-table (src/vs/toolchain/cap_table.vs c-table-text; test/vs/loader_caps_table_test.vs) */
static const char *const VS_CAP_HOST[][2] = {
  {"*command-line-args*", "wasi:cli/environment"},
  {"System/currentTimeMillis", "wasi:clocks/wall-clock"},
  {"System/entropy32", "wasi:random/random"},
  {"System/exit", "wasi:cli/exit"},
  {"System/getenv", "wasi:cli/environment"},
  {"System/nanoTime", "wasi:clocks/monotonic-clock"},
  {"Thread/sleep", "wasi:clocks/monotonic-clock"},
  {"Thread/sleep", "wasi:io/poll"},
  {"js/process.exit", "wasi:cli/exit"},
  {"sleep", "wasi:clocks/monotonic-clock"},
  {"sleep", "wasi:io/poll"},
  {"slurp", "wasi:filesystem/preopens"},
  {"slurp", "wasi:filesystem/types"},
  {"spit", "wasi:filesystem/preopens"},
  {"spit", "wasi:filesystem/types"},
  {"vs.analyzer/rt-slurp", "wasi:filesystem/preopens"},
  {"vs.analyzer/rt-slurp", "wasi:filesystem/types"},
  {"vs.cap/block-pollable", "wasi:io/poll"},
  {"vs.cap/blocking-flush", "wasi:io/streams"},
  {"vs.cap/blocking-read", "wasi:io/streams"},
  {"vs.cap/blocking-skip", "wasi:io/streams"},
  {"vs.cap/blocking-splice", "wasi:io/streams"},
  {"vs.cap/blocking-write-and-flush", "wasi:io/streams"},
  {"vs.cap/blocking-write-zeroes-and-flush", "wasi:io/streams"},
  {"vs.cap/check-write", "wasi:io/streams"},
  {"vs.cap/create-dir-at", "wasi:filesystem/types"},
  {"vs.cap/descriptor-streams", "wasi:filesystem/types"},
  {"vs.cap/exit", "wasi:cli/exit"},
  {"vs.cap/fields-entries", "wasi:http/types"},
  {"vs.cap/fields-get", "wasi:http/types"},
  {"vs.cap/fields-set", "wasi:http/types"},
  {"vs.cap/flush", "wasi:io/streams"},
  {"vs.cap/get-arguments", "wasi:cli/environment"},
  {"vs.cap/get-directories", "wasi:filesystem/preopens"},
  {"vs.cap/get-environment", "wasi:cli/environment"},
  {"vs.cap/get-insecure-random-bytes", "wasi:random/insecure"},
  {"vs.cap/get-insecure-random-u64", "wasi:random/insecure"},
  {"vs.cap/get-random-bytes", "wasi:random/random"},
  {"vs.cap/get-random-u64", "wasi:random/random"},
  {"vs.cap/get-terminal", "wasi:cli/terminal-stdin"},
  {"vs.cap/handle", "wasi:http/incoming-handler"},
  {"vs.cap/initial-cwd", "wasi:cli/environment"},
  {"vs.cap/insecure-seed", "wasi:random/insecure-seed"},
  {"vs.cap/instance-network", "wasi:sockets/instance-network"},
  {"vs.cap/kv-delete", "wasi:keyvalue/store"},
  {"vs.cap/kv-exists", "wasi:keyvalue/store"},
  {"vs.cap/kv-get", "wasi:keyvalue/store"},
  {"vs.cap/kv-set", "wasi:keyvalue/store"},
  {"vs.cap/monotonic-now", "wasi:clocks/monotonic-clock"},
  {"vs.cap/monotonic-resolution", "wasi:clocks/monotonic-clock"},
  {"vs.cap/name-lookup", "wasi:sockets/ip-name-lookup"},
  {"vs.cap/now", "wasi:clocks/wall-clock"},
  {"vs.cap/open-at", "wasi:filesystem/types"},
  {"vs.cap/read", "wasi:io/streams"},
  {"vs.cap/read-bytes", "wasi:io/streams"},
  {"vs.cap/read-dir", "wasi:filesystem/types"},
  {"vs.cap/read-via-stream", "wasi:filesystem/types"},
  {"vs.cap/readable-descriptor", "wasi:filesystem/types"},
  {"vs.cap/readlink-at", "wasi:filesystem/types"},
  {"vs.cap/ready", "wasi:io/poll"},
  {"vs.cap/rename-at", "wasi:filesystem/types"},
  {"vs.cap/request-body", "wasi:http/types"},
  {"vs.cap/request-headers", "wasi:http/types"},
  {"vs.cap/request-method", "wasi:http/types"},
  {"vs.cap/request-path", "wasi:http/types"},
  {"vs.cap/resolution", "wasi:clocks/wall-clock"},
  {"vs.cap/resolve", "wasi:sockets/ip-name-lookup"},
  {"vs.cap/resolve", "wasi:sockets/network"},
  {"vs.cap/response-body", "wasi:http/types"},
  {"vs.cap/response-headers", "wasi:http/types"},
  {"vs.cap/response-status", "wasi:http/types"},
  {"vs.cap/send-request", "wasi:http/outgoing-handler"},
  {"vs.cap/set-size-at", "wasi:filesystem/types"},
  {"vs.cap/set-times-at", "wasi:filesystem/types"},
  {"vs.cap/skip", "wasi:io/streams"},
  {"vs.cap/splice", "wasi:io/streams"},
  {"vs.cap/stat-at", "wasi:filesystem/types"},
  {"vs.cap/sync", "wasi:filesystem/types"},
  {"vs.cap/tcp-accept", "wasi:sockets/tcp"},
  {"vs.cap/tcp-create", "wasi:sockets/network"},
  {"vs.cap/tcp-finish-bind", "wasi:sockets/tcp"},
  {"vs.cap/tcp-finish-connect", "wasi:sockets/tcp"},
  {"vs.cap/tcp-finish-listen", "wasi:sockets/tcp"},
  {"vs.cap/tcp-listener", "wasi:sockets/tcp"},
  {"vs.cap/tcp-local-address", "wasi:sockets/tcp"},
  {"vs.cap/tcp-remote-address", "wasi:sockets/tcp"},
  {"vs.cap/tcp-shutdown", "wasi:sockets/tcp"},
  {"vs.cap/tcp-start-bind", "wasi:sockets/tcp"},
  {"vs.cap/tcp-start-connect", "wasi:sockets/tcp"},
  {"vs.cap/tcp-start-listen", "wasi:sockets/tcp"},
  {"vs.cap/terminal-kind", "wasi:cli/terminal-stdin"},
  {"vs.cap/udp-create", "wasi:sockets/network"},
  {"vs.cap/udp-finish-bind", "wasi:sockets/udp"},
  {"vs.cap/udp-local-address", "wasi:sockets/udp"},
  {"vs.cap/udp-receive", "wasi:sockets/udp"},
  {"vs.cap/udp-remote-address", "wasi:sockets/udp"},
  {"vs.cap/udp-send", "wasi:sockets/udp"},
  {"vs.cap/udp-start-bind", "wasi:sockets/udp"},
  {"vs.cap/unlink-at", "wasi:filesystem/types"},
  {"vs.cap/writable-descriptor", "wasi:filesystem/types"},
  {"vs.cap/write", "wasi:io/streams"},
  {"vs.cap/write-via-stream", "wasi:filesystem/types"},
  {"vs.cap/write-zeroes", "wasi:io/streams"},
  {"vs.core/num-rand", "wasi:clocks/monotonic-clock"},
  {"vs.core/println-cap", "wasi:cli/stderr"},
  {"vs.core/println-cap", "wasi:cli/stdout"},
  {"vs.core/println-cap", "wasi:io/streams"},
  {"vs.core/rt-nano-time", "wasi:clocks/monotonic-clock"},
  {"vs.core/rt-write", "wasi:cli/stderr"},
  {"vs.core/rt-write", "wasi:cli/stdout"},
  {"vs.core/rt-write", "wasi:io/streams"},
  {"vs.core/rt-write-line", "wasi:cli/stderr"},
  {"vs.core/rt-write-line", "wasi:cli/stdout"},
  {"vs.core/rt-write-line", "wasi:io/streams"},
  {"wasi/fd-filestat", "wasi:filesystem/types"},
  {"wasi/fd-filetype", "wasi:filesystem/types"},
  {"wasi/fd-read", "wasi:cli/stdin"},
  {"wasi/fd-read", "wasi:filesystem/types"},
  {"wasi/fd-read", "wasi:io/streams"},
  {"wasi/fd-ready?", "wasi:clocks/monotonic-clock"},
  {"wasi/fd-ready?", "wasi:clocks/wall-clock"},
  {"wasi/fd-ready?", "wasi:io/poll"},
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
  {"wasi/path-remove-directory", "wasi:filesystem/preopens"},
  {"wasi/path-remove-directory", "wasi:filesystem/types"},
  {"wasi/path-rename", "wasi:filesystem/preopens"},
  {"wasi/path-rename", "wasi:filesystem/types"},
  {"wasi/path-unlink-file", "wasi:filesystem/preopens"},
  {"wasi/path-unlink-file", "wasi:filesystem/types"},
  {"wasi/path-write", "wasi:filesystem/preopens"},
  {"wasi/path-write", "wasi:filesystem/types"},
  {"wasi/pread!", "wasi:filesystem/types"},
};
static const char *const VS_CAP_KNOWN[] = {
  "js/Number",
  "js/isNaN",
  "js/kr.atom_peek",
  "js/parseFloat",
  "js/parseInt",
  "mmap/add-i32!",
  "mmap/bytes",
  "mmap/bytes!",
  "mmap/cas-i32!",
  "mmap/cas-i64!",
  "mmap/copy!",
  "mmap/f32",
  "mmap/f32!",
  "mmap/f64",
  "mmap/f64!",
  "mmap/i32",
  "mmap/i32!",
  "mmap/i64",
  "mmap/i64!",
  "mmap/load-i32",
  "mmap/load-i64",
  "mmap/notify!",
  "mmap/reserve!",
  "mmap/store-i32!",
  "mmap/store-i64!",
  "mmap/u16",
  "mmap/u16!",
  "mmap/u8",
  "mmap/u8!",
  "mmap/wait-i32",
  "wasi/close",
};
static const char *const VS_CAP_JS[][2] = {
  {"js/process.env.", "wasi:cli/environment"},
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
  "Thread/",
  "wasi/",
  "mmap/",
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
  for (size_t i = 0; i < VS_CAP_N(VS_CAP_KNOWN); i++)   /* a name the table knows with no registry cap: binds under any grant */
    if (!strcmp(VS_CAP_KNOWN[i], n)) return 0;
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
