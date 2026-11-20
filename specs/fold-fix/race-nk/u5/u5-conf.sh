#!/bin/bash
# u5-conf.sh <label> <image.wasm> <runner.vs (eve-relative)> [eve root] — an eve test runner on ValueScript through THE
# SESSION route: compiled by this worktree's launcher in the dev image (VS_CLI_SESSION_IMAGE, VS_CLI_HOST=embed,
# VS_CLI_COMPILE=session, the prelude whole), over hosts.edn's :vs roots (VS_EVE_ROOT) plus adapters/flat-io/test and
# test (VS_CLJ_ROOTS, as eve's bb test:vs adds its test roots), the program linked by the installed pair; then run under
# wasmtime from eve's root (`--dir .`, as bb test:vs: the tests read fixtures by relative path). Writes
# /home/user/w/runs/u5/<label>/{compile.log,run.out,summary}; the session dir is kept.
set -u
LBL=$1; IMG=$2; RUN=$3; EVE=${4:-/home/user/w/eve-u5}
U5=/home/user/w/wt/u5; X=/home/user/w/runs/u5/$LBL; C=/home/user/w/runs/u5/cache-$(sha256sum < "$IMG" | cut -c1-16)
rm -rf "$X"; mkdir -p "$X/tmp" "$C"; S=$X/summary; : > $S
say(){ echo "[$(TZ=America/New_York date '+%I:%M:%S %p ET')] $*" >> $S; }
say "image $(sha256sum < "$IMG" | cut -c1-16) · tree $(git -C $U5 rev-parse --short HEAD) · eve $(git -C "$EVE" rev-parse --short HEAD)$(git -C "$EVE" diff --quiet HEAD || echo +dirty) · runner $RUN"
t0=$(date +%s)
(cd "$EVE" && TMPDIR=$X/tmp XDG_CACHE_HOME=$C VS_EVE_ROOT="$EVE" VS_CLJ_ROOTS="$EVE/adapters/flat-io/test:$EVE/test" \
  VS_CLI_SESSION_IMAGE="$IMG" VS_CLI_HOST=embed VS_CLI_COMPILE=session VS_SESSION_PRELUDE=whole VS_SESSION_KEEP=1 \
  env ${U5_EXTRA_ENV:-} timeout ${U5_TIMEOUT:-1800} bash $U5/scripts/vs-wasm-leg --cli compile "$RUN" -o $X/prog.wasm) > $X/compile.log 2>&1; rc=$?
K=$(ls -td $X/tmp/vs-session-compile.* 2>/dev/null | head -1)
say "compile rc=$rc in $(( $(date +%s) - t0 )) s · kept $K"
if [ -n "$K" ]; then
  say "rows: V $(grep -ac '^V ' $K/rows) · E $(grep -ac '^E ' $K/rows) · D $(grep -a '^D ' $K/rows | cut -c1-14 | tr '\n' '|')"
  say "E rows: $(grep -ah '^E ' $K/rows $K/err | cut -c1-160 | sort | uniq -c | sort -rn | head -8 | tr '\n' '|')"
  say "err tail: $(grep -av '^W ' $K/err | tail -3 | cut -c1-300 | tr '\n' '|')"
fi
[ $rc = 0 ] && [ -s $X/prog.wasm ] || { say "DONE (no program)"; exit 1; }
t0=$(date +%s)
(cd "$EVE" && timeout ${U5_RUN_TIMEOUT:-600} wasmtime run --dir . -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 $X/prog.wasm) > $X/run.out 2> $X/run.err; rc=$?
say "run rc=$rc in $(( $(date +%s) - t0 )) s · $(grep -aE '^[0-9]+ passed, [0-9]+ failed' $X/run.out | tail -1) · fails: $(grep -ac 'FAIL' $X/run.out)"
say "DONE"
