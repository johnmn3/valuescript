#!/bin/bash
# CTIME round 2 — compile-time blowup bisect: the combination lattice over the
# three hand defns (line-skip__f6 = S, fold-chunk__aggl = G, cuts__f6 = C),
# with the round-1 receipt defect fixed: full logs banked as <name>.log.txt
# (round 1's *.log never reached git), every V row banked as <name>.vrows.txt,
# per-probe V analytics + log tails in SUMMARY.txt / TAILS.txt.
# Self-contained like round 1: stages the pair-6 tree from the fermi branch
# record, installs the pair-6 pair FILES (no pair build), compiles each probe
# under a hard leash. Results land in results2/ next to this script.
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
W=${CTIME_WORK:-$HOME/ctime-work}
mkdir -p "$W" "$HERE/results2"
exec > >(tee "$HERE/results2/run.log.txt") 2>&1
echo "== CTIME round 2 =="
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
PROBES="vanilla_main:420 a1:300 a11:600 a2:600 a8:600 a9:600 a5:300 a6:600 a3:600 hand_vanilla3:900"
: > "$HERE/results2/SUMMARY.txt"
: > "$HERE/results2/TAILS.txt"
for spec in $PROBES; do
  name=${spec%%:*}; leash=${spec##*:}
  src="$HERE/probes/$name.vs"
  log="$HERE/results2/$name.log.txt"
  vr="$HERE/results2/$name.vrows.txt"
  a=$SECONDS
  (cd "$TREE" && timeout "$leash" ./bin/vs compile "$src" -o "$HERE/results2/$name.wasm") > "$log" 2>&1
  rc=$?
  wall=$((SECONDS - a))
  grep -a "^V " "$log" > "$vr" || true
  vrows=$(wc -l < "$vr")
  gaps=$(awk '$3 == 0 { n++ } END { print n + 0 }' "$vr")
  peak=$(awk '$4 > p { p = $4 } END { print p + 0 }' "$vr")
  firstv=$(head -1 "$vr")
  lastv=$(tail -1 "$vr")
  receipt=$(grep -aE "WINDOWED|forms=" "$log" | tail -1)
  loglines=$(wc -l < "$log")
  outb=$(wc -c < "$HERE/results2/$name.wasm" 2>/dev/null || echo MISSING)
  echo "$name rc=$rc wall=${wall}s leash=${leash}s vrows=$vrows gaps=$gaps peak=$peak out=$outb loglines=$loglines" | tee -a "$HERE/results2/SUMMARY.txt"
  echo "  firstV: $firstv" | tee -a "$HERE/results2/SUMMARY.txt"
  echo "  lastV:  $lastv" | tee -a "$HERE/results2/SUMMARY.txt"
  echo "  receipt: $receipt" | tee -a "$HERE/results2/SUMMARY.txt"
  { echo "===== $name (last 15 lines) ====="; tail -15 "$log"; } >> "$HERE/results2/TAILS.txt"
done
echo "== CTIME round 2 done =="
cat "$HERE/results2/SUMMARY.txt"
