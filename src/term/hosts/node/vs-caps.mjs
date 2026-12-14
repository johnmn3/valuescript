// vs-caps.mjs — THE LOADER RULE of release gate G9 (docs/release-model-PLAN.md §11.2 G9) for vs-load-node.mjs, the same
// rule as src/engine/aot/vs-caps.h: a record's leaf global `l.<name>` naming a host-bound name binds only when the grant
// holds every registry capability it reaches; an unmapped name under a host prefix is refused (unknown = refused).
// THE GRANT is the loader process's VS_GRANT (comma-separated registry names; set and empty: nothing granted); unset, it
// is DEFAULT_GRANT (the VS leg's runtime baseline), so the check runs on every load. The table block below is rendered by
// src/vs/toolchain/cap_table.vs js-table-text; test/vs/loader_caps_table_test.vs refuses a block that differs from it.

// BEGIN vs.toolchain.cap-table (src/vs/toolchain/cap_table.vs js-table-text; test/vs/loader_caps_table_test.vs)
export const HOST = [
  ["System/currentTimeMillis", "wasi:clocks/wall-clock"],
  ["System/err", "wasi:cli/stderr"],
  ["System/exit", "wasi:cli/exit"],
  ["System/getProperty", "wasi:cli/environment"],
  ["System/getenv", "wasi:cli/environment"],
  ["System/in", "wasi:cli/stdin"],
  ["System/nanoTime", "wasi:clocks/monotonic-clock"],
  ["System/out", "wasi:cli/stdout"],
  ["wasi/close", "wasi:filesystem/preopens"],
  ["wasi/close", "wasi:filesystem/types"],
  ["wasi/ensure-dir", "wasi:filesystem/preopens"],
  ["wasi/ensure-dir", "wasi:filesystem/types"],
  ["wasi/fd-filestat", "wasi:filesystem/preopens"],
  ["wasi/fd-filestat", "wasi:filesystem/types"],
  ["wasi/fd-filetype", "wasi:filesystem/preopens"],
  ["wasi/fd-filetype", "wasi:filesystem/types"],
  ["wasi/fd-read", "wasi:cli/stdin"],
  ["wasi/fd-read", "wasi:filesystem/preopens"],
  ["wasi/fd-read", "wasi:filesystem/types"],
  ["wasi/fd-read", "wasi:io/streams"],
  ["wasi/fd-write", "wasi:cli/stderr"],
  ["wasi/fd-write", "wasi:cli/stdout"],
  ["wasi/fd-write", "wasi:filesystem/preopens"],
  ["wasi/fd-write", "wasi:filesystem/types"],
  ["wasi/fd-write", "wasi:io/streams"],
  ["wasi/file-size", "wasi:filesystem/preopens"],
  ["wasi/file-size", "wasi:filesystem/types"],
  ["wasi/open", "wasi:filesystem/preopens"],
  ["wasi/open", "wasi:filesystem/types"],
  ["wasi/path-create-directory", "wasi:filesystem/preopens"],
  ["wasi/path-create-directory", "wasi:filesystem/types"],
  ["wasi/path-filestat", "wasi:filesystem/preopens"],
  ["wasi/path-filestat", "wasi:filesystem/types"],
  ["wasi/path-read", "wasi:filesystem/preopens"],
  ["wasi/path-read", "wasi:filesystem/types"],
  ["wasi/path-readdir", "wasi:filesystem/preopens"],
  ["wasi/path-readdir", "wasi:filesystem/types"],
  ["wasi/path-remove", "wasi:filesystem/preopens"],
  ["wasi/path-remove", "wasi:filesystem/types"],
  ["wasi/path-remove-directory", "wasi:filesystem/preopens"],
  ["wasi/path-remove-directory", "wasi:filesystem/types"],
  ["wasi/path-rename", "wasi:filesystem/preopens"],
  ["wasi/path-rename", "wasi:filesystem/types"],
  ["wasi/path-unlink-file", "wasi:filesystem/preopens"],
  ["wasi/path-unlink-file", "wasi:filesystem/types"],
  ["wasi/path-write", "wasi:filesystem/preopens"],
  ["wasi/path-write", "wasi:filesystem/types"],
  ["wasi/pread", "wasi:filesystem/preopens"],
  ["wasi/pread", "wasi:filesystem/types"],
  ["wasi/update-tree", "wasi:filesystem/preopens"],
  ["wasi/update-tree", "wasi:filesystem/types"],
  ["wasi/walk-entries", "wasi:filesystem/preopens"],
  ["wasi/walk-entries", "wasi:filesystem/types"],
];
export const JS = [
  ["js/Date", "wasi:clocks/wall-clock"],
  ["js/performance", "wasi:clocks/monotonic-clock"],
  ["js/setTimeout", "wasi:clocks/monotonic-clock"],
  ["js/setInterval", "wasi:clocks/monotonic-clock"],
  ["js/clearTimeout", "wasi:clocks/monotonic-clock"],
  ["js/clearInterval", "wasi:clocks/monotonic-clock"],
  ["js/queueMicrotask", "wasi:io/poll"],
  ["js/process.exit", "wasi:cli/exit"],
  ["js/process.env", "wasi:cli/environment"],
  ["js/Math.random", "wasi:random/random"],
  ["js/crypto", "wasi:random/random"],
  ["js/console", "wasi:cli/stderr"],
  ["js/console", "wasi:cli/stdout"],
  ["js/fetch", "wasi:http/outgoing-handler"],
  ["js/fetch", "wasi:http/types"],
];
export const PREFIXES = [
  "System/",
  "wasi/",
];
export const DEFAULT_GRANT = [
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
];
// END vs.toolchain.cap-table

export function granted(cap, env = process.env) {
  const g = env.VS_GRANT;
  if (g === undefined) return DEFAULT_GRANT.includes(cap);
  return g.split(',').map((s) => s.trim()).filter((s) => s.length > 0).includes(cap);
}

// null when the leaf name may bind under the grant, else the refusal text (the load's X row reason)
export function capRefusal(name, env = process.env) {
  const no = (cap) => `CAP REFUSED: l.${name} reaches ${cap}, which the grant does not hold (VS_GRANT${env.VS_GRANT === undefined ? ' unset: the runtime baseline' : ''})`;
  const host = HOST.filter(([n]) => n === name);
  if (host.length) { for (const [, c] of host) if (!granted(c, env)) return no(c); return null; }
  if (name.startsWith('js/')) {
    const first = JS.find(([p]) => name.startsWith(p));
    if (first) for (const [p, c] of JS) if (p === first[0] && !granted(c, env)) return no(c);
    return null;
  }
  if (PREFIXES.some((p) => name.startsWith(p))) return `CAP REFUSED: l.${name} is host-bound and no capability table maps it (unknown = refused)`;
  return null;
}
