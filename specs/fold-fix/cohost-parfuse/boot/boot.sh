#!/bin/bash
# boot.sh build|run — cohost on VS, the 11-07 REPL-boot route (atom.broker docs/vs-cohost/tools/build.sh + run-repl.sh),
# parameterized for this lane. ONE log per call on stdout; failures write DIE.
#   boot.sh build <vs-root> <cohost-src> <out.wasm> [<prog.vs>]   compile the REPL-carrying boot program (vs_cohost_repl.vs
#                                                                 beside this script, or <prog.vs> for a miniature) with
#                                                                 the REPL attached
#   boot.sh run <out.wasm> <script.repl> [<cohost-src>]           run it with VS_REPL_ATTACH=1 and the script on stdin;
#                                                                 / is /home/user (paths in a script: /valuescript/…,
#                                                                 /wt/cohost-main/…)
set -uo pipefail
H="$(cd "$(dirname "$0")" && pwd)"
say(){ echo "[$(TZ=America/New_York date '+%I:%M:%S %p ET')] $*"; }
case "${1:-}" in
build)
  VR=$2; CS=$(cd "$3" && pwd); OUT=$4; PROG=${5:-$H/vs_cohost_repl.vs}
  # VS_HOST_ROOTS: cohost's sources read as :vs, never :clj (06ad18b14 / eac6bb1b5): their :clj branches are the JVM's
  # the windowed compile route by default: the session route's link writes this program's "" leaves wrong and the boot
  # traps at form90 in prog-h-ns-load! (MEASURED: boot18 built without it, 2026-11-20 7:10 PM ET, rc 134 at once)
  export VS_CLI_COMPILE=${VS_CLI_COMPILE:-windowed}
  export VS_HOST_ROOTS=$CS VS_CLJ_ROOTS=$CS VS_COMPILE_WINDOW_BYTES=${VS_COMPILE_WINDOW_BYTES:-120000} VS_JAVA_QUOTED=${VS_JAVA_QUOTED:-0}
  say "BUILD route=$VS_CLI_COMPILE prog=$(basename $PROG) vs=$(git -C $VR rev-parse --short=9 HEAD) builder=$(sha256sum $VR/src/vs/kernel/wasm/valuescript.wasm | cut -c1-16) cohost=$(git -C $CS rev-parse --short=9 HEAD) load=$(cut -d' ' -f1 /proc/loadavg)"
  cd "$(dirname "$PROG")"; s=$(date +%s)
  $VR/bin/vs compile --repl --debug "$(basename $PROG)" -o "$OUT" > "$OUT.log" 2>&1; rc=$?
  say "BUILD rc=$rc $(( $(date +%s) - s ))s out=$(ls -l "$OUT" 2>/dev/null | awk '{print $5}')B"
  [ $rc = 0 ] || { say "DIE build rc=$rc"; grep -a -E '^X |^E |macro|Unable' "$OUT.log" | sort | uniq -c | sort -rn | head -12 | cut -c1-260; exit 1; } ;;
run)
  MOD=$(cd "$(dirname "$2")" && pwd)/$(basename "$2"); SC=$(cd "$(dirname "$3")" && pwd)/$(basename "$3"); CS=${4:-/wt/cohost-main/src}
  say "RUN module=$(sha256sum $MOD | cut -c1-16) script=$(basename $SC) load=$(cut -d' ' -f1 /proc/loadavg)"
  cd /home/user; s=$(date +%s)
  wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 --dir "/home/user::/" \
    --env VS_REPL_ATTACH=1 --env VS_REPL_PATH=$CS "$MOD" < "$SC"; rc=$?
  say "RUN rc=$rc $(( $(date +%s) - s ))s"; [ $rc = 0 ] || say "DIE run rc=$rc" ;;
*) echo "usage: boot.sh build|run …" >&2; exit 2 ;;
esac
