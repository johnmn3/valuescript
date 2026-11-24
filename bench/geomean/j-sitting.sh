#!/usr/bin/env bash
# j-sitting.sh — the full bench sitting on the J box (quiet box, clean
# timings). Filed through the job agent by lane bench/language-suites-port;
# runs unattended, writes everything under ~/bench-sitting-J/, and prints
# sha256s at the end. The lane collects the files via ssh and banks them.
set -uo pipefail

OUT="$HOME/bench-sitting-J"
mkdir -p "$OUT"
export PATH="$HOME/.local/bin:/usr/local/bin:$PATH"

# Toolchain: wasmtime is required by bin/vs. Install 45.0.1 if absent.
if ! command -v wasmtime >/dev/null 2>&1; then
  echo "wasmtime absent — installing 45.0.1"
  curl -sL https://github.com/bytecodealliance/wasmtime/releases/download/v45.0.1/wasmtime-v45.0.1-x86_64-linux.tar.xz -o /tmp/wasmtime.tar.xz \
    && mkdir -p "$HOME/.local/bin" \
    && tar -xJf /tmp/wasmtime.tar.xz -C /tmp \
    && cp /tmp/wasmtime-v45.0.1-x86_64-linux/wasmtime "$HOME/.local/bin/" \
    && chmod +x "$HOME/.local/bin/wasmtime"
fi
echo "node: $(node --version 2>&1) · wasmtime: $(wasmtime --version 2>&1) · load: $(cat /proc/loadavg)"

rm -rf "$HOME/bench-run-vs"
git clone --depth 1 --branch bench/language-suites-port https://github.com/johnmn3/valuescript.git "$HOME/bench-run-vs" 2>&1 | tail -1
cd "$HOME/bench-run-vs"
echo "valuescript tip: $(git rev-parse HEAD)"

VS="./bin/vs run"
t() { # label, timeout_s, cmd...
  local label="$1" tmo="$2"; shift 2
  local s e rc
  s=$(date +%s%N)
  timeout "$tmo" "$@" > "$OUT/$(echo "$label" | tr '/ ' '__').log" 2>&1; rc=$?
  e=$(date +%s%N)
  echo "$label  $(awk "BEGIN{printf \"%.2f\", ($e-$s)/1e9}")s  rc=$rc" | tee -a "$OUT/times.txt"
}

# ---- 1. geomean sitting (registry sizes, per-bench timeout 1800s) ----
node bench/geomean/sitting.mjs --box j --timeout-ms 1800000 --out "$OUT/runs-j.json" > "$OUT/sitting.log" 2>&1
echo "sitting rc=$?" | tee -a "$OUT/times.txt"
node bench/geomean/report.mjs "$OUT/runs-j.json" > "$OUT/geomean-report.md" 2>&1

# ---- 2. plb2 full standard sizes ----
t "full/plb2-nqueen-15"    1800 $VS bench/plb2/nqueen.vs 15
t "full/plb2-nqueen-15-js"  300 node bench/plb2/nqueen.js 15
t "full/plb2-matmul-1500"   1800 $VS bench/plb2/matmul.vs 1500
t "full/plb2-matmul-1500-js" 300 node bench/plb2/matmul.js 1500
t "full/plb2-sudoku-200"    1800 $VS bench/plb2/sudoku.vs 200
t "full/plb2-bedcov-1M"     1800 $VS bench/plb2/bedcov.vs 1000000
t "full/plb2-bedcov-1M-js"   300 node bench/plb2/bedcov.js 1000000
t "full/plb2-auto_bench"    1800 $VS bench/plb2/auto_bench.vs

# ---- 3. kostya full via its own driver ----
node bench/kostya/generate_data.js > "$OUT/kostya-gendata.log" 2>&1
t "full/kostya-run_all" 1200 node bench/kostya/run_all.js

# ---- 4. languages at the bddicken harness sizes ----
t "full/languages-fibonacci"   900 $VS bench/languages/fibonacci.clj 10000 2000 37
t "full/languages-loops"       900 $VS bench/languages/loops.clj 10000 2000 40
t "full/languages-levenshtein" 900 $VS bench/languages/levenshtein.clj 10000 2000 bench/languages/levenshtein-words.txt

echo "=== sha256 ==="
sha256sum "$OUT/runs-j.json" "$OUT/geomean-report.md" "$OUT/times.txt" | tee "$OUT/SHA256.txt"
echo "SITTING-DONE"
