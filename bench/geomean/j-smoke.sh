#!/usr/bin/env bash
# j-smoke.sh — the 30-minute smoke geomean sitting on the J box.
#
# A named fast subset of the full registry, priced from the Nov 20
# sitting's measured J wall times (bench/runs-j-2026-11-20.json):
# every bench below finished there, and the expected total wall is
# ~27 min. Per-bench timeout 300 s: a bench that blows past ~2-4x its
# Nov 20 wall is cut and named timed out rather than eating the
# budget. Composition is deliberately NOT the full suite — jolt's
# slowest benches are excluded, so this geomean reads lower than the
# full sitting's; it is a smoke signal (did the update move the fast
# benches, did any status change), not a replacement headline.
#
# Subset (22): all 6 counted kostya (~11 s), all 4 counted plb2
# (~154 s), languages/fibonacci (~130 s), 11 jolt benches across the
# range (~1,229 s), plus two defect checks from Nov 20 —
# plb2/auto_bench (F3 nested-#() defect, failed in 8 s) and
# jolt/compile-forms (exit 1, 91 s wall).
set -uo pipefail

OUT="$HOME/bench-smoke-J"
mkdir -p "$OUT"
export PATH="$HOME/.local/bin:/usr/local/bin:$PATH"

if ! command -v wasmtime >/dev/null 2>&1; then
  echo "wasmtime absent — installing 45.0.1"
  curl -sL https://github.com/bytecodealliance/wasmtime/releases/download/v45.0.1/wasmtime-v45.0.1-x86_64-linux.tar.xz -o /tmp/wasmtime.tar.xz \
    && mkdir -p "$HOME/.local/bin" \
    && tar -xJf /tmp/wasmtime.tar.xz -C /tmp \
    && cp /tmp/wasmtime-v45.0.1-x86_64-linux/wasmtime "$HOME/.local/bin/" \
    && chmod +x "$HOME/.local/bin/wasmtime"
fi
echo "node: $(node --version 2>&1) · wasmtime: $(wasmtime --version 2>&1) · load: $(cat /proc/loadavg)"

rm -rf "$HOME/bench-smoke-vs"
git clone --depth 1 --branch bench/language-suites-port https://github.com/johnmn3/valuescript.git "$HOME/bench-smoke-vs" 2>&1 | tail -1
cd "$HOME/bench-smoke-vs"
echo "valuescript tip: $(git rev-parse HEAD)"

ONLY="kostya/primes,kostya/json-heap,kostya/json-typed,kostya/base64,kostya/matmul,kostya/brainfuck,plb2/matmul,plb2/sudoku,plb2/bedcov,plb2/nqueen,plb2/auto_bench,languages/fibonacci,jolt/fib,jolt/tak,jolt/transients,jolt/keyed-lookup,jolt/nth-access,jolt/loop-recur,jolt/gc-arrays,jolt/literals,jolt/metadata,jolt/collections,jolt/apply-rest,jolt/compile-forms"

s=$(date +%s)
node bench/geomean/sitting.mjs --box j-smoke --timeout-ms 300000 --only "$ONLY" --out "$OUT/runs-smoke-j.json" > "$OUT/sitting.log" 2>&1
echo "sitting rc=$? wall=$(( $(date +%s) - s ))s" | tee "$OUT/times.txt"
node bench/geomean/report.mjs "$OUT/runs-smoke-j.json" > "$OUT/geomean-smoke-report.md" 2>&1

echo "=== sha256 ==="
sha256sum "$OUT/runs-smoke-j.json" "$OUT/geomean-smoke-report.md" | tee "$OUT/SHA256.txt"
echo "SMOKE-DONE"
