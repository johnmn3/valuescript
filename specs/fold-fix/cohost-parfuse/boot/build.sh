#!/usr/bin/env bash
# Compile the REPL-carrying boot program once (cohost proper + the VS host + the REPL): ~5 min on this box.
#   bash tools/build.sh [out.wasm]      default /root/workspace/vs-cohost/build/vs_cohost_repl.wasm
set -u
HERE="$(cd "$(dirname "$0")/.." && pwd)"
OUT="${1:-/root/workspace/vs-cohost/build/vs_cohost_repl.wasm}"
mkdir -p "$(dirname "$OUT")"
export VS_CLJ_ROOTS="${VS_CLJ_ROOTS:-/home/user/src/cohost/src}"
# the builder's closure table is one page per compile window (boot.vs clo_add: 4094 entries, `die 122` past it, no
# message); cohost whole in the default 320 KB windows overflowed it (build7: exit 122 after 28 min), so the windows
# are smaller — each window is its own process, with its own table
export VS_COMPILE_WINDOW_BYTES="${VS_COMPILE_WINDOW_BYTES:-120000}"
# the table is per compile, not per window (build8 died the same way): the prelude's closures must fit it. A class
# the shim names only as a quoted token composes nothing (vs-wasm-leg VS_JAVA_QUOTED=0): 74 -> 6 java files for the
# shim, ~850 closures fewer in the prelude (MEASURED 2026-11-07)
export VS_JAVA_QUOTED="${VS_JAVA_QUOTED:-0}"
# the boot program's macros (eve.host/defcore and kin) expand only through their own fns, loaded into the
# running compiler — a batch compile refuses them BY DESIGN (boot.vs THE MACRO LOAD). The boot compile is
# therefore definitionally the launcher's session compile (vs-wasm-leg compile_session), which loads each
# defmacro before the forms after it and links the session dump as a program.
export VS_CLI_HOST="${VS_CLI_HOST:-embed}"
export VS_CLI_COMPILE="${VS_CLI_COMPILE:-session}"
cd "$HERE/boot" && exec vs compile --repl --debug vs_cohost_repl.vs -o "$OUT"
