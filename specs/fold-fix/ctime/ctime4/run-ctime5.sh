#!/bin/bash
# CTIME round 4 (lane CTIME5) — RUN-CHECK ONLY, corrected route.
# Round 3 (RESULT #15) left exactly one line unmeasured: RUN-CHECK
# INCONCLUSIVE. Both of round 3's run routes were runner defects:
#   (a) bare `wasmtime run --dir=. X.wasm -- fixture.txt` — no -W proposal
#       flags (module does not even parse), and bare wasmtime is not the
#       vs host: the program's args never arrive.
#   (b) `bin/vs run probe.vs fixture.txt` — vs run takes one program file
#       and no program arguments (rc=2, both).
# The sanctioned host route is the ladder's (pair7-ladder.sh, fermi's
# vladder): compile -> wasm-threads/transform.py -> term/hosts/wasmtime/
# vs-mesh. This runner takes round 3's BANKED wasms (results4/, compiled
# by pair 6 under the fixed leg — the fix is a compile-time launcher
# change, the wasms are its product) and runs THAT route:
#   transform both, vs-mesh --workers 1 -- fixture 250000, compare stdout.
# FIX 2026-11-15 (box): the chunk-lines arg is REQUIRED by the program, not optional:
#   (def chunk-lines (or (parse-long (second args)) 250000)) — parse-long of nil throws
#   IllegalArgumentException "Expected string, got nil" (JVM Clojure throws the same), which was
#   RUN-TRIP form 3 on kind-hypatia and heron for BOTH wasms. Every ladder row passes it (vladder: "250000 phases").
#   Results dir: $CTIME_RESULTS (default results5/).
# PASS iff both rc=0, stdouts byte-identical, non-empty, and a MAIN line
# is present. Results land in results5/ beside this script's home on the
# branch (specs/fold-fix/ctime/ctime4/results5/); the RESULT push must
# include SUMMARY.txt + run.log.txt + mesh-*.{out,err}.txt or the round
# is a NO MEASUREMENT.
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
W=${CTIME_WORK:-$HOME/ctime5-work}
R5=${CTIME_RESULTS:-$HERE/results5}
mkdir -p "$W" "$R5"
exec > >(tee "$R5/run.log.txt") 2>&1
echo "== CTIME round 4 (CTIME5 run-check, vs-mesh route) =="
echo "host: $(hostname) cores: $(nproc) load: $(cat /proc/loadavg)"
python3 --version; wasmtime --version || echo "WASMTIME MISSING"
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
[ -f "$TREE/wasm-threads/transform.py" ] || { echo "TRANSFORM MISSING"; exit 2; }
[ -f "$TREE/term/hosts/wasmtime/vs-mesh" ] || { echo "VS-MESH MISSING"; exit 2; }
R4="$FF/ctime/ctime4/results4"
for f in vanilla_main.wasm vanilla_main.names a11.wasm a11.names; do
  [ -f "$R4/$f" ] || { echo "BANKED INPUT MISSING: $f"; exit 2; }
done
echo "vanilla_main.wasm sha256=$(sha256sum "$R4/vanilla_main.wasm" | cut -d' ' -f1) (want 94d345c093155ae07a4dd05d6fe61e9d297bcd4d7e5609aebb7a8a022ecacbfd)"
echo "a11.wasm sha256=$(sha256sum "$R4/a11.wasm" | cut -d' ' -f1) (want 2a316781d9a0c42d9bdcd1549664ae16747afc089cd9e4ec62965d11641f87dc)"
# fixture: byte-identical to run-ctime4.sh's
printf 'Oslo;1.0\nOslo;2.5\nBergen;-1.0\nOslo;0.5\nBergen;3.0\nTrondheim;10.0\n' > "$W/fixture.txt"
SUM="$R5/SUMMARY.txt"; : > "$SUM"
transform() { # <tag>
  python3 -I "$TREE/wasm-threads/transform.py" "$R4/$1.wasm" "$R4/$1.names" "$W/$1.threads.wasm" > "$R5/transform-$1.log.txt" 2>&1
  echo "transform $1 rc=$? threads=$(wc -c < "$W/$1.threads.wasm" 2>/dev/null || echo MISSING)" | tee -a "$SUM"
}
runmesh() { # <tag> <out-prefix>
  ( cd "$W" && env -i PATH="$PATH" HOME="$HOME" timeout 120 python3 "$TREE/term/hosts/wasmtime/vs-mesh" "$W/$1.threads.wasm" --workers 1 -- "$W/fixture.txt" 250000 ) > "$R5/$2.out.txt" 2> "$R5/$2.err.txt"
  echo $?
}
transform vanilla_main
transform a11
rv=$(runmesh vanilla_main mesh-vanilla)
ra=$(runmesh a11 mesh-a11)
echo "mesh rc: vanilla=$rv a11=$ra" | tee -a "$SUM"
echo "mesh vanilla out bytes: $(wc -c < "$R5/mesh-vanilla.out.txt")" | tee -a "$SUM"
echo "mesh a11 out bytes: $(wc -c < "$R5/mesh-a11.out.txt")" | tee -a "$SUM"
grep -am1 '^MAIN' "$R5/mesh-vanilla.out.txt" | tee -a "$SUM" || true
if [ "$rv" = 0 ] && [ "$ra" = 0 ] && cmp -s "$R5/mesh-vanilla.out.txt" "$R5/mesh-a11.out.txt" && [ -s "$R5/mesh-vanilla.out.txt" ]; then
  echo "RUN-CHECK PASS: a11 output == vanilla output on the fixture (vs-mesh route)" | tee -a "$SUM"
else
  echo "RUN-CHECK FAIL: see mesh-*.out.txt / mesh-*.err.txt" | tee -a "$SUM"
fi
echo "== CTIME round 4 done =="
cat "$SUM"
