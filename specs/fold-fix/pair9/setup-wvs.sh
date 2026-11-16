#!/usr/bin/env bash
# setup-wvs.sh — build the pair9v work dir ($W, default /workspace/jobs/vol/1brc/wvs) for the valuescript layout,
# from the atom.broker box run's pair-6K assets ($SRCW, default /workspace/jobs/vol/1brc/w6k). Read-only links for
# the landed pair 6 / 6K kernel / tools; a private copy of the pair-6 records (the mint seed).
#   tree/      a plain dir: tree/vs = a clone of johnmn3/valuescript at $BR (the toolchain resolves its repo as
#              <toolchain>/../.. and reads <repo>/vs/..., so the clone must sit at a REAL path named vs),
#              tree/specs -> vs/specs; the repro run's repriced toolchain/prices.tsv (link/land = 1500), as
#              atom.broker's repro tree carries it; tree/vs/records = the pair-6 records.
set -euo pipefail
W=${PAIR7_W:-/workspace/jobs/vol/1brc/wvs}; SRCW=${SRCW:-/workspace/jobs/vol/1brc/w6k}; BR=${PAIR7_BR:-grok/1brc-fold-fix}
REMOTE=${REMOTE:-https://github.com/johnmn3/valuescript}; LOCAL=${LOCAL:-/workspace/jobs/vol/1brc/valuescript}
mkdir -p "$W/tree"
[ -d "$W/tree/vs/.git" ] || git clone -q --reference "$LOCAL" --branch "$BR" "$REMOTE" "$W/tree/vs"
ln -sfn vs/specs "$W/tree/specs"
cp "$SRCW/tree/vs/toolchain/prices.tsv" "$W/tree/vs/toolchain/prices.tsv"
[ -d "$W/records" ] || cp -a "$SRCW/records" "$W/records"
rm -rf "$W/tree/vs/records"; cp -a "$SRCW/records" "$W/tree/vs/records"
for d in link pair6k; do [ -e "$W/$d" ] || ln -s "$SRCW/$d" "$W/$d"; done
# bench inputs as REAL files (box 2026-11-15): symlinks into w6k/bench6k reach outside the wasi preopen of the bench
# dir, so the program's slurp/open failed ("errno 63" / "cannot open .../wvs/bench/v500k.txt"). Hardlink when on the
# same filesystem, else copy; then verify the pinned content hashes before anything times them.
mkdir -p "$W/bench/bin" "$W/bench/runs"
for f in v500k.txt m5.txt cfast; do
  [ -L "$W/bench/$f" ] && rm -f "$W/bench/$f"
  [ -f "$W/bench/$f" ] || ln "$SRCW/bench6k/$f" "$W/bench/$f" 2>/dev/null || cp -p "$SRCW/bench6k/$f" "$W/bench/$f" || { echo "bench: cannot place $f"; exit 1; }
done
pin() { local got; got=$(sha256sum < "$W/bench/$1" | cut -c1-8); [ "$got" = "$2" ] || { echo "bench: $1 sha $got != pinned $2"; exit 1; }; }
pin v500k.txt 384cedfe; pin m5.txt d28af308; pin cfast 6d35feb5
echo "bench: v500k 384cedfe m5 d28af308 cfast 6d35feb5 (real files, pins verified)"
echo "wvs ready: tree/vs $(git -C "$W/tree/vs" rev-parse --short HEAD) at $W"
