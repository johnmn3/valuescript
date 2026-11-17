#!/bin/bash
# u5-flat1.sh <label> <image.wasm> [eve root] — eve's flat1.vs compiled in THE SESSION on a dev image, the r9-dev.sh route
# (U3.md 2:41 AM ET; LOG.md 2:36 PM ET): VS_CLI_HOST=embed VS_CLI_COMPILE=session VS_COMPILE_WINDOW_BYTES=1
# VALUESCRIPT_PATH=<image> VS_SESSION_KEEP=1, this worktree's launcher, a fresh TMPDIR and a fresh cwasm cache
# (XDG_CACHE_HOME per run: the shared cache keyed by the image sha alone was rewritten once by a debug embedder, U3.md).
# On the merged launcher (the macro lane's compile_session) the image is VS_CLI_SESSION_IMAGE and the prelude is staged
# whole by VS_SESSION_PRELUDE=whole (the race launcher stages it whole and reads neither variable).
# Writes /home/user/w/runs/u5/<label>/{flat1.log,summary}; the kept session dir is under tmp/.
set -u
LBL=$1; IMG=$2; EVE=${3:-/home/user/w/eve-u5}
U5=/home/user/w/wt/u5; X=/home/user/w/runs/u5/$LBL
rm -rf "$X"; mkdir -p "$X/tmp" "$X/cache"
S="$X/summary"; : > "$S"
say(){ echo "[$(TZ=America/New_York date '+%I:%M:%S %p ET')] $*" >> "$S"; }
say "image $IMG sha $(sha256sum "$IMG" | cut -c1-16) · embedder $(sha256sum $U5/term/hosts/c/vs-embed | cut -c1-16) · tree $(git -C $U5 rev-parse --short HEAD) · eve $(git -C "$EVE" rev-parse --short HEAD) · $(wasmtime --version)"
t0=$(date +%s)
(cd $U5/specs/fold-fix/race-nk/eve && TMPDIR=$X/tmp XDG_CACHE_HOME=$X/cache VS_EVE_ROOT="$EVE" VS_CLI_HOST=embed \
  VS_CLI_COMPILE=session VS_COMPILE_WINDOW_BYTES=1 VALUESCRIPT_PATH="$IMG" VS_CLI_SESSION_IMAGE="$IMG" VS_SESSION_PRELUDE=whole \
  VS_SESSION_KEEP=1 env ${U5_EXTRA_ENV:-} \
  timeout ${U5_COMPILE_TIMEOUT:-1800} bash $U5/scripts/vs-wasm-leg --cli compile flat1.vs -o $X/flat1.wasm) > $X/flat1.log 2>&1; rc=$?
K=$(ls -td $X/tmp/vs-session-compile.* 2>/dev/null | head -1)
say "rc=$rc in $(( $(date +%s) - t0 )) s · kept $K"
if [ -n "$K" ]; then
  say "rows: V $(grep -ac '^V ' $K/rows) · E $(grep -ac '^E ' $K/rows) (err: E $(grep -ac '^E ' $K/err)) · L $(grep -ac '^L ' $K/rows) · D $(grep -a '^D ' $K/rows | cut -c1-20 | tr '\n' '|')"
  say "last V: $(grep -a '^V ' $K/rows | tail -1 | cut -c1-200)"
  say "E rows: $(grep -ah '^E ' $K/rows $K/err | cut -c1-160 | sort | uniq -c | sort -rn | head -12 | tr '\n' '|')"
  say "err tail: $(grep -av '^W ' $K/err | tail -4 | cut -c1-300 | tr '\n' '|')"
fi
say "DONE"
