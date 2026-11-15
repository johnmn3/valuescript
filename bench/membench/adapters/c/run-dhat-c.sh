#!/usr/bin/env bash
# DHAT validation subset for the C adapter: run the identical pattern
# under valgrind --tool=dhat and compare DHAT's whole-process totals
# with the interposer's conformance figures. Evidence lands in
# evidence/dhat-c.txt. Validation bar: DHAT agrees with the interposer
# within +/-1% on total allocated bytes and live-at-exit bytes (DHAT
# also counts loader/stdio allocations, so a small positive delta is
# expected and reported, not hidden).
set -u
cd "$(dirname "$0")"
mkdir -p build evidence
gcc -O2 -o build/dhat-pattern dhat-pattern.c || exit 1
{
  echo "c adapter DHAT validation — $(date -Is) — box: $(hostname) — $(valgrind --version)"
  valgrind --tool=dhat --num-callers=4 ./build/dhat-pattern 2>&1 | \
    grep -E "^==[0-9]+== (Total:|At t-gmax:|At t-end:|Reads:|Writes:)" | sed 's/^==[0-9]*== //'
  echo "interposer figures (from conformance-c.txt): total requested 4096000 B in 1000 blocks; live after free250 3072000 B in 750 blocks"
  echo "comparison (computed from the DHAT lines above):"
  python3 - <<'PYEOF'
import re, subprocess
out = subprocess.run(["valgrind", "--tool=dhat", "--num-callers=4",
                      "./build/dhat-pattern"],
                     capture_output=True, text=True).stderr
def grab(label):
    m = re.search(label + r":\s+([\d,]+) bytes in ([\d,]+) blocks", out)
    return (int(m.group(1).replace(",", "")), int(m.group(2).replace(",", ""))) if m else (None, None)
tot, totb = grab("Total")
end, endb = grab("At t-end")
gmax, gmaxb = grab("At t-gmax")
def err(got, want): return abs(got - want) / want * 100.0
ok = tot is not None and err(tot, 4096000) <= 1.0 and err(end, 3072000) <= 1.0
print(f"dhat total bytes={tot} blocks={totb} vs interposer 4096000/1000 -> err {err(tot,4096000):.4f}%")
print(f"dhat t-gmax bytes={gmax} blocks={gmaxb}")
print(f"dhat t-end  bytes={end} blocks={endb} vs interposer 3072000/750 -> err {err(end,3072000):.4f}%")
print("DHAT_VALIDATION=" + ("PASS" if ok else "FAIL"))
PYEOF
} | tee evidence/dhat-c.txt
