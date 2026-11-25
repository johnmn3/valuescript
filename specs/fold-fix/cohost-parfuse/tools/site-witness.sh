#!/bin/bash
# site-witness.sh <pair-dir> <tree> <program.vs> [args…] — what the compiler DECIDED for a fold program on a pair, read
# from the compile's own trace lines (VS_ROW_TRACE / VS_F5_TRACE; the kept window outputs of the frozen launcher, which
# forwards no trace to stderr). It runs the program once on the mesh (W workers, default 4) and prints
#   - every trace line, counted;
#   - WITNESS lines: arm A' took the site · the vars the defer hook forced (the split-lines var must not be one) ·
#     F6 LIN wrote an accumulator in place · the F5 tier of each step — for the reader to judge, nothing is asserted;
#   - the program's last output lines.
# rc 0 when the run's rc is 0. It asserts nothing about speed; the scoreboard does that.
# env: W (workers) · RUNG=why · UNI=why · BYTEROW=trace · OUT (a directory to keep the windows in; default a temp dir)
set -uo pipefail
P=$1; T=$2; PROG=$3; shift 3
O=${OUT:-$(mktemp -d)}; mkdir -p "$O/tmp"
cd "$T" || exit 2
env TMPDIR="$O/tmp" VS_WINDOWS_KEEP=1 VS_ROW_TRACE=1 VS_F5_TRACE=1 VS_RUNG="${RUNG:-}" VS_UNI_FRAME="${UNI:-}" VS_BYTEROW="${BYTEROW:-}" \
  VALUESCRIPT_PATH="$P/valuescript.wasm" VALUESCRIPT_CORE_PATH="$P/valuescript-core.wasm" \
  timeout 900 bin/vs mesh "$PROG" --workers "${W:-4}" -- "$@" > "$O/run.out" 2> "$O/run.err"
rc=$?
tr=$(grep -ahE "VS_ROW_TRACE|VS_F5_TRACE|RUNG-OFF|SCOPE-OPEN|UNI-GAP" $(find "$O/tmp" -name out.txt) "$O/run.err" 2>/dev/null)
echo "site-witness: rc=$rc builder $(sha256sum "$P/valuescript.wasm" | cut -c1-16) tree $(git rev-parse --short=10 HEAD) $(basename "$PROG") [$(TZ=America/New_York date '+%I:%M:%S %p ET')]"
printf '%s\n' "$tr" | sort | uniq -c | cut -c1-300
w(){ printf 'WITNESS %-34s %s\n' "$1" "$2"; }
w "arm A' took the site" "$(printf '%s\n' "$tr" | grep -c "site: arm A' cuts the chunks")"
w "vars forced (no split-lines var)" "$(printf '%s\n' "$tr" | grep -a "force " | sed -E 's/.*force ([^ ]+) before.*/\1/' | tr '\n' ' ')"
w "site emission kept deferred" "$(printf '%s\n' "$tr" | grep -c "site emission: ")"
w "LIN wrote in place" "$(printf '%s\n' "$tr" | grep -c "LIN: ")"
w "F5 tiers" "$(printf '%s\n' "$tr" | grep -a "VS_F5_TRACE" | sed 's/VS_F5_TRACE //' | tr '\n' ';')"
grep -a "BYTEROW" "$O/run.out" | sort | uniq -c | head -3
grep -av "^{" "$O/run.out" | tail -3 | cut -c1-300
[ -n "${OUT:-}" ] || rm -rf "$O"
exit $rc
