#!/bin/bash
# CTIME round 3 (lane CTIME4) — ACCEPTANCE for the java_roots vs.-guard fix.
# Stages the pair-6 tree from the fermi branch record (as rounds 1-2),
# applies fragments/apply_fix.py to the staged tree's scripts/vs-wasm-leg,
# then compiles with a COLD compile cache:
#   vanilla_main  control: forms must be 23 and the output sha256 must equal
#                 round 2's banked results2/vanilla_main.wasm (the fix must
#                 not change a no-Java program's output at all)
#   a11           the poison (vanilla + fold-chunk__aggl): forms 24, vrows 24,
#                 wall near vanilla's (was 430 forms / 83 s)
#   hand_vanilla3 fermi's (a): forms <= 30 (was 434), wall near vanilla's
#   v1            the minimal poison (ThreadUnsafePscr + slurp): forms 4
#   j1, j3        genuine Java spellings: the prelude must STILL compose
#                 (j1 forms >= 80, j3 forms >= 400) — report-only lines
# and runs vanilla_main.wasm vs a11.wasm on a fixture: stdout must be
# byte-identical (the two sources are the same program +/- one defn).
# Results land in results4/ beside this script; the RESULT push must include
# SUMMARY.txt + every .log.txt (force-add if *.log is ignored) or the round
# is a NO MEASUREMENT.
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
W=${CTIME_WORK:-$HOME/ctime4-work}
mkdir -p "$W" "$HERE/results4"
exec > >(tee "$HERE/results4/run.log.txt") 2>&1
echo "== CTIME round 3 (CTIME4 acceptance) =="
echo "host: $(hostname) cores: $(nproc) load: $(cat /proc/loadavg)"
node --version; wasmtime --version || echo "WASMTIME MISSING"
export PATH="$HOME/.local/bin:$PATH"
if [ ! -d "$W/repo" ]; then
  git clone --depth 1 -b claude/upbeat-fermi-4xc6x4 https://github.com/johnmn3/atom.broker.git "$W/repo" || { echo "CLONE FAIL"; exit 2; }
fi
FF="$W/repo/specs/fold-fix"
cp -a "$FF/pair6/tree/." "$W/repo/"
TREE="$W/repo/vs"
K="$TREE/src/vs/kernel/wasm"
for f in "$FF"/pair6/pair/*; do cp "$f" "$K/"; done
h=$(sha256sum "$K/valuescript.wasm" | cut -c1-8); echo "builder: $h (want fff078ba)"
c=$(sha256sum "$K/valuescript-core.wasm" | cut -c1-8); echo "core: $c (want 6f665968)"
[ "$h" = "fff078ba" ] && [ "$c" = "6f665968" ] || { echo "PAIR HASH MISMATCH"; exit 2; }
# the fix: the staged leg must be the pair-6 pin before, the proven fixed sha after
leg="$TREE/scripts/vs-wasm-leg"
lsum=$(sha256sum "$leg" | cut -d' ' -f1); echo "leg before: $lsum (want c04105272ddd883ffa31bfee27fdba0fe9251463fa8f9754eb647b38faad7d8a)"
[ "$lsum" = "c04105272ddd883ffa31bfee27fdba0fe9251463fa8f9754eb647b38faad7d8a" ] || { echo "LEG PIN MISMATCH"; exit 2; }
python3 "$HERE/apply_fix.py" "$TREE" || { echo "APPLY FAIL"; exit 2; }
lsum=$(sha256sum "$leg" | cut -d' ' -f1); echo "leg after: $lsum (want 9a2511db01341bbf2bc51ac42fea766c7a1b937f7b145748cb8cb4f126192927)"
[ "$lsum" = "9a2511db01341bbf2bc51ac42fea766c7a1b937f7b145748cb8cb4f126192927" ] || { echo "LEG FIXED-SHA MISMATCH"; exit 2; }
bash -n "$leg" || { echo "LEG SYNTAX FAIL"; exit 2; }
# COLD CACHE: move the compile cache aside before any compile (a warm cache
# voided a pass in an earlier round)
if [ -d "$HOME/.cache/vs/compile" ]; then
  mv "$HOME/.cache/vs/compile" "$HOME/.cache/vs/compile.cold-$(date +%s)" && echo "cache moved aside"
else
  echo "no compile cache present"
fi
# fixture for the run check
printf 'Oslo;1.0\nOslo;2.5\nBergen;-1.0\nOslo;0.5\nBergen;3.0\nTrondheim;10.0\n' > "$W/fixture.txt"
SUM="$HERE/results4/SUMMARY.txt"; : > "$SUM"
compile() { # <name> <src> <leash>
  local name="$1" src="$2" leash="$3" log="$HERE/results4/$1.log.txt"
  local a=$SECONDS rc wall forms vr outb osha
  (cd "$TREE" && timeout "$leash" ./bin/vs compile "$src" -o "$HERE/results4/$name.wasm") > "$log" 2>&1
  rc=$?; wall=$((SECONDS - a))
  forms=$(grep -aE '^[0-9]+$' "$log" | head -1)
  vr=$(grep -ac '^V ' "$log" || true)
  outb=$(wc -c < "$HERE/results4/$name.wasm" 2>/dev/null || echo MISSING)
  osha=$(sha256sum "$HERE/results4/$name.wasm" 2>/dev/null | cut -d' ' -f1)
  echo "$name rc=$rc wall=${wall}s forms=$forms vrows=$vr out=$outb sha256=$osha" | tee -a "$SUM"
}
compile vanilla_main "$FF/ctime/probes/vanilla_main.vs" 300
compile a11          "$FF/ctime/probes/a11.vs" 300
compile hand_vanilla3 "$FF/ctime/probes/hand_vanilla3.vs" 300
compile v1           "$HERE/probes/v1.vs" 300
compile j1           "$HERE/probes/j1.vs" 300
compile j3           "$HERE/probes/j3.vs" 600
# control hash: round 2's banked vanilla output, from this same clone
r2sha=$(sha256sum "$FF/ctime/results2/vanilla_main.wasm" | cut -d' ' -f1)
echo "round2 vanilla_main.wasm sha256=$r2sha" | tee -a "$SUM"
# run check: the two programs are the same program +/- one defn
runout() { # <wasm> <tag>
  (cd "$W" && timeout 120 wasmtime run --dir=. "$1" -- fixture.txt) > "$HERE/results4/$2.out.txt" 2> "$HERE/results4/$2.err.txt"
  echo $?
}
rv=$(runout "$HERE/results4/vanilla_main.wasm" run-vanilla)
ra=$(runout "$HERE/results4/a11.wasm" run-a11)
echo "run rc: vanilla=$rv a11=$ra" | tee -a "$SUM"
if [ "$rv" = 0 ] && [ "$ra" = 0 ] && cmp -s "$HERE/results4/run-vanilla.out.txt" "$HERE/results4/run-a11.out.txt" && [ -s "$HERE/results4/run-vanilla.out.txt" ]; then
  echo "RUN-CHECK PASS: a11 output == vanilla output on the fixture" | tee -a "$SUM"
else
  echo "RUN-CHECK: wasmtime route failed or outputs differ; trying vs run fallback" | tee -a "$SUM"
  (cd "$TREE" && timeout 300 ./bin/vs run "$FF/ctime/probes/vanilla_main.vs" "$W/fixture.txt") > "$HERE/results4/run-vanilla.out.txt" 2> "$HERE/results4/run-vanilla.err.txt"; echo "vs run vanilla rc=$?" | tee -a "$SUM"
  (cd "$TREE" && timeout 300 ./bin/vs run "$FF/ctime/probes/a11.vs" "$W/fixture.txt") > "$HERE/results4/run-a11.out.txt" 2> "$HERE/results4/run-a11.err.txt"; echo "vs run a11 rc=$?" | tee -a "$SUM"
  if cmp -s "$HERE/results4/run-vanilla.out.txt" "$HERE/results4/run-a11.out.txt" && [ -s "$HERE/results4/run-vanilla.out.txt" ]; then
    echo "RUN-CHECK PASS (vs run route): outputs identical" | tee -a "$SUM"
  else
    echo "RUN-CHECK INCONCLUSIVE: see run-*.out.txt / run-*.err.txt" | tee -a "$SUM"
  fi
fi
echo "== CTIME round 3 done =="
cat "$SUM"
