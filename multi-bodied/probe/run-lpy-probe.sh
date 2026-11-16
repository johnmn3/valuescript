#!/usr/bin/env bash
# Phase-0a basilisp probe runner (lane-m/multi-bodied-cohost):
# three sequential basilisp processes over one Eve file domain.
# Verdict = P1 seal/digest == P2-BEFORE seal/digest, P3 == P2-AFTER,
# P3 VALUE carries :touched-by "p2" and :count 42.
# Output lands in lpy-out.txt in the workdir.
#
# Usage:  bash multi-bodied/probe/run-lpy-probe.sh [workdir]
# Needs:  python3 (3.12 known), pip network access (basilisp==0.5.1),
#         and a seat where mmap(MAP_SHARED, PROT_WRITE) is permitted
#         (the hatch subagent sandbox denies it with EPERM — that
#         denial, if it recurs here, is itself the recorded result).
set -u
WORK="${1:-/tmp/mb-lpy-run}"
REPO="$(cd "$(dirname "$0")/../.." && pwd)"
EVE="$REPO/eve"
mkdir -p "$WORK"
OUT="$WORK/lpy-out.txt"
: > "$OUT"
say() { echo "$@" | tee -a "$OUT"; }

if [ ! -x "$WORK/venv/bin/basilisp" ]; then
  say "== install basilisp 0.5.1 =="
  python3 -m venv "$WORK/venv" >>"$OUT" 2>&1
  "$WORK/venv/bin/pip" install basilisp==0.5.1 >>"$OUT" 2>&1 || { say "PIP-INSTALL-FAILED"; exit 3; }
fi
"$WORK/venv/bin/basilisp" version 2>&1 | tee -a "$OUT"

ROOTS="$EVE/src"
for r in adapters/slab-io/protocol/src adapters/http/python/src adapters/crypto/python/src adapters/core/clojure/src adapters/completion/basilisp/src adapters/coll/basilisp/src adapters/slab/heap/src adapters/region/ctypes/src adapters/encoding/python/src adapters/int32/portable/src adapters/codec/byte-array/src adapters/process/python/src adapters/thread/python/src adapters/types/basilisp/src adapters/journal-file/python/src; do
  ROOTS="$ROOTS $EVE/$r"
done
ROOTS="$ROOTS $REPO/multi-bodied"
ARGS=""
for r in $ROOTS; do ARGS="-p $r $ARGS"; done

run_mode() {
  say "== mode: $1 =="
  (cd "$EVE" && PYTHONDONTWRITEBYTECODE=1 PYTHONUNBUFFERED=1 timeout 600 "$WORK/venv/bin/basilisp" run $ARGS -n probe.lpy-main "$1") >>"$OUT" 2>&1
  say "mode $1 exit: $?"
}

rm -rf /tmp/mb-dom-lpy /tmp/mb-dom-lpy.*
run_mode create
run_mode join-swap
run_mode verify
say "== done =="
cat "$OUT"
