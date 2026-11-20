#!/bin/bash
# CTIME round 1 — compile-time blowup bisect on a real box.
# Self-contained: stages the pair-6 tree from the fermi branch record, installs
# the pair-6 pair FILES (no pair build), compiles each probe under a hard
# leash, and writes results/ next to this script: one <name>.log per probe
# (full compiler output) + SUMMARY.txt (one line per probe + WINDOWED lines).
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
W=${CTIME_WORK:-$HOME/ctime-work}
mkdir -p "$W" "$HERE/results"
exec > >(tee "$HERE/results/run.log") 2>&1
echo "== CTIME round 1 =="
echo "host: $(hostname) cores: $(nproc) load: $(cat /proc/loadavg)"
node --version; wasmtime --version || echo "WASMTIME MISSING"
export PATH="$HOME/.local/bin:$PATH"
if [ ! -d "$W/repo" ]; then
  git clone --depth 1 -b claude/upbeat-fermi-4xc6x4 https://github.com/johnmn3/atom.broker.git "$W/repo" || { echo "CLONE FAIL"; exit 2; }
fi
FF="$W/repo/specs/fold-fix"
# pair6/tree is a PIN OVERLAY (src/tests/scripts subsets, no bin/): overlay it
# onto the clone root, exactly as repro-pair6.sh does; the full tree is the
# clone's own vs/.
cp -a "$FF/pair6/tree/." "$W/repo/"
TREE="$W/repo/vs"
K="$TREE/src/vs/kernel/wasm"
for f in "$FF"/pair6/pair/*; do cp "$f" "$K/"; done
h=$(sha256sum "$K/valuescript.wasm" | cut -c1-8); echo "builder: $h (want fff078ba)"
c=$(sha256sum "$K/valuescript-core.wasm" | cut -c1-8); echo "core: $c (want 6f665968)"
[ "$h" = "fff078ba" ] && [ "$c" = "6f665968" ] || { echo "PAIR HASH MISMATCH"; exit 2; }
PROBES="b0:300 b5:180 b6:180 b7:180 b1:300 b8:300 b3:300 b4:300 vanilla_main:420 hv1:900 a6:600 a3:600 hand_vanilla3:900"
: > "$HERE/results/SUMMARY.txt"
for spec in $PROBES; do
  name=${spec%%:*}; leash=${spec##*:}
  src="$HERE/probes/$name.vs"
  log="$HERE/results/$name.log"
  a=$SECONDS
  (cd "$TREE" && timeout "$leash" ./bin/vs compile "$src" -o "$HERE/results/$name.wasm") > "$log" 2>&1
  rc=$?
  wall=$((SECONDS - a))
  win=$(grep -a "^WINDOWED" "$log" | tail -1)
  vrows=$(grep -ac "^V " "$log" || true)
  outb=$(wc -c < "$HERE/results/$name.wasm" 2>/dev/null || echo MISSING)
  echo "$name rc=$rc wall=${wall}s leash=${leash}s vrows=$vrows out=$outb | $win" | tee -a "$HERE/results/SUMMARY.txt"
done
echo "== CTIME round 1 done =="
cat "$HERE/results/SUMMARY.txt"
